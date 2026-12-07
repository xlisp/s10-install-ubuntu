#!/bin/bash
# ============================================================================
# build-rescue.sh — assemble:
#   - flash/initramfs-rescue.gz (busybox-static + rescue/init)
#   - flash/staging-payload.tar.gz (ubuntu-base + debs + modules + overlay)
# ============================================================================
set -e
cd "$(dirname "$0")"
SCRIPT_DIR="$(pwd)"
APKS="$SCRIPT_DIR/apks"
WORK=/tmp/rescue-build

rm -rf "$WORK"
mkdir -p "$WORK"/{bin,dev,proc,sys,tmp,mnt,boot,x}

echo "== extract busybox-static =="
tar xzf "$APKS/busybox-static.apk" -C "$WORK/x"
cp "$WORK/x/bin/busybox.static" "$WORK/bin/busybox"
chmod 755 "$WORK/bin/busybox"

echo "== build initramfs-rescue.gz =="
cp "$SCRIPT_DIR/rescue/init" "$WORK/init"
chmod 755 "$WORK/init"
cd "$WORK"
{ echo "init"; echo "bin/busybox"; } | cpio -o -H newc -C 4096 2>/dev/null | gzip -1 > initramfs-rescue.gz
cp initramfs-rescue.gz "$SCRIPT_DIR/flash/initramfs-rescue.gz"
ls -la "$SCRIPT_DIR/flash/initramfs-rescue.gz"

echo "== build staging-payload.tar.gz =="
PAYLOAD="$WORK/payload"
rm -rf "$PAYLOAD" && mkdir -p "$PAYLOAD"
cp "$SCRIPT_DIR/flash/ubuntu-base.tar.gz" "$SCRIPT_DIR/flash/modules.tar.gz" "$PAYLOAD/"
cp -a "$SCRIPT_DIR/assets/rootfs" "$PAYLOAD/overlay"
cp -a "$SCRIPT_DIR/flash/debs" "$PAYLOAD/debs"
cd "$PAYLOAD"
tar czf "$SCRIPT_DIR/flash/staging-payload.tar.gz" .
ls -lh "$SCRIPT_DIR/flash/staging-payload.tar.gz"
echo "DONE"
