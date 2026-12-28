# Raspberry Pi 5 Thermal & Heat Dissipation Architecture

The Raspberry Pi 5 (BCM2712 + RP1) delivers a huge CPU/GPU uplift over the Raspberry Pi 4, but has a significantly higher thermal design envelope — especially when running Android inside a closed vehicle console or glovebox **and** encoding the Tesla Android virtual display without Pi 4's legacy VPU H.264 hardware encoder.

This ROM attacks heat at **five independent layers** — both **removing heat faster** with the attached PWM active heatsink fan and **preventing unnecessary watts from being generated in the first place**.

---

## Layer 1 — Firmware & Active Heatsink PWM Fan Curve (`gd_rpi5/boot/config.txt`)

Raspberry Pi 5's stock fan curve does not spin up until `50°C`, which allows an enclosed heatsink to heat-soak before airflow begins. Our `boot/config.txt` configures a proactive 4-stage automotive curve on the native Pi 5 4-pin PWM fan header (`dtparam=cooling_fan=on`):

| Stage | Trigger Temp | Hysteresis (Off / Step-down) | PWM Duty (`0–255`) | Purpose |
|---|---|---|---|---|
| **0** | `42.0°C` | `4.0°C` (`38.0°C`) | `85` (~33%) | Early whisper-quiet air circulation; prevents heat-soak |
| **1** | `52.0°C` | `4.0°C` (`48.0°C`) | `140` (~55%) | Active cooling under navigation / audio / Wi-Fi AP load |
| **2** | `62.0°C` | `4.0°C` (`58.0°C`) | `200` (~78%) | High airflow in hot summer cabin or sustained streaming |
| **3** | `70.0°C` | `5.0°C` (`65.0°C`) | `255` (100%) | Full airflow **10°C below** BCM2712's `80°C` hard throttle |

Additional boot-level power reductions:
- **`dtparam=pciex1_gen=2`**: Uses PCIe Gen 2 (~450 MB/s) instead of uncertified Gen 3, cutting PCIe PHY heat by ~1–1.5 W while preserving full M.2 NVMe responsiveness.
- **`initial_turbo=30`**: Halves the full-voltage boot turbo window from 60 s to 30 s.
- **`camera_auto_detect=0` & `display_auto_detect=0`**: Eliminates idle CSI/DSI probing.

---

## Layer 2 — Linux 6.6 LTS Kernel Power & Thermal Tuning (`gd_rpi5/kernel.config` & `BoardConfig.mk`)

- **`schedutil` default CPU governor** (`CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y`): Replaces `ondemand` (which spikes all 4 Cortex-A76 cores to 2.4 GHz on minor background bursts) with scheduler-driven frequency scaling.
- **PCIe ASPM & NVMe APST**: Re-enables `CONFIG_PCIEASPM_POWERSAVE=y` + `pcie_aspm.policy=powersave` + `nvme_core.default_ps_max_latency_us=5500` so attached M.2 NVMe SSDs enter low-power sleep states (~0.2–0.4 W idle instead of ~2.5 W continuously).
- **Deep ARM Idle**: `CONFIG_NO_HZ_IDLE=y` and `CONFIG_ARM_PSCI_CPUIDLE=y` let idle Cortex-A76 cores drop into low-power WFI/PSCI states between display frames.
- **LZ4 ZRAM & Relaxed VM Writeback**: `CONFIG_ZRAM_DEF_COMP_LZ4=y` and `dirty_writeback_centisecs=1500` reduce continuous flash/NVMe write amplification and controller heat.
- **Zero Debug Bloat**: Disables `CONFIG_BRCMDBG`, `CONFIG_FTRACE`, and `CONFIG_KPROBES`.

---

## Layer 3 — Dynamic Thermal & NVMe Watchdog (`gd_rpi5/etc/thermal_manager.sh`)

Cortex-A76 silicon on BCM2712 hits an exponential voltage/frequency curve above **2.0 GHz** — running at `2.0 GHz` instead of `2.4 GHz` reduces dynamic CPU wattage by roughly **30%** with minimal perceptual UI difference.

