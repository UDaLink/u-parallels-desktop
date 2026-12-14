// SPDX-License-Identifier: Apache-2.0

using System.Net;
using System.Net.Sockets;

namespace UTools.Protocol;

/// <summary>
/// Guest end of a U Tools channel. QEMU's user-mode network maps the host
/// loopback to <c>10.0.2.2</c>, so a plain TCP socket reaches the Mac without
/// touching the guest firewall or depending on device open order.
/// </summary>
public sealed class ChannelSocket : Stream
{
    private const string HostAddress = "10.0.2.2";

    private readonly Socket socket;

    private ChannelSocket(Socket socket) => this.socket = socket;

    public static ChannelSocket? TryOpen(string channel, Action<string> log)
    {
        var port = channel switch
        {
            "up.agent.ctl" => 55_101,
            "up.agent.fs" => 55_102,
            _ => 0,
        };

        if (port == 0)
        {
            log($"未知通道 {channel}");
            return null;
        }

        var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
        {
            NoDelay = true,
        };

        try
        {
            socket.Connect(IPAddress.Parse(HostAddress), port);
        }
        catch (SocketException error)
        {
            socket.Dispose();
            log($"连接 {HostAddress}:{port} 失败：{error.SocketErrorCode}");
            return null;
        }

        log($"已连接 {HostAddress}:{port}");
        return new ChannelSocket(socket);
    }

    public override bool CanRead => true;
    public override bool CanSeek => false;
    public override bool CanWrite => true;
    public override long Length => throw new NotSupportedException();

    public override long Position
    {
        get => throw new NotSupportedException();
        set => throw new NotSupportedException();
    }

    public override int Read(byte[] buffer, int offset, int count)
        => Read(buffer.AsSpan(offset, count));

    public override int Read(Span<byte> buffer)
    {
        try
        {
            return socket.Receive(buffer, SocketFlags.None);
        }
        catch (SocketException error)
        {
            throw new IOException($"读取通道失败：{error.SocketErrorCode}", error);
        }
        catch (ObjectDisposedException error)
        {
            throw new IOException("通道已关闭", error);
        }
    }

    public override void Write(byte[] buffer, int offset, int count)
        => Write(buffer.AsSpan(offset, count));

    public override void Write(ReadOnlySpan<byte> buffer)
    {
        try
        {
            var sent = 0;
            while (sent < buffer.Length)
            {
                sent += socket.Send(buffer[sent..], SocketFlags.None);
            }
        }
        catch (SocketException error)
        {
            throw new IOException($"写入通道失败：{error.SocketErrorCode}", error);
        }
        catch (ObjectDisposedException error)
        {
            throw new IOException("通道已关闭", error);
        }
    }

    public override void Flush()
    {
    }

    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();

    public override void SetLength(long value) => throw new NotSupportedException();

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            socket.Dispose();
        }

        base.Dispose(disposing);
    }
}
