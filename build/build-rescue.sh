#!/bin/bash
# ============================================================================
# build-rescue.sh — assemble:
#   - flash/initramfs-rescue.gz (busybox-static + /bin/sh + rescue/init)
#   - flash/staging-payload.tar.gz (ubuntu-base + debs + modules + overlay)
# ============================================================================
set -e
cd "$(dirname "$0")"
SCRIPT_DIR="$(pwd)"
APKS="$SCRIPT_DIR/apks"
WORK=/tmp/rescue-build

rm -rf "$WORK"
mkdir -p "$WORK"/root/{bin,dev,proc,sys,tmp,mnt,boot} "$WORK/x"

echo "== extract busybox-static =="
tar xzf "$APKS/busybox-static.apk" -C "$WORK/x"
cp "$WORK/x/bin/busybox.static" "$WORK/root/bin/busybox"
chmod 755 "$WORK/root/bin/busybox"
ln -sf busybox "$WORK/root/bin/sh"
file "$WORK/root/bin/busybox"

echo "== build initramfs-rescue.gz =="
cp "$SCRIPT_DIR/rescue/init" "$WORK/root/init"
chmod 755 "$WORK/root/init"
cd "$WORK/root"
find . -mindepth 1 | sed 's|^\./||' | sort | cpio -o -H newc -R 0:0 2>/dev/null | gzip -1 > "$WORK/initramfs-rescue.gz"
cp "$WORK/initramfs-rescue.gz" "$SCRIPT_DIR/flash/initramfs-rescue.gz"
echo "== verify initramfs entries =="
gzip -dc "$SCRIPT_DIR/flash/initramfs-rescue.gz" | cpio -tv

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
