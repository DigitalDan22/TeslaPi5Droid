#!/vendor/bin/sh
# ==============================================================================
# Tesla Android - Raspberry Pi 5 (BCM2712) Dynamic Thermal & Active Fan Manager
# ==============================================================================
# Smoothly manages CPU frequency ceilings ahead of the 80C firmware hard-throttle
# cliff, monitors optional M.2 NVMe SSD temperature, and publishes live thermal
# telemetry properties for diagnostics.
#
# Profiles (set via `setprop persist.tesla-android.thermal.profile <name>`):
#   balanced    (default) : 2.0 GHz normal -> 1.8 @ 64C -> 1.5 @ 70C -> 1.2 @ 76C -> 1.0 @ 80C
#   cool                  : 1.8 GHz normal -> 1.5 @ 58C -> 1.2 @ 66C -> 1.0 @ 74C
#   performance           : 2.4 GHz normal -> 2.0 @ 68C -> 1.8 @ 74C -> 1.5 @ 78C -> 1.2 @ 82C

CPU_MAX_FREQ="/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq"
CPU_AVAIL_MAX="/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq"
SOC_TEMP_NODE="/sys/class/thermal/thermal_zone0/temp"
HYST_MC=4000
POLL_SEC=3

find_fan_cooling_dev() {
    for cdev in /sys/class/thermal/cooling_device*; do
        if [ -r "${cdev}/type" ]; then
            ctype=$(cat "${cdev}/type" 2>/dev/null)
            case "${ctype}" in
                *fan*|*pwm-fan*)
                    echo "${cdev}"
                    return 0
                    ;;
            esac
        fi
    done
    return 1
}

find_fan_rpm_node() {
    for hw in /sys/class/hwmon/hwmon*; do
        if [ -r "${hw}/name" ]; then
            hname=$(cat "${hw}/name" 2>/dev/null)
            case "${hname}" in
                *pwmfan*|*cooling_fan*|*pwm_fan*)
                    if [ -r "${hw}/fan1_input" ]; then
                        echo "${hw}/fan1_input"
                        return 0
                    fi
                    ;;
            esac
        fi
    done
    return 1
}

find_nvme_temp_node() {
    for hw in /sys/class/nvme/nvme0/hwmon*/temp1_input /sys/class/hwmon/hwmon*/temp1_input; do
        if [ -r "${hw}" ]; then
            hwdir=$(dirname "${hw}")
            if [ -r "${hwdir}/name" ]; then
                hname=$(cat "${hwdir}/name" 2>/dev/null)
                case "${hname}" in
                    nvme*)
                        echo "${hw}"
                        return 0
                        ;;
                esac
            fi
        fi
    done
    return 1
}

PROFILE=$(getprop persist.tesla-android.thermal.profile)
[ -z "${PROFILE}" ] && PROFILE="balanced"

case "${PROFILE}" in
    cool)
        FREQ_L0=1800000; TEMP_L1=58000
        FREQ_L1=1500000; TEMP_L2=66000
        FREQ_L2=1200000; TEMP_L3=74000
        FREQ_L3=1000000; TEMP_L4=79000
        FREQ_L4=1000000
        ;;
    performance)
        FREQ_L0=2400000; TEMP_L1=68000
        FREQ_L1=2000000; TEMP_L2=74000
        FREQ_L2=1800000; TEMP_L3=78000
        FREQ_L3=1500000; TEMP_L4=82000
        FREQ_L4=1200000
        ;;
    *)
        PROFILE="balanced"
        FREQ_L0=2000000; TEMP_L1=64000
        FREQ_L1=1800000; TEMP_L2=70000
        FREQ_L2=1500000; TEMP_L3=76000
        FREQ_L3=1200000; TEMP_L4=80000
        FREQ_L4=1000000
        ;;
esac

# Clamp requested frequencies to hardware ceiling (in case firmware config.txt caps arm_freq)
HW_MAX=$(cat "${CPU_AVAIL_MAX}" 2>/dev/null)
[ -z "${HW_MAX}" ] && HW_MAX=2400000
[ "${FREQ_L0}" -gt "${HW_MAX}" ] && FREQ_L0="${HW_MAX}"
[ "${FREQ_L1}" -gt "${HW_MAX}" ] && FREQ_L1="${HW_MAX}"
[ "${FREQ_L2}" -gt "${HW_MAX}" ] && FREQ_L2="${HW_MAX}"
[ "${FREQ_L3}" -gt "${HW_MAX}" ] && FREQ_L3="${HW_MAX}"
[ "${FREQ_L4}" -gt "${HW_MAX}" ] && FREQ_L4="${HW_MAX}"

FAN_CDEV=$(find_fan_cooling_dev)
FAN_RPM_NODE=$(find_fan_rpm_node)
NVME_TEMP_NODE=$(find_nvme_temp_node)

# Tune RT task uclamp_min for schedutil: Pi 5's 1.5 GHz floor is fast enough
# for light RT wakeups (SurfaceFlinger, audio) without spiking all 4 cores to
# max clock/Vcore on every frame tick. Keep RT boost enabled only in performance mode.
UCLAMP_RT_NODE="/proc/sys/kernel/sched_util_clamp_min_rt_default"
if [ -w "${UCLAMP_RT_NODE}" ]; then
    case "${PROFILE}" in
        performance) echo 1024 > "${UCLAMP_RT_NODE}" 2>/dev/null ;;
        *)           echo 0 > "${UCLAMP_RT_NODE}" 2>/dev/null ;;
    esac
