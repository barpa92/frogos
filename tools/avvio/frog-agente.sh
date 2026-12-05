#!/bin/sh
# Avvia FrogOS in QEMU in modo che un agente (o uno script) possa usarlo dal terminale:
#   - la finestra resta visibile (DISPLAY=none per farne a meno)
#   - la console seriale di FrogOS e' sul socket ./run/serial.sock  (comandi: python3 frog.py cmd "...")
#   - il monitor di QEMU e' su ./run/monitor.sock                    (schermate: python3 frog.py shot file.png)
cd "$(dirname "$0")"
QEMU=${QEMU:-qemu-system-x86_64}
MEM=${MEM:-512M}
KBD=${KBD:-it}
DISPLAY_OPT=""
[ "${DISPLAY_MODE:-}" = none ] && DISPLAY_OPT="-display none"
NET=${NET:--netdev user,id=n0,hostfwd=tcp::8080-:80 -device virtio-net-pci,netdev=n0}
ACC=""
# audio: AUDIO=auto (predefinito: altoparlanti del PC con pipewire, pa, alsa o sdl), none (scheda muta),
# wav (registra in run/audio.wav), oppure un nome di -audiodev di QEMU (pipewire, pa, alsa, sdl...)
AUDIO=${AUDIO:-auto}
if [ "$AUDIO" = auto ]; then
  DRV=$("$QEMU" -audiodev help 2>/dev/null)
  has() { printf '%s\n' "$DRV" | grep -qx "$1"; }
  RT=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
  AUDIO=none
  if has pipewire && [ -S "$RT/pipewire-0" ]; then AUDIO=pipewire
  elif has pa && [ -S "$RT/pulse/native" ]; then AUDIO=pa
  elif has alsa && [ -d /dev/snd ]; then AUDIO=alsa
  elif has sdl; then AUDIO=sdl
  fi
fi
case "$AUDIO" in
  wav) SND="-audiodev wav,id=snd0,path=run/audio.wav" ;;
  *) SND="-audiodev $AUDIO,id=snd0" ;;
esac
SND="$SND -device AC97,audiodev=snd0"
if [ "${FROG_KVM:-0}" = 1 ] && [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host"; fi
mkdir -p run
rm -f run/serial.sock run/monitor.sock
"$QEMU" $ACC -m "$MEM" $DISPLAY_OPT \
  -kernel frog.bin -initrd initramfs.cpio -append "kbd=$KBD ${APPEND:-}" \
  -drive file=dati.img,if=virtio,format=raw $NET $SND \
  -serial unix:run/serial.sock,server,nowait \
  -monitor unix:run/monitor.sock,server,nowait \
  -no-reboot > run/qemu.log 2>&1 &
echo $! > run/qemu.pid
for i in $(seq 1 50); do [ -S run/serial.sock ] && break; sleep 0.1; done
[ -S run/serial.sock ] || { echo "QEMU non e' partito: vedi run/qemu.log"; cat run/qemu.log; exit 1; }
echo "FrogOS avviato (pid $(cat run/qemu.pid)). Prova: python3 frog.py cmd 'uname -a'"
