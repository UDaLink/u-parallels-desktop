// SPDX-License-Identifier: Apache-2.0

using System.Diagnostics;
using System.ServiceProcess;
using Microsoft.Win32;
using UTools.Protocol;

namespace UTools.Service;

/// <summary>
/// Entry point for <c>UTools.Service.exe</c>. Runs as the SYSTEM service that
/// owns the control port and relays clipboard traffic between the host and the
/// per-user agent over a named pipe. The U: volume lives in the agent session
/// because Windows hides session-zero drive letters from interactive users.
/// </summary>
internal static class Program
{
    internal const string ServiceName = "UToolsService";
    internal const string ServiceDisplayName = "U Tools";
    internal const string ServiceDescription = "为 U Parallels Desktop 提供共享盘 U: 与剪贴板通道。";

    private static readonly object LogGate = new();

    internal static string LogPath { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        "UParallels",
        "utools-service.log");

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
            // Logging must never take the service down.
        }
    }

    private static void Main(string[] args)
    {
        var command = args.Length > 0 ? args[0].ToLowerInvariant() : "";

        if (command is "--install" or "--uninstall")
        {
            Environment.Exit(ServiceInstaller.Run(command, args));
            return;
        }

        Log($"service starting (args: {string.Join(' ', args)})");

        if (command == "--console" || Environment.UserInteractive)
        {
            using var host = new AgentHost();
            host.Start();
            Log("以控制台模式运行，按 Ctrl+C 退出");
            using var stop = new ManualResetEventSlim(false);
            Console.CancelKeyPress += (_, eventArgs) =>
            {
                eventArgs.Cancel = true;
                stop.Set();
            };
            AppDomain.CurrentDomain.ProcessExit += (_, _) => stop.Set();
            stop.Wait();
            host.Stop();
            return;
        }

        ServiceBase.Run(new AgentService());
    }
}

internal sealed class AgentService : ServiceBase
{
    private AgentHost? host;

    public AgentService()
    {
        ServiceName = Program.ServiceName;
        CanStop = true;
        CanShutdown = true;
        AutoLog = true;
    }

    protected override void OnStart(string[] args)
    {
        host = new AgentHost();
        host.Start();
    }

    protected override void OnStop()
    {
        host?.Stop();
        host?.Dispose();
        host = null;
    }

    protected override void OnShutdown()
    {
        OnStop();
        base.OnShutdown();
    }
}

/// <summary>Owns the ports, the volume and the pipe, and reconnects on failure.</summary>
internal sealed class AgentHost : IDisposable
{
    private readonly object sync = new();
    private Thread? supervisor;
    private volatile bool stopping;
    private ControlChannel? control;
    private volatile bool hostReady;
    private volatile bool agentShare;
    private DateTime lastHello = DateTime.MinValue;
    private DateTime controlOpenedAt = DateTime.UtcNow;
    private string nonce = Guid.NewGuid().ToString("N");
    private AgentServer? agent;

    public void Start()
    {
        agent = new AgentServer();
        agent.MessageReceived += OnAgentMessage;
        agent.Start();

        supervisor = new Thread(Supervise)
        {
            IsBackground = true,
            Name = "utools-supervisor",
        };
        supervisor.Start();
    }

    public void Stop()
    {
        stopping = true;
        agent?.Dispose();
        lock (sync)
        {
            control?.Dispose();
            control = null;
        }
    }

    public void Dispose() => Stop();

    private void Supervise()
    {
        while (!stopping)
        {
            try
            {
                EnsureControl();
                Heartbeat();
            }
            catch (Exception error)
            {
                Program.Log($"监管循环异常：{error.Message}");
            }

            Thread.Sleep(1000);
        }
    }

    /// <summary>Resends hello until the host answers: the first frame after a
    /// port opens can be dropped while QEMU wires up the socket client.</summary>
    private void Heartbeat()
    {
        var channel = control;
        if (channel is null)
        {
            return;
        }

        // QEMU 在端口打开之前建立的套接字连接不会送达客人写入的帧。重开端口
        // 让 QEMU 重新走一次 open 流程，握手就能成立。
        if (!hostReady && DateTime.UtcNow - controlOpenedAt > TimeSpan.FromSeconds(6))
        {
            Program.Log("重连：宿主未响应握手");
            ThreadPool.QueueUserWorkItem(_ =>
            {
                channel.Dispose();
                lock (sync)
                {
                    if (ReferenceEquals(control, channel))
                    {
                        control = null;
                    }
                }
            });
            return;
        }

        var interval = hostReady ? TimeSpan.FromSeconds(30) : TimeSpan.FromSeconds(3);
        if (DateTime.UtcNow - lastHello < interval)
        {
            return;
        }

        lastHello = DateTime.UtcNow;
        channel.Send(
            new ControlMessage
            {
                Op = ControlOps.Hello,
                Version = ControlOps.ProtocolVersion,
                Tools = "0.2.0",
                Message = nonce,
                Gpu = GpuDriverReady(),
                Staged = GpuDriverStaged(),
                Share = agentShare,
            });
    }

