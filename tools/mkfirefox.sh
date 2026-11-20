#!/bin/sh
# Disco per Firefox (make firefox): Alpine minirootfs + i file di avvio di
# Frog + /root/firefox.sh, ext2 da 3 GiB (file sparso). Firefox si installa
# poi da dentro Frog, dai repository ufficiali:
#   apk update && apk add firefox font-dejavu alsa-plugins   (~700 MiB, ~10 min con KVM)
#   sh /root/firefox.sh https://example.com &
# Serve molta memoria: -m 3G.
set -e
out=$1
dl=build/alpine-dl
root=build/firefox-root
if ! ls $dl/x86_64/alpine-minirootfs-*.tar.gz >/dev/null 2>&1; then
    rm -rf $dl
    git clone -q --depth 1 -b ${ALPINE_BRANCH:-v3.22} https://github.com/alpinelinux/docker-alpine $dl
fi
rm -rf "$root" && mkdir -p "$root"
tar -xzf $dl/x86_64/alpine-minirootfs-*.tar.gz -C "$root"
cp -a alpine/. alpine-firefox/. "$root"/
mkdir -p "$root/usr/local/bin"
for p in frogterm kbd girino stagno; do cp build/rootfs/bin/$p "$root/usr/local/bin/"; done
ln -sf stagno "$root/usr/local/bin/ninfea"
ln -sf stagno "$root/usr/local/bin/bottega"  # i programmi di Alpine da installare
rm -f "$out"
mke2fs -q -t ext2 -b 4096 -L firefox -d "$root" "$out" ${FIREFOX_DISK:-3G}
