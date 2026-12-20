#!/usr/bin/env bash
# ============================================================================
# restore-s10.sh — Bare-metal & partial restore for Samsung Galaxy S10 (beyond1lte)
#
# Restores a verified backup created by scripts/backup-s10.sh.
# Always verifies SHA256SUMS on the Mac host before touching any partition!
# Streams decompressed data via `adb exec-in`, so Recovery does NOT need zstd
# or temporary storage on the phone.
#
# Usage:
#   ./scripts/restore-s10.sh backups/latest --all          # Full restore (Recovery mode)
#   ./scripts/restore-s10.sh backups/latest --only boot    # Restore U-Boot sda14 only
#   ./scripts/restore-s10.sh backups/latest --only kernel  # Restore /boot sda28 only
#   ./scripts/restore-s10.sh backups/latest --only rootfs  # Restore / sda31 only (Recovery)
#   ./scripts/restore-s10.sh backups/latest --only recovery
#   ./scripts/restore-s10.sh backups/latest --restore-efs  # DANGEROUS: restore sda3/sda7 EFS
# ============================================================================
set -euo pipefail

BACKUP_DIR=""
ACTION=""
ASSUME_YES=0
SKIP_VERIFY=0
NO_FORMAT=0

usage() {
    cat <<EOF
Usage: $(basename "$0") <backup-dir> <action> [options]

Actions (pick one):
  --all              Full bare-metal restore (sda14 U-Boot + sda28 /boot + sda31 /).
                     Requires phone in Recovery mode (adb devices -> recovery).
                     NOTE: Does NOT touch EFS (sda3/sda7) for IMEI safety.
  --only boot        Restore /dev/sda14 (U-Boot + DTB) with SHA256 readback verify.
                     Works in Recovery OR booted Ubuntu.
  --only kernel      Restore /dev/sda28 (/boot: vmlinuz). Works in Recovery or Ubuntu.
  --only rootfs      Reformat & restore /dev/sda31 (/). Requires Recovery mode.
  --only recovery    Restore /dev/sda15 (Recovery image). Works in Recovery or Ubuntu.
  --restore-efs      Restore /dev/sda3 (efs) and /dev/sda7 (sec_efs). Explicit opt-in!

Options:
  --no-format        For --only kernel/rootfs: extract into existing fs without mkfs.ext4
  --skip-verify      Skip SHA256SUMS check (NOT recommended)
  --yes              Skip interactive confirmation prompt
  -h, --help         Show this help
EOF
}

if [ $# -lt 1 ]; then
    usage; exit 1
fi
if [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
    usage; exit 0
fi

BACKUP_DIR="$1"; shift
while [ $# -gt 0 ]; do
    case "$1" in
        --all)         ACTION="all"; shift ;;
        --only)        ACTION="only-$2"; shift 2 ;;
        --restore-efs) ACTION="efs"; shift ;;
        --no-format)   NO_FORMAT=1; shift ;;
        --skip-verify) SKIP_VERIFY=1; shift ;;
        --yes)         ASSUME_YES=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *) echo "ERROR: Unknown argument: $1" >&2; usage; exit 1 ;;
    esac
done

[ -n "$ACTION" ] || { echo "ERROR: Must specify an action (--all, --only ..., --restore-efs)." >&2; usage; exit 1; }
[ -d "$BACKUP_DIR" ] || { echo "ERROR: Backup directory not found: $BACKUP_DIR" >&2; exit 1; }
BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd)"

for cmd in adb zstd shasum; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: missing local tool '$cmd'" >&2; exit 1; }
done

# Load metadata.env
[ -f "$BACKUP_DIR/metadata.env" ] || { echo "ERROR: Missing $BACKUP_DIR/metadata.env" >&2; exit 1; }
# shellcheck disable=SC1091
source "$BACKUP_DIR/metadata.env"

# 1. Verify SHA256SUMS before touching device
if [ "$SKIP_VERIFY" -eq 0 ]; then
    echo "==> Verifying backup SHA256SUMS..."
    (cd "$BACKUP_DIR" && shasum -a 256 -c SHA256SUMS)
    echo "    All checksums OK!"
fi

# 2. Check ADB device state
ADB_STATE="$(adb get-state 2>/dev/null || true)"
if [ "$ADB_STATE" != "recovery" ] && [ "$ADB_STATE" != "device" ]; then
    echo "ERROR: No ADB device connected (state='${ADB_STATE:-none}')." >&2
    echo "       Boot into Recovery (VolUp + Bixby + Power with USB plugged in) and retry." >&2
    exit 1
fi
echo "==> Connected device ADB state: $ADB_STATE"

