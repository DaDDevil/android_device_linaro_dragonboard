#!/usr/bin/env bash
# Helper script to build the OnePlus 12 (waffle / SM8650) mainline Linux 7.4+
# kernel (aosp-bringup) and stage Image.gz, sm8650-oneplus-waffle-aosp.dtb,
# and kernel modules into $AOSP/device/linaro/dragonboard-kernel/waffle/.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AOSP_ROOT="${AOSP:-$(cd "${SCRIPT_DIR}/../../../.." && pwd)}"
KERNEL_SRC="${KERNEL_SRC:-${AOSP_ROOT}/kernel/oneplus/sm8650-mainline}"
KERNEL_OUT="${KERNEL_OUT:-${AOSP_ROOT}/out/waffle-kernel}"
STAGE_DIR="${STAGE_DIR:-${AOSP_ROOT}/device/linaro/dragonboard-kernel/waffle}"
JOBS="${JOBS:-$(nproc)}"

if [ ! -d "${KERNEL_SRC}" ]; then
    echo "ERROR: Kernel source not found at ${KERNEL_SRC}" >&2
    echo "       Sync local_manifests/waffle_mainline.xml or set KERNEL_SRC=/path/to/linux" >&2
    exit 1
fi

echo "[*] AOSP root : ${AOSP_ROOT}"
echo "[*] Kernel src: ${KERNEL_SRC}"
echo "[*] Kernel out: ${KERNEL_OUT}"
echo "[*] Stage dir : ${STAGE_DIR}"

echo "[*] Checking Rust-for-Linux toolchain (required for Linux 7.4+ Rust Binder)..."
make -C "${KERNEL_SRC}" ARCH=arm64 LLVM=1 rustavailable

mkdir -p "${KERNEL_OUT}"
echo "[*] Configuring waffle_aosp_defconfig..."
make -C "${KERNEL_SRC}" ARCH=arm64 LLVM=1 O="${KERNEL_OUT}" waffle_aosp_defconfig

if ! grep -q "^CONFIG_ANDROID_BINDER_IPC_RUST=y$" "${KERNEL_OUT}/.config"; then
    echo "ERROR: CONFIG_ANDROID_BINDER_IPC_RUST=y is NOT enabled in ${KERNEL_OUT}/.config!" >&2
    echo "       Check that rustc, rust-src, and bindgen match kernel requirements." >&2
    exit 1
fi

echo "[*] Building Image.gz, sm8650-oneplus-waffle-aosp.dtb, and modules (-j${JOBS})..."
make -C "${KERNEL_SRC}" -j"${JOBS}" ARCH=arm64 LLVM=1 O="${KERNEL_OUT}" \
    Image.gz qcom/sm8650-oneplus-waffle-aosp.dtb modules

echo "[*] Staging prebuilt kernel artifacts into ${STAGE_DIR}..."
rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}"
cp -f "${KERNEL_OUT}/arch/arm64/boot/Image.gz" "${STAGE_DIR}/"
cp -f "${KERNEL_OUT}/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle-aosp.dtb" "${STAGE_DIR}/"
find "${KERNEL_OUT}" -name '*.ko' -exec cp -f {} "${STAGE_DIR}/" \;

KO_COUNT="$(find "${STAGE_DIR}" -maxdepth 1 -name '*.ko' | wc -l)"
echo "[*] Done! Staged Image.gz, sm8650-oneplus-waffle-aosp.dtb, and ${KO_COUNT} kernel modules."
