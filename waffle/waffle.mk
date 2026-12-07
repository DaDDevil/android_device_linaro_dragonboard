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

$(call inherit-product, device/linaro/dragonboard/full.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)

# Graphics backend selector:
#   turnip_angle (default) - Mesa Turnip Vulkan (Adreno 750) + ANGLE GLES + SkiaVK
#   mesa                   - Mesa Gallium Freedreno GLES + Turnip Vulkan
#   swr                    - SwiftShader + SwANGLE software rendering (safe display bringup)
ifeq ($(TARGET_USES_SWR), true)
  WAFFLE_GFX_MODE := swr
else
  WAFFLE_GFX_MODE ?= turnip_angle
endif

$(call inherit-product, device/linaro/dragonboard/shared/graphics/drm_hwcomposer/device.mk)

ifeq ($(WAFFLE_GFX_MODE), swr)
  TARGET_USES_SWR := true
  $(call inherit-product, device/linaro/dragonboard/shared/graphics/swangle/device.mk)
else ifeq ($(WAFFLE_GFX_MODE), mesa)
  TARGET_USES_SWR := false
  TARGET_BUILD_MESA ?= true
  $(call inherit-product, device/linaro/dragonboard/shared/graphics/mesa/device.mk)
else
  TARGET_USES_SWR := false
  TARGET_BUILD_MESA ?= true

  # ANGLE OpenGL ES layered on top of Mesa 26.3+ Turnip Vulkan (Adreno 750 / gen70900).
  # external/mesa3d uses root-level Soong Android.bp in Android 17 QPR2 (no soong_namespace).
  PRODUCT_PACKAGES += \
      libEGL_angle \
      libGLESv1_CM_angle \
      libGLESv2_angle \
      vulkan.freedreno

  TARGET_VULKAN_SUPPORT := true
  TARGET_USES_VULKAN := true

  PRODUCT_VENDOR_PROPERTIES += \
      ro.hardware.egl=angle \
      ro.hardware.vulkan=freedreno \
      debug.hwui.renderer=skiavk

  PRODUCT_PROPERTY_OVERRIDES += \
      ro.opengles.version=196610

  PRODUCT_COPY_FILES += \
      frameworks/native/data/etc/android.hardware.opengles.aep.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.opengles.aep.xml \
      frameworks/native/data/etc/android.software.opengles.deqp.level-2022-03-01.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.opengles.deqp.level.xml \
      frameworks/native/data/etc/android.hardware.vulkan.compute-0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.compute.xml \
      frameworks/native/data/etc/android.hardware.vulkan.level-1.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.level.xml \
      frameworks/native/data/etc/android.hardware.vulkan.version-1_3.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.version.xml \
      frameworks/native/data/etc/android.software.vulkan.deqp.level-2021-03-01.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.vulkan.deqp.level.xml
endif

$(call inherit-product, device/linaro/dragonboard/shared/graphics/minigbm_msm/device.mk)
$(call inherit-product, device/linaro/dragonboard/waffle/device.mk)

# OnePlus 12 BOE AA545 panel is 1440x3168 (~510 PPI)
PRODUCT_PROPERTY_OVERRIDES += \
    ro.sf.lcd_density=560 \
    persist.demo.rotationlock=0

# Product overrides
PRODUCT_NAME := waffle
PRODUCT_DEVICE := waffle
PRODUCT_BRAND := OnePlus
PRODUCT_MODEL := OnePlus 12
PRODUCT_MANUFACTURER := OnePlus
