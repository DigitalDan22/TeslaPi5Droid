#!/bin/bash -e
# ==============================================================================
# Tesla Android - Raspberry Pi 5 Turnkey Build & Raspberry Pi Imager Packager
# ==============================================================================
# Builds the Raspberry Pi 5 AOSP 14 ROM and packages a compressed .img.xz file
# ready to flash directly onto a microSD card or M.2 NVMe SSD via Raspberry Pi Imager.
#
# Usage:
#   ./scripts/build_imager_image.sh [OPTIONS]
#
# Options:
#   --install-deps   Install Ubuntu 22.04/24.04 build packages and the repo tool
#   --no-gapps       Build ultra-lean image without MindTheGapps (lowest idle heat)
#   --skip-unfold    Skip ./unfold_aosp.sh (use for incremental rebuilds)
#   -h, --help       Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

INSTALL_DEPS=0
NO_GAPPS=0
SKIP_UNFOLD=0

while [ $# -gt 0 ]; do
    case "$1" in
        --install-deps) INSTALL_DEPS=1 ;;
        --no-gapps)     NO_GAPPS=1 ;;
        --skip-unfold)  SKIP_UNFOLD=1 ;;
        -h|--help)
            sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
    shift
done

cd "${REPO_ROOT}"

# 0. Verify Linux x86_64 host (AOSP 14 prebuilts require Linux x86_64)
HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"
if [ "${HOST_OS}" != "Linux" ] || [ "${HOST_ARCH}" != "x86_64" ]; then
    echo "ERROR: AOSP 14 builds require a Linux x86_64 host (detected: ${HOST_OS} ${HOST_ARCH})." >&2
    echo "" >&2
    echo "If you are on macOS, either:" >&2
    echo "  1. Spin up a temporary Ubuntu 22.04/24.04 x86_64 cloud VM (16+ vCPU, 32+ GB RAM, 350 GB SSD)" >&2
    echo "     and run: ./scripts/build_imager_image.sh --install-deps" >&2
    echo "  2. Or run inside a Linux x86_64 Docker container (Ubuntu 22.04) with 32+ GB RAM & 300+ GB disk." >&2
    exit 1
fi

