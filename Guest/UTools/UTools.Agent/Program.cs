// SPDX-License-Identifier: Apache-2.0

using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using UTools.Protocol;
using UTools.Volume;

namespace UTools.Agent;

/// <summary>
/// Per-user half of U Tools. Owns the tray icon and the Windows clipboard and
/// talks to the SYSTEM service over a loopback socket, because a service in session
/// zero can never see the interactive clipboard.
/// </summary>
internal static class Program
{
    internal static string LogPath { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "UParallels",
        "utools-agent.log");

    private static readonly object LogGate = new();

    internal static void Log(string message)
    {
        try
        {
            lock (LogGate)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(LogPath)!);
                File.AppendAllText(LogPath, $"{DateTime.Now:HH:mm:ss.fff} {message}{Environment.NewLine}");
            }
        }
        catch
        {
            // Logging must never take the agent down.
        }
    }

    [STAThread]
    private static void Main()
    {
        Log("agent starting");
        ApplicationConfiguration.Initialize();
        Application.Run(new TrayContext());
        Log("agent stopped");
    }
}

internal sealed class TrayContext : ApplicationContext
{
    private readonly NotifyIcon icon;
    private readonly AgentLink link;
    private readonly ClipboardWatcher watcher;
    private readonly VolumeHost volume;
    private readonly ToolStripMenuItem statusItem;

    public TrayContext()
    {
        statusItem = new ToolStripMenuItem("正在连接…") { Enabled = false };

        var menu = new ContextMenuStrip();
        menu.Items.Add(statusItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(new ToolStripMenuItem("重新连接", null, (_, _) => link?.Reconnect()));
        menu.Items.Add(new ToolStripMenuItem("打开日志", null, (_, _) => OpenLog()));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(new ToolStripMenuItem("退出 U Tools", null, (_, _) => ExitThread()));

        icon = new NotifyIcon
        {
            Icon = SystemIcons.Application,
            Text = "U Tools",
            Visible = true,
            ContextMenuStrip = menu,
        };

        link = new AgentLink();
        link.StateChanged += OnLinkState;
        link.ClipboardReceived += OnClipboardFromHost;

        watcher = new ClipboardWatcher(OnClipboardChanged);

        volume = new VolumeHost();
        volume.Log += Program.Log;
        volume.MountedChanged += OnVolumeMounted;

        link.ShareState = () => volume.IsMounted;
        link.Start();
        volume.Start();
    }

    private void OnLinkState(string state)
    {
        statusItem.Text = state;
        icon.Text = $"U Tools — {state}";
    }

    /// <summary>The volume lives in this session, so the service learns the
    /// share state from us rather than from its own mount attempt.</summary>
    private void OnVolumeMounted(bool mounted)
    {
        Program.Log(mounted ? "U: 已挂载" : "U: 已卸载");
        link.Send(
            new ControlMessage
            {
                Op = ControlOps.Hello,
                Version = ControlOps.ProtocolVersion,
                Tools = "0.2.0",
                Share = mounted,
            });
    }

    private void OnClipboardFromHost(string text)
    {
        Program.Log($"剪贴板来自宿主 {text.Length} 字符");
        if (!string.IsNullOrEmpty(text))
        {
            watcher.Apply(text);
        }
    }

    private void OnClipboardChanged(string text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return;
        }

        link.Send(
            new ControlMessage
            {
                Op = ControlOps.Clip,
                Format = "text",
                Text = text,
            });
    }

    private static void OpenLog()
    {
        try
        {
            System.Diagnostics.Process.Start(
                new System.Diagnostics.ProcessStartInfo("notepad.exe", Program.LogPath)
                {
                    UseShellExecute = true,
                });
        }
        catch (Exception error)
        {
            Program.Log($"打开日志失败：{error.Message}");
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            volume.Dispose();
            watcher.Dispose();
            link.Dispose();
            icon.Visible = false;
            icon.Dispose();
        }

        base.Dispose(disposing);
    }
}

/// <summary>Pipe client towards the SYSTEM service, with automatic reconnect.</summary>
internal sealed class AgentLink : IDisposable
{
    private readonly object writeGate = new();
    private readonly ManualResetEventSlim wake = new(false);
    private Thread? thread;
    private volatile bool stopping;
    private Stream? stream;

