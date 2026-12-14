// SPDX-License-Identifier: Apache-2.0

using System.Buffers.Binary;
using System.Text;

namespace UTools.Protocol;

public enum FsOp : ushort
{
    Stat = 1,
    List = 2,
    Open = 3,
    Read = 4,
    Write = 5,
    Truncate = 6,
    Rename = 7,
    Unlink = 8,
    Mkdir = 9,
    Close = 10,
    Flush = 11,
    FStat = 12,
}

/// <summary>
/// File attributes exchanged with the host. Times are Windows FILETIME ticks so
/// neither side has to think about time zones.
/// </summary>
public readonly struct FsAttrs
{
    public const uint FileAttributeDirectory = 0x0000_0010;
    public const uint FileAttributeNormal = 0x0000_0080;

    public FsAttrs(
        uint attributes,
        long fileSize,
        long allocationSize,
        long creationTime,
        long lastAccessTime,
        long lastWriteTime,
        long changeTime,
        long indexNumber,
        uint hardLinks)
    {
        Attributes = attributes;
        FileSize = fileSize;
        AllocationSize = allocationSize;
        CreationTime = creationTime;
        LastAccessTime = lastAccessTime;
        LastWriteTime = lastWriteTime;
        ChangeTime = changeTime;
        IndexNumber = indexNumber;
        HardLinks = hardLinks;
    }

    public uint Attributes { get; }
    public long FileSize { get; }
    public long AllocationSize { get; }
    public long CreationTime { get; }
    public long LastAccessTime { get; }
    public long LastWriteTime { get; }
    public long ChangeTime { get; }
    public long IndexNumber { get; }
    public uint HardLinks { get; }

    public bool IsDirectory => (Attributes & FileAttributeDirectory) != 0;

    public static FsAttrs Read(ReadOnlySpan<byte> body, ref int offset)
    {
        var attributes = BinaryPrimitives.ReadUInt32LittleEndian(body[offset..]);
        offset += 4;
        var fileSize = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var allocationSize = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var creation = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var lastAccess = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var lastWrite = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var change = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var index = BinaryPrimitives.ReadInt64LittleEndian(body[offset..]);
        offset += 8;
        var links = BinaryPrimitives.ReadUInt32LittleEndian(body[offset..]);
        offset += 4;
        return new FsAttrs(
            attributes, fileSize, allocationSize, creation, lastAccess, lastWrite, change, index, links);
    }

    public void Write(BinaryWriter writer)
    {
        writer.Write(Attributes);
        writer.Write(FileSize);
        writer.Write(AllocationSize);
        writer.Write(CreationTime);
        writer.Write(LastAccessTime);
        writer.Write(LastWriteTime);
        writer.Write(ChangeTime);
        writer.Write(IndexNumber);
        writer.Write(HardLinks);
    }

    /// <summary>Converts a UTC instant into Windows FILETIME ticks.</summary>
    public static long ToFileTime(DateTime utc) => (utc.ToUniversalTime() - DateTime.UnixEpoch).Ticks + 621355968000000000L;
}

/// <summary>
/// Request and response bodies for the data channel. Errors travel as POSIX
/// errno values; the guest maps them to NTSTATUS so WinFsp sees native codes.
/// </summary>
public static class FsCodec
{
    public const int HeaderBytes = 12;

    public static byte[] Encode(ushort op, int status, uint id, Action<BinaryWriter>? body = null)
    {
        using var buffer = new MemoryStream(256);
        using var writer = new BinaryWriter(buffer, Encoding.UTF8, leaveOpen: true);
        body?.Invoke(writer);
        writer.Flush();

        var payload = buffer.ToArray();
        var frame = new byte[HeaderBytes + payload.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(0), (uint)payload.Length);
        BinaryPrimitives.WriteUInt16LittleEndian(frame.AsSpan(4), op);
        BinaryPrimitives.WriteUInt16LittleEndian(frame.AsSpan(6), (ushort)status);
        BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(8), id);
        payload.CopyTo(frame, HeaderBytes);
        return frame;
    }

    public static (ushort Op, short Status, uint Id, byte[] Body) Decode(byte[] frame)
    {
        if (frame.Length < HeaderBytes)
        {
            throw new InvalidDataException($"数据帧过短：{frame.Length}");
        }

        var length = BinaryPrimitives.ReadUInt32LittleEndian(frame.AsSpan(0));
        if (length != frame.Length - HeaderBytes)
        {
            throw new InvalidDataException($"数据帧长度不一致：{length} != {frame.Length - HeaderBytes}");
        }

        var op = BinaryPrimitives.ReadUInt16LittleEndian(frame.AsSpan(4));
        var status = (short)BinaryPrimitives.ReadUInt16LittleEndian(frame.AsSpan(6));
        var id = BinaryPrimitives.ReadUInt32LittleEndian(frame.AsSpan(8));
        var body = new byte[length];
        Array.Copy(frame, HeaderBytes, body, 0, length);
        return (op, status, id, body);
    }

    /// <summary>
    /// Strings travel as a 32-bit byte count plus UTF-8 bytes. BinaryWriter's own
    /// 7-bit encoding is avoided so the host and the guest share one rule.
    /// </summary>
    public static void WriteString(BinaryWriter writer, string value)
    {
        var bytes = Encoding.UTF8.GetBytes(value);
        writer.Write((uint)bytes.Length);
        writer.Write(bytes);
    }

    public static string ReadString(byte[] body, ref int offset)
    {
        var length = (int)BinaryPrimitives.ReadUInt32LittleEndian(body.AsSpan(offset));
        offset += 4;
        var value = Encoding.UTF8.GetString(body, offset, length);
        offset += length;
        return value;
    }
}

/// <summary>POSIX error numbers used on the wire.</summary>
public static class FsError
{
    public const int Success = 0;
    public const int NoEnt = 2;
    public const int Io = 5;
    public const int Access = 13;
    public const int Exist = 17;
    public const int NotDir = 20;
    public const int IsDir = 21;
    public const int Invalid = 22;
    public const int NoSpc = 28;
    public const int NoSys = 38;
    public const int Loop = 40;
    public const int NameTooLong = 91;
    public const int DirNotEmpty = 66;
    public const int NotEmpty = 66;
    public const int NotImplemented = 95;
    public const int ReadOnly = 30;
}