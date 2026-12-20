#!/usr/bin/env bash
# ============================================================================
# backup-s10.sh — Full-system backup for Samsung Galaxy S10 (SM-G973N / beyond1lte)
#
# Backs up every component required for a complete bare-metal restore:
#   1. Critical raw partitions: sda14 (U-Boot/DTB), sda15 (recovery),
#      sda13 (dtbo), sda3 (efs), sda7 (sec_efs)
#   2. /boot filesystem (sda28, LABEL=ubuntu-boot: vmlinuz & backups)
#   3. / rootfs (sda31, LABEL=ubuntu-root: full Ubuntu 26.04 + Phosh + drivers)
#   4. MANIFEST.txt (UUIDs, LABELs, kernel, fstab, dpkg list) + SHA256SUMS
#
# Usage:
#   ./scripts/backup-s10.sh                       # Default: ADB, system mode
#   ./scripts/backup-s10.sh --mode full           # Also include /root/kernel & mm-build
#   ./scripts/backup-s10.sh --ssh root@192.168.2.132
#   ./scripts/backup-s10.sh --out /path/to/dir
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

MODE="system"          # system | full
TRANSPORT="adb"        # adb | ssh
SSH_TARGET=""
OUT_BASE="$REPO_ROOT/backups"
ZSTD_LEVEL=3
SKIP_EFS=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --mode system|full   Backup scope (default: system)
                       system: full runnable OS, configs, /home, /var/lib/exynos-cp,
                               /root/libcamera-src, /root/sleepd-src (excludes huge
                               /root/kernel build trees & swapfiles; ~1.5-2 GB)
                       full:   also includes /root/kernel and /root/mm-build
                               (still excludes 8 GB swapfiles & virtual fs; ~4-5 GB)
  --ssh user@host      Use SSH instead of USB ADB (e.g. root@192.168.2.132)
  --out DIR            Base output directory (default: $OUT_BASE)
  --level N            zstd compression level 1-19 (default: 3)
  --skip-efs           Skip backing up sda3 (efs) and sda7 (sec_efs)
  -h, --help           Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --mode) MODE="$2"; shift 2 ;;
        --ssh)  TRANSPORT="ssh"; SSH_TARGET="$2"; shift 2 ;;
        --out)  OUT_BASE="$2"; shift 2 ;;
        --level) ZSTD_LEVEL="$2"; shift 2 ;;
        --skip-efs) SKIP_EFS=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ERROR: Unknown argument: $1" >&2; usage; exit 1 ;;
    esac
done

case "$MODE" in
    system|full) ;;
    *) echo "ERROR: --mode must be 'system' or 'full'" >&2; exit 1 ;;
esac

# Verify required local tools
for cmd in zstd shasum; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: missing local tool '$cmd'" >&2; exit 1; }
done
if [ "$TRANSPORT" = "adb" ]; then
    command -v adb >/dev/null 2>&1 || { echo "ERROR: missing 'adb'" >&2; exit 1; }
else
    command -v ssh >/dev/null 2>&1 || { echo "ERROR: missing 'ssh'" >&2; exit 1; }
fi

# Transport wrappers (binary-clean stdout!)
remote_run() {
    local cmd="$1"
    if [ "$TRANSPORT" = "adb" ]; then
        adb exec-out sh -c "$cmd"
    else
        ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$SSH_TARGET" "$cmd"
    fi
}

# Hold a systemd sleep inhibitor on the phone so s10e-sleepd never suspends mid-backup
INHIBIT_PREFIX='if command -v systemd-inhibit >/dev/null 2>&1 && [ -d /run/systemd/system ]; then exec systemd-inhibit --what=sleep --who=s10-backup --why="Full system backup" sh -c "$1"; else exec sh -c "$1"; fi'
remote_inhibit() {
    local cmd="$1"
    if [ "$TRANSPORT" = "adb" ]; then
        adb exec-out sh -c "$INHIBIT_PREFIX" _ "$cmd"
    else
        ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$SSH_TARGET" sh -c "'$INHIBIT_PREFIX'" _ "$cmd"
    fi
}

# Check device connectivity
echo "==> Checking S10 connectivity ($TRANSPORT)..."
if [ "$TRANSPORT" = "adb" ]; then
    STATE="$(adb get-state 2>/dev/null || true)"
    if [ "$STATE" != "device" ] && [ "$STATE" != "recovery" ]; then
        echo "ERROR: No ADB device/recovery attached (state='${STATE:-none}')." >&2
        echo "       Connect USB cable or pass --ssh root@<phone-ip>." >&2
        exit 1
    fi
    echo "    ADB state: $STATE"
    if [ "$STATE" = "recovery" ]; then
        echo "ERROR: Live backup expects Ubuntu booted (state=device). For recovery backup, mount /dev/sda31 & /dev/sda28 manually." >&2
        exit 1
    fi
