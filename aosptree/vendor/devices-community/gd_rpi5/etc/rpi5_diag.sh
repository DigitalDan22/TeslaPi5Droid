#!/vendor/bin/sh
# ==============================================================================
# TeslaPi5Droid - System Diagnostics, Leak Detector & Patch Audit Tool
# ==============================================================================
export PATH="/system/bin:/vendor/bin:/system/xbin:${PATH}"

TS=$(date +%Y%m%d-%H%M%S 2>/dev/null || echo "now")
OUT_DIR="/sdcard/Download"
REPORT="${OUT_DIR}/teslapi5droid-diag-${TS}.txt"
ISSUES=""
PASS_CNT=0
WARN_CNT=0
FAIL_CNT=0

add_pass() { PASS_CNT=$((PASS_CNT + 1)); echo "[PASS] $1"; }
add_warn() { WARN_CNT=$((WARN_CNT + 1)); echo "[WARN] $1"; ISSUES="${ISSUES}\n- [WARN] $1"; }
add_fail() { FAIL_CNT=$((FAIL_CNT + 1)); echo "[FAIL] $1"; ISSUES="${ISSUES}\n- [FAIL] $1"; }

run_audit() {
echo "=================================================================="
echo " TeslaPi5Droid Diagnostics & Patch Audit  ($(date 2>/dev/null))"
echo "=================================================================="

VER=$(getprop ro.tesla-android.build.version)
REL=$(getprop persist.tesla-android.releasetype)
SLOT=$(getprop ro.boot.slot_suffix)
BDEV=$(getprop ro.boot.boot_devices)
MODEL=$(getprop ro.product.model)
DNAME=$(settings get global device_name 2>/dev/null)
UPTIME_S=$(cut -d'.' -f1 /proc/uptime 2>/dev/null || echo 0)
echo "Build:   ${VER} (${REL}) | Model: ${MODEL} | Name: ${DNAME}"
echo "Boot:    slot=${SLOT} | bootdev=${BDEV} | uptime=${UPTIME_S}s"
echo ""

echo "--- 1. THERMAL, POWER & THROTTLE HEALTH ---"
SOC_MC=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0)
SOC_C=$((SOC_MC / 1000))
NVME_MC=$(cat /sys/class/nvme/nvme0/hwmon*/temp1_input 2>/dev/null || echo 0)
NVME_C=$((NVME_MC / 1000))
FAN_ST=$(cat /sys/class/thermal/cooling_device0/cur_state 2>/dev/null || echo "?")
FAN_RPM=$(cat /sys/devices/platform/cooling_fan/hwmon/hwmon*/fan1_input 2>/dev/null || echo "?")
CUR_F=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo 0)
MAX_F=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq 2>/dev/null || echo 0)
UCLAMP=$(cat /proc/sys/kernel/sched_util_clamp_min_rt_default 2>/dev/null || echo "?")
THROT=$(cat /sys/devices/platform/soc/soc:firmware/get_throttled 2>/dev/null || echo "0")
TM_PROF=$(getprop sys.rpi5.thermal.active_profile)
TM_ST=$(getprop sys.rpi5.thermal.state)
echo "SoC: ${SOC_C}C | NVMe: ${NVME_C}C | Fan: Stage ${FAN_ST}/4 (${FAN_RPM} RPM)"
echo "CPU: $((CUR_F/1000))/$((MAX_F/1000)) MHz | uclamp_rt=${UCLAMP} | Profile=${TM_PROF} (${TM_ST}) | get_throttled=0x${THROT}"

if [ "${THROT}" = "0" ] || [ "${THROT}" = "0x0" ]; then
    add_pass "Firmware throttle/undervoltage flags clean (0x0)"
else
    add_warn "Firmware get_throttled=0x${THROT} (bit0/16=undervoltage, bit2/18=throttled, bit3/19=soft-temp)"
fi
if [ "${SOC_C}" -ge 75 ]; then
    add_fail "SoC temperature high (${SOC_C}C >= 75C)"
elif [ "${SOC_C}" -ge 65 ]; then
    add_warn "SoC temperature warm (${SOC_C}C)"
else
    add_pass "SoC temperature nominal (${SOC_C}C)"
fi
if [ "${NVME_C}" -ge 70 ]; then
    add_warn "NVMe SSD running hot (${NVME_C}C)"
elif [ "${NVME_C}" -gt 0 ]; then
    add_pass "NVMe SSD temperature healthy (${NVME_C}C)"
fi

echo ""
echo "--- 2. DISPLAY & VIRTUAL STREAMING ---"
WMSZ=$(wm size 2>/dev/null | head -n 1)
WMDEN=$(wm density 2>/dev/null | tail -n 1)
VD_SVC=$(getprop init.svc.tesla-android-virtual-display)
VT_SVC=$(getprop init.svc.tesla-android-virtual-touchscreen)
VD_Q=$(getprop persist.tesla-android.virtual-display.quality)
VD_FPS=$(getprop persist.tesla-android.virtual-display.max_fps)
echo "${WMSZ} | ${WMDEN} | display=${VD_SVC} | touch=${VT_SVC} | quality=${VD_Q} | max_fps=${VD_FPS}"
if [ "${VD_SVC}" = "running" ] && [ "${VT_SVC}" = "running" ]; then
    add_pass "Virtual display & touchscreen services running"
else
    add_fail "Virtual display (${VD_SVC}) or touchscreen (${VT_SVC}) not running"
fi

