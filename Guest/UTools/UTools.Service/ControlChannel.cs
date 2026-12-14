// SPDX-License-Identifier: Apache-2.0

using UTools.Protocol;

namespace UTools.Service;

/// <summary>Control channel: framed JSON over <c>up.agent.ctl</c>.</summary>
internal sealed class ControlChannel : IDisposable
{
    private readonly ChannelSocket port;
    private readonly Thread reader;
    private readonly object writeGate = new();
    private volatile bool stopping;

    public ControlChannel(ChannelSocket port)
    {
        this.port = port;
        reader = new Thread(ReadLoop)
        {
            IsBackground = true,
            Name = "utools-ctl",
        };
        reader.Start();
    }

    public event Action<ControlMessage>? MessageReceived;

    public event Action<string>? Failed;

    public bool Connected { get; private set; }

    public void Send(ControlMessage message)
    {
        var payload = ControlCodec.Encode(message);
        try
        {
            lock (writeGate)
            {
                FrameCodec.Write(port, payload);
            }
        }
        catch (Exception error)
        {
            if (!stopping)
            {
                Failed?.Invoke($"控制通道写入中断：{error.Message}");
            }
        }
    }

    private void ReadLoop()
    {
        try
        {
            while (!stopping)
            {
                var payload = FrameCodec.Read(port);
                if (payload is null)
                {
                    Failed?.Invoke("控制通道已关闭");
                    return;
                }

                var message = ControlCodec.Decode(payload);
                if (message is null)
                {
                    Program.Log("控制通道收到无法解析的帧");
                    continue;
                }

                Connected = true;
                MessageReceived?.Invoke(message);
            }
        }
        catch (Exception error)
        {
            if (!stopping)
            {
                Failed?.Invoke($"控制通道中断：{error.Message}");
            }
        }
    }

    public void Dispose()
    {
        stopping = true;
        port.Dispose();
    }
}