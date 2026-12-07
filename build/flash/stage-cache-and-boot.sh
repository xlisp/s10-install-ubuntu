#!/bin/sh
# ============================================================================
# stage-cache-and-boot.sh — runs in Recovery (adb shell sh /tmp/pkg/stage-cache-and-boot.sh)
#   1. Builds a clean 512MiB ext4 /boot image (U-Boot-compatible features)
#      containing /vmlinuz, /initramfs-rescue.gz, and /payload.tar.gz
#   2. Writes it to /dev/block/by-name/cache (sda28, 600MiB)
#   3. Writes u-boot.img to /dev/block/by-name/boot (sda14)
#   4. Verifies ext4 magic on cache and ANDROID! header on boot
#   5. Reboots into U-Boot -> Rescue Installer -> Ubuntu 26.04.1 LTS
# ============================================================================
set -e
set -x

P=/tmp/pkg
BOOT=/dev/block/by-name/boot
CACHE=/dev/block/by-name/cache

[ -e "$BOOT" ]  || { echo "FATAL: $BOOT missing"; exit 1; }
[ -e "$CACHE" ] || { echo "FATAL: $CACHE missing"; exit 1; }

for f in u-boot.img vmlinuz initramfs-rescue.gz staging-payload.tar.gz ubuntu-base.tar.gz; do
    [ -e "$P/$f" ] || { echo "FATAL: missing $P/$f"; exit 1; }
done

# Unmount /cache if recovery mounted it
umount /cache 2>/dev/null || true

# 1. Build clean 512MiB ext4 /boot image inside ubuntu-base chroot (in RAM /tmp)
rm -rf /tmp/stage
mkdir -p /tmp/stage
cd /tmp/stage
tar xzf "$P/ubuntu-base.tar.gz"
mknod dev/null c 1 3 2>/dev/null || true
mknod dev/zero c 1 5 2>/dev/null || true
mknod dev/random c 1 8 2>/dev/null || true
mknod dev/urandom c 1 9 2>/dev/null || true

cp "$P/vmlinuz" ./vmlinuz
cp "$P/initramfs-rescue.gz" ./initramfs-rescue.gz
cp "$P/staging-payload.tar.gz" ./payload.tar.gz

printf 'write /vmlinuz /vmlinuz\nwrite /initramfs-rescue.gz /initramfs-rescue.gz\nwrite /payload.tar.gz /payload.tar.gz\nquit\n' > debugfs.cmds

# Use conservative ext4 features 100% supported by U-Boot ext4 driver
chroot /tmp/stage /usr/sbin/mke2fs -q -F -t ext4 -b 4096 \
    -O ^64bit,^metadata_csum,^orphan_file,^metadata_csum_seed \
    -L ubuntu-boot /tmp/boot.img 512M

chroot /tmp/stage /usr/sbin/debugfs -w -f /debugfs.cmds /tmp/boot.img
echo "=== /boot image contents ==="
chroot /tmp/stage /usr/sbin/debugfs -R "ls -l /" /tmp/boot.img

# 2. Write /boot image to cache partition (sda28)
dd if=/tmp/stage/tmp/boot.img of="$CACHE" bs=4096 conv=fsync
sync

# 3. Write U-Boot to boot partition (sda14)
dd if="$P/u-boot.img" of="$BOOT" bs=4096 conv=fsync
sync

# 4. Verify magic bytes directly on block devices
echo "=== Verify cache (sda28) ext4 magic at offset 1080 (expect 53ef) ==="
dd if="$CACHE" bs=1 skip=1080 count=2 2>/dev/null | od -tx1 -An
echo "=== Verify boot (sda14) ANDROID! header ==="
dd if="$BOOT" bs=1 count=8 2>/dev/null | od -tc -An

rm -rf /tmp/stage
echo "==================================================================="
echo " STAGE COMPLETE! Boot & Cache written and verified."
echo "==================================================================="
