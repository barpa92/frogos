# Frog OS
ASM     = nasm
LD      = ld
QEMU   ?= qemu-system-x86_64
SRC     = $(wildcard src/*.asm)
OBJ     = $(patsubst src/%.asm,build/%.o,$(SRC))

all: build/frog.elf

build/%.o: src/%.asm
	@mkdir -p build
	$(ASM) -f elf64 -w+all $< -o $@

# Il kernel e' a 64 bit, ma Multiboot 1 vuole un ELF32: lo "rietichettiamo".
build/frog.elf: $(OBJ) linker.ld
	$(LD) -n -T linker.ld -o build/frog64.elf $(OBJ)
	objcopy -O elf32-i386 build/frog64.elf $@

run: build/frog.elf
	$(QEMU) -kernel $< -m 128M

run-serial: build/frog.elf
	$(QEMU) -kernel $< -m 128M -nographic

clean:
	rm -rf build

.PHONY: all run run-serial clean