fi

CURRENT_LEVEL=-1
CURRENT_FREQ=0
setprop sys.rpi5.thermal.active_profile "${PROFILE}"

apply_freq() {
    target_freq="$1"
    if [ "${target_freq}" != "${CURRENT_FREQ}" ] && [ -w "${CPU_MAX_FREQ}" ]; then
        echo "${target_freq}" > "${CPU_MAX_FREQ}" 2>/dev/null
        CURRENT_FREQ="${target_freq}"
        setprop sys.rpi5.thermal.max_freq_khz "${target_freq}"
    fi
}

while true; do
    if [ ! -r "${SOC_TEMP_NODE}" ]; then
        sleep 5
        continue
    fi

    SOC_MC=$(cat "${SOC_TEMP_NODE}" 2>/dev/null)
    [ -z "${SOC_MC}" ] && SOC_MC=45000

    NVME_MC=0
    if [ -n "${NVME_TEMP_NODE}" ] && [ -r "${NVME_TEMP_NODE}" ]; then
        NVME_MC=$(cat "${NVME_TEMP_NODE}" 2>/dev/null)
        [ -z "${NVME_MC}" ] && NVME_MC=0
    fi

    # Determine thermal tier with hysteresis to avoid frequency chatter
    TARGET_LEVEL="${CURRENT_LEVEL}"
    [ "${TARGET_LEVEL}" -lt 0 ] && TARGET_LEVEL=0

    # Escalate immediately when crossing upper thresholds
    if [ "${SOC_MC}" -ge "${TEMP_L4}" ]; then
        TARGET_LEVEL=4
    elif [ "${SOC_MC}" -ge "${TEMP_L3}" ] && [ "${TARGET_LEVEL}" -lt 3 ]; then
        TARGET_LEVEL=3
    elif [ "${SOC_MC}" -ge "${TEMP_L2}" ] && [ "${TARGET_LEVEL}" -lt 2 ]; then
        TARGET_LEVEL=2
    elif [ "${SOC_MC}" -ge "${TEMP_L1}" ] && [ "${TARGET_LEVEL}" -lt 1 ]; then
        TARGET_LEVEL=1
    fi

    # Step back down only once temperature drops below (threshold - hysteresis)
    if [ "${TARGET_LEVEL}" -eq 4 ] && [ "${SOC_MC}" -lt $((TEMP_L4 - HYST_MC)) ]; then
        TARGET_LEVEL=3
    fi
    if [ "${TARGET_LEVEL}" -eq 3 ] && [ "${SOC_MC}" -lt $((TEMP_L3 - HYST_MC)) ]; then
        TARGET_LEVEL=2
    fi
    if [ "${TARGET_LEVEL}" -eq 2 ] && [ "${SOC_MC}" -lt $((TEMP_L2 - HYST_MC)) ]; then
        TARGET_LEVEL=1
    fi
    if [ "${TARGET_LEVEL}" -eq 1 ] && [ "${SOC_MC}" -lt $((TEMP_L1 - HYST_MC)) ]; then
        TARGET_LEVEL=0
    fi

    case "${TARGET_LEVEL}" in
        0) apply_freq "${FREQ_L0}"; STATE_STR="nominal" ;;
        1) apply_freq "${FREQ_L1}"; STATE_STR="warm" ;;
        2) apply_freq "${FREQ_L2}"; STATE_STR="hot" ;;
        3) apply_freq "${FREQ_L3}"; STATE_STR="throttling" ;;
        *) apply_freq "${FREQ_L4}"; STATE_STR="critical" ;;
    esac
    CURRENT_LEVEL="${TARGET_LEVEL}"

    # If an M.2 NVMe SSD is running hot (>= 68C) while SoC is cool, nudge PWM fan airflow
    if [ "${NVME_MC}" -ge 68000 ] && [ -n "${FAN_CDEV}" ] && [ -w "${FAN_CDEV}/cur_state" ]; then
        CUR_FAN=$(cat "${FAN_CDEV}/cur_state" 2>/dev/null)
        if [ -n "${CUR_FAN}" ] && [ "${CUR_FAN}" -lt 2 ]; then
            echo 2 > "${FAN_CDEV}/cur_state" 2>/dev/null
        fi
    fi

    # Publish lightweight telemetry (integer Celsius)
    setprop sys.rpi5.thermal.temp_c "$((SOC_MC / 1000))"
    setprop sys.rpi5.thermal.state "${STATE_STR}"
    if [ "${NVME_MC}" -gt 0 ]; then
        setprop sys.rpi5.thermal.nvme_temp_c "$((NVME_MC / 1000))"
    fi
    if [ -n "${FAN_RPM_NODE}" ] && [ -r "${FAN_RPM_NODE}" ]; then
        RPM=$(cat "${FAN_RPM_NODE}" 2>/dev/null)
        [ -n "${RPM}" ] && setprop sys.rpi5.thermal.fan_rpm "${RPM}"
    fi

    sleep "${POLL_SEC}"
done