# Guard against wiping mounted live rootfs!
if [ "$ACTION" = "all" ] || [ "$ACTION" = "only-rootfs" ]; then
    if [ "$ADB_STATE" != "recovery" ]; then
        echo "ERROR: Action '$ACTION' writes to /dev/sda31 (rootfs) and MUST be run in Recovery mode!" >&2
        echo "       Run 'adb reboot recovery' first, then re-run this script." >&2
        exit 1
    fi
fi

# Ensure block device nodes exist in recovery (LineageOS recovery sometimes omits /dev/sda* until checked)
ensure_block_node() {
    local dev="$1"
    local name="${dev#/dev/}"
    adb shell "
        if [ ! -b '${dev}' ] && [ -e '/dev/block/${name}' ]; then
            ln -sf '/dev/block/${name}' '${dev}'
        fi
        if [ ! -b '${dev}' ] && [ -r '/sys/class/block/${name}/dev' ]; then
            mm=\$(cat '/sys/class/block/${name}/dev')
            mknod '${dev}' b \$(echo \$mm | cut -d: -f1) \$(echo \$mm | cut -d: -f2)
        fi
        [ -b '${dev}' ] || { echo 'FATAL: block device ${dev} missing!' >&2; exit 1; }
    "
}

# Confirmation banner
echo ""
echo "============================================================================"
echo "  S10 RESTORE PLAN"
echo "  Backup  : $BACKUP_DIR"
echo "  Created : ${BACKUP_DATE:-unknown} (kernel ${KERNEL_RELEASE:-unknown}, mode ${BACKUP_MODE:-unknown})"
echo "  Device  : ADB ($ADB_STATE)"
echo "  Action  : $ACTION"
if [ "$ACTION" = "all" ]; then
    echo "  Targets : /dev/sda14 (U-Boot), /dev/sda28 (/boot), /dev/sda31 (Ubuntu /)"
    echo "  EFS     : UNTOUCHED (safe)"
elif [ "$ACTION" = "efs" ]; then
    echo "  WARNING : THIS OVERWRITES FACTORY EFS (/dev/sda3 & /dev/sda7 - IMEI/MAC)!"
fi
echo "============================================================================"
if [ "$ASSUME_YES" -eq 0 ]; then
    printf "Type YES to proceed: "
    read -r ANS
    if [ "$ANS" != "YES" ]; then
        echo "Aborted."
        exit 1
    fi
fi

# Helper: flash raw .img.zst to partition + readback SHA256 verification
restore_raw_part() {
    local img_zst="$1"
    local dev="$2"
    local label="$3"
    [ -f "$img_zst" ] || { echo "ERROR: Missing $img_zst" >&2; exit 1; }
    ensure_block_node "$dev"

    echo "==> Restoring $label -> $dev ..."
    local expected_sha expected_bytes
    expected_sha="$(zstd -dc "$img_zst" | shasum -a 256 | awk '{print $1}')"
    expected_bytes="$(zstd -dc "$img_zst" | wc -c | tr -d ' ')"

    # Stream raw bytes cleanly into dd via adb exec-in
    zstd -dc "$img_zst" | adb exec-in "dd of=${dev} bs=4096 conv=fsync 2>/dev/null && sync"

    echo "    Verifying readback SHA256 ($expected_bytes bytes)..."
    local actual_sha
    actual_sha="$(adb exec-out "head -c ${expected_bytes} ${dev}" | shasum -a 256 | awk '{print $1}')"
    if [ "$expected_sha" != "$actual_sha" ]; then
        echo "FATAL: Readback SHA256 mismatch on $dev!" >&2
        echo "       Expected: $expected_sha" >&2
        echo "       Actual  : $actual_sha" >&2
        exit 1
    fi
    echo "    $label verified IDENTICAL ($actual_sha)!"
}

# Helper: detect supported tar extract flags on target
detect_tar_flags() {
    adb shell '
        if tar --version 2>&1 | grep -qi "GNU tar"; then
            echo "--numeric-owner --xattrs --acls -xpf -"
        else
            echo "-xpf -"
        fi
    ' | tr -d '\r\n'
}

