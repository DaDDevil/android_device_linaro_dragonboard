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

# Setup Dalvik VM configs for 12GB-24GB RAM phone
$(call inherit-product, frameworks/native/build/phone-xhdpi-6144-dalvik-heap.mk)

include $(LOCAL_PATH)/../vendor-package-ver.mk
$(call inherit-product, $(SRC_TARGET_DIR)/product/virtual_ab_ota.mk)

# Boot mode:
#   WAFFLE_LOOP_BOOT=true  (default) - non-destructive loop-image boot from sda15:/aosp-mainline/
#   WAFFLE_LOOP_BOOT=false           - physical UFS partitions (super/metadata/userdata)
WAFFLE_LOOP_BOOT ?= true

# Boot from UFS using waffle-specific fstab (do not fall back to fstab.common)
TARGET_SDCARD_BOOT := false
TARGET_CUSTOM_FSTAB := true
TARGET_HARDWARE := waffle
TARGET_KERNEL_DIR ?= device/linaro/dragonboard-kernel/waffle
WAFFLE_BOOT_HEADER_VERSION ?= 2
ifneq ($(WAFFLE_BOOT_HEADER_VERSION), 4)
  TARGET_GENERIC_RAMDISK_MODULES := true
endif

# Pre-init ramdisk helper for non-destructive sda15 loop-image boot
PRODUCT_PACKAGES += waffle_loop_init

# dlkm_loader
include device/linaro/dragonboard/shared/utils/dlkm_loader/device.mk
PRODUCT_COPY_FILES += \
    device/linaro/dragonboard/shared/utils/dlkm_loader/dlkm_loader.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/dlkm_loader.rc

# Generic TinyALSA Audio HAL (uses default_waffle path in /vendor/etc/mixer_paths.xml)
PRODUCT_PACKAGES += audio.primary.waffle

# BootControl HAL
PRODUCT_PACKAGES += \
    android.hardware.boot@1.2-impl \
    android.hardware.boot@1.2-impl.recovery \
    android.hardware.boot@1.2-service

# Bluetooth MAC address setup
PRODUCT_PACKAGES += bdaddr
PRODUCT_COPY_FILES += \
    device/linaro/dragonboard/shared/utils/bdaddr/set_bdaddr.sh:$(TARGET_COPY_OUT_VENDOR)/bin/set_bdaddr.sh

# Hardware & USB UDC property helpers
PRODUCT_COPY_FILES += \
    device/linaro/dragonboard/shared/utils/set_hw.sh:$(TARGET_COPY_OUT_VENDOR)/bin/set_hw.sh \
    device/linaro/dragonboard/shared/utils/set_udc.sh:$(TARGET_COPY_OUT_VENDOR)/bin/set_udc.sh

# Power, Thermal & Vibrator AIDL HALs
PRODUCT_PACKAGES += \
    android.hardware.power-service.example \
    android.hardware.power.stats-service.example \
    com.android.hardware.thermal \
    android.hardware.vibrator-service.example

# Fstab selection: non-destructive sda15 loop-image mode vs physical UFS partitions
ifeq ($(WAFFLE_LOOP_BOOT), true)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/fstab.waffle.loop:$(TARGET_COPY_OUT_RAMDISK)/first_stage_ramdisk/fstab.waffle \
    $(LOCAL_PATH)/fstab.waffle.loop:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.waffle
else
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/fstab.waffle:$(TARGET_COPY_OUT_RAMDISK)/first_stage_ramdisk/fstab.waffle \
    $(LOCAL_PATH)/fstab.waffle:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.waffle
endif

# Synaptics S3910 SPI touchscreen input configuration and multitouch feature XML
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/idc/syna-s3910.idc:$(TARGET_COPY_OUT_VENDOR)/usr/idc/syna-s3910.idc \
    $(LOCAL_PATH)/idc/syna-s3910.idc:$(TARGET_COPY_OUT_VENDOR)/usr/idc/synaptics_s3910.idc \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.jazzhand.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml

# Boot Header v2 places all modules in generic ramdisk; install blocklist there too
ifneq ($(WAFFLE_BOOT_HEADER_VERSION), 4)
PRODUCT_COPY_FILES += \
    device/linaro/dragonboard/shared/utils/dlkm_loader/vendor_ramdisk.modules.blocklist:$(TARGET_COPY_OUT_RAMDISK)/lib/modules/modules.blocklist
endif

PRODUCT_VENDOR_PROPERTIES += \
    ro.soc.manufacturer=Qualcomm \
    ro.soc.model=SM8650

# Page-agnostic userspace alignment (allows 4K or 16K kernels)
PRODUCT_MAX_PAGE_SIZE_SUPPORTED := 16384
PRODUCT_NO_BIONIC_PAGE_SIZE_MACRO := true

# Proprietary OnePlus 12 firmware extracted from device runtime
$(call inherit-product-if-exists, vendor/oneplus/waffle/waffle-vendor.mk)

# DTB built from op12-Mainlining (aosp-bringup branch).
# Staged as dtb.img because Android 16 Soong fsgen looks up filepath.Base(dest)
# inside filepath.Dir(src).
PRODUCT_COPY_FILES += \
    $(TARGET_KERNEL_DIR)/dtb.img:dtb.img

include device/linaro/dragonboard/device-common.mk
