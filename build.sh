#!/usr/bin/env bash
# Build fancontrol + luci-app-fancontrol .apk packages for OpenWrt 25.12.x
# (rockchip/armv8 by default, but any target works — see env vars below).
#
# Usage:
#   ./build.sh
#
# Env vars (override defaults):
#   OWRT_VERSION   default: 25.12.2
#   OWRT_TARGET    default: rockchip/armv8
#   GCC_VERSION    default: 14.3.0
#   UPSTREAM_REPO  default: https://github.com/fildunsky/fancontrol.git
#   UPSTREAM_REF   default: main
#
# Prerequisites on the build host (Debian/Ubuntu):
#   sudo apt-get install -y build-essential ccache file gawk gettext git \
#     libelf-dev libncurses-dev libssl-dev python3 python3-setuptools \
#     python3-pyelftools rsync subversion swig time unzip wget xsltproc \
#     zlib1g-dev zstd patch
#
# Note: on Ubuntu 24.04 (Noble) `python3-distutils` is gone — distutils is
# now part of python3 itself. Don't add it back.

set -euo pipefail

OWRT_VERSION="${OWRT_VERSION:-25.12.2}"
OWRT_TARGET="${OWRT_TARGET:-rockchip/armv8}"
GCC_VERSION="${GCC_VERSION:-14.3.0}"
UPSTREAM_REPO="${UPSTREAM_REPO:-https://github.com/fildunsky/fancontrol.git}"
UPSTREAM_REF="${UPSTREAM_REF:-main}"

OWRT_TARGET_FLAT="${OWRT_TARGET//\//-}"
SDK_BASENAME="openwrt-sdk-${OWRT_VERSION}-${OWRT_TARGET_FLAT}_gcc-${GCC_VERSION}_musl.Linux-x86_64"
SDK_TARBALL="${SDK_BASENAME}.tar.zst"
SDK_URL="https://downloads.openwrt.org/releases/${OWRT_VERSION}/targets/${OWRT_TARGET}/${SDK_TARBALL}"

WORK_DIR="$(pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_ROOT="${WORK_DIR}/build-${OWRT_VERSION}-${OWRT_TARGET_FLAT}"
OUT_DIR="${WORK_DIR}/out"
PATCHES_DIR="${SCRIPT_DIR}/patches"

echo "==> OpenWrt:  ${OWRT_VERSION}  target=${OWRT_TARGET}  gcc=${GCC_VERSION}"
echo "==> Upstream: ${UPSTREAM_REPO} @ ${UPSTREAM_REF}"
echo "==> Build:    ${BUILD_ROOT}"
echo "==> Out:      ${OUT_DIR}"

mkdir -p "${BUILD_ROOT}" "${OUT_DIR}"
cd "${BUILD_ROOT}"

# 1) Fetch upstream packages source
UPSTREAM_DIR="${BUILD_ROOT}/fancontrol-upstream"
if [ ! -d "${UPSTREAM_DIR}" ]; then
    echo "==> Cloning upstream..."
    git clone --depth 1 --branch "${UPSTREAM_REF}" "${UPSTREAM_REPO}" "${UPSTREAM_DIR}"
else
    echo "==> Upstream already cloned at ${UPSTREAM_DIR}"
fi

# 2) Apply our patches (idempotently)
cd "${UPSTREAM_DIR}"
if [ ! -f .patches-applied ]; then
    for p in "${PATCHES_DIR}"/*.patch; do
        [ -f "${p}" ] || continue
        echo "==> Applying $(basename "${p}")"
        patch -p1 < "${p}"
    done
    touch .patches-applied
else
    echo "==> Patches already applied"
fi

# 3) Fetch SDK
cd "${BUILD_ROOT}"
if [ ! -f "${SDK_TARBALL}" ]; then
    echo "==> Downloading SDK..."
    wget --no-verbose --show-progress "${SDK_URL}"
fi

if [ ! -d "${SDK_BASENAME}" ]; then
    echo "==> Extracting SDK..."
    tar --use-compress-program=unzstd -xf "${SDK_TARBALL}"
fi

cd "${SDK_BASENAME}"
SDK_DIR="$(pwd)"

# 4) Set up feeds: stock feeds + a local src-link feed pointing at our patched packages
echo "==> Setting up feeds..."
cp feeds.conf.default feeds.conf
sed -i '/^src-link fanctl /d' feeds.conf

LOCAL_FEED="${SDK_DIR}/local-feed"
rm -rf "${LOCAL_FEED}"
mkdir -p "${LOCAL_FEED}"
cp -r "${UPSTREAM_DIR}/fancontrol"          "${LOCAL_FEED}/"
cp -r "${UPSTREAM_DIR}/luci-app-fancontrol" "${LOCAL_FEED}/"

echo "src-link fanctl ${LOCAL_FEED}" >> feeds.conf

./scripts/feeds update -a

# Pull only what we need. `feeds install -a -p luci` is forbidden — it drags
# in nginx-mod-* / gensio / libcurl whose Kconfigs hit recursive-dependency
# bugs at defconfig time.
./scripts/feeds install luci-base
./scripts/feeds install -p fanctl fancontrol luci-app-fancontrol

# 5) Configure
echo "==> Configuring..."
make defconfig

# Edit .config directly. The SDK ships no `./scripts/config` wrapper
# (that path is the kconfig source dir). Append + re-defconfig is the
# standard OpenWrt approach.
{
    echo "CONFIG_USE_APK=y"
    echo "CONFIG_PACKAGE_fancontrol=m"
    echo "CONFIG_PACKAGE_luci-app-fancontrol=m"
} >> .config

sed -i \
    -e '/^# CONFIG_PACKAGE_fancontrol /d' \
    -e '/^# CONFIG_PACKAGE_luci-app-fancontrol /d' \
    .config

make defconfig

# 6) Build
echo "==> Building fancontrol..."
make package/fancontrol/compile V=s -j"$(nproc)"

echo "==> Building luci-app-fancontrol..."
make package/luci-app-fancontrol/compile V=s -j"$(nproc)"

# 7) Collect output
echo "==> Collecting .apk files..."
shopt -s globstar nullglob
found=0
for f in "${SDK_DIR}"/bin/packages/**/*fancontrol*.apk \
         "${SDK_DIR}"/bin/targets/**/*fancontrol*.apk; do
    cp -v "${f}" "${OUT_DIR}/"
    found=1
done

if [ "${found}" -eq 0 ]; then
    echo "!! No .apk files found. Searching for any fancontrol artefact:"
    find "${SDK_DIR}/bin" -name '*fancontrol*' -print
    exit 1
fi

echo
echo "==> Done. Packages:"
ls -la "${OUT_DIR}"
