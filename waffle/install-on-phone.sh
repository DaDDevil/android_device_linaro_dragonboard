#!/usr/bin/env bash
# Non-destructive OnePlus 12 (waffle) loop-image installer.
# Run as root inside Termux (ColorOS) OR inside mainline Linux (sda15 / nura-waffle).
#
# Installs raw AOSP images into <sda15>/aosp-mainline/ WITHOUT touching stock
# ColorOS super (sda13), metadata (sda10), userdata (sda14), misc (sda3), or boot.
# Existing metadata.img and userdata.img are preserved across updates unless
# --wipe-data is explicitly passed.

set -euo pipefail

WIPE_DATA=0
USERDATA_SIZE="${USERDATA_SIZE:-24G}"
METADATA_SIZE="${METADATA_SIZE:-64M}"
LOOP_DIR_NAME="${LOOP_DIR_NAME:-aosp-mainline}"
HOST_PART_DEV="${HOST_PART_DEV:-/dev/block/by-name/rootfs}"

for arg in "$@"; do
    case "${arg}" in
        --wipe-data)
            WIPE_DATA=1
            ;;
        --help|-h)
            echo "Usage: $0 [--wipe-data]"
            echo "Env overrides: USERDATA_SIZE=24G METADATA_SIZE=64M LOOP_DIR_NAME=aosp-mainline HOST_PART_DEV=/dev/block/sda15"
            exit 0
            ;;
        *)
            echo "Unknown option: ${arg}" >&2
            exit 1
            ;;
    esac
done

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Please run as root (e.g., tsu / su -c $0)." >&2
    exit 1
fi

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for req in system.img vendor.img system_ext.img product.img boot.img; do
    if [ ! -f "${SRC_DIR}/${req}" ]; then
        echo "ERROR: Missing ${req} in ${SRC_DIR}. Extract waffle-aosp-loop-bundle first." >&2
        exit 1
    fi
done

is_sparse() {
    local magic
    magic="$(od -An -tx4 -N4 "$1" 2>/dev/null | tr -d ' \n')"
    [ "${magic}" = "ed26ff3a" ]
}

for img in system.img vendor.img system_ext.img product.img system_dlkm.img vendor_dlkm.img; do
    if [ -f "${SRC_DIR}/${img}" ] && is_sparse "${SRC_DIR}/${img}"; then
        echo "ERROR: ${img} is still an Android sparse image! Run pack-loop-bundle.sh or simg2img first." >&2
        exit 1
    fi
done

# Detect whether we are already booted on sda15 (mainline Linux) or on Android (Termux)
MOUNT_TEMP=""
cleanup() {
    if [ -n "${MOUNT_TEMP}" ]; then
        sync
        umount "${MOUNT_TEMP}" 2>/dev/null || true
        rmdir "${MOUNT_TEMP}" 2>/dev/null || true
    fi
}
trap cleanup EXIT

if [ -f /etc/os-release ] && ! [ -d /system/framework ]; then
    HOST_ROOT="/"
    echo "[*] Running inside mainline Linux; installing directly to /${LOOP_DIR_NAME}"
else
    if [ ! -b "${HOST_PART_DEV}" ] && [ -b /dev/block/sda15 ]; then
        HOST_PART_DEV="/dev/block/sda15"
    fi
    if [ ! -b "${HOST_PART_DEV}" ]; then
        echo "ERROR: Host partition not found (${HOST_PART_DEV} / /dev/block/sda15)." >&2
        exit 1
    fi
    MOUNT_TEMP="$(mktemp -d "${TMPDIR:-/data/data/com.termux/files/usr/tmp}/waffle_sda15_rw.XXXXXX")"
    echo "[*] Mounting ${HOST_PART_DEV} at ${MOUNT_TEMP}..."
    mount -t f2fs -o rw,noatime "${HOST_PART_DEV}" "${MOUNT_TEMP}" 2>/dev/null || \
        mount -t ext4 -o rw,noatime "${HOST_PART_DEV}" "${MOUNT_TEMP}"
    HOST_ROOT="${MOUNT_TEMP}"
fi

TARGET_DIR="${HOST_ROOT%/}/${LOOP_DIR_NAME}"
mkdir -p "${TARGET_DIR}"

echo "[*] Updating read-only AOSP partition images in ${TARGET_DIR}..."
for img in system.img vendor.img system_ext.img product.img system_dlkm.img vendor_dlkm.img; do
    if [ -f "${SRC_DIR}/${img}" ]; then
        echo "    -> ${img} ($(du -h "${SRC_DIR}/${img}" | awk '{print $1}'))"
        cp -f "${SRC_DIR}/${img}" "${TARGET_DIR}/${img}"
    fi
done

MKFS_EXT4="$(command -v mke2fs || command -v mkfs.ext4 || echo /system/bin/mke2fs)"
if [ ! -x "${MKFS_EXT4}" ]; then
    echo "ERROR: Neither mke2fs nor mkfs.ext4 found to initialize metadata.img / userdata.img." >&2
    exit 1
fi

create_ext4_img() {
    local path="$1"
    local size="$2"
    local label="$3"
    echo "[*] Creating fresh ${label} image (${size}) at ${path}..."
    rm -f "${path}"
    truncate -s "${size}" "${path}"
    "${MKFS_EXT4}" -t ext4 -F -L "${label}" "${path}" >/dev/null
}

if [ "${WIPE_DATA}" -eq 1 ] || [ ! -f "${TARGET_DIR}/metadata.img" ]; then
    create_ext4_img "${TARGET_DIR}/metadata.img" "${METADATA_SIZE}" "aosp_metadata"
else
    echo "[*] Keeping existing ${TARGET_DIR}/metadata.img (pass --wipe-data to reset)"
fi

if [ "${WIPE_DATA}" -eq 1 ] || [ ! -f "${TARGET_DIR}/userdata.img" ]; then
    create_ext4_img "${TARGET_DIR}/userdata.img" "${USERDATA_SIZE}" "aosp_userdata"
else
    echo "[*] Keeping existing ${TARGET_DIR}/userdata.img (pass --wipe-data to reset)"
fi

cp -f "${SRC_DIR}/boot.img" "${TARGET_DIR}/boot.img"
if [ -d /sdcard/Download ]; then
    cp -f "${SRC_DIR}/boot.img" /sdcard/Download/waffle-aosp-boot.img
    echo "[*] Also copied boot.img -> /sdcard/Download/waffle-aosp-boot.img"
fi

sync
echo "[*] Installed files in ${TARGET_DIR}:"
ls -lh "${TARGET_DIR}"
echo ""
echo "[*] Done! Stock ColorOS & userdata (sda14) were NOT touched."
echo "[*] Reboot into fastboot and boot non-destructively from RAM:"
echo "      fastboot boot boot.img"
