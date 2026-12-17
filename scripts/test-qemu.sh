#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Boots an existing bundle with QEMU for manual testing. Not part of the app.
set -euo pipefail
BUNDLE="${1:?用法: UPD_ISO=<Windows ISO 路径> test-qemu.sh <bundle.upvm> [额外 ISO]}"
ISO="${UPD_ISO:?用法: UPD_ISO=<Windows ISO 路径> test-qemu.sh <bundle.upvm> [额外 ISO]}"
EXTRA="${2:-}"
RT="$BUNDLE/runtime"
mkdir -p "$RT"
rm -f "$RT/qmp.sock" "$RT/vnc.sock"
ARGS=(
  -machine virt,accel=hvf,highmem=on -cpu host -smp 8 -m 8192M
  -name "Windows 11" -rtc base=localtime,clock=host -nic none
  -drive if=pflash,format=raw,readonly=on,file=/opt/homebrew/share/qemu/edk2-aarch64-code.fd
  -drive if=pflash,format=raw,file="$BUNDLE/NVRAM.fd"
  -drive file="$BUNDLE/disk.raw",if=none,id=disk0,format=raw,cache=writeback,discard=unmap
  -device virtio-blk-pci,drive=disk0,addr=0x1
  -drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd0
  -device qemu-xhci,id=xhci,addr=0x3 -device usb-storage,drive=cd0
  -drive file="$BUNDLE/answer.iso",media=cdrom,readonly=on,if=none,id=ans0
  -device usb-storage,drive=ans0
  -device usb-kbd -device usb-tablet
  -device virtio-gpu-pci,addr=0x2
  -netdev user,id=net0 -device virtio-net-pci,netdev=net0,addr=0x4
  -serial file:"$RT/serial.log"
  -qmp unix:"$RT/qmp.sock",server=on,wait=off
  -display none -vnc unix:"$RT/vnc.sock",share=force-shared
)
if [[ -n "$EXTRA" ]]; then
  ARGS+=( -drive file="$EXTRA",media=cdrom,readonly=on,if=none,id=ut0 -device usb-storage,drive=ut0 )
fi
exec /opt/homebrew/bin/qemu-system-aarch64 "${ARGS[@]}"
