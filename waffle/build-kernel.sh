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

# Auto-select the newest installed Clang/LLVM major version (e.g. LLVM=-22)
# unless the caller explicitly sets LLVM=...
if [ -n "${LLVM:-}" ]; then
    LLVM_ARG="${LLVM}"
else
    BEST_VER=""
    for ver in 24 23 22 21 20 19 18; do
        if command -v "clang-${ver}" >/dev/null 2>&1 && \
           command -v "ld.lld-${ver}" >/dev/null 2>&1 && \
           command -v "llvm-ar-${ver}" >/dev/null 2>&1; then
            BEST_VER="${ver}"
            break
        fi
    done
    if [ -n "${BEST_VER}" ]; then
        LLVM_ARG="-${BEST_VER}"
        if [ -z "${LIBCLANG_PATH:-}" ] && [ -d "/usr/lib/llvm-${BEST_VER}/lib" ]; then
            export LIBCLANG_PATH="/usr/lib/llvm-${BEST_VER}/lib"
        fi
    else
        LLVM_ARG="1"
    fi
fi

if [ ! -d "${KERNEL_SRC}" ]; then
    echo "ERROR: Kernel source not found at ${KERNEL_SRC}" >&2
    echo "       Sync local_manifests/waffle_mainline.xml or set KERNEL_SRC=/path/to/linux" >&2
    exit 1
fi

CLANG_BIN="clang"
STRIP_BIN="llvm-strip"
if [[ "${LLVM_ARG}" == -* ]]; then
    CLANG_BIN="clang${LLVM_ARG}"
    STRIP_BIN="llvm-strip${LLVM_ARG}"
fi
if ! command -v "${STRIP_BIN}" >/dev/null 2>&1; then
    STRIP_BIN="llvm-strip"
fi

echo "[*] AOSP root : ${AOSP_ROOT}"
echo "[*] Kernel src: ${KERNEL_SRC}"
echo "[*] Kernel out: ${KERNEL_OUT}"
echo "[*] Stage dir : ${STAGE_DIR}"
echo "[*] LLVM      : LLVM=${LLVM_ARG} ($(${CLANG_BIN} --version 2>/dev/null | head -n 1 || echo unknown))"
echo "[*] Rust      : $(rustc --version 2>/dev/null || echo missing) | $(bindgen --version 2>/dev/null || echo bindgen-missing)"
[ -n "${LIBCLANG_PATH:-}" ] && echo "[*] libclang  : ${LIBCLANG_PATH}"

echo "[*] Checking Rust-for-Linux toolchain (required for Linux 7.4+ Rust Binder)..."
make -C "${KERNEL_SRC}" ARCH=arm64 "LLVM=${LLVM_ARG}" rustavailable

mkdir -p "${KERNEL_OUT}"
echo "[*] Configuring waffle_aosp_defconfig..."
make -C "${KERNEL_SRC}" ARCH=arm64 "LLVM=${LLVM_ARG}" O="${KERNEL_OUT}" waffle_aosp_defconfig

if ! grep -q "^CONFIG_ANDROID_BINDER_IPC_RUST=y$" "${KERNEL_OUT}/.config"; then
    echo "ERROR: CONFIG_ANDROID_BINDER_IPC_RUST=y is NOT enabled in ${KERNEL_OUT}/.config!" >&2
    echo "       Check that rustc, rust-src, and bindgen match kernel requirements." >&2
    exit 1
fi

echo "[*] Building Image, Image.gz, sm8650-oneplus-waffle-aosp.dtb, and modules (-j${JOBS})..."
make -C "${KERNEL_SRC}" -j"${JOBS}" ARCH=arm64 "LLVM=${LLVM_ARG}" O="${KERNEL_OUT}" \
    Image Image.gz qcom/sm8650-oneplus-waffle-aosp.dtb modules

echo "[*] Staging prebuilt kernel artifacts into ${STAGE_DIR}..."
rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}"
cp -f "${KERNEL_OUT}/arch/arm64/boot/Image" "${STAGE_DIR}/"
cp -f "${KERNEL_OUT}/arch/arm64/boot/Image.gz" "${STAGE_DIR}/"
cp -f "${KERNEL_OUT}/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle-aosp.dtb" "${STAGE_DIR}/"
cp -f "${KERNEL_OUT}/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle-aosp.dtb" "${STAGE_DIR}/dtb.img"
find "${KERNEL_OUT}" -name '*.ko' -exec cp -f {} "${STAGE_DIR}/" \;
if command -v "${STRIP_BIN}" >/dev/null 2>&1; then
    echo "[*] Stripping debug info from staged modules with ${STRIP_BIN} --strip-debug..."
    find "${STAGE_DIR}" -maxdepth 1 -name '*.ko' -print0 | xargs -0 -P "${JOBS}" -n 16 "${STRIP_BIN}" --strip-debug
fi

KO_COUNT="$(find "${STAGE_DIR}" -maxdepth 1 -name '*.ko' | wc -l)"
echo "[*] Done! Staged Image.gz, sm8650-oneplus-waffle-aosp.dtb (and dtb.img), and ${KO_COUNT} kernel modules."
