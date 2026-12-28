# TeslaPi5Droid

[![Status: Alpha](https://img.shields.io/badge/status-alpha-orange)]() [![License](https://img.shields.io/badge/license-GPL-blue)](https://opensource.org/licenses/gpl-3-0/)

> [!WARNING]
> **Alpha Stage**: This project is in early **Alpha** development and active bring-up on Raspberry Pi 5 hardware. Expect breaking changes, unfinished features, and ongoing thermal/performance tuning — not yet recommended for daily production use.

**TeslaPi5Droid** is an independent, **Raspberry Pi 5-only** (BCM2712 + RP1) Android 14 (AOSP) ROM inspired by Tesla Android, built with **dual microSD & M.2 NVMe SSD boot support** and a **5-layer active-cooling and thermal-optimization stack** engineered for sustained automotive operation.

> Legacy Raspberry Pi 4, CM4, Radxa Zero, and LineageOS targets have been removed to keep the codebase lean, clean, and 100% focused on Raspberry Pi 5 hardware.

---

## Hardware Requirements

- **Board**: Raspberry Pi 5 (4 GB / 8 GB / 16 GB — supports both **C1** and **D0** BCM2712 silicon steppings via `bcm2712-rpi-5-b.dtb` and `bcm2712d0-rpi-5-b.dtb`)
- **Cooling**: **Official Raspberry Pi 5 Active Cooler** (or compatible 4-pin PWM heatsink fan connected to the Pi 5 fan header)
- **Storage**: **microSD card** (UHS-I A2 recommended) **OR** **M.2 NVMe SSD** (via official M.2 HAT+ or PCIe HAT)
- **Power**: Quality 5V USB-C power delivery (5V/5A recommended when using NVMe + USB accessories; `cool` thermal profile available for 5V/3A car USB-C ports)
- **Bootloader EEPROM**: Updated Raspberry Pi 5 EEPROM (2024+ recommended for NVMe boot & PWM fan support)

---

## Key Raspberry Pi 5 & Thermal Architecture Highlights

| Layer | Component | What Was Engineered for Pi 5 |
|---|---|---|
| **Boot & Storage** | U-Boot `v2026.10` + Pi 5 EEPROM | Native BCM2712 SDHCI (`axi/1000fff000.mmc`) & BCM2712 PCIe/NVMe (`axi/1000110000.pcie`), unified `boot_targets=nvme mmc usb pxe dhcp`, uses Pi 5 EEPROM PSCI armstub (no legacy Pi 4 blobs) |
| **Kernel** | Linux 6.6 LTS (`android_rpi5_defconfig`) | Full BCM2712 + RP1 + V3D 7.1 + `pwm-fan` + `nvme_hwmon`, `schedutil` default governor, PCIe ASPM `powersave` + NVMe APST (`default_ps_max_latency_us=5500`), `NO_HZ_IDLE`, LZ4 ZRAM, debug/trace stripped |
| **Graphics & Media** | Mesa3D 24.3 + `drm_hwcomposer` (`BackendRpi5`) + FFmpeg Codec2 | VideoCore VII OpenGL ES 3.1 & Vulkan 1.3, hardware HEVC (H.265) decode via V4L2 Request API, legacy Pi 4 `v4l2_codec2` & unused camera HAL removed |
| **Active Cooling & Thermal Manager** | `boot/config.txt` + `rpi5_thermal_manager.sh` | Proactive 4-stage PWM fan curve (`42°C` → `70°C`), dynamic hysteresis CPU frequency ceiling (`balanced` / `cool` / `performance`), and NVMe SSD thermal fan boost |
| **Virtual Display Pipeline** | `tesla-android-virtual-display` | Native Pi 5 NEON `libjpeg-turbo` MJPEG + AOSP `AMediaCodec` H.264 (replacing removed Pi 4 `/dev/video11`), **zero-client idle pause**, **static-frame deduplication**, and **live thermal FPS/quality throttling** |

For full technical details, benchmarks, and tuning knobs, see [docs/THERMAL_OPTIMIZATION.md](docs/THERMAL_OPTIMIZATION.md).

---

## Flashing & Booting (microSD or M.2 NVMe SSD)

The generated single image (`./out/sdcard.img`) works identically on **both microSD cards and M.2 NVMe SSDs** — U-Boot automatically detects whether it booted from `mmc` or `nvme` and passes the matching `androidboot.boot_devices` path to Android (`axi/1000fff000.mmc` for SD, `axi/1000110000.pcie` for NVMe).

### Option A — Booting from microSD
1. Flash `./out/sdcard.img` to your microSD card using Raspberry Pi Imager (Custom OS), `balenaEtcher`, or `dd`:
   ```bash
   sudo dd if=./out/sdcard.img of=/dev/sdX bs=4M status=progress conv=fsync
   ```
2. Insert the microSD card into the Raspberry Pi 5 and power on. On first boot, U-Boot automatically expands the `userdata` partition to fill the entire card.

### Option B — Booting from M.2 NVMe SSD (PCIe HAT+)
1. Ensure your Raspberry Pi 5 EEPROM is updated and includes NVMe (`6`) in `BOOT_ORDER` (e.g., `BOOT_ORDER=0xf416` tries microSD first then NVMe, or `BOOT_ORDER=0xf461` tries NVMe first then microSD). You can configure this once using Raspberry Pi OS (`sudo rpi-eeprom-config --edit`) or Raspberry Pi Imager's *Misc Utility Images → Bootloader (Pi 5 family) → NVMe/USB Boot*.
2. Flash `./out/sdcard.img` directly onto the M.2 NVMe SSD (via USB-to-NVMe enclosure or from Linux):
   ```bash
   sudo dd if=./out/sdcard.img of=/dev/nvmeXn1 bs=4M status=progress conv=fsync
   ```
3. Mount the NVMe drive in the Pi 5 M.2 HAT+ and power on. PCIe Gen 2 (`dtparam=pciex1` + `dtparam=pciex1_gen=2`) is enabled out of the box for optimal stability and lower PCIe PHY heat (~1–1.5 W cooler than Gen 3).

---

## Thermal Profiles & Live Monitoring

You can inspect temperatures, fan RPM, and switch thermal profiles live over ADB without rebuilding:

```bash
# View live Pi 5 SoC temp, NVMe temp, active CPU cap, and PWM fan RPM
adb shell getprop | grep rpi5.thermal

# Switch thermal profile live (takes effect immediately)
adb shell setprop persist.tesla-android.thermal.profile balanced     # Default: 2.0 GHz cap, smooth step-down >= 64C
adb shell setprop persist.tesla-android.thermal.profile cool         # Summer / 5V 3A USB-C: 1.8 GHz cap, step-down >= 58C
adb shell setprop persist.tesla-android.thermal.profile performance  # Open-air / 5V 5A PSU: 2.4 GHz cap, step-down >= 68C
```

Virtual display power/thermal tuning properties (defaults already enabled in `device.mk`):
```bash
persist.tesla-android.virtual-display.max_fps=30           # Cap capture/encode FPS (10-60)
persist.tesla-android.virtual-display.idle_pause=1         # Pause capture & encode when 0 browser clients connected
persist.tesla-android.virtual-display.frame_dedup=1        # Skip re-encoding identical static frames
persist.tesla-android.virtual-display.thermal_throttle=1   # Auto-scale FPS/quality above 64C / 72C / 78C
```

---

## Building from Source

### Host Requirements
- **OS**: Ubuntu 22.04 LTS or Ubuntu 24.04 LTS (x86_64)
- **RAM**: 32 GB+ RAM (plus 8 GB+ swap)
- **Disk**: 300 GB+ free disk space

### Quick One-Command Build (Produces Raspberry Pi Imager `.img.xz`)

On a fresh Ubuntu 22.04 / 24.04 x86_64 host (or cloud build VM), run:

```bash
# Full build with MindTheGapps (installs deps, syncs, patches, compiles, packages .img.xz)
./scripts/build_imager_image.sh --install-deps

# Or ultra-lean build without GApps (lowest idle heat and RAM usage)
./scripts/build_imager_image.sh --install-deps --no-gapps
```

This produces `./out/TeslaAndroid-RPi5-<date>.img.xz` ready to flash directly in **Raspberry Pi Imager** (*Choose OS → Use custom*) onto either a **microSD card** or an **M.2 NVMe SSD**.

---

### Manual Step-by-Step Build

### 1. Install Build Prerequisites
```bash
sudo apt-get update
sudo apt-get install -y \
  git-core gnupg flex bison build-essential zip curl zlib1g-dev \
  libc6-dev-i386 x11proto-core-dev libx11-dev lib32z1-dev libgl1-mesa-dev \
  libxml2-utils xsltproc unzip fontconfig \
  swig libssl-dev device-tree-compiler mtools git gettext libgmp-dev \
  libmpc-dev cpio rsync dosfstools kmod gdisk lz4 meson cmake \
  libglib2.0-dev git-lfs gcc-aarch64-linux-gnu \
  python3-pip pkg-config python3-dev ninja-build python-is-python3 wget

pip3 install --user mako jinja2 ply pyyaml pyelftools
```

Install the `repo` tool if not already installed:
```bash
mkdir -p ~/bin
wget -O ~/bin/repo https://storage.googleapis.com/git-repo-downloads/repo
chmod a+x ~/bin/repo
export PATH="$HOME/bin:$PATH"
```

### 2. Sync & Patch Sources
Standard build (includes MindTheGapps):
```bash
./unfold_aosp.sh
```

Optional ultra-lean build **without** Google Play Services (lowest idle heat and RAM usage):
```bash
TESLA_ANDROID_NO_GAPPS=1 ./unfold_aosp.sh
```

### 3. Build Raspberry Pi 5 Images
```bash
./build_rpi5.sh
```

Build outputs:
- `./out/sdcard.img` — Single flashable image for **microSD** or **M.2 NVMe SSD**
- `./out/images.tar.gz` — Fastboot partition archive
- `./out/tesla_android_rpi5-ota-*.zip` — A/B OTA package

---

## Credits & Acknowledgments

This repository is an independent, Raspberry Pi 5-focused edition inspired by and built upon the work of the following original authors and open-source projects:

- **[Tesla Android](https://github.com/tesla-android/android-raspberry-pi)** by **Michał Gapiński** ([teslaandroid.com](https://teslaandroid.com)) — original project, architecture, virtual display/audio/touchscreen/GNSS services, and Flutter web frontend that inspired this work.
- **[GloDroid](https://github.com/GloDroid)** by **Roman Stratiienko** and contributors — AOSP single-board computer bring-up framework, `aospext` cross-compilation infrastructure, and U-Boot/Mesa/FFmpeg integration.
- **[Raspberry Vanilla](https://github.com/raspberry-vanilla)** by **KonstaT (KonstaKANG)** — Raspberry Pi 5 (BCM2712 + RP1) Android kernel, Mesa3D VideoCore VII (`v3d`/`vc4`), `libdrm`, and `drm_hwcomposer` (`BackendRpi5`) support.
- **Upstream Open-Source Projects** — [Android Open Source Project (AOSP)](https://source.android.com/), Linux Kernel, [U-Boot](https://docs.u-boot.org/), [Raspberry Pi Firmware](https://github.com/raspberrypi/firmware), [Mesa3D](https://www.mesa3d.org/), [FFmpeg](https://ffmpeg.org/), [LineageOS](https://lineageos.org/) (`Jelly`), and [MindTheGapps](https://gitlab.com/MindTheGapps/vendor_gapps).

---

## Licensing & Disclaimer

TeslaPi5Droid is published under the [GNU General Public License v3.0](LICENSE) (derived from the GPLv3-licensed Tesla Android project). Board-specific GloDroid/AOSP configurations follow Apache-2.0.

TeslaPi5Droid is an independent community project provided "as is" without warranties or guarantees. It is not affiliated with, endorsed by, or sponsored by Tesla, Inc., Google LLC, Raspberry Pi Ltd., or the official Tesla Android project.