fi

UNAME_R="$(remote_run 'uname -r' | tr -d '\r\n')"
REMOTE_HAS_ZSTD="$(remote_run 'command -v zstd >/dev/null 2>&1 && echo yes || echo no' | tr -d '\r\n')"
echo "    Target kernel: $UNAME_R (remote zstd: $REMOTE_HAS_ZSTD)"

STAMP="$(date +%Y%m%d-%H%M%S)"
DEST="$OUT_BASE/s10-backup-${STAMP}-${MODE}"
mkdir -p "$DEST/partitions"
echo "==> Backup destination: $DEST"

# 1. Collect system manifest (UUIDs, LABELs, partition table, fstab, dpkg list)
echo "==> [1/4] Collecting MANIFEST.txt & package inventory..."
remote_inhibit '
echo "=== BACKUP METADATA ==="
echo "DATE_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "KERNEL=$(uname -a)"
echo "HOSTNAME=$(hostname)"
echo "MODE='"$MODE"'"
echo ""
echo "=== BLKID ==="
blkid /dev/sda3 /dev/sda7 /dev/sda13 /dev/sda14 /dev/sda15 /dev/sda28 /dev/sda31 2>/dev/null || true
echo ""
echo "=== FSTAB ==="
cat /etc/fstab 2>/dev/null || true
echo ""
echo "=== DF ==="
df -h / /boot 2>/dev/null || true
echo ""
echo "=== LSBLK ==="
lsblk -o NAME,SIZE,FSTYPE,LABEL,UUID,PARTLABEL,MOUNTPOINT /dev/sda 2>/dev/null || true
echo ""
echo "=== CMDLINE ==="
cat /proc/cmdline 2>/dev/null || true
echo ""
echo "=== BOOT FILES ==="
ls -la /boot 2>/dev/null || true
' > "$DEST/MANIFEST.txt"

# Save exact UUID/LABEL metadata in machine-readable shell format for restore-s10.sh
remote_inhibit '
BOOT_UUID=$(blkid -s UUID -o value /dev/sda28 2>/dev/null || true)
BOOT_LABEL=$(blkid -s LABEL -o value /dev/sda28 2>/dev/null || echo ubuntu-boot)
ROOT_UUID=$(blkid -s UUID -o value /dev/sda31 2>/dev/null || true)
ROOT_LABEL=$(blkid -s LABEL -o value /dev/sda31 2>/dev/null || echo ubuntu-root)
cat <<META
BACKUP_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
BACKUP_MODE="'"$MODE"'"
KERNEL_RELEASE="$(uname -r)"
BOOT_DEV="/dev/sda28"
BOOT_LABEL="${BOOT_LABEL}"
BOOT_UUID="${BOOT_UUID}"
ROOT_DEV="/dev/sda31"
ROOT_LABEL="${ROOT_LABEL}"
ROOT_UUID="${ROOT_UUID}"
UBOOT_DEV="/dev/sda14"
RECOVERY_DEV="/dev/sda15"
DTBO_DEV="/dev/sda13"
EFS_DEV="/dev/sda3"
SEC_EFS_DEV="/dev/sda7"
META
' > "$DEST/metadata.env"

remote_inhibit 'dpkg-query -W -f="${Package}\t${Version}\n" 2>/dev/null || true' > "$DEST/dpkg-packages.txt"

# 2. Backup critical raw partitions
echo "==> [2/4] Backing up raw partitions..."
backup_part() {
    local dev="$1"
    local name="$2"
    local out="$DEST/partitions/${name}.img.zst"
    printf "    - %-12s -> partitions/%s.img.zst ... " "$dev" "$name"
    if [ "$REMOTE_HAS_ZSTD" = "yes" ]; then
        remote_inhibit "dd if=${dev} bs=4M status=none | zstd -T0 -${ZSTD_LEVEL} -c" > "$out"
    else
        remote_inhibit "dd if=${dev} bs=4M status=none" | zstd -T0 -${ZSTD_LEVEL} -c > "$out"
    fi
    local sz
    sz="$(du -h "$out" | awk '{print $1}')"
    echo "done ($sz)"
}

