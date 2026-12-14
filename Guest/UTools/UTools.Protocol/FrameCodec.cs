// SPDX-License-Identifier: Apache-2.0

using System.Buffers.Binary;

namespace UTools.Protocol;

/// <summary>
/// Length-prefixed framing shared by both virtio-serial ports and the local
/// named pipe. Every frame is a little-endian 32-bit length followed by that
/// many payload bytes, so a reader never has to guess where a message ends.
/// </summary>
public static class FrameCodec
{
    public const int MaxPayloadBytes = 16 * 1024 * 1024;

    public static async Task<byte[]?> ReadAsync(Stream stream, CancellationToken cancellationToken)
    {
        var header = new byte[4];
        var read = await ReadAtLeastAsync(stream, header, cancellationToken).ConfigureAwait(false);
        if (read == 0)
        {
            return null;
        }

        if (read != header.Length)
        {
            throw new InvalidDataException($"截断的帧头：{read}/4 字节");
        }

        var length = BinaryPrimitives.ReadUInt32LittleEndian(header);
        if (length > MaxPayloadBytes)
        {
            throw new InvalidDataException($"帧长度超出上限：{length}");
        }

        var payload = new byte[length];
        var filled = await ReadAtLeastAsync(stream, payload, cancellationToken).ConfigureAwait(false);
        if (filled != payload.Length)
        {
            throw new InvalidDataException($"截断的帧体：{filled}/{payload.Length} 字节");
        }

        return payload;
    }

    public static async Task WriteAsync(
        Stream stream,
        ReadOnlyMemory<byte> payload,
        CancellationToken cancellationToken)
    {
        if (payload.Length > MaxPayloadBytes)
        {
            throw new InvalidDataException($"帧过大：{payload.Length} 字节");
        }

        var header = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(header, (uint)payload.Length);
        await stream.WriteAsync(header, cancellationToken).ConfigureAwait(false);
        await stream.WriteAsync(payload, cancellationToken).ConfigureAwait(false);
        await stream.FlushAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// Blocking variant used by the dedicated reader threads that sit directly
    /// on top of a device handle, where async I/O is not available.
    /// </summary>
    public static byte[]? Read(Stream stream)
    {
        var header = new byte[4];
        var read = ReadAtLeast(stream, header);
        if (read == 0)
        {
            return null;
        }

        if (read != header.Length)
        {
            throw new InvalidDataException($"截断的帧头：{read}/4 字节");
        }

        var length = BinaryPrimitives.ReadUInt32LittleEndian(header);
        if (length > MaxPayloadBytes)
        {
            throw new InvalidDataException($"帧长度超出上限：{length}");
        }

        var payload = new byte[length];
        var filled = ReadAtLeast(stream, payload);
        if (filled != payload.Length)
        {
            throw new InvalidDataException($"截断的帧体：{filled}/{payload.Length} 字节");
        }

        return payload;
    }

    public static void Write(Stream stream, ReadOnlySpan<byte> payload)
    {
        if (payload.Length > MaxPayloadBytes)
        {
            throw new InvalidDataException($"帧过大：{payload.Length} 字节");
        }

        Span<byte> header = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(header, (uint)payload.Length);
        stream.Write(header);
        stream.Write(payload);
        stream.Flush();
    }

    private static int ReadAtLeast(Stream stream, Span<byte> buffer)
    {
        var total = 0;
        while (total < buffer.Length)
        {
            var read = stream.Read(buffer[total..]);
            if (read == 0)
            {
                return total;
            }

            total += read;
        }

        return total;
    }

    private static async Task<int> ReadAtLeastAsync(
        Stream stream,
        Memory<byte> buffer,
        CancellationToken cancellationToken)
    {
        var total = 0;
        while (total < buffer.Length)
        {
            var read = await stream.ReadAsync(buffer[total..], cancellationToken).ConfigureAwait(false);
            if (read == 0)
            {
                return total;
            }

            total += read;
        }

        return total;
    }
}