    public event Action<string>? StateChanged;

    public event Action<string>? ClipboardReceived;

    /// <summary>Lets the first hello carry the current <c>U:</c> state.</summary>
    public Func<bool>? ShareState { get; set; }

    public void Start()
    {
        thread = new Thread(Run)
        {
            IsBackground = true,
            Name = "utools-agent-link",
        };
        thread.Start();
    }

    public void Reconnect() => wake.Set();

    public void Send(ControlMessage message)
    {
        var current = stream;
        if (current is null)
        {
            Program.Log($"向服务发送 {message.Op} 时管道未连接");
            return;
        }

        try
        {
            lock (writeGate)
            {
                FrameCodec.Write(current, ControlCodec.Encode(message));
            }
        }
        catch (Exception error)
        {
            Program.Log($"发送失败：{error.Message}");
        }
    }

    private void Run()
    {
        while (!stopping)
        {
            TcpClient? client = null;
            try
            {
                client = new TcpClient();
                client.Connect(IPAddress.Loopback, 55_201);
                client.NoDelay = true;
                stream = client.GetStream();

                Send(
                    new ControlMessage
                    {
                        Op = ControlOps.Hello,
                        Version = ControlOps.ProtocolVersion,
                        Tools = "0.2.0",
                        Share = ShareState?.Invoke() ?? false,
                    });
                Program.Log("已连接服务");
                StateChanged?.Invoke("已连接");

                ReadLoop(stream);
            }
            catch (Exception error)
            {
                Program.Log($"通道异常：{error.Message}");
            }
            finally
            {
                stream = null;
                client?.Dispose();
                StateChanged?.Invoke("未连接");
            }

            if (!stopping)
            {
                wake.Wait(3000);
                wake.Reset();
            }
        }
    }

    private void ReadLoop(Stream current)
    {
        while (!stopping)
        {
            var payload = FrameCodec.Read(current);
            if (payload is null)
            {
                return;
            }

            var message = ControlCodec.Decode(payload);
            Program.Log($"管道收到 {message?.Op ?? "?"}");
            if (message is null)
            {
                continue;
            }

            switch (message.Op)
            {
                case ControlOps.Clip:
                    ClipboardReceived?.Invoke(message.Text ?? "");
                    break;
                case ControlOps.Hello:
                    Program.Log($"服务握手：v{message.Version}");
                    break;
            }
        }
    }

    public void Dispose()
    {
        stopping = true;
        wake.Set();
        stream?.Dispose();
        stream = null;
    }
}

/// <summary>
/// Message-only window that receives <c>WM_CLIPBOARDUPDATE</c>. It suppresses the
/// echo of text this agent itself wrote into the clipboard.
/// </summary>
internal sealed class ClipboardWatcher : NativeWindow, IDisposable
{
    private const int WmClipboardUpdate = 0x031D;
    private static readonly IntPtr HwndMessage = new(-3);

    private readonly Action<string> changed;
    private string lastSeen = "";
    private string lastApplied = "";

    public ClipboardWatcher(Action<string> changed)
    {
        this.changed = changed;
        CreateHandle(
            new CreateParams
            {
                Caption = "UToolsClipboardWatcher",
                Parent = HwndMessage,
            });
        AddClipboardFormatListener(Handle);
    }

    public void Apply(string text)
    {
        lastApplied = text;
        lastSeen = text;
        StaClipboard.Set(text);
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == WmClipboardUpdate)
        {
            var text = ReadText();
            Program.Log($"剪贴板变化 {text.Length} 字符");
            if (text.Length > 0 && text != lastSeen)
            {
                lastSeen = text;
                if (text != lastApplied)
                {
                    changed(text);
                }

                lastApplied = "";
            }
        }

        base.WndProc(ref message);
    }

    private static string ReadText()
    {
        return StaClipboard.Get();
    }

    public void Dispose()
    {
        RemoveClipboardFormatListener(Handle);
        DestroyHandle();
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RemoveClipboardFormatListener(IntPtr hwnd);
}