/*
 * Frog OS - linker script
 *
 * Il codice di avvio (.boot*) gira a indirizzi fisici bassi, con paging
 * spento o in identità. Tutto il resto del kernel è collegato nella metà
 * alta, a KERNEL_VMA + indirizzo fisico (come Linux: -2 GiB), così può
 * usare indirizzi a 32 bit con segno (mcmodel=kernel).
 *
 * Il risultato viene convertito in un binario piatto caricato a 1 MiB:
 * l'header Multiboot ("a.out kludge") dice al bootloader dove metterlo.
 */
ENTRY(_start)
KERNEL_VMA = 0xFFFFFFFF80000000;

SECTIONS
{
    . = 1M;

    .boot : {
        *(.multiboot)
        *(.boot.text)
        *(.boot.data)
    }

    . = ALIGN(4096) + KERNEL_VMA;

    .text ALIGN(4096) : AT(ADDR(.text) - KERNEL_VMA) {
        _text_start = .;
        *(.text)
    }
    _rodata_start = ALIGN(4096);
    .rodata ALIGN(4096) : AT(ADDR(.rodata) - KERNEL_VMA) {
        *(.rodata)
    }
    _data_start = ALIGN(4096);
    .data ALIGN(4096) : AT(ADDR(.data) - KERNEL_VMA) {
        *(.data)
    }
    _load_end_phys = . - KERNEL_VMA;

    .bss ALIGN(4096) (NOLOAD) : AT(ADDR(.bss) - KERNEL_VMA) {
        scratch_start = .;      /* buffer di lavoro delle syscall (vedi sleep_disk) */
        *(.scratch)
        scratch_end = .;
        *(.bss)
        *(COMMON)
    }
    . = ALIGN(4096);

    /* Tabelle delle pagine e stack di avvio: dopo la .bss, cosi' non occupano
       spazio nel file (il bootloader azzera tutto fino a _bss_end_phys). */
    _boot_bss_phys = . - KERNEL_VMA;
    .boot.bss _boot_bss_phys (NOLOAD) : AT(_boot_bss_phys) {
        *(.boot.bss)
    }
    _bss_end_phys = ALIGN(_boot_bss_phys + SIZEOF(.boot.bss), 4096);
    _kernel_end = _bss_end_phys + KERNEL_VMA;  /* virtuale: qui inizia la bitmap */

    /DISCARD/ : { *(.note*) *(.comment) }
}
