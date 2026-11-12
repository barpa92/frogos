#!/bin/sh
# Disco "scrivania" (make run-desktop): Alpine piu' i programmi grafici di
# prova collegati alle librerie vere del PC (GTK 3, SDL 2, libwayland) e i
# dati di cui quelle librerie hanno bisogno (font, schemi, icone). ext2.
#   mkdesktop.sh IMMAGINE programma...
set -e
out=$1; shift
dl=build/alpine-dl
root=build/desktop-root
rm -rf "$root" && mkdir -p "$root"
tar -xzf $dl/x86_64/alpine-minirootfs-*.tar.gz -C "$root"
cp -a alpine/. "$root"/
[ -d build/alpine-extra ] && cp -a build/alpine-extra/. "$root"/
[ -d desktop ] && cp -a desktop/. "$root"/
sh tools/addhost.sh "$root" "$@"
L=/usr/lib/x86_64-linux-gnu
copy() {                        # file o cartelle, agli stessi percorsi, seguendo i link
    for f in "$@"; do
        [ -e "$f" ] || continue
        mkdir -p "$root$(dirname "$f")"
        cp -rL "$f" "$root$(dirname "$f")/" 2>/dev/null || true
    done
}
copy /usr/share/fonts/truetype/dejavu /etc/fonts /usr/share/fontconfig \
     /usr/share/glib-2.0/schemas/gschemas.compiled /usr/share/mime/mime.cache \
     /usr/share/mime/globs2 /usr/share/mime/magic /usr/share/mime/aliases /usr/share/mime/subclasses \
     /usr/share/icons/Adwaita/index.theme /usr/share/icons/Adwaita/symbolic \
     /usr/share/icons/Adwaita/scalable /usr/share/icons/Adwaita/cursors \
     /usr/share/icons/hicolor/index.theme /usr/share/icons/default \
     $L/gdk-pixbuf-2.0 $L/gtk-3.0/3.0.0/immodules.cache \
     /usr/share/X11/xkb /usr/share/X11/locale/locale.dir /usr/share/X11/locale/compose.dir \
     /usr/share/X11/locale/en_US.UTF-8 /usr/share/X11/locale/C /usr/share/libdrm
# le librerie caricate a richiesta (dlopen) non compaiono in ldd
for so in $L/gdk-pixbuf-2.0/*/loaders/*.so $L/libdecor-0.so.0 $L/libwayland-cursor.so.0 \
          $L/libwayland-egl.so.1 $L/libxkbcommon.so.0 $L/libdecor/plugins-1/*.so; do
    [ -e "$so" ] || continue
    mkdir -p "$root$(dirname "$so")"; cp -L "$so" "$root$so"
    ldd "$so" 2>/dev/null | grep -o '/[^ ]*' | while read -r lib; do
        [ -e "$root$lib" ] && continue
        mkdir -p "$root$(dirname "$lib")"; cp -L "$lib" "$root$lib"
    done
done
mkdir -p "$root/var/cache/fontconfig" "$root/root/.cache" "$root/dev/shm"
rm -f "$out"
mke2fs -q -t ext2 -b 4096 -L scrivania -d "$root" "$out" 320M
