@echo off
rem Avvia FrogOS in QEMU (Windows). Doppio clic, oppure da cmd: avvia-frog.bat
rem Audio: AUDIO=dsound (predefinito, altoparlanti di Windows), none (scheda muta), sdl, wav
cd /d "%~dp0"
set QEMU=qemu-system-x86_64.exe
if exist "C:\Program Files\qemu\qemu-system-x86_64.exe" set QEMU="C:\Program Files\qemu\qemu-system-x86_64.exe"
if "%AUDIO%"=="" set AUDIO=dsound
set SND=-audiodev %AUDIO%,id=snd0
if "%AUDIO%"=="wav" set SND=-audiodev wav,id=snd0,path=audio.wav
%QEMU% -m 512M -kernel frog.bin -initrd initramfs.cpio -append "kbd=it" ^
  -drive file=dati.img,if=virtio,format=raw ^
  -netdev user,id=n0,hostfwd=tcp::8080-:80 -device virtio-net-pci,netdev=n0 ^
  %SND% -device AC97,audiodev=snd0 %*
if errorlevel 1 pause
