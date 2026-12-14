# U Tools 安装器（M2 实现）

本目录将包含 `install.ps1` 与启动器，由 `autounattend.xml` 的 `FirstLogonCommands` 在首次登录时以管理员权限调用。

计划步骤：

1. 安装 virtio-win 剩余驱动（网卡、vsock、显示、声音），使用 `pnputil /add-driver ... /install`。
2. 静默安装 WinFsp（`msiexec /i winfsp.msi /qn`）。
3. 注册并启动 `virtiofs` 服务，把 VZ 的共享目录挂成盘符。
4. 解压 `UTools.Agent`，注册开机自启（当前用户启动项，不注册为服务，因为剪贴板需要交互会话）。
5. 写入代理配置（vsock 端口、每台虚拟机独立密钥），启动代理。
6. 任一步失败时返回非零退出码，宿主把虚拟机标记为"未就绪"。

在 M2 之前，本目录只有说明文件，不产生安装包。
