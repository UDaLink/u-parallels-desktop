#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Builds the U Tools payload that AnswerISOBuilder packs into answer.iso:
#
#   build/utools-payload/
#   ├── app/            UTools.Service.exe + UTools.Agent.exe (self-contained)
#   ├── winfsp.msi      pinned WinFsp installer
#   ├── install.ps1
#   └── uinstall.cmd
#
# The payload never enters git; it is rebuilt from pinned sources.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
payload="$root/build/utools-payload"
guest="$root/Guest/UTools"
components="${UP_COMPONENTS_DIR:-$HOME/Library/Application Support/U Parallels Desktop/components}"

export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1

echo "· 清理 $payload"
rm -rf "$payload"
mkdir -p "$payload/app"

echo "· 发布 UTools.Service（win-arm64，自包含）"
dotnet publish "$guest/UTools.Service/UTools.Service.csproj" \
    -r win-arm64 -c Release --self-contained true -p:PublishTrimmed=false \
    -o "$payload/app" >/dev/null

echo "· 发布 UTools.Agent（复用同一运行时目录）"
dotnet publish "$guest/UTools.Agent/UTools.Agent.csproj" \
    -r win-arm64 -c Release --self-contained true -p:PublishTrimmed=false \
    -o "$payload/app" >/dev/null

echo "· 收集安装脚本"
# cmd.exe 只认 CRLF；Windows PowerShell 5.1 需要 BOM 才能正确读 UTF-8 源码。
cp "$guest/UTools.Installer/uinstall.cmd" "$payload/uinstall.cmd"
perl -pi -e 's/\r?\n/\r\n/' "$payload/uinstall.cmd"
python3 - "$guest/UTools.Installer/install.ps1" "$payload/install.ps1" <<'PY'
import sys
source, target = sys.argv[1], sys.argv[2]
text = open(source, encoding='utf-8-sig').read().replace('\r\n', '\n').replace('\n', '\r\n')
open(target, 'w', encoding='utf-8-sig', newline='').write(text)
PY

echo "· 查找 winfsp.msi"
msi=""
for candidate in "$components/winfsp.msi" "$root/build/components/winfsp.msi"; do
    if [[ -f "$candidate" ]]; then
        msi="$candidate"
        break
    fi
done

if [[ -z "$msi" ]]; then
    echo "找不到 winfsp.msi。先运行 scripts/fetch-components.sh。" >&2
    exit 1
fi

cp "$msi" "$payload/winfsp.msi"

echo "完成：$payload"
du -sh "$payload"