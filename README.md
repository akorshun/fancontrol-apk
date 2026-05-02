# fancontrol-apk

Build kit and pre-built `.apk` packages for [`fildunsky/fancontrol`](https://github.com/fildunsky/fancontrol)
on **OpenWrt 25.12+** (the APK-based releases).

OpenWrt 25.12 replaced opkg with apk. Existing community feeds for
fancontrol still ship `.ipk` files which 25.12 refuses to install
(`v2 package format error`). This repo solves that: it pulls upstream
sources, applies a small build-system fix, and produces real `.apk`
artefacts.

Pre-built packages for `rockchip/armv8` (RK3588 / RK3568 / etc.) are
published as GitHub Releases. For other targets, run `./build.sh`
locally with the appropriate environment variables.

## Quick install (rockchip/armv8 / RK3588)

Grab the latest release apks and on the router:

```sh
apk add --allow-untrusted \
    /tmp/fancontrol-*.apk \
    /tmp/luci-app-fancontrol-*.apk \
    /tmp/luci-i18n-fancontrol-ru-*.apk    # optional, Russian UI
/etc/init.d/fancontrol enable
/etc/init.d/fancontrol start
```

LuCI page appears under **Services → Fan Control**.

## Building locally

Requires a Linux build host (Debian / Ubuntu recommended) with
~10 GB free disk and basic build tooling:

```sh
sudo apt-get install -y build-essential ccache file gawk gettext git \
    libelf-dev libncurses-dev libssl-dev python3 python3-setuptools \
    python3-pyelftools rsync subversion swig time unzip wget xsltproc \
    zlib1g-dev zstd patch
```

Then:

```sh
git clone https://github.com/<you>/fancontrol-apk.git
cd fancontrol-apk
./build.sh
```

Output `.apk` files end up in `./out/`.

### Other targets / versions

`build.sh` is parameterised via env vars:

| Variable        | Default                                    | Notes |
|-----------------|--------------------------------------------|-------|
| `OWRT_VERSION`  | `25.12.2`                                  | |
| `OWRT_TARGET`   | `rockchip/armv8`                           | e.g. `mediatek/filogic` |
| `GCC_VERSION`   | `14.3.0`                                   | matches the SDK toolchain |
| `UPSTREAM_REPO` | `https://github.com/fildunsky/fancontrol`  | |
| `UPSTREAM_REF`  | `main`                                     | branch / tag / SHA |

Example for a different target:

```sh
OWRT_TARGET=mediatek/filogic ./build.sh
```

If the SDK download 404s, the toolchain version probably moved. Check
`https://downloads.openwrt.org/releases/<OWRT_VERSION>/targets/<OWRT_TARGET>/`
and override `GCC_VERSION` accordingly.

## What's patched

Two changes to upstream `fancontrol/Makefile` and `fancontrol/src/Makefile`
([patches/0001-...](patches/0001-fancontrol-fix-cross-compile-and-conffiles.patch)):

1. **Cross-compilation actually works.** The inner `src/Makefile`
   hard-coded `CC := gcc`, so it would either silently use the host
   compiler (producing an x86_64 binary for an ARM router) or fail.
   The wrapper `Makefile` now passes `TARGET_CC`, `TARGET_CFLAGS` and
   `TARGET_LDFLAGS` through `MAKE_FLAGS`, and the inner Makefile uses
   `?=` so the override sticks.
2. **`/etc/config/fancontrol` is treated as a conffile** — installed
   with `INSTALL_CONF` (mode 0644) and listed in
   `Package/fancontrol/conffiles` so user settings survive package
   upgrades.

`luci-app-fancontrol` is built unmodified.

## CI

`.github/workflows/build.yml` builds on every tag matching `v*` and
on manual workflow dispatch. Tag pushes upload the resulting `.apk`
files to a GitHub Release; manual runs leave them as workflow
artefacts.

To cut a release:

```sh
git tag v25.12.2-1
git push origin v25.12.2-1
```

(Tag naming convention is up to you — the workflow only cares that it
starts with `v`.)

## Hardware notes

The fancontrol daemon writes raw values to `fan_file`. The default
config targets `/sys/class/hwmon/hwmon2/pwm1`, which works on the
author's GL-AXT1800 but not most other boards. On a Rock5T (RK3588)
the actual pwm-fan node lives elsewhere — find it with:

```sh
for d in /sys/class/hwmon/hwmon*/; do
    name=$(cat "$d/name" 2>/dev/null)
    [ "$name" = "pwmfan" ] || [ "$name" = "pwm-fan" ] && echo "$d"
done
```

Then `uci set fancontrol.settings.fan_file=...; uci commit fancontrol`.

For example here output on Rock 5T (RK3588)

    /sys/class/hwmon/hwmon11/
edit config like this:

    uci set fancontrol.settings.fan_file='/sys/class/hwmon/hwmon11/pwm1'
    uci commit fancontrol
    /etc/init.d/fancontrol restart

## License

MIT, inherited from upstream `fildunsky/fancontrol`. See
[LICENSE](LICENSE).

This repository contains build-system patches and a CI wrapper. The
fancontrol C source and LuCI app are © their respective authors and
are fetched from upstream at build time — they are not vendored here.