backup_part "/dev/sda14" "sda14-boot-uboot"
backup_part "/dev/sda15" "sda15-recovery"
backup_part "/dev/sda13" "sda13-dtbo"
if [ "$SKIP_EFS" -eq 0 ]; then
    backup_part "/dev/sda3"  "sda3-efs"
    backup_part "/dev/sda7"  "sda7-sec_efs"
fi

# 3. Backup /boot (sda28)
echo "==> [3/4] Backing up /boot (/dev/sda28)..."
BOOT_OUT="$DEST/boot-sda28.tar.zst"
if [ "$REMOTE_HAS_ZSTD" = "yes" ]; then
    remote_inhibit "sync && tar --numeric-owner --xattrs --acls --one-file-system --exclude=./lost+found -cpf - -C /boot . | zstd -T0 -${ZSTD_LEVEL} -c" > "$BOOT_OUT"
else
    remote_inhibit "sync && tar --numeric-owner --xattrs --acls --one-file-system --exclude=./lost+found -cpf - -C /boot ." | zstd -T0 -${ZSTD_LEVEL} -c > "$BOOT_OUT"
fi
echo "    boot-sda28.tar.zst: $(du -h "$BOOT_OUT" | awk '{print $1}')"

# 4. Backup / rootfs (sda31)
echo "==> [4/4] Backing up / rootfs (/dev/sda31, mode=$MODE)... (this takes ~1-3 min)"
ROOT_OUT="$DEST/rootfs-sda31.tar.zst"

EXCLUDES=(
    "--exclude=./proc/*"
    "--exclude=./sys/*"
    "--exclude=./dev/*"
    "--exclude=./run/*"
    "--exclude=./tmp/*"
    "--exclude=./boot/*"
    "--exclude=./mnt/*"
    "--exclude=./media/*"
    "--exclude=./lost+found"
    "--exclude=./root/swapfile"
    "--exclude=./root/kernel/swapfile"
    "--exclude=./var/cache/apt/archives/*.deb"
    "--exclude=./var/tmp/*"
    "--exclude=./var/log/journal/*"
)
if [ "$MODE" = "system" ]; then
    EXCLUDES+=(
        "--exclude=./root/kernel"
        "--exclude=./root/mm-build"
    )
fi

EXCL_STR=""
for e in "${EXCLUDES[@]}"; do
    EXCL_STR="$EXCL_STR '$e'"
done

T0="$(date +%s)"
# Note: tar exits 1 if a live log/socket file changes during read; treat 0 and 1 as success, >=2 as error
TAR_CMD="sync; tar --format=posix --numeric-owner --xattrs --acls --one-file-system --warning=no-file-changed --warning=no-file-removed ${EXCL_STR} -cpf - -C / .; rc=\$?; [ \$rc -le 1 ] && exit 0 || exit \$rc"
if [ "$REMOTE_HAS_ZSTD" = "yes" ]; then
    remote_inhibit "( $TAR_CMD ) | zstd -T0 -${ZSTD_LEVEL} -c" > "$ROOT_OUT"
else
    remote_inhibit "$TAR_CMD" | zstd -T0 -${ZSTD_LEVEL} -c > "$ROOT_OUT"
fi
T1="$(date +%s)"
echo "    rootfs-sda31.tar.zst: $(du -h "$ROOT_OUT" | awk '{print $1}') in $((T1 - T0))s"

# 5. Integrity test + SHA256SUMS
echo "==> Verifying zstd archive integrity & generating SHA256SUMS..."
(
    cd "$DEST"
    for f in partitions/*.zst boot-sda28.tar.zst rootfs-sda31.tar.zst; do
        [ -f "$f" ] || continue
        zstd -t -q "$f"
    done
    # Verify tar archives are readable headers
    zstd -dc boot-sda28.tar.zst | tar -tf - >/dev/null
    zstd -dc rootfs-sda31.tar.zst | tar -tf - | head -n 5 >/dev/null

    # Write SHA256SUMS in sorted deterministic order
    find . -maxdepth 2 -type f ! -name SHA256SUMS | sed 's|^\./||' | sort | xargs shasum -a 256 > SHA256SUMS
)

# Maintain a convenient 'latest' symlink
ln -sfn "$(basename "$DEST")" "$OUT_BASE/latest"

TOTAL_SZ="$(du -sh "$DEST" | awk '{print $1}')"
echo ""
echo "============================================================================"
echo "  BACKUP COMPLETE & VERIFIED!"
echo "  Path : $DEST"
echo "  Size : $TOTAL_SZ"
echo "  Link : $OUT_BASE/latest -> $(basename "$DEST")"
echo "============================================================================"
