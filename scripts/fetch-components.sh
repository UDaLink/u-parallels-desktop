#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Downloads the pinned guest components into Application Support. The app never
# downloads anything on its own; this script is the explicit, verifiable step.

set -euo pipefail

dest="${UP_COMPONENTS_DIR:-$HOME/Library/Application Support/U Parallels Desktop/components}"

version="0.1.302"
file="virtio-win-${version}.iso"
url="https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win-${version}.iso"
sha256="303f7ae40dad495d6ae474fdc571df58958a4dbc5c37a522d80f9a203867949d"

mkdir -p "$dest"
target="$dest/$file"

if [[ -f "$target" ]]; then
    actual="$(shasum -a 256 "$target" | awk '{print $1}')"
    if [[ "$actual" == "$sha256" ]]; then
        echo "已是最新：$target"
        exit 0
    fi
    echo "校验和不匹配，重新下载：$target" >&2
fi

tmp="$(mktemp "$dest/.${file}.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

echo "下载 virtio-win ${version}…"
curl -fL --progress-bar -o "$tmp" "$url"

actual="$(shasum -a 256 "$tmp" | awk '{print $1}')"
if [[ "$actual" != "$sha256" ]]; then
    echo "校验失败：期望 $sha256，实际 $actual" >&2
    exit 1
fi

mv "$tmp" "$target"
trap - EXIT
echo "已安装：$target"
