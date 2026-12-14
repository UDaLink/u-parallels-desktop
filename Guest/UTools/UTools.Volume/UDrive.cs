// SPDX-License-Identifier: Apache-2.0

using System.Runtime.InteropServices;
using Fsp;
using Fsp.Interop;
using UTools.Protocol;
using FileInfo = Fsp.Interop.FileInfo;

namespace UTools.Volume;

/// <summary>
/// The U: volume. Every namespace and data operation is forwarded to the host
/// over the data channel, so the guest never holds a second copy of the files.
/// </summary>
internal sealed class UDrive : FileSystemBase
{
    internal const uint FileDirectoryFile = 0x0000_0001;
    internal const uint FileNonDirectoryFile = 0x0000_0040;
    private const uint CleanupFlagDelete = 0x01;

    private readonly FsChannel channel;

    public UDrive(FsChannel channel) => this.channel = channel;

    public override int GetVolumeInfo(out VolumeInfo volumeInfo)
    {
        volumeInfo = default;
        volumeInfo.TotalSize = 1UL << 40;
        volumeInfo.FreeSize = (1UL << 40) - (16UL << 30);
        return 0;
    }

    public override int GetSecurityByName(string fileName, out uint fileAttributes, ref byte[] securityDescriptor)
    {
        securityDescriptor = null!;
        var (status, attrs) = channel.Stat(Normalize(fileName));
        if (status != FsError.Success)
        {
            fileAttributes = 0;
            return Nt(status);
        }

        fileAttributes = attrs.Attributes;
        return 0;
    }