# Helper: format & restore ext4 filesystem from tar.zst
restore_ext4_tar() {
    local tar_zst="$1"
    local dev="$2"
    local label="$3"
    local uuid="$4"
    local mnt="$5"
    local is_root="$6"

    [ -f "$tar_zst" ] || { echo "ERROR: Missing $tar_zst" >&2; exit 1; }
    ensure_block_node "$dev"

    echo "==> Restoring $label ($dev) from $(basename "$tar_zst")..."

    # Unmount first if mounted in recovery; on live Ubuntu /boot can be restored in-place with --no-format
    if [ "$ADB_STATE" = "recovery" ]; then
        adb shell "umount '${mnt}' 2>/dev/null || true; umount '${dev}' 2>/dev/null || true"
        if [ "$NO_FORMAT" -eq 0 ]; then
            echo "    Formatting $dev as ext4 (LABEL=${label}, UUID=${uuid:-auto})..."
            local mkfs_cmd="mke2fs -t ext4 -F -L '${label}'"
            [ -n "$uuid" ] && mkfs_cmd="$mkfs_cmd -U '${uuid}'"
            adb shell "
                if command -v mkfs.ext4 >/dev/null 2>&1; then
                    mkfs.ext4 -F -L '${label}' ${uuid:+-U '$uuid'} '${dev}'
                else
                    ${mkfs_cmd} '${dev}'
                fi
            "
        fi
        adb shell "mkdir -p '${mnt}' && mount -t ext4 '${dev}' '${mnt}'"
    else
        # Live Ubuntu: only /boot is allowed here
        mnt="/boot"
    fi

    local tar_flags
    tar_flags="$(detect_tar_flags)"
    echo "    Streaming & extracting (tar flags: $tar_flags)..."
    local t0 t1
    t0="$(date +%s)"
    zstd -dc "$tar_zst" | adb exec-in "tar ${tar_flags} -C '${mnt}'"
    t1="$(date +%s)"
    echo "    Extraction completed in $((t1 - t0))s."

    if [ "$is_root" = "1" ]; then
        echo "    Ensuring essential rootfs mountpoint directories & permissions..."
        adb shell "
            mkdir -p '${mnt}/proc' '${mnt}/sys' '${mnt}/dev' '${mnt}/run' \
                     '${mnt}/tmp' '${mnt}/boot' '${mnt}/mnt' '${mnt}/media' \
                     '${mnt}/var/tmp' '${mnt}/var/cache/apt/archives/partial' \
                     '${mnt}/var/log/journal'
            chmod 1777 '${mnt}/tmp' '${mnt}/var/tmp'
            chmod 755 '${mnt}/proc' '${mnt}/sys' '${mnt}/dev' '${mnt}/run' '${mnt}/boot'
        "
    fi

    adb shell "sync"
    if [ "$ADB_STATE" = "recovery" ]; then
        adb shell "umount '${mnt}'"
        echo "    Running e2fsck on $dev..."
        adb shell "e2fsck -fy '${dev}' || true"
    fi
    echo "    $label restore complete!"
}

case "$ACTION" in
    all)
        restore_raw_part "$BACKUP_DIR/partitions/sda14-boot-uboot.img.zst" "${UBOOT_DEV:-/dev/sda14}" "U-Boot + DTB (sda14)"
        restore_ext4_tar "$BACKUP_DIR/boot-sda28.tar.zst" "${BOOT_DEV:-/dev/sda28}" "${BOOT_LABEL:-ubuntu-boot}" "${BOOT_UUID:-}" "/tmp/s10-restore-boot" 0
        restore_ext4_tar "$BACKUP_DIR/rootfs-sda31.tar.zst" "${ROOT_DEV:-/dev/sda31}" "${ROOT_LABEL:-ubuntu-root}" "${ROOT_UUID:-}" "/tmp/s10-restore-root" 1
        ;;
    only-boot)
        restore_raw_part "$BACKUP_DIR/partitions/sda14-boot-uboot.img.zst" "${UBOOT_DEV:-/dev/sda14}" "U-Boot + DTB (sda14)"
        ;;
    only-recovery)
        restore_raw_part "$BACKUP_DIR/partitions/sda15-recovery.img.zst" "${RECOVERY_DEV:-/dev/sda15}" "Recovery (sda15)"
        ;;
    only-kernel)
        restore_ext4_tar "$BACKUP_DIR/boot-sda28.tar.zst" "${BOOT_DEV:-/dev/sda28}" "${BOOT_LABEL:-ubuntu-boot}" "${BOOT_UUID:-}" "/tmp/s10-restore-boot" 0
        ;;
    only-rootfs)
        restore_ext4_tar "$BACKUP_DIR/rootfs-sda31.tar.zst" "${ROOT_DEV:-/dev/sda31}" "${ROOT_LABEL:-ubuntu-root}" "${ROOT_UUID:-}" "/tmp/s10-restore-root" 1
        ;;
    efs)
        restore_raw_part "$BACKUP_DIR/partitions/sda3-efs.img.zst" "${EFS_DEV:-/dev/sda3}" "Factory EFS (sda3)"
        restore_raw_part "$BACKUP_DIR/partitions/sda7-sec_efs.img.zst" "${SEC_EFS_DEV:-/dev/sda7}" "Factory SEC_EFS (sda7)"
        ;;
    *)
        echo "ERROR: Unknown action '$ACTION'" >&2
        exit 1
        ;;
esac

echo ""
echo "============================================================================"
echo "  RESTORE FINISHED SUCCESSFULLY!"
echo "  You can now reboot the phone: adb reboot"
echo "============================================================================"
