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

### 1. Initialize AOSP Tree & Fetch OnePlus 12 Mainline `local_manifests`

```bash
mkdir -p ~/aosp && cd ~/aosp
repo init -u https://android.googlesource.com/platform/manifest -b main

# Fetch waffle_mainline.xml (pulls device/linaro/dragonboard, vendor/oneplus/waffle,
# and kernel/oneplus/sm8650-mainline in one command)
mkdir -p .repo/local_manifests
curl -sSfL https://raw.githubusercontent.com/DaDDevil/android_manifest_oneplus_waffle-mainline/aosp-bringup/waffle_mainline.xml \
    -o .repo/local_manifests/waffle_mainline.xml

repo sync -c -j$(nproc) --force-sync
```

### 2. Fetch Linaro Shared Vendor Package & Build Mainline Kernel

> **Important (Linux 7.4+ Rust Binder)**: Linux 7.4 removed legacy C `ANDROID_BINDER_IPC` in favor of Rust Binder (`CONFIG_ANDROID_BINDER_IPC_RUST=y`, which includes `binderfs`). Make sure `rustc`, `rust-src`, and `bindgen` (`bindgen-cli`) matching the kernel's minimum versions are installed on your build server before running `build-kernel.sh`.

```bash
cd ~/aosp
./device/linaro/dragonboard/fetch-vendor-package.sh

# Builds Image.gz, sm8650-oneplus-waffle-aosp.dtb, and *.ko into
# device/linaro/dragonboard-kernel/waffle/
./device/linaro/dragonboard/waffle/build-kernel.sh
```

### 3. Build AOSP for `waffle`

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

## Non-Destructive Loop-Image Booting (Default, Zero Data Loss!)

By default (`WAFFLE_LOOP_BOOT ?= true`), `waffle` builds for **non-destructive loop-image boot** from `/dev/block/sda15` (`PARTNAME=rootfs`, `nura-waffle`) under `/aosp-mainline/*.img`:
- **Zero writes** to stock ColorOS `super` (`sda13`), `metadata` (`sda10`), `userdata` (`sda14`), `misc` (`sda3`), or `boot_a`/`boot_b`.
- **Zero repartitioning** and **zero formatting of `userdata`**.
- `waffle_loop_init` attaches the raw images to `/dev/block/loop20`..`/dev/block/loop27` before chaining to Android `/init`.

### 1. Package the Loop Bundle on Your Build Server

```bash
cd ~/aosp
./device/linaro/dragonboard/waffle/pack-loop-bundle.sh
# Outputs:
#   out/target/product/waffle/waffle-aosp-loop-bundle.tar.zst (raw images + boot.img + install-on-phone.sh)
#   out/target/product/waffle/boot.img
```

### 2. Deploy Images onto `sda15:/aosp-mainline/` on Your Phone

Copy `waffle-aosp-loop-bundle.tar.zst` to your OnePlus 12 (Termux or `nura-waffle` Linux), extract it, and run as root:

```bash
mkdir -p ~/waffle-bundle && cd ~/waffle-bundle
tar --zstd -xf /sdcard/Download/waffle-aosp-loop-bundle.tar.zst
su -c "./install-on-phone.sh"
# Preserves existing AOSP userdata.img & metadata.img across future updates!
# Pass --wipe-data to recreate clean userdata.img & metadata.img.
```

### 3. Boot Non-Destructively from RAM via Fastboot

```bash
fastboot boot boot.img
```

Rebooting normally returns immediately and untouched to stock ColorOS.

### Debugging Kernel / Early Init Logs via `ramoops`

If boot hangs before ADB comes up, force-reboot back into stock ColorOS and read the preserved mainline kernel log from `ramoops@85000000`:

```bash
adb shell su -c "cat /sys/fs/pstore/console-ramoops-0"
```

> **Physical Partition Mode (Optional)**: To build for physical GPT partitions instead of loop images, pass `WAFFLE_LOOP_BOOT=false` (e.g., `make WAFFLE_LOOP_BOOT=false -j$(nproc)`). For dual-booting via dedicated GPT partitions (`aosp_super`/`aosp_metadata`/`aosp_userdata`), see `waffle/fstab.waffle.dualboot_example`.
