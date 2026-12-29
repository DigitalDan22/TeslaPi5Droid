# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2020-2026 Tesla Android / Raspberry Pi 5 Project

$(call inherit-product, glodroid/configuration/common/device-common.mk)
$(call inherit-product, $(LOCAL_PATH)/drm/device.mk)

# CYW43455 Wi-Fi & Bluetooth Firmware (Raspberry Pi 5)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/firmware/brcmfmac43455-sdio.clm_blob:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/brcm/brcmfmac43455-sdio.clm_blob \
    $(LOCAL_PATH)/firmware/brcmfmac43455-sdio.bin:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/brcm/brcmfmac43455-sdio.bin \
    $(LOCAL_PATH)/firmware/brcmfmac43455-sdio.txt:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/brcm/brcmfmac43455-sdio.txt \
    $(LOCAL_PATH)/firmware/LICENCE.broadcom_bcm43xx:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/brcm/LICENCE.broadcom_bcm43xx \
    $(LOCAL_PATH)/firmware/BCM4345C0.hcd:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/brcm/BCM4345C0.hcd \
    $(LOCAL_PATH)/firmware/regulatory.db:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/regulatory.db \
    $(LOCAL_PATH)/firmware/regulatory.db.p7s:$(TARGET_COPY_OUT_VENDOR)/etc/firmware/regulatory.db.p7s \

# Audio HAL (Pi 5 has no 3.5mm analog jack; Dummy PCM backs Tesla Android audio relay & BT in headless mode)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/etc/audio.rpi5.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio.rpi5.xml \

# Prevent unwanted deep suspend that breaks Wi-Fi AP / USB gadget connectivity
PRODUCT_COPY_FILES += \
    glodroid/configuration/common/no_suspend.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/no_suspend.rpi5.rc \

# Pi 5 power, thermal/active-fan management, diagnostics, audio, and uevent rules
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/etc/power.rpi5.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/power.rpi5.rc \
    $(LOCAL_PATH)/etc/thermal.rpi5.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/thermal.rpi5.rc \
    $(LOCAL_PATH)/etc/thermal_manager.sh:$(TARGET_COPY_OUT_VENDOR)/bin/rpi5_thermal_manager.sh \
    $(LOCAL_PATH)/etc/rpi5_diag.sh:$(TARGET_COPY_OUT_VENDOR)/bin/rpi5_diag.sh \
    $(LOCAL_PATH)/etc/snd.rpi5.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/snd.rpi5.rc \
    $(LOCAL_PATH)/etc/uevent.device.rc:$(TARGET_COPY_OUT_VENDOR)/etc/uevent.device.rc \

# Enable ADB over TCP (port 5555) on userdebug/eng builds for live remote thermal debugging
ifneq ($(TARGET_BUILD_VARIANT),user)
PRODUCT_VENDOR_PROPERTIES += \
    service.adb.tcp.port=5555 \
    persist.adb.tcp.port=5555
endif

# Chipset identification
PRODUCT_VENDOR_PROPERTIES += \
    ro.soc.manufacturer=Broadcom \
    ro.soc.model=BCM2712 \

# Graphics / drm_hwcomposer (VideoCore VII + VC4 KMS)
PRODUCT_VENDOR_PROPERTIES += \
    vendor.hwc.backend_override=rpi5 \
    vendor.hwc.drm.ctm=DRM_OR_IGNORE \
    ro.vendor.hwc.drm.use_config_groups=0 \
    ro.opengles.version=196609 \

# Video Codecs (Pi 5 has BCM2712 HW HEVC decoder; no legacy H.264 V4L2 stateful M2M codec)
PRODUCT_VENDOR_PROPERTIES += \
    persist.ffmpeg_codec2.v4l2.h264=false \
    persist.ffmpeg_codec2.v4l2.h265=true \
    persist.ffmpeg_codec2.rank.audio=16 \
    persist.ffmpeg_codec2.rank.video=256 \

# Vulkan 1.3 (VideoCore VII / V3D 7.1)
PRODUCT_PACKAGES += \
    vulkan.broadcom \

PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.vulkan.level-0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.level.xml \
    frameworks/native/data/etc/android.hardware.vulkan.version-1_3.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.version.xml \
    frameworks/native/data/etc/android.software.vulkan.deqp.level-2023-03-01.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.vulkan.deqp.level.xml \

PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.vulkan=broadcom \

# Use Vulkan backend for Skia/HWUI (VideoCore VII V3D 7.1 supports Vulkan 1.3 efficiently)
TARGET_USES_VULKAN = true

# Bluetooth (CYW43455)
PRODUCT_VENDOR_PROPERTIES += \
    bluetooth.device.class_of_device=90,2,12 \
    bluetooth.device.default_name=Tesla Android Pi 5 \
    bluetooth.profile.asha.central.enabled=true \
    bluetooth.profile.a2dp.source.enabled=true \
    bluetooth.profile.avrcp.target.enabled=true \
    bluetooth.profile.bap.broadcast.assist.enabled=true \
    bluetooth.profile.bap.unicast.client.enabled=true \
    bluetooth.profile.bas.client.enabled=true \
    bluetooth.profile.csip.set_coordinator.enabled=true \
    bluetooth.profile.gatt.enabled=true \
    bluetooth.profile.hap.client.enabled=true \
    bluetooth.profile.hfp.ag.enabled=true \
    bluetooth.profile.hid.device.enabled=true \
    bluetooth.profile.hid.host.enabled=true \
    bluetooth.profile.map.server.enabled=true \
    bluetooth.profile.mcp.server.enabled=true \
    bluetooth.profile.opp.enabled=true \
    bluetooth.profile.pan.nap.enabled=true \
    bluetooth.profile.pan.panu.enabled=true \
    bluetooth.profile.pbap.server.enabled=true \
    bluetooth.profile.sap.server.enabled=true \
    bluetooth.profile.ccp.server.enabled=true \
    bluetooth.profile.vcp.controller.enabled=true \
    persist.bluetooth.a2dp_aac.vbr_supported=true \

# Virtual display size == virtual touchscreen size == headless KMS display mode
PRODUCT_VENDOR_PROPERTIES += \
    debug.drm.mode.force=1440x1080@30 \

# ==============================================================================
# Thermal & Power Optimizations (Android OS Layer)
# ==============================================================================
# 1. Disable SurfaceFlinger window blurs (cuts sustained VideoCore VII GPU power draw)
# 2. Cap background cached apps & trim logd ring buffer to minimize idle wakeups
# 3. Configure default Pi 5 thermal profile (balanced | cool | performance)
# 4. Enable thermal-aware virtual display capture/encode optimizations
PRODUCT_VENDOR_PROPERTIES += \
    ro.surface_flinger.supports_background_blur=0 \
    persist.sys.sf.disable_blurs=1 \
    ro.sys.fw.bg_apps_limit=16 \
    ro.logd.size=256K \
    persist.log.tag.stats_log=I \
    ro.zram.mark_idle_delay_mins=60 \
    persist.device_config.mglru_native.lru_gen_config=core \
    persist.tesla-android.thermal.profile=balanced \
    persist.tesla-android.virtual-display.max_fps=30 \
    persist.tesla-android.virtual-display.idle_pause=1 \
    persist.tesla-android.virtual-display.frame_dedup=1 \
    persist.tesla-android.virtual-display.thermal_throttle=1 \

# Do not bundle unnecessary GloDroid third-party APKs
GD_NO_DEFAULT_APPS := true
