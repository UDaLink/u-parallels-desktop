#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Builds the U Tools payload and a standalone install ISO. The ISO is only for
# manual testing; virtual machines get the same payload baked into answer.iso by
# AnswerISOBuilder.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$root/scripts/build-tools-payload.sh"

staging="$root/build/utools-iso"
iso="$root/build/utools.iso"
virtioWin="${UP_VIRTIO_WIN_ISO:-$root/build/components/virtio-win-0.1.302.iso}"

if [[ -d "$staging" ]]; then
    chmod -R u+w "$staging" 2>/dev/null || true
    rm -rf "$staging"
fi
mkdir -p "$staging"
cp -R "$root/build/utools-payload" "$staging/utools"

if [[ -f "$virtioWin" ]]; then
    mount="$root/build/utools-iso-mount"
    mkdir -p "$mount"
    hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$virtioWin" >/dev/null
    mkdir -p "$staging/drivers/viogpudo/w11" "$staging/drivers/netkvm/w11"
    cp -R "$mount/viogpudo/w11/ARM64" "$staging/drivers/viogpudo/w11/ARM64" 2>/dev/null || true
    cp -R "$mount/NetKVM/w11/ARM64" "$staging/drivers/netkvm/w11/ARM64" 2>/dev/null || true
    chmod -R u+w "$staging/drivers" 2>/dev/null || true
    hdiutil detach "$mount" -force >/dev/null
fi

rm -f "$iso"
hdiutil makehybrid -quiet -iso -joliet -default-volume-name UTOOLS -o "$iso" "$staging"
echo "完成：$iso"