echo ""
echo "--- 3. CONNECTIVITY (WI-FI, DNS, HTTPS, 4G, BT/BLE, GPS) ---"
WLAN_STATE=$(cat /sys/class/net/wlan0/operstate 2>/dev/null || echo "down")
if ip -brief addr show wlan0 2>/dev/null | grep -q "172.16.0.1" || [ "${WLAN_STATE}" = "up" ]; then
    add_pass "Wi-Fi hotspot wlan0 UP (172.16.0.1/24)"
else
    add_fail "Wi-Fi hotspot wlan0 is ${WLAN_STATE}"
fi
if [ "$(getprop init.svc.netd)" = "running" ]; then
    add_pass "netd / dnsmasq routing service running"
else
    add_fail "netd is not running"
fi
if [ "$(getprop init.svc.lighttpd)" = "running" ]; then
    add_pass "lighttpd HTTP/HTTPS server running"
else
    add_fail "lighttpd is not running"
fi
if [ -r /data/vendor/tesla-android/tls/fullchain.pem ] && [ -s /data/vendor/tesla-android/tls/fullchain.pem ]; then
    add_pass "TLS certificate active in /data/vendor/tesla-android/tls"
else
    add_warn "TLS certificate not readable in /data/vendor/tesla-android/tls"
fi
if [ -d /sys/class/bluetooth/hci0 ]; then
    add_pass "Bluetooth/BLE controller hci0 present"
else
    add_fail "Bluetooth controller hci0 missing"
fi
if [ "$(getprop init.svc.vendor.gnss-2-0)" = "running" ] && [ "$(getprop init.svc.tesla-android-virtual-gnss)" = "running" ]; then
    add_pass "Virtual GNSS HAL and WebSocket relay running"
else
    add_warn "Virtual GNSS service not running"
fi
if ip -brief addr show eth1 2>/dev/null | grep -q "eth1"; then
    echo "4G USB Modem (eth1): $(ip -brief addr show eth1 2>/dev/null)"
fi

echo ""
echo "--- 4. PERFORMANCE, MEMORY & LEAK CHECKS ---"
MEM_AVAIL=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
SWAP_USED=$(awk '/SwapTotal/{t=$2} /SwapFree/{f=$2} END{print int((t-f)/1024)}' /proc/meminfo 2>/dev/null || echo 0)
echo "MemAvailable: ${MEM_AVAIL} MB | ZRAM/Swap Used: ${SWAP_USED} MB"
if [ "${MEM_AVAIL}" -lt 400 ]; then
    add_warn "Low available memory (${MEM_AVAIL} MB < 400 MB)"
else
    add_pass "Healthy available memory (${MEM_AVAIL} MB)"
fi
echo "Top 5 CPU processes:"
ps -A -o pid,pcpu,rss,args --sort=-pcpu 2>/dev/null | head -n 6
echo "Top 5 RAM (RSS KB) processes:"
ps -A -o pid,rss,pcpu,args --sort=-rss 2>/dev/null | head -n 6

echo ""
echo "--- 5. CRASHES, ANRS & KERNEL ERRORS (THIS BOOT) ---"
BOOT_MINS=$(( (UPTIME_S / 60) + 1 ))
NEW_TOMBS=$(find /data/tombstones -maxdepth 1 -name 'tombstone_*' ! -name '*.pb' -mmin -${BOOT_MINS} 2>/dev/null | wc -l)
ALL_TOMBS=$(ls /data/tombstones/tombstone_* 2>/dev/null | grep -v '\.pb$' | wc -l)
FATALS=$(logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION" || true)
[ -z "${FATALS}" ] && FATALS=0
echo "Native tombstones this boot: ${NEW_TOMBS} (historical total: ${ALL_TOMBS}) | Logcat FATALs: ${FATALS}"
if [ "${FATALS}" -gt 0 ]; then
    add_warn "${FATALS} Java FATAL EXCEPTION(s) in logcat"
    logcat -d 2>/dev/null | grep -E "FATAL EXCEPTION|Process: |Caused by:" | tail -n 10
else
    add_pass "Zero Java FATAL EXCEPTIONs in logcat"
fi
if [ "${NEW_TOMBS}" -gt 0 ]; then
    add_warn "${NEW_TOMBS} native crash tombstone(s) during this boot"
else
    add_pass "Zero native crashes during this boot"
fi
KERRS=$(dmesg 2>/dev/null | grep -iE "probe of .* failed|unable to register|err=-110|I/O error" | tail -n 8)
if [ -n "${KERRS}" ]; then
    add_warn "Kernel probe/IO errors detected in dmesg"
    echo "${KERRS}"
else
    add_pass "No kernel probe/IO errors in dmesg"
fi

echo ""
echo "--- 6. STORAGE & SELINUX AUDIT SUMMARY ---"
df -h /data 2>/dev/null | tail -n 1
AVC_CNT=$(dmesg 2>/dev/null | grep -c "avc:  denied" || true)
echo "Kernel AVC denials count: ${AVC_CNT} (top 5 unique):"
dmesg 2>/dev/null | grep "avc:  denied" | sed -E 's/.*comm="([^"]+)".*tclass=([^ ]+).*/  \1 -> \2/' | sort | uniq -c | sort -nr | head -n 5

echo ""
echo "=================================================================="
echo " AUDIT SUMMARY: PASS=${PASS_CNT}  WARN=${WARN_CNT}  FAIL=${FAIL_CNT}"
echo "=================================================================="
if [ -n "${ISSUES}" ]; then
    echo "RECOMMENDED PATCH LIST:"
    printf "${ISSUES}\n"
else
    echo "All subsystems healthy - no patches required!"
fi
}

if [ -d "${OUT_DIR}" ] && [ -w "${OUT_DIR}" ]; then
    run_audit | tee "${REPORT}"
    echo "Saved report to: ${REPORT}"
else
    run_audit
fi