    public override int Create(
        string fileName,
        uint createOptions,
        uint grantedAccess,
        uint fileAttributes,
        byte[] securityDescriptor,
        ulong allocationSize,
        out object fileNode,
        out object fileDesc,
        out FileInfo fileInfo,
        out string normalizedName)
    {
        fileNode = null!;
        fileDesc = null!;
        fileInfo = default;
        normalizedName = null!;

        var path = Normalize(fileName);
        var wantsDirectory =
            (createOptions & FileDirectoryFile) != 0
            || (fileAttributes & FsAttrs.FileAttributeDirectory) != 0;

        short status;
        ulong handle;
        FsAttrs attrs;

        if (wantsDirectory)
        {
            status = channel.Mkdir(path);
            if (status != FsError.Success && status != FsError.Exist)
            {
                return Nt(status);
            }

            (status, handle, attrs) = channel.Open(path, false, true, grantedAccess);
        }
        else
        {
            (status, handle, attrs) = channel.Open(path, true, false, grantedAccess);
        }

        if (status != FsError.Success)
        {
            return Nt(status);
        }

        var node = new Node(handle, path, attrs.IsDirectory);
        fileNode = node;
        fileDesc = node;
        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override int Open(
        string fileName,
        uint createOptions,
        uint grantedAccess,
        out object fileNode,
        out object fileDesc,
        out FileInfo fileInfo,
        out string normalizedName)
    {
        fileNode = null!;
        fileDesc = null!;
        fileInfo = default;
        normalizedName = null!;

        var path = Normalize(fileName);
        var wantsDirectory = (createOptions & FileDirectoryFile) != 0;
        var (status, handle, attrs) = channel.Open(path, false, wantsDirectory, grantedAccess);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        var node = new Node(handle, path, attrs.IsDirectory);
        fileNode = node;
        fileDesc = node;
        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override int Overwrite(
        object fileNode,
        object fileDesc,
        uint fileAttributes,
        bool replaceFileAttributes,
        ulong allocationSize,
        out FileInfo fileInfo)
    {
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var (status, attrs) = channel.Truncate(node.Handle, 0);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override void Cleanup(object fileNode, object fileDesc, string fileName, uint flags)
    {
        if (fileNode is not Node node)
        {
            return;
        }

        if ((flags & CleanupFlagDelete) != 0)
        {
            channel.Unlink(node.Path);
        }
    }

    public override void Close(object fileNode, object fileDesc)
    {
        if (fileNode is Node node)
        {
            channel.Close(node.Handle);
        }
    }

    public override int Read(
        object fileNode,
        object fileDesc,
        IntPtr buffer,
        ulong offset,
        uint length,
        out uint bytesTransferred)
    {
        bytesTransferred = 0;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var (status, data) = channel.Read(node.Handle, (long)offset, length);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        if (data.Length > 0)
        {
            Marshal.Copy(data, 0, buffer, data.Length);
            bytesTransferred = (uint)data.Length;
        }

        return 0;
    }

    public override int Write(
        object fileNode,
        object fileDesc,
        IntPtr buffer,
        ulong offset,
        uint length,
        bool writeToEndOfFile,
        bool constrainedIo,
        out uint bytesTransferred,
        out FileInfo fileInfo)
    {
        bytesTransferred = 0;
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var payload = new byte[length];
        Marshal.Copy(buffer, payload, 0, (int)length);
        var target = writeToEndOfFile && !constrainedIo ? -1 : (long)offset;
        var (status, written, attrs) = channel.Write(node.Handle, target, payload);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        bytesTransferred = written;
        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override int Flush(object fileNode, object fileDesc, out FileInfo fileInfo)
    {
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        channel.Flush(node.Handle);
        var (status, attrs) = channel.FStat(node.Handle);
        if (status == FsError.Success)
        {
            Fill(ref fileInfo, attrs);
        }

        return 0;
    }

    public override int GetFileInfo(object fileNode, object fileDesc, out FileInfo fileInfo)
    {
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var (status, attrs) = channel.FStat(node.Handle);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override int SetBasicInfo(
        object fileNode,
        object fileDesc,
        uint fileAttributes,
        ulong creationTime,
        ulong lastAccessTime,
        ulong lastWriteTime,
        ulong changeTime,
        out FileInfo fileInfo)
    {
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        // Timestamps are owned by the host file system; report the real values
        // instead of pretending the update was applied.
        var (status, attrs) = channel.FStat(node.Handle);
        if (status == FsError.Success)
        {
            Fill(ref fileInfo, attrs);
        }

        return 0;
    }

    public override int SetFileSize(object fileNode, object fileDesc, ulong newSize, bool setAllocationSize, out FileInfo fileInfo)
    {
        fileInfo = default;
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        if (setAllocationSize)
        {
            var (allocated, current) = channel.FStat(node.Handle);
            if (allocated != FsError.Success)
            {
                return Nt(allocated);
            }

            Fill(ref fileInfo, current);
            return 0;
        }

        var (status, attrs) = channel.Truncate(node.Handle, (long)newSize);
        if (status != FsError.Success)
        {
            return Nt(status);
        }

        Fill(ref fileInfo, attrs);
        return 0;
    }

    public override int CanDelete(object fileNode, object fileDesc, string fileName)
    {
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var (status, _) = channel.Stat(node.Path);
        return status == FsError.Success ? 0 : Nt(status);
    }

    public override int Rename(
        object fileNode,
        object fileDesc,
        string fileName,
        string newFileName,
        bool replaceIfExists)
    {
        if (fileNode is not Node node)
        {
            return Nt(FsError.Invalid);
        }

        var status = channel.Rename(node.Path, Normalize(newFileName), replaceIfExists);
        if (status == FsError.Success)
        {
            node.Path = Normalize(newFileName);
        }

        return Nt(status);
    }

    public override bool ReadDirectoryEntry(
        object fileNode,
        object fileDesc,
        string pattern,
        string marker,
        ref object context,
        out string fileName,
        out FileInfo fileInfo)
    {
        fileName = null!;
        fileInfo = default;

        if (fileNode is not Node node)
        {
            return false;
        }

        if (node.Listing is null)
        {
            var (status, entries) = channel.List(node.Path);
            if (status != FsError.Success)
            {
                return false;
            }

            node.Listing = entries;
        }

        var index = context is int position ? position : 0;
        if (context is null && !string.IsNullOrEmpty(marker))
        {
            var found = node.Listing.FindIndex(entry => entry.Name == marker);
            index = found >= 0 ? found + 1 : 0;
        }

        while (index < node.Listing.Count)
        {
            var (name, attrs) = node.Listing[index];
            index++;
            if (!Matches(pattern, name))
            {
                continue;
            }

            context = index;
            fileName = name;
            Fill(ref fileInfo, attrs);
            return true;
        }

        context = index;
        return false;
    }

    /// <summary>
    /// One permissive descriptor for the whole volume: owner
    /// BUILTIN\Administrators, DACL granting Everyone full control. WinFsp
    /// rejects an empty descriptor and Windows rejects a hand-assembled one, so
    /// the bytes come straight from the SDDL converter.
    /// </summary>
    private static readonly byte[] DefaultSecurity = BuildDefaultSecurity();

    private static byte[] BuildDefaultSecurity()
    {
        const string sddl = "O:BAG:BAD:(A;;GA;;;WD)";
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, 1, out var pointer, out var size))
        {
            return [];
        }

        try
        {
            var buffer = new byte[size];
            Marshal.Copy(pointer, buffer, 0, (int)size);
            return buffer;
        }
        finally
        {
            LocalFree(pointer);
        }
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(
        string stringSecurityDescriptor,
        uint stringSecurityDescriptorRevision,
        out IntPtr securityDescriptor,
        out uint securityDescriptorSize);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);

    private static string Normalize(string path)
    {
        if (string.IsNullOrEmpty(path) || path == "\\")
        {
            return "/";
        }

        var trimmed = path.Replace('\\', '/');
        return trimmed.StartsWith('/') ? trimmed : "/" + trimmed;
    }

    private static bool Matches(string pattern, string name)
    {
        if (string.IsNullOrEmpty(pattern) || pattern == "*" || pattern == "*.*")
        {
            return true;
        }

        // Only the wildcards Windows actually uses for directory enumeration.
        var start = pattern.StartsWith('*');
        var end = pattern.EndsWith('*');
        var core = pattern.Trim('*');
        if (core.Length == 0)
        {
            return true;
        }

        if (start && end)
        {
            return name.Contains(core, StringComparison.OrdinalIgnoreCase);
        }

        if (start)
        {
            return name.EndsWith(core, StringComparison.OrdinalIgnoreCase);
        }

        if (end)
        {
            return name.StartsWith(core, StringComparison.OrdinalIgnoreCase);
        }

        return string.Equals(name, pattern, StringComparison.OrdinalIgnoreCase);
    }

    private static void Fill(ref FileInfo info, FsAttrs attrs)
    {
        info.FileAttributes = attrs.Attributes;
        info.ReparseTag = 0;
        info.AllocationSize = (ulong)attrs.AllocationSize;
        info.FileSize = (ulong)attrs.FileSize;
        info.CreationTime = (ulong)attrs.CreationTime;
        info.LastAccessTime = (ulong)attrs.LastAccessTime;
        info.LastWriteTime = (ulong)attrs.LastWriteTime;
        info.ChangeTime = (ulong)attrs.ChangeTime;
        info.IndexNumber = (ulong)attrs.IndexNumber;
        info.HardLinks = attrs.HardLinks;
    }

    /// <summary>Maps a POSIX error number onto the NTSTATUS WinFsp expects.</summary>
    internal static int Nt(short errno) =>
        errno switch
        {
            FsError.Success => 0,
            FsError.NoEnt => unchecked((int)0xC000_0034),
            FsError.Access => unchecked((int)0xC000_0022),
            FsError.Exist => unchecked((int)0xC000_0035),
            FsError.NotDir => unchecked((int)0xC000_0103),
            FsError.IsDir => unchecked((int)0xC000_00BA),
            FsError.NoSpc => unchecked((int)0xC000_007F),
            FsError.ReadOnly => unchecked((int)0xC000_00A2),
            FsError.NameTooLong => unchecked((int)0xC000_0106),
            FsError.NotEmpty => unchecked((int)0xC000_0101),
            FsError.Invalid => unchecked((int)0xC000_000D),
            FsError.NotImplemented => unchecked((int)0xC000_00BB),
            _ => unchecked((int)0xC000_0185),
        };

    internal sealed class Node
    {
        public Node(ulong handle, string path, bool isDirectory)
        {
            Handle = handle;
            Path = path;
            IsDirectory = isDirectory;
        }

        public ulong Handle { get; }
        public string Path { get; set; }
        public bool IsDirectory { get; }
        public List<(string Name, FsAttrs Attrs)>? Listing { get; set; }
    }
}