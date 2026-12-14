// SPDX-License-Identifier: Apache-2.0

using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Text;
using UTools.Protocol;

namespace UTools.Volume;

/// <summary>
/// Data channel: multiplexed request/response over <c>up.agent.fs</c>. One
/// dedicated reader thread dispatches responses to the waiting caller so a slow
/// host never blocks a different WinFsp callback.
/// </summary>
internal sealed class FsChannel : IDisposable
{
    private readonly ChannelSocket port;
    private readonly Thread reader;
    private readonly object writeGate = new();
    private readonly ConcurrentDictionary<uint, PendingCall> pending = new();
    private readonly int timeoutMilliseconds;
    private volatile bool stopping;
    private int nextId;

    public FsChannel(ChannelSocket port, int timeoutMilliseconds = 30_000)
    {
        this.port = port;
        this.timeoutMilliseconds = timeoutMilliseconds;
        reader = new Thread(ReadLoop)
        {
            IsBackground = true,
            Name = "utools-fs",
        };
        reader.Start();
    }

    public event Action<string>? Failed;

    public bool IsOpen => !stopping;

    /// <summary>Sends one request and blocks until the reply arrives.</summary>
    public (short Status, byte[] Body) Call(FsOp op, Action<BinaryWriter>? body = null)
    {
        if (stopping)
        {
            return (FsError.Io, []);
        }

        var id = unchecked((uint)Interlocked.Increment(ref nextId));
        var frame = FsCodec.Encode((ushort)op, 0, id, body);
        var call = new PendingCall();

        if (!pending.TryAdd(id, call))
        {
            return (FsError.Io, []);
        }

        try
        {
            lock (writeGate)
            {
                port.Write(frame);
                port.Flush();
            }

            if (!call.Done.Wait(timeoutMilliseconds))
            {
                return (FsError.Io, []);
            }

            return (call.Status, call.Body ?? []);
        }
        catch (Exception error)
        {
            Failed?.Invoke($"数据通道发送失败：{error.Message}");
            return (FsError.Io, []);
        }
        finally
        {
            pending.TryRemove(id, out _);
        }
    }

    private void ReadLoop()
    {
        try
        {
            while (!stopping)
            {
                var header = new byte[FsCodec.HeaderBytes];
                if (!ReadExactly(header))
                {
                    Failed?.Invoke("数据通道已关闭");
                    break;
                }

                var length = BinaryPrimitives.ReadUInt32LittleEndian(header);
                if (length > FrameCodec.MaxPayloadBytes)
                {
                    Failed?.Invoke($"数据通道帧过大：{length}");
                    break;
                }

                var frame = new byte[FsCodec.HeaderBytes + length];
                header.CopyTo(frame, 0);
                if (length > 0 && !ReadExactly(frame.AsSpan(FsCodec.HeaderBytes)))
                {
                    Failed?.Invoke("数据通道帧体截断");
                    break;
                }

                var (_, status, id, body) = FsCodec.Decode(frame);
                if (pending.TryRemove(id, out var call))
                {
                    call.Status = status;
                    call.Body = body;
                    call.Done.Set();
                }
            }
        }
        catch (Exception error)
        {
            if (!stopping)
            {
                Failed?.Invoke($"数据通道中断：{error.Message}");
            }
        }
        finally
        {
            foreach (var call in pending.Values)
            {
                call.Status = FsError.Io;
                call.Body = [];
                call.Done.Set();
            }

            pending.Clear();
        }
    }

    private bool ReadExactly(Span<byte> buffer)
    {
        var filled = 0;
        while (filled < buffer.Length)
        {
            var read = port.Read(buffer[filled..]);
            if (read == 0)
            {
                return false;
            }

            filled += read;
        }

        return true;
    }

    public void Dispose()
    {
        stopping = true;
        port.Dispose();
    }

    private sealed class PendingCall
    {
        public ManualResetEventSlim Done { get; } = new(false);
        public short Status { get; set; }
        public byte[]? Body { get; set; }
    }

