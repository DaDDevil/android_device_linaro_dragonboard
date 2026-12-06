# OnePlus 12 (`waffle` / SM8650) Mainline AOSP Device Tree

This target adds mainline AOSP support for the OnePlus 12 (`oneplus,waffle`) on top of upstream AOSP `device/linaro/dragonboard`, paired with the `op12-Mainlining` Linux kernel (`aosp-bringup` branch, Linux 7.4+).

## Key Hardware & Platform Details

- **SoC**: Qualcomm Snapdragon 8 Gen 3 (`SM8650`, `armv8-2a-dotprod` without SVE2)
- **Display**: BOE AA545 1440×3168 10bpc DSC 1.1 AMOLED (`panel-boe-aa545.c`) via `drm_hwcomposer` + AIDL `minigbm_msm`
- **GPU**: Adreno 750 (`gen70900`) — defaults to **Mesa Turnip Vulkan (`vulkan.freedreno`) + ANGLE-on-Vulkan + SkiaVK** (`WAFFLE_GFX_MODE=turnip_angle`), with fallback `WAFFLE_GFX_MODE=swr` (SwiftShader/SwANGLE) for GPU-independent display bringup
- **Storage**: UFS 4.0 at mainline path `soc@0/1d84000.ufshc`
- **USB / ADB**: DWC3 OTG at `a600000.usb` (FunctionFS)
- **Touchscreen**: Synaptics S3910 SPI (`syna-s3910.idc`)
- **Connectivity**: WCN7850 Wi-Fi 7 (`ath12k` / `nl80211`) & Bluetooth (`hci_qca` + `bdaddr`)
- **Audio**: Qualcomm AudioReach (`sm8650-sndcard`, `default_waffle` path in `etc/mixer_paths.xml`)
- **Remoteproc & Modem Services**: `qrtr-ns`, `pd-mapper`, `tqftpserv`, `rmtfs` (`d7c00000.rmtfs`, ADSP `6800000.remoteproc`, CDSP `32300000.remoteproc`, MPSS `4080000.remoteproc`)

---

## Server Build Instructions

### 1. Initialize AOSP Tree on Your Linux Build Server

```bash
mkdir -p ~/aosp && cd ~/aosp
repo init -u https://android.googlesource.com/platform/manifest -b main
repo sync -c -j$(nproc)
```

### 2. Sync This Device Tree & Vendor Firmware Package

Replace `$AOSP/device/linaro/dragonboard` with this repository (`aosp-bringup` branch), fetch the Linaro shared vendor package, and place `vendor_oneplus_waffle` (with `proprietary/firmware/` extracted from your phone) at `$AOSP/vendor/oneplus/waffle`:

```bash
cd ~/aosp
./device/linaro/dragonboard/fetch-vendor-package.sh

# Pull your local/pushed device_linaro_dragonboard (aosp-bringup branch)
cd ~/aosp/device/linaro/dragonboard
git remote add waffle <path-or-url-to-device_linaro_dragonboard>
git fetch waffle aosp-bringup && git checkout -B aosp-bringup waffle/aosp-bringup

# Copy extracted OnePlus 12 firmware tree
rsync -a <path-to-vendor_oneplus_waffle>/ ~/aosp/vendor/oneplus/waffle/
```

### 3. Build the Mainline Kernel (`op12-Mainlining`, `aosp-bringup` branch)

> **Important (Linux 7.4+ Rust Binder)**: Linux 7.4 removed legacy C `ANDROID_BINDER_IPC` in favor of Rust Binder (`CONFIG_ANDROID_BINDER_IPC_RUST=y`, which includes `binderfs`). Make sure `rustc`, `rust-src`, and `bindgen` (`bindgen-cli`) matching the kernel's minimum versions are installed on your build server and pass `make ARCH=arm64 LLVM=1 rustavailable` before configuring, otherwise Kbuild will silently disable `CONFIG_RUST` and Binder.

```bash
cd <path-to-op12-Mainlining-linux>
git checkout aosp-bringup

# Verify Rust-for-Linux toolchain is ready (mandatory for Android Binder on 7.4+)
make ARCH=arm64 LLVM=1 rustavailable

make ARCH=arm64 LLVM=1 O=out-aosp waffle_aosp_defconfig
grep -q "CONFIG_ANDROID_BINDER_IPC_RUST=y" out-aosp/.config || { echo "ERROR: Rust Binder not enabled (check make LLVM=1 rustavailable)"; exit 1; }
make -j$(nproc) ARCH=arm64 LLVM=1 O=out-aosp Image.gz qcom/sm8650-oneplus-waffle-aosp.dtb modules

# Stage kernel artifacts into AOSP prebuilt kernel directory
KOUT=~/aosp/device/linaro/dragonboard-kernel/waffle
mkdir -p "$KOUT"
cp out-aosp/arch/arm64/boot/Image.gz "$KOUT/"
cp out-aosp/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle-aosp.dtb "$KOUT/"
find out-aosp -name '*.ko' -exec cp {} "$KOUT/" \;
```

### 4. Build AOSP for `waffle`

```bash
cd ~/aosp
source build/envsetup.sh
lunch waffle-trunk_staging-userdebug

# Hardware-accelerated Adreno 750 (Turnip Vulkan + ANGLE + SkiaVK, default):
m -j$(nproc)

# Optional: first-boot display smoke test using software rendering (SwANGLE):
# make WAFFLE_GFX_MODE=swr -j$(nproc)
```

> **Note on `external/mesa3d`**: Ensure `external/mesa3d` in your AOSP manifest includes a recent Mesa version (24.3+ / 25.x) with Adreno 750 (`gen70900` / Turnip `a750`) support. If your AOSP snapshot ships an older Mesa, first boot with `WAFFLE_GFX_MODE=swr` or update `external/mesa3d` to upstream Mesa `main`.

---

## Non-Destructive Booting & Debugging (Protecting Stock ColorOS)

> **WARNING**: Do **NOT** overwrite stock `super` (`sda13`), `userdata` (`sda14`), or `metadata` (`sda10`, stock F2FS) if you want to keep your daily-driver ColorOS intact!

1. For dual-booting alongside stock ColorOS, create dedicated GPT partitions (`aosp_super`, `aosp_metadata`, `aosp_userdata`), copy `waffle/fstab.waffle.dualboot_example` over `waffle/fstab.waffle`, and set `BOARD_SUPER_PARTITION_METADATA_DEVICE := aosp_super` in `waffle/BoardConfig.mk` before running `m`.
2. Boot **from RAM** without flashing `boot_a`/`boot_b`:
   ```bash
   fastboot boot out/target/product/waffle/boot.img
   ```
3. If boot hangs before ADB comes up, force-reboot back into stock ColorOS and read the preserved mainline kernel log from `ramoops@85000000`:
   ```bash
   adb shell su -c "cat /sys/fs/pstore/console-ramoops-0"
   ```
