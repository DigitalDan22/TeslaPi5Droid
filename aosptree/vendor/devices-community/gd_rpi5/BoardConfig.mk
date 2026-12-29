# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2019 The Android Open-Source Project
# Copyright (C) 2020-2026 Tesla Android / Raspberry Pi 5 Project

BC_PATH := $(patsubst $(CURDIR)/%,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

include glodroid/configuration/common/board-common.mk
include $(BC_PATH)/drm/board.mk

# Graphics: VideoCore VII (V3D 7.1) + VC4 KMS
BOARD_MESA3D_GALLIUM_DRIVERS := vc4 v3d
BOARD_MESA3D_VULKAN_DRIVERS := broadcom

# Raspberry Pi 5 kernel cmdline:
# - console=ttyAMA10,115200: dedicated Pi 5 UART debug connector
# - cpufreq.default_governor=schedutil: responsive load-based scaling (avoids ondemand heat spikes)
# - pcie_aspm.policy=powersave + nvme_core.default_ps_max_latency_us=5500: enables PCIe ASPM & NVMe APST low-power states
# - nvme_core.io_timeout=20 / admin_timeout=20: resilient NVMe recovery across car power/thermal cycles
BOARD_KERNEL_CMDLINE += \
    coherent_pool=1M \
    console=ttyAMA10,115200 \
    8250.nr_uarts=4 \
    no_console_suspend \
    cpufreq.default_governor=schedutil \
    pcie_aspm.policy=powersave \
    nvme_core.default_ps_max_latency_us=5500 \
    nvme_core.io_timeout=20 \
    nvme_core.admin_timeout=20

# Prebuilt compatibility flag for vendor binaries
BUILD_BROKEN_ELF_PREBUILT_PRODUCT_COPY_FILES := true

# FFmpeg V4L2 Request API for BCM2712 hardware HEVC (H.265) decoding
BOARD_FFMPEG_ENABLE_REQUEST_API := true
BOARD_FFMPEG_KERNEL_HEADERS_DIR := $(BC_PATH)/codecs/request_api_headers_v4
BOARD_FFMPEG_EXTRA_CONFIGURE_OPTIONS := --enable-sand
