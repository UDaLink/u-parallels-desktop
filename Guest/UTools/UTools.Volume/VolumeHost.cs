// SPDX-License-Identifier: Apache-2.0

using Fsp;
using UTools.Protocol;

namespace UTools.Volume;

/// <summary>
/// Mounts the shared folder as <c>U:</c> inside the calling user session. A
/// service in session zero can create the drive letter but no interactive
/// process can open it, so the volume belongs to the per-user agent.
/// Reconnects on its own whenever the host channel drops.
/// </summary>
public sealed class VolumeHost : IDisposable
{
    private readonly string drive;
    private readonly object sync = new();
    private Thread? supervisor;
    private volatile bool stopping;
    private FsChannel? channel;
    private FileSystemHost? host;

    public VolumeHost(string drive = "U:") => this.drive = drive;

    /// <summary>Diagnostic text for the agent log.</summary>
    public event Action<string>? Log;

    /// <summary>Raised whenever the volume appears or disappears.</summary>
    public event Action<bool>? MountedChanged;

    public bool IsMounted
    {
        get
        {
            lock (sync)
            {
                return host is not null;
            }
        }
    }

    public void Start()
    {
        if (supervisor is not null)
        {
            return;
        }

        stopping = false;
        supervisor = new Thread(Loop)
        {
            IsBackground = true,
            Name = "utools-volume",
        };
        supervisor.Start();
    }

    public void Stop()
    {
        stopping = true;
        supervisor?.Join(TimeSpan.FromSeconds(5));
        supervisor = null;
        Unmount();
    }

    public void Dispose() => Stop();

    private void Loop()
    {
        while (!stopping)
        {
            if (IsMounted)
            {
                Thread.Sleep(500);
                continue;
            }

            if (!Connect())
            {
                Thread.Sleep(3000);
            }
        }
    }

    private bool Connect()
    {
        var port = ChannelSocket.TryOpen("up.agent.fs", Report);
        if (port is null)
        {
            return false;
        }

        var fs = new FsChannel(port);
        var volume = new FileSystemHost(new UDrive(fs))
        {
            FileInfoTimeout = uint.MaxValue,
            VolumeInfoTimeout = uint.MaxValue,
            DirInfoTimeout = uint.MaxValue,
            CaseSensitiveSearch = false,
            CasePreservedNames = true,
            UnicodeOnDisk = true,
            PersistentAcls = true,
        };

        var status = volume.Mount(drive);
        if (status != 0)
        {
            Report($"挂载 {drive} 失败：0x{status:X8}");
            fs.Dispose();
            return false;
        }

        fs.Failed += message =>
        {
            Report(message);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                lock (sync)
                {
                    if (!ReferenceEquals(channel, fs))
                    {
                        return;
                    }
                }

                Unmount();
                MountedChanged?.Invoke(false);
            });
        };

        lock (sync)
        {
            channel = fs;
            host = volume;
        }

        Report($"{drive} 已挂载");
        MountedChanged?.Invoke(true);
        return true;
    }

    private void Unmount()
    {
        FileSystemHost? volume;
        FsChannel? fs;
        lock (sync)
        {
            volume = host;
            fs = channel;
            host = null;
            channel = null;
        }

        try
        {
            volume?.Unmount();
        }
        catch (Exception error)
        {
            Report($"卸载 {drive} 失败：{error.Message}");
        }

        volume?.Dispose();
        fs?.Dispose();
    }

    private void Report(string message) => Log?.Invoke(message);
}