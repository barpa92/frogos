#!/bin/sh
# Avvia FrogOS in QEMU (Linux e macOS). Uso: ./avvia-frog.sh   (opzioni: vedi LEGGIMI.txt)
cd "$(dirname "$0")"
QEMU=${QEMU:-qemu-system-x86_64}
MEM=${MEM:-512M}
KBD=${KBD:-it}
ACC=""
if [ "${FROG_KVM:-0}" = 1 ] && [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host"; fi
# Audio: scheda AC97 collegata agli altoparlanti del PC. AUDIO=auto (predefinito) sceglie
# pipewire, poi pulseaudio (pa), alsa, sdl (coreaudio su macOS); AUDIO=none: scheda muta;
# AUDIO=wav: registra in audio.wav; oppure un altro nome di -audiodev di QEMU (pa, alsa, sdl...).
AUDIO=${AUDIO:-auto}
if [ "$AUDIO" = auto ]; then
  DRV=$("$QEMU" -audiodev help 2>/dev/null)
  has() { printf '%s\n' "$DRV" | grep -qx "$1"; }
  RT=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
  AUDIO=none
  if [ "$(uname)" = Darwin ]; then has coreaudio && AUDIO=coreaudio
  elif has pipewire && [ -S "$RT/pipewire-0" ]; then AUDIO=pipewire
  elif has pa && [ -S "$RT/pulse/native" ]; then AUDIO=pa
  elif has alsa && [ -d /dev/snd ]; then AUDIO=alsa
  elif has sdl; then AUDIO=sdl
  fi
fi
case "$AUDIO" in
  wav) SND="-audiodev wav,id=snd0,path=audio.wav" ;;
  *) SND="-audiodev $AUDIO,id=snd0" ;;
esac
# Rete "user" di QEMU: FrogOS = 10.0.2.15, gateway 10.0.2.2, DNS 10.0.2.3, Internet attraverso il PC.
# La porta 8080 del PC arriva alla porta 80 di FrogOS.
exec "$QEMU" $ACC -m "$MEM" \
  -kernel frog.bin -initrd initramfs.cpio -append "kbd=$KBD" \
  -drive file=dati.img,if=virtio,format=raw \
  -netdev user,id=n0,hostfwd=tcp::8080-:80 -device virtio-net-pci,netdev=n0 \
  $SND -device AC97,audiodev=snd0 \
  "$@"
