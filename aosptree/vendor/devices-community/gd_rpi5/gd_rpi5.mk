# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2020-2026 Tesla Android / Raspberry Pi 5 Project

# Architecture (BCM2712: Quad-core ARM Cortex-A76)
TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_ABI := arm64-v8a
TARGET_CPU_ABI2 :=
TARGET_CPU_VARIANT := cortex-a76

TARGET_2ND_ARCH := arm
TARGET_2ND_ARCH_VARIANT := armv7-a-neon
TARGET_2ND_CPU_ABI := armeabi-v7a
TARGET_2ND_CPU_ABI2 := armeabi
TARGET_2ND_CPU_VARIANT := generic

PRODUCT_BOARD_PLATFORM := broadcom
PRODUCT_NAME := gd_rpi5
PRODUCT_DEVICE := gd_rpi5
PRODUCT_BRAND := RaspberryPI
PRODUCT_MODEL := Raspberry Pi 5
PRODUCT_MANUFACTURER := RaspberryPiFoundation

# Bootloader: U-Boot v2026.10 native BCM2712 (SD + PCIe/NVMe)
# Raspberry Pi 5 EEPROM embeds the official PSCI armstub, so no external ATF BL31 is required.
UBOOT_DEFCONFIG := rpi_arm64_defconfig
ATF_PLAT        :=

# Kernel: Linux 6.6 LTS for BCM2712 (supports both C1 and D0 silicon steppings)
KERNEL_SRC       := glodroid/kernel/broadcom
KERNEL_DEFCONFIG := $(KERNEL_SRC)/arch/arm64/configs/android_rpi5_defconfig

KERNEL_FRAGMENTS := \
    $(LOCAL_PATH)/kernel.config \

KERNEL_DTB_FILE := broadcom/bcm2712-rpi-5-b.dtb

# Primary SD card sysfs path on BCM2712 (NVMe path axi/1000110000.pcie is selected dynamically by U-Boot bootscript)
SYSFS_MMC0_PATH := axi/1000fff000.mmc

RPI_CONFIG := $(LOCAL_PATH)/boot/config.txt

PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/boot/config.txt:$(TARGET_COPY_OUT_VENDOR_DLKM)/boot/config.txt

# Disable unused heavy GloDroid subsystems to minimize RAM footprint and idle heat
GD_NO_DEFAULT_MODEM  := true
GD_NO_DEFAULT_CAMERA := true
GD_NO_DEFAULT_APPS   := true

$(call inherit-product, $(LOCAL_PATH)/device.mk)