    private void EnsureControl()
    {
        lock (sync)
        {
            if (control is not null)
            {
                return;
            }
        }

        var port = ChannelSocket.TryOpen("up.agent.ctl", Program.Log);
        if (port is null)
        {
            return;
        }

        controlOpenedAt = DateTime.UtcNow;
        nonce = Guid.NewGuid().ToString("N");
        var channel = new ControlChannel(port);
        channel.MessageReceived += OnHostMessage;
        channel.Failed += message =>
        {
            Program.Log(message);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                channel.Dispose();
                lock (sync)
                {
                    if (ReferenceEquals(control, channel))
                    {
                        control = null;
                        hostReady = false;
                    }
                }
            });
        };

        lock (sync)
        {
            control = channel;
        }

        channel.Send(
            new ControlMessage
            {
                Op = ControlOps.Hello,
                Version = ControlOps.ProtocolVersion,
                Tools = "0.2.0",
                Message = nonce,
                Gpu = GpuDriverReady(),
                Staged = GpuDriverStaged(),
                Share = agentShare,
            });
    }

    private void OnHostMessage(ControlMessage message)
    {
        if (message.Op == ControlOps.Pong && message.Message == nonce)
        {
            if (!hostReady)
            {
                Program.Log("宿主回显握手成功");
            }

            hostReady = true;
        }

        switch (message.Op)
        {
            case ControlOps.Clip:
                Program.Log($"剪贴板 宿主→代理 {message.Text?.Length ?? 0} 字符");
                agent?.Send(
                    new ControlMessage
                    {
                        Op = ControlOps.Clip,
                        Format = message.Format ?? "text",
                        Text = message.Text,
                    });
                break;
            case ControlOps.Ping:
                control?.Send(new ControlMessage { Op = ControlOps.Pong });
                break;
            case ControlOps.Hello:
                Program.Log($"宿主握手：v{message.Version}");
                control?.Send(
                    new ControlMessage
                    {
                        Op = ControlOps.Hello,
                        Version = ControlOps.ProtocolVersion,
                        Tools = "0.2.0",
                        Gpu = GpuDriverReady(),
                        Staged = GpuDriverStaged(),
                        Share = agentShare,
                    });
                break;
        }
    }

    private void OnAgentMessage(ControlMessage message)
    {
        switch (message.Op)
        {
            case ControlOps.Clip:
                Program.Log($"剪贴板 代理→宿主 {message.Text?.Length ?? 0} 字符");
                control?.Send(
                    new ControlMessage
                    {
                        Op = ControlOps.Clip,
                        Format = message.Format ?? "text",
                        Text = message.Text,
                    });
                break;
            case ControlOps.Hello:
                agentShare = message.Share == true;
                agent?.Send(
                    new ControlMessage
                    {
                        Op = ControlOps.Hello,
                        Version = ControlOps.ProtocolVersion,
                        Tools = "0.2.0",
                        Gpu = GpuDriverReady(),
                        Staged = GpuDriverStaged(),
                        Share = agentShare,
                    });
                break;
        }
    }

    /// <summary>True when the virtio-gpu driver was staged by the installer.</summary>
    internal static bool GpuDriverStaged()
    {
        using var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\UParallels");
        return key?.GetValue("GpuStaged") is int value && value != 0;
    }

    /// <summary>True when the virtio-gpu PCI function is present in the guest.</summary>
    internal static bool GpuDriverReady()
    {
        using var pci = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Enum\PCI");
        if (pci is null)
        {
            return false;
        }

        foreach (var name in pci.GetSubKeyNames())
        {
            if (name.StartsWith("VEN_1AF4&DEV_1050", StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }
}

/// <summary>Installs and removes the Windows service from the command line.</summary>
internal static class ServiceInstaller
{
    public static int Run(string command, string[] args)
    {
        var binary = Environment.ProcessPath ?? "";
        if (binary.Length == 0)
        {
            Console.Error.WriteLine("无法确定自身路径。");
            return 1;
        }

        if (command == "--uninstall")
        {
            Step("sc.exe", $"stop {Program.ServiceName}");
            return Step("sc.exe", $"delete {Program.ServiceName}");
        }

        var create = Step(
            "sc.exe",
            $"create {Program.ServiceName} binPath= \"\\\"{binary}\\\"\" start= auto obj= LocalSystem DisplayName= \"{Program.ServiceDisplayName}\"");
        if (create != 0)
        {
            // 1073 means the service already exists; recreate it so upgrades work.
            Step("sc.exe", $"delete {Program.ServiceName}");
            create = Step(
                "sc.exe",
                $"create {Program.ServiceName} binPath= \"\\\"{binary}\\\"\" start= auto obj= LocalSystem DisplayName= \"{Program.ServiceDisplayName}\"");
            if (create != 0)
            {
                return create;
            }
        }

        Step("sc.exe", $"description {Program.ServiceName} \"{Program.ServiceDescription}\"");
        Step(
            "sc.exe",
            $"failure {Program.ServiceName} reset= 86400 actions= restart/5000/restart/5000/restart/5000");
        return Step("sc.exe", $"start {Program.ServiceName}");
    }

    private static int Step(string file, string arguments)
    {
        var info = new ProcessStartInfo(file, arguments)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
        };

        using var process = Process.Start(info);
        if (process is null)
        {
            return 1;
        }

        var output = process.StandardOutput.ReadToEnd() + process.StandardError.ReadToEnd();
        process.WaitForExit();
        Console.WriteLine($"{file} {arguments} -> {process.ExitCode}");
        if (output.Trim().Length > 0)
        {
            Console.WriteLine(output.Trim());
        }

        return process.ExitCode;
    }
}