    // MARK: - Typed helpers used by the file system

    public (short Status, FsAttrs Attrs) Stat(string path) =>
        ParseAttrs(Call(FsOp.Stat, writer => FsCodec.WriteString(writer, path)));

    public (short Status, List<(string Name, FsAttrs Attrs)> Entries) List(string path)
    {
        var (status, body) = Call(FsOp.List, writer => FsCodec.WriteString(writer, path));
        if (status != FsError.Success)
        {
            return (status, []);
        }

        var entries = new List<(string, FsAttrs)>();
        var offset = 0;
        var count = BinaryPrimitives.ReadUInt32LittleEndian(body.AsSpan(offset));
        offset += 4;
        for (var index = 0; index < count; index++)
        {
            var attrs = FsAttrs.Read(body, ref offset);
            var name = FsCodec.ReadString(body, ref offset);
            entries.Add((name, attrs));
        }

        return (FsError.Success, entries);
    }

    public (short Status, ulong Handle, FsAttrs Attrs) Open(string path, bool create, bool directory, uint access)
    {
        var (status, body) = Call(
            FsOp.Open,
            writer =>
            {
                FsCodec.WriteString(writer, path);
                writer.Write(access);
                writer.Write((byte)(create ? 1 : 0));
                writer.Write((byte)(directory ? 1 : 0));
            });

        if (status != FsError.Success)
        {
            return (status, 0, default);
        }

        var handle = BinaryPrimitives.ReadUInt64LittleEndian(body);
        var offset = 8;
        return (FsError.Success, handle, FsAttrs.Read(body, ref offset));
    }

    public (short Status, byte[] Data) Read(ulong handle, long offset, uint length)
    {
        var (status, body) = Call(
            FsOp.Read,
            writer =>
            {
                writer.Write(handle);
                writer.Write(offset);
                writer.Write(length);
            });
        return (status, body);
    }

    public (short Status, uint Written, FsAttrs Attrs) Write(ulong handle, long offset, ReadOnlySpan<byte> data)
    {
        var payload = data.ToArray();
        var (status, body) = Call(
            FsOp.Write,
            writer =>
            {
                writer.Write(handle);
                writer.Write(offset);
                writer.Write(payload);
            });

        if (status != FsError.Success)
        {
            return (status, 0, default);
        }

        var written = BinaryPrimitives.ReadUInt32LittleEndian(body);
        var at = 4;
        return (FsError.Success, written, FsAttrs.Read(body, ref at));
    }

    public (short Status, FsAttrs Attrs) Truncate(ulong handle, long size) =>
        ParseAttrs(Call(
            FsOp.Truncate,
            writer =>
            {
                writer.Write(handle);
                writer.Write(size);
            }));

    public short Rename(string path, string newPath, bool replace) =>
        Call(
            FsOp.Rename,
            writer =>
            {
                FsCodec.WriteString(writer, path);
                FsCodec.WriteString(writer, newPath);
                writer.Write(replace);
            }).Status;

    public short Unlink(string path) => Call(FsOp.Unlink, writer => FsCodec.WriteString(writer, path)).Status;

    public short Mkdir(string path) => Call(FsOp.Mkdir, writer => FsCodec.WriteString(writer, path)).Status;

    public void Close(ulong handle) => Call(FsOp.Close, writer => writer.Write(handle));

    public short Flush(ulong handle) => Call(FsOp.Flush, writer => writer.Write(handle)).Status;

    public (short Status, FsAttrs Attrs) FStat(ulong handle) =>
        ParseAttrs(Call(FsOp.FStat, writer => writer.Write(handle)));

    private static (short Status, FsAttrs Attrs) ParseAttrs((short Status, byte[] Body) reply)
    {
        if (reply.Status != FsError.Success)
        {
            return (reply.Status, default);
        }

        var offset = 0;
        var attrs = FsAttrs.Read(reply.Body, ref offset);
        return (FsError.Success, attrs);
    }
}