#!/usr/bin/env bash
# Build an Android Boot Image Header v4 boot.img for OnePlus 12 (waffle / SM8650)
# by wrapping uncompressed Linux Image + sm8650-oneplus-waffle-aosp.dtb + AOSP
# ramdisk.img inside DaDDevil/uniLoader (waffle branch).
#
# SM8650 ABL (ColorOS 17) requires Boot Image Header v4 with ramdisk_size=0 and
# matching os_version/os_patch_level; uniLoader patches ABL's physical RAM nodes
# into the bundled mainline DTB and injects linux,initrd-start/end so stock
# vendor_boot / init_boot partitions on UFS are bypassed cleanly.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AOSP_ROOT="${AOSP:-$(cd "${SCRIPT_DIR}/../../../.." && pwd)}"
PRODUCT_OUT="${OUT:-${AOSP_ROOT}/out/target/product/waffle}"
HOST_BIN="${ANDROID_HOST_OUT:-${AOSP_ROOT}/out/host/linux-x86}/bin"
KERNEL_STAGE="${KERNEL_STAGE:-${AOSP_ROOT}/device/linaro/dragonboard-kernel/waffle}"
UNILOADER_DIR="${UNILOADER_DIR:-${AOSP_ROOT}/uniLoader}"
UNILOADER_REPO="${UNILOADER_REPO:-https://github.com/DaDDevil/uniLoader}"
UNILOADER_BRANCH="${UNILOADER_BRANCH:-waffle}"
OS_VERSION="${OS_VERSION:-17.0.0}"
OS_PATCH_LEVEL="${OS_PATCH_LEVEL:-2026-11}"
OUTPUT_BOOT="${OUTPUT_BOOT:-${PRODUCT_OUT}/boot.img}"
JOBS="${JOBS:-$(nproc)}"

IMAGE_PATH="${IMAGE_PATH:-${KERNEL_STAGE}/Image}"
DTB_PATH="${DTB_PATH:-${KERNEL_STAGE}/dtb.img}"
RAMDISK_PATH="${RAMDISK_PATH:-${PRODUCT_OUT}/ramdisk.img}"
MKBOOTIMG="${MKBOOTIMG:-${HOST_BIN}/mkbootimg}"

if [ ! -f "${IMAGE_PATH}" ] && [ -f "${KERNEL_STAGE}/Image.gz" ]; then
    echo "[*] Decompressing ${KERNEL_STAGE}/Image.gz -> ${IMAGE_PATH}..."
    gzip -dc "${KERNEL_STAGE}/Image.gz" > "${IMAGE_PATH}"
fi
if [ ! -f "${DTB_PATH}" ] && [ -f "${KERNEL_STAGE}/sm8650-oneplus-waffle-aosp.dtb" ]; then
    DTB_PATH="${KERNEL_STAGE}/sm8650-oneplus-waffle-aosp.dtb"
fi

for req in "${IMAGE_PATH}" "${DTB_PATH}" "${RAMDISK_PATH}" "${MKBOOTIMG}"; do
    if [ ! -f "${req}" ]; then
        echo "ERROR: Required file not found: ${req}" >&2
        exit 1
    fi
done

if [ ! -f "${UNILOADER_DIR}/Makefile" ]; then
    echo "[*] Fetching uniLoader (${UNILOADER_REPO} @ ${UNILOADER_BRANCH}) -> ${UNILOADER_DIR}..."
    rm -rf "${UNILOADER_DIR}"
    mkdir -p "${UNILOADER_DIR}"
    TARBALL_URL="https://codeload.github.com/DaDDevil/uniLoader/tar.gz/refs/heads/${UNILOADER_BRANCH}"
    if curl -fsSL "${TARBALL_URL}" | tar -xz --strip-components=1 -C "${UNILOADER_DIR}"; then
        :
    else
        git clone --depth=1 -b "${UNILOADER_BRANCH}" "${UNILOADER_REPO}" "${UNILOADER_DIR}"
    fi
fi

echo "[*] Staging Image, DTB, and AOSP ramdisk into ${UNILOADER_DIR}/blob/..."
cp -f "${IMAGE_PATH}" "${UNILOADER_DIR}/blob/Image"
cp -f "${DTB_PATH}" "${UNILOADER_DIR}/blob/dtb"
cp -f "${RAMDISK_PATH}" "${UNILOADER_DIR}/blob/ramdisk"

echo "[*] Building uniLoader (waffle_defconfig)..."
make -C "${UNILOADER_DIR}" ARCH=aarch64 LLVM=1 waffle_defconfig
make -C "${UNILOADER_DIR}" -j"${JOBS}" ARCH=aarch64 LLVM=1

echo "[*] Packing Header v4 boot.img (OS ${OS_VERSION}, patch ${OS_PATCH_LEVEL}) -> ${OUTPUT_BOOT}..."
"${MKBOOTIMG}" \
    --header_version 4 \
    --kernel "${UNILOADER_DIR}/uniLoader" \
    --pagesize 4096 \
    --os_version "${OS_VERSION}" \
    --os_patch_level "${OS_PATCH_LEVEL}" \
    --cmdline "" \
    --output "${OUTPUT_BOOT}"

echo "[*] Header v4 uniLoader boot.img ready: ${OUTPUT_BOOT} ($(du -h "${OUTPUT_BOOT}" | awk '{print $1}'))"
