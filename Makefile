# Frog OS
ASM     = nasm
LD      = ld
QEMU   ?= qemu-system-x86_64
MEM    ?= 128M
SRC     = $(wildcard src/*.asm)
OBJ     = $(patsubst src/%.asm,build/%.o,$(SRC))

USER_C   = $(wildcard user/*.c)
USER_ASM = $(wildcard user/*.asm)
PROGS    = $(patsubst user/%.c,build/rootfs/bin/%,$(USER_C)) \
           $(patsubst user/%.asm,build/rootfs/bin/%,$(USER_ASM)) \
           build/rootfs/bin/ciao-pie build/rootfs/bin/girino
INITRD   = build/initramfs.cpio
# BusyBox statico (vedi README): se c'e', diventa /bin/sh e tutti i comandi Unix
BUSYBOX ?= $(HOME)/tools/busybox/busybox
APPEND  ?=
# Rete: una scheda virtio-net sulla rete "user" di QEMU (Frog = 10.0.2.15,
# gateway 10.0.2.2, DNS 10.0.2.3, uscita verso Internet attraverso il PC).
# La porta 8080 del PC arriva alla 80 di Frog. NET= per farne a meno.
NET     ?= -netdev user,id=n0,hostfwd=tcp::8080-:80 -device virtio-net-pci,netdev=n0
# Audio: scheda AC97 sugli altoparlanti del PC (AUDIO=pipewire/pa/alsa/sdl, scelto da
# tools/audiodev.sh); AUDIO=none per una scheda muta, AUDIO=wav per registrare in build/audio.wav.
AUDIO   ?= $(shell sh tools/audiodev.sh $(QEMU))
SND      = $(if $(filter wav,$(AUDIO)),-audiodev wav$(comma)id=snd0$(comma)path=build/audio.wav,-audiodev $(AUDIO)$(comma)id=snd0) \
           -device AC97,audiodev=snd0
comma   := ,
QFLAGS   = -kernel build/frog.bin -initrd $(INITRD) -m $(MEM) $(if $(APPEND),-append "$(APPEND)") \
           -drive file=$(DISK),if=virtio,format=raw $(NET) $(SND)

DISK     = build/disk.img
ROOTDISK = build/root.img
all: build/frog.bin $(INITRD) $(DISK) $(ROOTDISK)

# Avvio dal disco: vda = sistema (ext2 con BusyBox), vdb = disco dei dati
QFLAGS_DISK = -kernel build/frog.bin -initrd $(INITRD) -m $(MEM) \
           -append "root=/dev/vda $(APPEND)" \
           -drive file=$(ROOTDISK),if=virtio,format=raw \
           -drive file=$(DISK),if=virtio,format=raw $(NET) $(SND)

# Disco di sistema: si crea una volta sola (poi le modifiche restano li');
# "make rootdisk" lo ricrea da capo.
$(ROOTDISK): | $(INITRD)
	sh tools/mkrootdisk.sh $@

rootdisk: $(INITRD)
	sh tools/mkrootdisk.sh $(ROOTDISK)

# Disco di prova: ext2 da 4 MiB (file di disk/ + un file binario) in un
# immagine da 8 MiB; lo spazio oltre il filesystem resta libero per dd/tar.
$(DISK): $(shell find disk -type f) tools/mkdisk.sh
	sh tools/mkdisk.sh $@

build/%.o: src/%.asm $(wildcard src/*.inc) $(wildcard src/*.xkb)
	@mkdir -p build
	$(ASM) -f elf64 -w+all -I src/ $< -o $@

# frog.elf conserva i simboli (per il debug); frog.bin e' l'immagine che si
# avvia: binario piatto caricato a 1 MiB grazie all'header Multiboot.
build/frog.elf: $(OBJ) linker.ld
	$(LD) -n -z max-page-size=0x1000 -T linker.ld -o $@ $(OBJ)

build/frog.bin: build/frog.elf
	objcopy -O binary $< $@

# Programmi utente: normali eseguibili Linux statici
build/rootfs/bin/%: user/%.c
	@mkdir -p $(dir $@)
	gcc -static -O2 -Wno-unused-result -o $@ $< -lm
	strip $@

# la stessa ciao, ma static-pie (ELF ET_DYN): verifica il caricamento rilocato
build/rootfs/bin/ciao-pie: user/ciao.c
	@mkdir -p $(dir $@)
	gcc -static-pie -fPIE -O2 -o $@ $<
	strip $@

build/rootfs/bin/%: user/%.asm $(wildcard user/*.inc)
	@mkdir -p $(dir $@) build/user
	$(ASM) -f elf64 $< -o build/user/$*.o
	$(LD) -o $@ build/user/$*.o

# Girino, il browser: tutto in assembly, senza libreria C (sorgenti in girino/)
GIRINO_SRC = $(wildcard girino/*.asm girino/*.inc girino/*.js)
build/rootfs/bin/girino: $(GIRINO_SRC)
	@mkdir -p $(dir $@) build/girino
	cd girino && for f in gc ustr image jpeg gif webp vp8l svg rt html css layout net http cookie brotli cache prefetch bg media mp3 ogg vorbis vp8 vp9 h264 md5 h264test webm opus silk aac aacsbr aacps mp4 mp4tool ui jsval jslex jsparse jseval jslib jsdom jsbig sha256 sha512 bn pk x509 x25519 chacha gcm tls app loto flac player raganella pu mime imap smtp posta pwin main; do $(ASM) -f elf64 -o ../build/girino/$$f.o $$f.asm || exit 1; done
	$(LD) -o $@ $(addprefix build/girino/,gc.o ustr.o image.o jpeg.o gif.o webp.o vp8l.o svg.o rt.o html.o css.o layout.o net.o http.o cookie.o brotli.o cache.o prefetch.o bg.o media.o mp3.o ogg.o vorbis.o vp8.o vp9.o h264.o md5.o h264test.o webm.o opus.o silk.o aac.o aacsbr.o aacps.o mp4.o mp4tool.o ui.o jsval.o jslex.o jsparse.o jseval.o jslib.o jsdom.o jsbig.o sha256.o sha512.o bn.o pk.o x509.o x25519.o chacha.o gcm.o tls.o app.o loto.o flac.o player.o raganella.o pu.o mime.o imap.o smtp.o posta.o pwin.o main.o)
	strip $@

# Albero dell'initramfs: programmi compilati + file fissi da rootfs/ + link
ROOTFS_FILES = $(shell find rootfs -type f)

$(INITRD): $(PROGS) $(ROOTFS_FILES) tools/mkinitramfs.py
	cp -r rootfs/. build/rootfs/
	ln -sfn ciao build/rootfs/bin/saluta
	ln -sfn stagno build/rootfs/bin/ninfea
	ln -sfn girino build/rootfs/bin/libellula
	ln -sfn stagno build/rootfs/bin/bottega
	ln -sfn girino build/rootfs/bin/loto
	ln -sfn girino build/rootfs/bin/raganella
	if [ -x $(BUSYBOX) ]; then \
	  cp $(BUSYBOX) build/rootfs/bin/busybox; \
	  mkdir -p build/rootfs/sbin; ln -sfn ../bin/busybox build/rootfs/sbin/init; \
	  for a in $$($(BUSYBOX) --list); do \
	    [ -e build/rootfs/bin/$$a ] || ln -sfn busybox build/rootfs/bin/$$a; done; \
	fi
	python3 tools/mkinitramfs.py build/rootfs $@

run: all
	$(QEMU) $(QFLAGS)

run-serial: all
	$(QEMU) $(QFLAGS) -nographic

run-disk: all
	$(QEMU) $(QFLAGS_DISK)

run-disk-serial: all
	$(QEMU) $(QFLAGS_DISK) -nographic

# ---------------------------------------------------------------------------
# Alpine Linux sul kernel Frog (make run-alpine): il minirootfs ufficiale,
# con programmi dinamici (musl), apk e - per prova - alcuni programmi glibc
# presi dal PC con le loro librerie (bash, perl, ls) sotto /opt/host/bin.
ALPINE      = build/alpine.img
HOSTPROGS  ?= bash perl ls
QFLAGS_ALPINE = -kernel build/frog.bin -initrd $(INITRD) -m $(MEM) \
           -append "root=/dev/vda $(APPEND)" \
           -drive file=$(ALPINE),if=virtio,format=raw $(NET) $(SND)

# i thread POSIX, compilati in modo normale (dinamico, glibc)
build/dyn/threads-dyn: user/threads.c
	@mkdir -p build/dyn
	gcc -O2 -pthread -o $@ $<

# un programma Wayland collegato alle vere libwayland-client e libxkbcommon
# del PC (solo se ci sono): prova che il compositore del kernel parla il
# protocollo come se lo aspetta la libreria di tutti
WLLIBS := $(wildcard /usr/lib/x86_64-linux-gnu/libwayland-client.so.0)
WLDYN  := $(if $(WLLIBS),build/dyn/wlpaint)
build/dyn/wlpaint: user-dyn/wlpaint.c
	@mkdir -p build/dyn
	gcc -O2 -o $@ $< -l:libwayland-client.so.0 -l:libxkbcommon.so.0

build/alpine-extra: build/dyn/threads-dyn $(WLDYN) tools/mkapk.py tools/addhost.sh $(shell find pkg -type f)
	rm -rf $@ && mkdir -p $@/root
	python3 tools/mkapk.py frog-saluto 1.0-r0 pkg/frog-saluto $@/root/frog-saluto-1.0-r0.apk \
	    --post-install pkg/frog-saluto.post-install
	sh tools/addhost.sh $@ $(HOSTPROGS)
	sh tools/addhost.sh $@ build/dyn/threads-dyn $(WLDYN)

$(ALPINE): build/alpine-extra build/rootfs/bin/stagno build/rootfs/bin/frogterm build/rootfs/bin/girino tools/mkalpine.sh $(shell find alpine -type f)
	sh tools/mkalpine.sh $@

alpine: $(ALPINE)

run-alpine: build/frog.bin $(INITRD) $(ALPINE)
	$(QEMU) $(QFLAGS_ALPINE)

run-alpine-serial: build/frog.bin $(INITRD) $(ALPINE)
	$(QEMU) $(QFLAGS_ALPINE) -nographic

# La "scrivania" (make run-desktop): Alpine piu' programmi grafici veri presi
# dal PC con le loro librerie: GTK 3 e SDL 2 (se ci sono), oltre al terminale
# frogterm. Con Mesa (per SDL: OpenGL col processore) il disco e' di ~480 MiB;
# MESA=0 lo lascia fuori. KBD=us per la tastiera americana.
DESKTOP     = build/desktop.img
KBD        ?= it
GTKLIB := $(wildcard /usr/lib/x86_64-linux-gnu/libgtk-3.so.0)
SDLLIB := $(wildcard /usr/lib/x86_64-linux-gnu/libSDL2-2.0.so.0)
DESKDYN := $(WLDYN) $(if $(GTKLIB),build/dyn/gtkdemo) $(if $(SDLLIB),build/dyn/sdldemo)
build/dyn/gtkdemo: user-dyn/gtkdemo.c
	@mkdir -p build/dyn
	gcc -O2 -o $@ $< -l:libgtk-3.so.0 -l:libgobject-2.0.so.0 -l:libglib-2.0.so.0
build/dyn/sdldemo: user-dyn/sdldemo.c
	@mkdir -p build/dyn
	gcc -O2 -o $@ $< -l:libSDL2-2.0.so.0

$(DESKTOP): build/alpine-extra $(DESKDYN) $(INITRD) tools/mkdesktop.sh $(shell find alpine -type f)
	sh tools/mkdesktop.sh $@ $(DESKDYN)

desktop: $(DESKTOP)

run-desktop: build/frog.bin $(INITRD) $(DESKTOP)
	$(QEMU) -kernel build/frog.bin -initrd $(INITRD) -m 1G \
	    -append "root=/dev/vda kbd=$(KBD) $(APPEND)" \
	    -drive file=$(DESKTOP),if=virtio,format=raw $(NET) $(SND)

test: all
	python3 tools/test.py

# crittografia e TLS di Girino (sul PC: servono nasm, python3-cryptography, openssl)
test-crypto:
	python3 girino/tests/crypto.py
	python3 girino/tests/pk.py
	python3 girino/tests/inflate.py
	python3 girino/tests/brotli.py

clean:
	rm -rf build

.PHONY: test-crypto all run run-serial run-disk run-disk-serial rootdisk alpine run-alpine run-alpine-serial desktop run-desktop test clean
