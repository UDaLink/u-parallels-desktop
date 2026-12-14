# SPDX-License-Identifier: Apache-2.0
#
# U Tools installer, run by autounattend.xml FirstLogonCommands during the first
# sign-in. Idempotent: running it again upgrades in place.

param(
    [Parameter(Mandatory = $true)]
    [string] $Root
)

$ErrorActionPreference = 'Stop'
$Root = $Root.TrimEnd('\', '/')

$logDirectory = Join-Path $env:ProgramData 'UParallels'
New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null
$logPath = Join-Path $logDirectory 'install.log'

function Write-Step {
    param([string] $Message)
    $line = "{0:HH:mm:ss} {1}" -f (Get-Date), $Message
    Add-Content -Path $logPath -Value $line -Encoding utf8
    Write-Host $line
}

Write-Step "U Tools 安装开始，介质根目录 $Root"

$source = Join-Path $Root 'utools'
if (-not (Test-Path $source)) {
    Write-Step "找不到安装载荷：$source"
    exit 1
}

$target = Join-Path $env:ProgramFiles 'U Parallels Desktop\U Tools'
New-Item -ItemType Directory -Force -Path $target | Out-Null

# 1. 静默安装 WinFsp（提供 winfsp-a64.dll 与内核驱动）
$msi = Join-Path $source 'winfsp.msi'
if (Test-Path $msi) {
    Write-Step "安装 WinFsp…"
    $install = Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart" -Wait -PassThru
    Write-Step "WinFsp 安装退出码 $($install.ExitCode)"
    if ($install.ExitCode -ne 0 -and $install.ExitCode -ne 3010) {
        Write-Step "WinFsp 安装失败"
        exit 1
    }
} else {
    Write-Step "缺少 winfsp.msi，共享盘不可用"
}

# 2. 停掉旧版本，否则文件被占用无法覆盖
$service = Get-Service -Name 'UToolsService' -ErrorAction SilentlyContinue
if ($service -and $service.Status -ne 'Stopped') {
    Write-Step "停止旧服务…"
    Stop-Service -Name 'UToolsService' -Force -ErrorAction SilentlyContinue
    try {
        $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    } catch {
        Write-Step "旧服务未在 30 秒内停止"
    }
}

Get-Process -Name 'UTools.Agent' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

# 3. 复制 U Tools 程序
Write-Step "复制程序到 $target"
Copy-Item -Path (Join-Path $source 'app\*') -Destination $target -Recurse -Force

# 4. 装上 virtio-net 驱动：U Tools 通道与上网都走这张网卡
$netInf = Join-Path $Root 'drivers\netkvm\w11\ARM64\netkvm.inf'
if (Test-Path $netInf) {
    Write-Step "安装 virtio-net 驱动…"
    & pnputil.exe /add-driver $netInf /install | ForEach-Object { Write-Step $_ }
    & pnputil.exe /scan-devices | Out-Null
} else {
    Write-Step "介质中没有 netkvm 驱动，客人将没有网络"
}

# 5. 暂存 virtio-gpu 驱动。设备要到下次启动才会出现，因此这里只入库不绑定。
$gpuInf = Join-Path $Root 'drivers\viogpudo\w11\ARM64\viogpudo.inf'
if (Test-Path $gpuInf) {
    Write-Step "暂存 virtio-gpu 驱动…"
    & pnputil.exe /add-driver $gpuInf | Out-Null
    New-Item -Path 'HKLM:\SOFTWARE\UParallels' -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SOFTWARE\UParallels' -Name 'GpuStaged' -Value 1 `
        -PropertyType DWord -Force | Out-Null
    Write-Step "virtio-gpu 驱动已入库"
} else {
    Write-Step "介质中没有 viogpudo 驱动，跳过显卡加速"
}

# 6. 注册并启动 SYSTEM 服务
Write-Step "注册 U Tools 服务…"
& (Join-Path $target 'UTools.Service.exe') --install | ForEach-Object { Write-Step $_ }

# 7. 给所有用户登记代理自启
$agent = Join-Path $target 'UTools.Agent.exe'
New-ItemProperty -Path 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' `
    -Name 'UTools.Agent' -Value "`"$agent`"" -PropertyType String -Force | Out-Null

# 8. 立即启动代理，首登就能用剪贴板
if (-not (Get-Process -Name 'UTools.Agent' -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $agent
}

Write-Step "U Tools 安装完成"
exit 0