; =============================================================================
;  Girino - vorbis.asm: decodificatore Vorbis (da fare)
; =============================================================================
bits 64
default rel
section .data
global vorbis_ok
vorbis_ok:  db 0
section .text
global vorbis_start, vorbis_packet
vorbis_start:
    mov eax, 1
    ret
vorbis_packet:
    xor eax, eax
    ret
