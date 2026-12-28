#!/bin/bash -e

trap 'echo -e "\nbuild_rpi5.sh interrupted"; exit 1' SIGINT

echo "Building Tesla Android for Raspberry Pi 5 (SD + NVMe, Active Cooling)"
pushd aosptree
. build/envsetup.sh
lunch tesla_android_rpi5-userdebug
make images sdcard -k || make images sdcard -j1
make otapackage
popd

echo -e "\n\033[32mBuild complete!\033[0m"
echo "  Single flashable image (microSD or M.2 NVMe): ./out/sdcard.img"
echo "  Fastboot images archive:                      ./out/images.tar.gz"