`rpi5_thermal_manager.sh` runs with <0.05% CPU overhead (3 s polling interval, 4°C hysteresis to eliminate clock chatter) and supports three live-switchable profiles via `persist.tesla-android.thermal.profile`:

| Profile | Normal Cap | Warm Step | Hot Step | Throttling Step | Critical Step | Best For |
|---|---|---|---|---|---|---|
| **`balanced`** *(default)* | `2.0 GHz` | `1.8 GHz` @ `64°C` | `1.5 GHz` @ `70°C` | `1.2 GHz` @ `76°C` | `1.0 GHz` @ `80°C` | Daily enclosed car console / glovebox with Active Cooler |
| **`cool`** | `1.8 GHz` | `1.5 GHz` @ `58°C` | `1.2 GHz` @ `66°C` | `1.0 GHz` @ `74°C` | `1.0 GHz` @ `79°C` | Hot summer climates or 5V/3A car USB-C ports |
| **`performance`** | `2.4 GHz` | `2.0 GHz` @ `68°C` | `1.8 GHz` @ `74°C` | `1.5 GHz` @ `78°C` | `1.2 GHz` @ `82°C` | Ventilated mount with 5V/5A PSU |

**NVMe Thermal Protection**: If an M.2 NVMe SSD is installed (`CONFIG_NVME_HWMON=y`) and its controller reaches `≥ 68°C` while the SoC is cool, the thermal manager automatically bumps the Pi 5 PWM fan cooling state to keep chassis airflow moving across the M.2 HAT+.

---

## Layer 4 — Android OS & Framework Debloating (`gd_rpi5/device.mk` & `manifests/`)

- **GPU Blur Elimination**: `ro.surface_flinger.supports_background_blur=0` and `persist.sys.sf.disable_blurs=1` avoid expensive multi-pass SurfaceFlinger shaders on VideoCore VII.
- **Unused HAL & App Removal**:
  - Drops `v4l2_codec2` stateful HAL daemon (not present on Pi 5).
  - Drops `libcamera` / `libpisp` camera provider (`GD_NO_DEFAULT_CAMERA=true`).
  - Drops GloDroid third-party APKs (`GD_NO_DEFAULT_APPS=true`) and unused AOSP apps (`Calendar`, `Contacts`, `Dialer`, `Messaging`, `Gallery2`, `Camera2`, `Browser2`, `QuickSearchBox`).
  - Supports `TESLA_ANDROID_NO_GAPPS=1` during `./unfold_aosp.sh` for an ultra-lean GApps-free image.
- **Background Wakeup Containment**: Caps cached background apps (`ro.sys.fw.bg_apps_limit=16`), trims `logd` ring buffer (`ro.logd.size=256K`), and enables MGLRU (`persist.device_config.mglru_native.lru_gen_config=core`).

---

## Layer 5 — Thermally-Aware Pi 5 Virtual Display Encoder (`patches-aosp/external/tesla-android-virtual-display/`)

Because BCM2712 removed Pi 4's `/dev/video11` V4L2 H.264/MJPEG hardware encoder, unoptimized CPU encoding is the #1 potential heat source on Raspberry Pi 5. Our patched `tesla-android-virtual-display` solves this with four built-in optimizations:

1. **NEON-Accelerated `libjpeg-turbo` MJPEG (`JCS_EXT_RGBX` + `JDCT_FASTEST` + 4:2:0) & AOSP `AMediaCodec` H.264**: Encodes directly from linear CPU-mapped `RGBA_8888` buffers without extra RGB conversion passes.
2. **Zero-Client Idle Pause (`idle_pause=1`)**: Whenever zero Tesla browser WebSocket/MJPEG clients are connected (parked, or browser closed), capture and encoding stop completely — eliminating wasted CPU/GPU heat.
3. **Fast Static-Frame Deduplication (`frame_dedup=1`)**: Computes a sub-millisecond 64-bit FNV-1a hash across the RGBA frame before copying or encoding. On mostly static navigation/music screens, duplicate frames are skipped (with a 2 s keepalive), cutting average encode CPU usage by **60–85%**.
4. **Live Thermal FPS & Quality Scaling (`thermal_throttle=1`)**: Reads `/sys/class/thermal/thermal_zone0/temp` every 2 seconds and smoothly scales the stream before the CPU ever approaches hard throttling:
   - `< 64°C`: Full configured `max_fps` (default `30 FPS`), 100% quality
   - `64°C – 71°C`: `20 FPS`, 85% quality
   - `72°C – 77°C`: `15 FPS`, 70% quality
   - `≥ 78°C`: `10 FPS`, 60% quality

---

## Live Debugging & Thermal Profiling (`rpi5_diag.sh`)

`userdebug` builds ship with **ADB over TCP pre-enabled on port `5555`** and an on-device diagnostic tool at `/vendor/bin/rpi5_diag.sh`:

```bash
# 1. Instant snapshot (SoC/NVMe temps, fan RPM/PWM, CPU freqs, PCIe ASPM, top heat-producing processes)
adb shell /vendor/bin/rpi5_diag.sh

# 2. Record a 60-second CSV thermal soak trace while streaming/navigating
adb shell /vendor/bin/rpi5_diag.sh --watch 60
adb pull /data/local/tmp/rpi5_thermal_trace.csv .

# 3. Capture full debug bundle (snapshot + dmesg + logcat + SurfaceFlinger + cpuinfo + interrupts + trace)
adb shell /vendor/bin/rpi5_diag.sh --bundle
adb pull /data/local/tmp/rpi5_debug_bundle.tar.gz .
```

For early bootloader (U-Boot) and kernel boot issues before ADB starts, attach a 3.3V USB-to-UART adapter (e.g., Raspberry Pi Debug Probe) to the dedicated Pi 5 3-pin UART header (`ttyAMA10`, `115200 8N1`).

---

## Live Hardware Benchmark Results (Raspberry Pi 5 + Official Active Cooler)

Measured over ADB (`/vendor/bin/rpi5_diag.sh --watch 60`) on a **Raspberry Pi 5 Model B Rev 1.0 (4 GB)** running the `balanced` profile (`2.0 GHz` cap, microSD boot, `1024×768 @ 30 FPS` MJPEG live URL streaming):

| Workload (60 s trace) | SoC Temp (Min / Avg / Max) | Active Cooler Fan | CPU Residency (`1.5 GHz` / `2.0 GHz`) | Throttling (`get_throttled`) |
|---|---|---|---|---|
| **Live URL UI / Light Use** (`uclamp_rt=1024`) | `44.1 / 46.0 / 48.0°C` | `3,096–3,118 RPM` (Stage 1/4, silent) | `38.9%` / `56.5%` | `0x0` (None) |
| **YouTube Playback** (`uclamp_rt=1024` baseline) | `50.2 / 51.7 / 52.9°C` | `5,226–5,286 RPM` (Stage 2/4) | `34.4%` / `50.2%` | `0x0` (None) |
| **YouTube Playback** (`uclamp_rt=0` tuned) | `50.2 / 52.3 / 53.5°C` | `5,286–5,313 RPM` (Stage 2/4) | **`56.2%` / `23.6%`** (-128 MHz avg clock) | `0x0` (None) |

### Key Finding: `sched_util_clamp_min_rt_default = 0`
Android defaults `/proc/sys/kernel/sched_util_clamp_min_rt_default` to `1024` (100%), which causes every short real-time wakeup (`surfaceflinger`, audio) to boost all 4 Cortex-A76 cores from `1.5 GHz` straight to the `2.0 GHz` cap. Setting it to `0` in `balanced` and `cool` profiles (`power.rpi5.rc` + `thermal_manager.sh`) cuts `2.0 GHz` residency by more than half (**50.2% → 23.6%**) during YouTube playback while keeping playback and UI completely smooth.
