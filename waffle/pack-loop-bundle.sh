#!/usr/bin/env bash
# Run on the AOSP build server after `m` to produce a ready-to-deploy
# non-destructive loop-image bundle for OnePlus 12 (sda15:/aosp-mainline/).
#
# Automatically unsparses Android sparse images (magic 0xed26ff3a) into raw
# EROFS images so waffle_loop_init can attach them directly via losetup.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AOSP_ROOT="${AOSP:-$(cd "${SCRIPT_DIR}/../../../.." && pwd)}"
PRODUCT_OUT="${OUT:-${AOSP_ROOT}/out/target/product/waffle}"
HOST_BIN="${ANDROID_HOST_OUT:-${AOSP_ROOT}/out/host/linux-x86}/bin"
SIMG2IMG="${SIMG2IMG:-$(command -v "${HOST_BIN}/simg2img" || command -v simg2img || true)}"

if [ ! -f "${PRODUCT_OUT}/boot.img" ] || [ ! -f "${PRODUCT_OUT}/system.img" ]; then
    echo "ERROR: Build artifacts not found in ${PRODUCT_OUT}." >&2
    echo "       Run: source build/envsetup.sh && lunch waffle-trunk_staging-userdebug && m" >&2
    exit 1
fi

STAGE_DIR="$(mktemp -d "${PRODUCT_OUT}/loop-bundle.XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

is_sparse() {
    local magic
    magic="$(od -An -tx4 -N4 "$1" 2>/dev/null | tr -d ' \n')"
    [ "${magic}" = "ed26ff3a" ]
}

copy_raw_image() {
    local name="$1"
    local required="$2"
    local src="${PRODUCT_OUT}/${name}"
    local dst="${STAGE_DIR}/${name}"

    if [ ! -f "${src}" ]; then
        if [ "${required}" = "1" ]; then
            echo "ERROR: Required image missing: ${src}" >&2
            exit 1
        fi
        echo "[*] Optional image ${name} absent, skipping."
        return 0
    fi

    if is_sparse "${src}"; then
        if [ -z "${SIMG2IMG}" ]; then
            echo "ERROR: ${name} is an Android sparse image, but simg2img was not found." >&2
            echo "       Build simg2img with 'm simg2img' or install android-sdk-libsparse-utils." >&2
            exit 1
        fi
        echo "[*] Unsparsing ${name} -> raw image..."
        "${SIMG2IMG}" "${src}" "${dst}"
    else
        echo "[*] Copying raw ${name}..."
        cp -f "${src}" "${dst}"
    fi
}

copy_raw_image "system.img"      1
copy_raw_image "vendor.img"      1
copy_raw_image "system_ext.img"  1
copy_raw_image "product.img"     1
copy_raw_image "system_dlkm.img" 0
copy_raw_image "vendor_dlkm.img" 0

BOOT_HEADER_V4_UNILOADER="${BOOT_HEADER_V4_UNILOADER:-1}"
if [ "${BOOT_HEADER_V4_UNILOADER}" = "1" ] && [ -x "${SCRIPT_DIR}/pack-uniloader-boot.sh" ] && [ -f "${PRODUCT_OUT}/ramdisk.img" ]; then
    echo "[*] Building Header v4 uniLoader boot.img for SM8650 ABL..."
    "${SCRIPT_DIR}/pack-uniloader-boot.sh"
fi

cp -f "${PRODUCT_OUT}/boot.img" "${STAGE_DIR}/boot.img"
cp -f "${SCRIPT_DIR}/install-on-phone.sh" "${STAGE_DIR}/install-on-phone.sh"
chmod +x "${STAGE_DIR}/install-on-phone.sh"

if command -v zstd >/dev/null 2>&1; then
    ARCHIVE="${PRODUCT_OUT}/waffle-aosp-loop-bundle.tar.zst"
    echo "[*] Compressing ${ARCHIVE}..."
    tar -C "${STAGE_DIR}" -cf - . | zstd -f -T0 -3 -o "${ARCHIVE}"
else
    ARCHIVE="${PRODUCT_OUT}/waffle-aosp-loop-bundle.tar.gz"
    echo "[*] Compressing ${ARCHIVE}..."
    tar -C "${STAGE_DIR}" -czf "${ARCHIVE}" .
fi

echo "[*] Bundle ready: ${ARCHIVE} ($(du -h "${ARCHIVE}" | awk '{print $1}'))"
echo "[*] Standalone boot image: ${PRODUCT_OUT}/boot.img"
echo "[*] Next: copy archive to phone, extract, run ./install-on-phone.sh as root, then 'fastboot boot boot.img'."
