#!/vendor/bin/sh
# ==============================================================================
# Tesla Android - Raspberry Pi 5 Live Thermal, Power & Boot Diagnostic Tool
# ==============================================================================
# Usage:
#   rpi5_diag.sh                 Print instant thermal/power/CPU/NVMe snapshot
#   rpi5_diag.sh --watch [SEC]   Record CSV thermal trace (default 60s)
#   rpi5_diag.sh --bundle        Create /data/local/tmp/rpi5_debug_bundle.tar.gz

OUT_DIR="/data/local/tmp"

read_or_na() {
    if [ -r "$1" ]; then
        cat "$1" 2>/dev/null
    else
        echo "N/A"
    fi
}

print_snapshot() {
    echo "================ RPi 5 Thermal & Power Snapshot ================"
    echo "Timestamp:        $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Kernel:           $(uname -r)"
    echo "Thermal Profile:  $(getprop persist.tesla-android.thermal.profile) (active: $(getprop sys.rpi5.thermal.active_profile))"
    echo "Thermal State:    $(getprop sys.rpi5.thermal.state)"
    echo "Boot Device:      $(getprop ro.boot.boot_devices)"

    SOC_MC=$(read_or_na /sys/class/thermal/thermal_zone0/temp)
    if [ "${SOC_MC}" != "N/A" ]; then
        echo "SoC Temp:         $((SOC_MC / 1000)).$(((SOC_MC % 1000) / 100)) C (${SOC_MC} mC)"
    else
        echo "SoC Temp:         N/A"
    fi

    echo "--- Active Cooler / Cooling Devices ---"
    for cdev in /sys/class/thermal/cooling_device*; do
        [ -r "${cdev}/type" ] || continue
        echo "  $(basename "${cdev}"): type=$(cat "${cdev}/type") cur=$(read_or_na "${cdev}/cur_state")/$(read_or_na "${cdev}/max_state")"
    done
    for hw in /sys/class/hwmon/hwmon*; do
        [ -r "${hw}/name" ] || continue
        hname=$(cat "${hw}/name")
        if [ -r "${hw}/fan1_input" ]; then
            echo "  Fan (${hname}): $(cat "${hw}/fan1_input") RPM (pwm=$(read_or_na "${hw}/pwm1"))"
        fi
        if [ -r "${hw}/temp1_input" ]; then
            tmc=$(cat "${hw}/temp1_input")
            echo "  Sensor (${hname}): $((tmc / 1000)).$(((tmc % 1000) / 100)) C"
        fi
    done

    echo "--- CPU Frequency & Governor ---"
    echo "  Governor:       $(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)"
    echo "  Current Freq:   $(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq) kHz"
    echo "  Max Cap Freq:   $(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq) kHz (HW max: $(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq) kHz)"
    echo "  Min Freq:       $(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq) kHz"
    if [ -r /sys/devices/system/cpu/cpu0/cpufreq/stats/time_in_state ]; then
        echo "  Time-in-state (kHz ticks):"
        sed 's/^/    /' /sys/devices/system/cpu/cpu0/cpufreq/stats/time_in_state
    fi

    echo "--- PCIe / NVMe Storage Power ---"
    echo "  PCIe ASPM:      $(read_or_na /sys/module/pcie_aspm/parameters/policy)"
    for pdev in /sys/bus/pci/devices/*; do
        [ -r "${pdev}/current_link_speed" ] || continue
        echo "  $(basename "${pdev}"): link=$(cat "${pdev}/current_link_speed") x$(read_or_na "${pdev}/current_link_width") pm=$(read_or_na "${pdev}/power/control")"
    done

    echo "--- Virtual Display Settings & Process ---"
    getprop | grep -E "virtual-display|rpi5\.thermal" | sed 's/^/  /'
    ps -A -o PID,USER,PCPU,RSS,ARGS 2>/dev/null | grep -E "tesla-android|surfaceflinger|mediaserver|mediacodec|lighttpd|rpi5_thermal" | sed 's/^/  /'

    echo "--- Top CPU Consumers ---"
    top -b -n 1 -m 12 2>/dev/null || top -b -n 1 2>/dev/null | head -n 20
    echo "================================================================"
}

watch_trace() {
    DURATION="${1:-60}"
    CSV="${OUT_DIR}/rpi5_thermal_trace.csv"
    echo "elapsed_s,soc_temp_mc,cpu_cur_khz,cpu_max_khz,fan_rpm,nvme_temp_mc,load1,state" > "${CSV}"
    echo "Recording ${DURATION}s thermal trace to ${CSV}..."

    FAN_NODE=""
    NVME_NODE=""
    for hw in /sys/class/hwmon/hwmon*; do
        [ -r "${hw}/name" ] || continue
        case "$(cat "${hw}/name")" in
            *fan*) [ -r "${hw}/fan1_input" ] && FAN_NODE="${hw}/fan1_input" ;;
            nvme*) [ -r "${hw}/temp1_input" ] && NVME_NODE="${hw}/temp1_input" ;;
        esac
    done

    i=0
    while [ "${i}" -lt "${DURATION}" ]; do
        soc=$(read_or_na /sys/class/thermal/thermal_zone0/temp)
        cur=$(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
        cap=$(read_or_na /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq)
        rpm="0"; [ -n "${FAN_NODE}" ] && rpm=$(read_or_na "${FAN_NODE}")
        nvme="0"; [ -n "${NVME_NODE}" ] && nvme=$(read_or_na "${NVME_NODE}")
        load1=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null)
        st=$(getprop sys.rpi5.thermal.state)
        line="${i},${soc},${cur},${cap},${rpm},${nvme},${load1},${st}"
        echo "${line}" | tee -a "${CSV}"
        i=$((i + 2))
        sleep 2
    done
    echo "Trace saved to ${CSV}"
}

create_bundle() {
    STAGE="${OUT_DIR}/rpi5_diag_stage"
    BUNDLE="${OUT_DIR}/rpi5_debug_bundle.tar.gz"
    rm -rf "${STAGE}" "${BUNDLE}"
    mkdir -p "${STAGE}"

    print_snapshot > "${STAGE}/snapshot.txt" 2>&1
    dmesg > "${STAGE}/dmesg.txt" 2>&1
    logcat -d -t 2000 > "${STAGE}/logcat.txt" 2>&1
    getprop > "${STAGE}/getprop.txt" 2>&1
    dumpsys cpuinfo > "${STAGE}/dumpsys_cpuinfo.txt" 2>&1
    dumpsys SurfaceFlinger --latency > "${STAGE}/surfaceflinger_latency.txt" 2>&1
    cat /proc/interrupts > "${STAGE}/interrupts.txt" 2>&1
    cat /proc/meminfo > "${STAGE}/meminfo.txt" 2>&1
    [ -f "${OUT_DIR}/rpi5_thermal_trace.csv" ] && cp "${OUT_DIR}/rpi5_thermal_trace.csv" "${STAGE}/"

    tar -czf "${BUNDLE}" -C "${STAGE}" .
    rm -rf "${STAGE}"
    echo "Debug bundle ready: ${BUNDLE}"
}

case "$1" in
    --watch)
        watch_trace "$2"
        ;;
    --bundle)
        create_bundle
        ;;
    *)
        print_snapshot
        ;;
esac
