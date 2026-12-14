// SPDX-License-Identifier: Apache-2.0

using System.Drawing;
using System.Windows.Forms;

namespace UTools.Agent;

/// <summary>
/// M0 骨架：只验证托盘应用能在 Windows 11 ARM64 上构建与启动。
/// 剪贴板监听、vsock 心跳与分辨率上报从 M2 开始接入。
/// </summary>
internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();

        var menu = new ContextMenuStrip();
        menu.Items.Add(new ToolStripMenuItem("退出 U Tools", null, (_, _) => Application.Exit()));

        using var icon = new NotifyIcon
        {
            Icon = SystemIcons.Application,
            Text = "U Tools",
            Visible = true,
            ContextMenuStrip = menu,
        };

        Application.Run();
    }
}