# 1. Host resource preflight check
AVAIL_GB=$(df -BG "${REPO_ROOT}" | awk 'NR==2 {gsub(/G/,"",$4); print $4}')
MEM_GB=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo)
SWAP_GB=$(awk '/SwapTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo)
TOTAL_MEM_GB=$((MEM_GB + SWAP_GB))

echo "=== Host Preflight ==="
echo "  CPUs:             $(nproc)"
echo "  RAM + Swap:       ${MEM_GB} GB RAM + ${SWAP_GB} GB Swap (${TOTAL_MEM_GB} GB total)"
echo "  Free Disk Space:  ${AVAIL_GB} GB"

if [ "${AVAIL_GB}" -lt 260 ] && [ "${SKIP_UNFOLD}" -eq 0 ]; then
    echo "WARNING: At least 300 GB free disk space is recommended for a full AOSP 14 build (found ${AVAIL_GB} GB)." >&2
fi
if [ "${TOTAL_MEM_GB}" -lt 30 ]; then
    echo "WARNING: At least 32 GB RAM (+ 8 GB swap) is recommended for AOSP 14 linking (found ${TOTAL_MEM_GB} GB total)." >&2
fi

# 2. Optional Ubuntu dependency installation
if [ "${INSTALL_DEPS}" -eq 1 ]; then
    echo "=== Installing Ubuntu build dependencies ==="
    sudo apt-get update
    sudo apt-get install -y \
        git-core gnupg flex bison build-essential zip curl zlib1g-dev \
        libc6-dev-i386 x11proto-core-dev libx11-dev lib32z1-dev libgl1-mesa-dev \
        libxml2-utils xsltproc unzip fontconfig \
        swig libssl-dev libgnutls28-dev device-tree-compiler mtools git gettext libgmp-dev \
        libmpc-dev cpio rsync dosfstools kmod gdisk lz4 meson cmake \
        libglib2.0-dev git-lfs gcc-aarch64-linux-gnu xz-utils \
        python3-pip pkg-config python3-dev ninja-build python-is-python3 wget

    pip3 install --user --break-system-packages mako jinja2 ply pyyaml pyelftools 2>/dev/null \
        || pip3 install --user mako jinja2 ply pyyaml pyelftools

    if ! command -v repo >/dev/null 2>&1; then
        mkdir -p "${HOME}/bin"
        wget -O "${HOME}/bin/repo" https://storage.googleapis.com/git-repo-downloads/repo
        chmod a+x "${HOME}/bin/repo"
        export PATH="${HOME}/bin:${PATH}"
    fi
fi

# 3. Unfold & patch AOSP tree
if [ "${SKIP_UNFOLD}" -eq 0 ]; then
    echo "=== Unfolding & patching AOSP 14 tree for Raspberry Pi 5 ==="
    TESLA_ANDROID_NO_GAPPS="${NO_GAPPS}" ./unfold_aosp.sh
fi

# 3b. Ensure local OTA/recovery signing keys exist when CI private keys are not provided
TA_SIGN_DIR="${REPO_ROOT}/aosptree/vendor/tesla-android/signing"
AOSP_SEC_DIR="${REPO_ROOT}/aosptree/build/make/target/product/security"
if [ ! -f "${TA_SIGN_DIR}/platform.x509.pem" ] && [ -f "${AOSP_SEC_DIR}/platform.x509.pem" ]; then
    echo "=== Populating local AOSP dev signing keys in vendor/tesla-android/signing ==="
    mkdir -p "${TA_SIGN_DIR}"
    cp "${AOSP_SEC_DIR}/platform.x509.pem" "${TA_SIGN_DIR}/platform.x509.pem"
    cp "${AOSP_SEC_DIR}/platform.pk8" "${TA_SIGN_DIR}/platform.pk8"
    cp "${AOSP_SEC_DIR}/testkey.x509.pem" "${TA_SIGN_DIR}/releasekey.x509.pem"
    cp "${AOSP_SEC_DIR}/testkey.pk8" "${TA_SIGN_DIR}/releasekey.pk8"
fi

# 3c. Ensure local lighttpd TLS certificates exist when CI certs are not provided
TA_CERT_DIR="${REPO_ROOT}/aosptree/vendor/tesla-android/services/lighttpd/certificates"
for _ta_domain in device.teslaandroid.com fullscreen.device.teslaandroid.com; do
    if [ ! -f "${TA_CERT_DIR}/${_ta_domain}/fullchain.pem" ] || [ ! -f "${TA_CERT_DIR}/${_ta_domain}/privkey.pem" ]; then
        echo "=== Generating self-signed TLS certificate for ${_ta_domain} ==="
        mkdir -p "${TA_CERT_DIR}/${_ta_domain}"
        openssl req -x509 -newkey rsa:2048 -nodes             -keyout "${TA_CERT_DIR}/${_ta_domain}/privkey.pem"             -out "${TA_CERT_DIR}/${_ta_domain}/fullchain.pem"             -days 3650             -subj "/CN=${_ta_domain}"             -addext "subjectAltName=DNS:${_ta_domain}" 2>/dev/null
    fi
done

# 3d. Ensure legacy RenderScript clang-3289846 and AOSP host tools (bcc_strip_attr/libLLVM_android)
#     can load libncurses.so.5 / libtinfo.so.5 on Ubuntu 24.04
if [ ! -e "/usr/lib/x86_64-linux-gnu/libncurses.so.5" ]; then
    for _nc_dir in         "${REPO_ROOT}/aosptree/prebuilts/clang/host/linux-x86/clang-3289846/lib64"         "${REPO_ROOT}/aosptree/out/host/linux-x86/lib64"; do
        mkdir -p "${_nc_dir}"
        [ -e /usr/lib/x86_64-linux-gnu/libncursesw.so.6 ] && ln -sf /usr/lib/x86_64-linux-gnu/libncursesw.so.6 "${_nc_dir}/libncurses.so.5"
        [ -e /usr/lib/x86_64-linux-gnu/libtinfo.so.6 ] && ln -sf /usr/lib/x86_64-linux-gnu/libtinfo.so.6 "${_nc_dir}/libtinfo.so.5"
    done
fi

# 4. Compile Raspberry Pi 5 ROM
echo "=== Building Tesla Android for Raspberry Pi 5 ==="
./build_rpi5.sh

# 5. Package compressed image for Raspberry Pi Imager (SD + M.2 NVMe)
RAW_IMG="${REPO_ROOT}/out/sdcard.img"
if [ ! -f "${RAW_IMG}" ]; then
    echo "ERROR: Expected ${RAW_IMG} not found after build." >&2
    exit 1
fi

BUILD_DATE=$(date +%Y%m%d)
FLAVOR_SUFFIX=""
[ "${NO_GAPPS}" -eq 1 ] && FLAVOR_SUFFIX="-nogapps"
FINAL_XZ="${REPO_ROOT}/out/TeslaAndroid-RPi5-${BUILD_DATE}${FLAVOR_SUFFIX}.img.xz"

echo "=== Compressing image for Raspberry Pi Imager ==="
xz -T0 -6 -c "${RAW_IMG}" > "${FINAL_XZ}"
sha256sum "${FINAL_XZ}" > "${FINAL_XZ}.sha256"

echo ""
echo "========================================================================"
echo " Raspberry Pi Imager image ready!"
echo "   Image:    ${FINAL_XZ}"
echo "   SHA-256:  ${FINAL_XZ}.sha256"
echo ""
echo " Flash in Raspberry Pi Imager:"
echo "   Device:   Raspberry Pi 5"
echo "   OS:       Use custom -> select $(basename "${FINAL_XZ}")"
echo "   Storage:  microSD card OR M.2 NVMe SSD"
echo "========================================================================"
