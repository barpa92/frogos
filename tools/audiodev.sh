#!/bin/sh
# Stampa il nome dell'-audiodev di QEMU con cui FrogOS suona sugli altoparlanti del PC:
# pipewire, poi pa (PulseAudio), alsa, sdl (coreaudio su macOS); none se non c'e' niente.
# Uso: sh tools/audiodev.sh [qemu-system-x86_64]
QEMU=${1:-${QEMU:-qemu-system-x86_64}}
DRV=$("$QEMU" -audiodev help 2>/dev/null)
has() { printf '%s\n' "$DRV" | grep -qx "$1"; }
RT=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
if [ "$(uname)" = Darwin ]; then has coreaudio && { echo coreaudio; exit; }
elif has pipewire && [ -S "$RT/pipewire-0" ]; then echo pipewire; exit
elif has pa && [ -S "$RT/pulse/native" ]; then echo pa; exit
elif has alsa && [ -d /dev/snd ]; then echo alsa; exit
elif has sdl; then echo sdl; exit
fi
echo none
