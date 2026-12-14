// SPDX-License-Identifier: Apache-2.0

using System.Net;
using System.Net.Sockets;
using UTools.Protocol;

namespace UTools.Service;

/// <summary>
/// Loopback endpoint between the SYSTEM service and the per-user agent. A named
/// pipe stalled after the first frame on current Windows builds, so the two
/// halves talk over a plain TCP socket on 127.0.0.1 instead; frames are the same
/// length-prefixed <see cref="ControlMessage"/> payloads used everywhere else.
/// </summary>
internal sealed class AgentServer : IDisposable
{
    /// <summary>Loopback port used by the agent to reach the service.</summary>
    internal const int Port = 55_201;

    private readonly object writeGate = new();
    private Thread? thread;
    private volatile bool stopping;
    private Stream? stream;

    public event Action<ControlMessage>? MessageReceived;

    public bool HasClient
    {
        get
        {
            var current = stream;
            return current is not null;
        }
    }

    public void Start()
    {
        stopping = false;
        thread = new Thread(Run)
        {
            IsBackground = true,
            Name = "utools-agent-link",
        };
        thread.Start();
    }

    public bool Send(ControlMessage message)
    {
        var current = stream;
        if (current is null)
        {
            Program.Log($"代理未连接，丢弃 {message.Op}");
            return false;
        }

        try
        {
            lock (writeGate)
            {
                FrameCodec.Write(current, ControlCodec.Encode(message));
            }

            return true;
        }
        catch (Exception error)
        {
            Program.Log($"发给代理失败：{error.Message}");
            return false;
        }
    }

    private void Run()
    {
        while (!stopping)
        {
            try
            {
                var listener = new TcpListener(IPAddress.Loopback, Port);
                listener.Server.NoDelay = true;
                listener.Start();
                try
                {
                    using var client = listener.AcceptTcpClient();
                    client.NoDelay = true;
                    Program.Log("代理已连接");
                    using var network = client.GetStream();
                    stream = network;
                    ReadLoop(network);
                }
                finally
                {
                    stream = null;
                    listener.Stop();
                    if (!stopping)
                    {
                        Program.Log("代理已断开");
                    }
                }
            }
            catch (Exception error)
            {
                stream = null;
                if (!stopping)
                {
                    Program.Log($"代理通道异常：{error.Message}");
                    Thread.Sleep(1000);
                }
            }
        }
    }

    private void ReadLoop(Stream network)
    {
        while (!stopping)
        {
            var payload = FrameCodec.Read(network);
            if (payload is null)
            {
                return;
            }

            var message = ControlCodec.Decode(payload);
            if (message is not null)
            {
                MessageReceived?.Invoke(message);
            }
        }
    }

    public void Dispose()
    {
        stopping = true;
        stream?.Dispose();
        stream = null;
    }
}