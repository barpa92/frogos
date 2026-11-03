#!/bin/sh
# Disco di sistema per "make run-disk": lo stesso albero dell'initramfs
# (BusyBox, /etc, i programmi di prova) in un ext2 da 32 MiB a blocchi da
# 1 KiB, con /dev, /proc, /tmp e /mnt vuoti: sono i punti di montaggio (i
# primi tre restano in RAM, come devtmpfs, proc e tmpfs su Linux).
set -e
out=$1
root=build/rootdisk
rm -rf "$root" && mkdir -p "$root" && cp -a build/rootfs/. "$root"/
mkdir -p "$root/dev" "$root/proc" "$root/tmp" "$root/mnt" "$root/root"
chmod 1777 "$root/tmp"
cat > "$root/etc/fstab" <<'FSTAB'
# /etc/fstab del disco di sistema: la radice e' /dev/vda, i dati su /dev/vdb
/dev/vda    /       ext2    defaults    0 1
/dev/vdb    /mnt    ext2    defaults    0 2
FSTAB
rm -f "$out"
mke2fs -q -t ext2 -b 1024 -L frogroot -d "$root" "$out" 32768
