; simboli di image.asm che la prova di inflate non usa
global fetch, palloc, gif_decode, bmp_decode, ico_decode, anim_reset, webp_decode, svg_decode
section .text
fetch:
palloc:
gif_decode:
bmp_decode:
ico_decode:
webp_decode:
svg_decode:
    xor eax, eax
anim_reset:
    ret

; niente serventi: img_get resta sincrona
global bg_add
section .text
bg_add:
    mov eax, -1
    ret
