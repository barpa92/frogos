# Frog OS
ASM     = nasm
LD      = ld
QEMU   ?= qemu-system-x86_64
MEM    ?= 128M
SRC     = $(wildcard src/*.asm)
OBJ     = $(patsubst src/%.asm,build/%.o,$(SRC))

all: build/frog.bin

build/%.o: src/%.asm
	@mkdir -p build
	$(ASM) -f elf64 -w+all $< -o $@

# frog.elf conserva i simboli (per il debug); frog.bin e' l'immagine che si
# avvia: binario piatto caricato a 1 MiB grazie all'header Multiboot.
build/frog.elf: $(OBJ) linker.ld
	$(LD) -n -z max-page-size=0x1000 -T linker.ld -o $@ $(OBJ)

build/frog.bin: build/frog.elf
	objcopy -O binary $< $@

run: build/frog.bin
	$(QEMU) -kernel $< -m $(MEM)

run-serial: build/frog.bin
	$(QEMU) -kernel $< -m $(MEM) -nographic

test: build/frog.bin
	python3 tools/test.py

clean:
	rm -rf build

.PHONY: all run run-serial test clean
