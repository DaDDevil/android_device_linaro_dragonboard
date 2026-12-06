#
# Copyright (C) 2026 The Android Open-Source Project
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#

include device/linaro/dragonboard/BoardConfigCommon.mk

# Primary Arch:
# Clang assumes ARMv9-A implies SVE2, which Snapdragon 8 Gen 3 (SM8650) does
# not implement. Match upstream dragonboard sm8x50 (aosp/2292699) using
# armv8-2a-dotprod to prevent SIGILL on userspace binaries.
TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-2a-dotprod
TARGET_CPU_VARIANT := kryo385
TARGET_CPU_ABI := arm64-v8a

# Board Information
TARGET_BOOTLOADER_BOARD_NAME := waffle
TARGET_BOARD_PLATFORM := waffle

TARGET_NO_KERNEL := false
BOARD_INCLUDE_DTB_IN_BOOTIMG := true

# Non-destructive loop-image boot from sda15:/aosp-mainline/ is enabled by default.
# Pass WAFFLE_LOOP_BOOT=false to build for physical UFS partitions instead.
WAFFLE_LOOP_BOOT ?= true

# Default to Boot Image Header v2 so the generated boot.img (Image.gz + DTB +
# combined ramdisk) can be booted non-destructively from RAM via:
#   fastboot boot out/target/product/waffle/boot.img
# Pass WAFFLE_BOOT_HEADER_VERSION=4 to build split boot/init_boot/vendor_boot.
WAFFLE_BOOT_HEADER_VERSION ?= 2
BOARD_BOOT_HEADER_VERSION ?= $(WAFFLE_BOOT_HEADER_VERSION)
BOARD_MKBOOTIMG_ARGS := --header_version $(BOARD_BOOT_HEADER_VERSION)
BOARD_MKBOOTIMG_ARGS += --base 0x0 --kernel_offset 0x0 --ramdisk_offset 0x0
BOARD_KERNEL_PAGESIZE := 4096

ifeq ($(BOARD_BOOT_HEADER_VERSION), 4)
BOARD_INIT_BOOT_HEADER_VERSION := 4
BOARD_MKBOOTIMG_INIT_ARGS := --header_version $(BOARD_INIT_BOOT_HEADER_VERSION)
BOARD_BOOTCONFIG += androidboot.hardware=waffle
BOARD_BOOTCONFIG += androidboot.boot_devices=soc@0/1d84000.ufshc
BOARD_BOOTCONFIG += androidboot.usbcontroller=a600000.usb
BOARD_BOOTCONFIG += androidboot.selinux=permissive
BOARD_BOOTIMAGE_PARTITION_SIZE := 100663296
BOARD_INIT_BOOT_IMAGE_PARTITION_SIZE := 8388608
BOARD_VENDOR_BOOTIMAGE_PARTITION_SIZE := 100663296
else
BOARD_KERNEL_CMDLINE += androidboot.hardware=waffle
BOARD_KERNEL_CMDLINE += androidboot.boot_devices=soc@0/1d84000.ufshc
BOARD_KERNEL_CMDLINE += androidboot.usbcontroller=a600000.usb
BOARD_KERNEL_CMDLINE += androidboot.verifiedbootstate=orange
BOARD_KERNEL_CMDLINE += androidboot.selinux=permissive
ifneq ($(WAFFLE_LOOP_BOOT), true)
BOARD_KERNEL_CMDLINE += androidboot.slot_suffix=_a
endif
BOARD_BOOTIMAGE_PARTITION_SIZE := 100663296
endif

ifeq ($(WAFFLE_LOOP_BOOT), true)
BOARD_KERNEL_CMDLINE += rdinit=/system/bin/waffle_loop_init waffle.loop_boot=1
else
BOARD_KERNEL_CMDLINE += init=/init waffle.loop_boot=0
endif

BOARD_KERNEL_CMDLINE += earlycon console=tty0
BOARD_KERNEL_CMDLINE += firmware_class.path=/vendor/firmware/
BOARD_KERNEL_CMDLINE += printk.devkmsg=on
BOARD_KERNEL_CMDLINE += deferred_probe_timeout=30
BOARD_KERNEL_CMDLINE += allow_mismatched_32bit_el0
BOARD_KERNEL_CMDLINE += clk_ignore_unused pd_ignore_unused
BOARD_KERNEL_CMDLINE += no_console_suspend

# Enable 16K page-size image alignment if requested
TARGET_BOOTS_16K ?= false
ifeq ($(TARGET_BOOTS_16K), true)
    BOARD_EROFS_BLOCKSIZE := 16384
    BOARD_F2FS_BLOCKSIZE := 16384
endif

# Partition Configuration (fits both dedicated dual-boot partitions and stock UFS)
BOARD_FLASH_BLOCK_SIZE := 4096
BOARD_SUPER_PARTITION_SIZE := 8589934592
BOARD_DB_DYNAMIC_PARTITIONS_SIZE := 8585740288
BOARD_USERDATAIMAGE_PARTITION_SIZE := 34359738368
BOARD_SUPER_PARTITION_METADATA_DEVICE := super
BOARD_SUPER_IMAGE_IN_UPDATE_PACKAGE := true
BOARD_DB_DYNAMIC_PARTITIONS_PARTITION_LIST := system vendor system_ext product

# Platform-specific SELinux policies
BOARD_SEPOLICY_DIRS += device/linaro/dragonboard/waffle/sepolicy/

# dlkm partitions
include device/linaro/dragonboard/shared/utils/dlkm_loader/BoardConfig.mk
BOARD_DB_DYNAMIC_PARTITIONS_PARTITION_LIST += system_dlkm vendor_dlkm
BOARD_SEPOLICY_DIRS += device/linaro/dragonboard/shared/utils/dlkm_loader/sepolicy/

# Graphics
include device/linaro/dragonboard/shared/graphics/drm_hwcomposer/BoardConfig.mk
ifeq ($(WAFFLE_GFX_MODE), swr)
BOARD_SEPOLICY_DIRS += device/linaro/dragonboard/shared/graphics/swangle/sepolicy
else ifeq ($(WAFFLE_GFX_MODE), mesa)
include device/linaro/dragonboard/shared/graphics/mesa/BoardConfig.mk
else
BOARD_MESA3D_USES_MESON_BUILD := true
BOARD_MESA3D_VULKAN_DRIVERS := freedreno
endif
BOARD_SEPOLICY_DIRS += device/linaro/dragonboard/shared/graphics/minigbm_msm/sepolicy
