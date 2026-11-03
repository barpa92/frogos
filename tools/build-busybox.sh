#!/bin/sh
# Scarica e compila BusyBox 1.36.1 statico (glibc), come lo usa Frog OS.
# Risultato: ~/tools/busybox/busybox (il Makefile lo cerca li', o in BUSYBOX=...)
set -e
mkdir -p "$HOME/tools" && cd "$HOME/tools"
[ -d busybox ] || git clone --depth 1 --branch 1_36_1 https://github.com/mirror/busybox busybox
cd busybox
make defconfig >/dev/null
sed -i 's/^# CONFIG_STATIC is not set/CONFIG_STATIC=y/; s/^CONFIG_TC=y/# CONFIG_TC is not set/' .config
make -j"$(nproc)"
ls -l busybox
