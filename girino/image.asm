; =============================================================================
;  Girino - image.asm: inflate (zlib), decodificatore PNG, cache delle immagini
;    img_decode(rdi=dati, rsi=lunghezza) -> rax = pixel (dword 0xAARRGGBB, mmap), edx = larghezza, ecx = altezza
;                                           rax = 0 se il formato non e' supportato o i dati sono guasti
; =============================================================================
bits 64
; un codice di Huffman: count[16] (word) | symbol[288] (word) | tabella rapida a 10 bit (dword: simbolo | lunghezza << 16)
HFAST       equ 608
HCODE_SZ    equ HFAST + 4096
%include "g.inc"

global img_decode, inflate, img_free, img_alloc, img_get, img_reset, png_decode, img_data, data_decode
extern gif_decode, bmp_decode, ico_decode, anim_reset, webp_decode, svg_decode
extern fetch, palloc
extern jpeg_decode

MAXPIX      equ 16 * 1024 * 1024    ; pixel al massimo

section .rodata
align 16
lbase:  dw 3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258
lext:   db 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0
dbase:  dw 1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577
dext:   db 0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
clord:  db 16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
png_sig: db 0x89, "PNG", 13, 10, 26, 10
adam_x0: db 0,4,0,2,0,1,0
adam_y0: db 0,0,4,0,2,0,1
adam_dx: db 8,8,4,4,2,2,1
adam_dy: db 8,8,8,4,4,2,2

section .bss
align 16
in_p:       resq 1
in_end:     resq 1
bitbuf:     resq 1
bitcnt:     resd 1
inf_err:    resd 1
out_base:   resq 1
out_p:      resq 1
out_end:    resq 1
h_len:      resb HCODE_SZ
h_dist:     resb HCODE_SZ
h_cl:       resb HCODE_SZ
h_flen:     resb HCODE_SZ
h_fdist:    resb HCODE_SZ
fixed_ok:   resd 1
lens:       resb 416

section .text


; ---------------------------------------------------------------------------
; getbits: ecx = n (0..16) -> eax. tiene tutti gli altri registri
getbits:
    push rdx
    push rsi
    mov esi, ecx
.f:
    mov eax, [bitcnt]
    cmp eax, esi
    jae .h
    mov rdx, [in_p]
    cmp rdx, [in_end]
    jae .eof
    movzx edx, byte [rdx]
    inc qword [in_p]
    mov ecx, eax
    shl rdx, cl
    or [bitbuf], rdx
    add dword [bitcnt], 8
    jmp .f
.eof:
    mov dword [inf_err], 1
    add dword [bitcnt], 8
    jmp .f
.h:
    mov ecx, esi
    mov rax, [bitbuf]
    mov edx, 1
    shl rdx, cl
    dec rdx
    and rax, rdx
    shr qword [bitbuf], cl
    sub [bitcnt], ecx
    pop rsi
    pop rdx
    ret

; construct: rdi = codice (count[16] word, symbol[288] word), rsi = lunghezze (byte), edx = n
construct:
    push rbx
    push r12
    sub rsp, 32
    xor eax, eax
    mov ecx, 16
.z:
    mov [rdi + rcx * 2 - 2], ax
    loop .z
    xor ecx, ecx
.c1:
    cmp ecx, edx
    jae .c2
    movzx eax, byte [rsi + rcx]
    inc word [rdi + rax * 2]
    inc ecx
    jmp .c1
.c2:
    mov word [rsp + 2], 0       ; offs[1] = 0
    mov ecx, 1
.o1:
    cmp ecx, 15
    jae .o2
    movzx eax, word [rsp + rcx * 2]
    add ax, [rdi + rcx * 2]
    mov [rsp + rcx * 2 + 2], ax
    inc ecx
    jmp .o1
.o2:
    xor ecx, ecx
.s1:
    cmp ecx, edx
    jae .sd
    movzx eax, byte [rsi + rcx]
    test eax, eax
    jz .s2
    movzx ebx, word [rsp + rax * 2]
    inc word [rsp + rax * 2]
    mov [rdi + 32 + rbx * 2], cx
.s2:
    inc ecx
    jmp .s1
.sd:                            ; tabella rapida: i codici fino a 10 bit, gia' rovesciati (deflate legge dal bit basso)
    push rdi
    lea rdi, [rdi + HFAST]
    xor eax, eax
    mov ecx, 1024
    rep stosd
    pop rdi
    xor r8d, r8d                ; codice canonico
    xor r9d, r9d                ; indice in symbol[]
    mov r10d, 1                 ; lunghezza
.fl:
    movzx r11d, word [rdi + r10 * 2]    ; quanti codici di questa lunghezza
.fc:
    test r11d, r11d
    jz .fn
    mov eax, 1
    mov ecx, r10d
    shl eax, cl
    cmp r8d, eax                ; codice fuori misura (lunghezze sovrabbondanti): niente voce
    jae .fs
    xor ebx, ebx                ; rovescia r10 bit del codice
    mov eax, r8d
    mov ecx, r10d
.rv:
    shr eax, 1
    rcl ebx, 1
    loop .rv
    movzx eax, word [rdi + 32 + r9 * 2]
    mov ecx, r10d
    shl ecx, 16
    or eax, ecx                 ; voce
    mov ecx, r10d
    mov r12d, 1
    shl r12d, cl                ; passo
.ff:
    cmp ebx, 1024
    jae .fs
    mov [rdi + HFAST + rbx * 4], eax
    add ebx, r12d
    jmp .ff
.fs:
    inc r8d
    inc r9d
    dec r11d
    jmp .fc
.fn:
    add r8d, r8d
    inc r10d
    cmp r10d, 10
    jbe .fl
    add rsp, 32
    pop r12
    pop rbx
    ret

; decode: rdi = codice -> eax = simbolo (o -1)
decode:
    push rbx
    push rcx
    push rdx
    push rsi
    push r8
    mov eax, [bitcnt]           ; via rapida: almeno 10 bit nel serbatoio, poi una sola occhiata alla tabella
.rf:
    cmp eax, 10
    jae .fast
    mov rdx, [in_p]
    cmp rdx, [in_end]
    jae .slow
    movzx edx, byte [rdx]
    inc qword [in_p]
    mov ecx, eax
    shl rdx, cl
    or [bitbuf], rdx
    add eax, 8
    mov [bitcnt], eax
    jmp .rf
.fast:
    mov rdx, [bitbuf]
    mov ecx, edx
    and ecx, 1023
    mov eax, [rdi + HFAST + rcx * 4]
    test eax, eax
    jz .slow
    mov ecx, eax
    shr ecx, 16
    shr rdx, cl
    mov [bitbuf], rdx
    sub [bitcnt], ecx
    and eax, 0xFFFF
    jmp .r
.slow:
    xor ebx, ebx                ; code
    xor esi, esi                ; first
    xor edx, edx                ; index
    mov r8d, 1
.l:
    mov ecx, 1
    call getbits
    or ebx, eax
    movzx ecx, word [rdi + r8 * 2]
    mov eax, ebx
    sub eax, ecx
    cmp eax, esi
    jl .got
    add edx, ecx
    add esi, ecx
    add esi, esi
    add ebx, ebx
    inc r8d
    cmp r8d, 15
    jbe .l
    mov eax, -1
    jmp .r
.got:
    sub ebx, esi
    add ebx, edx
    movzx eax, word [rdi + 32 + rbx * 2]
.r:
    pop r8
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    ret

; inflate: rdi = destinazione, rsi = sorgente (dati deflate), rdx = lunghezza, rcx = capienza -> rax = byte scritti, -1 se errore
inflate:
    push rbx
    push rbp
    push r12
    push r13
    mov [out_base], rdi
    mov [out_p], rdi
    add rcx, rdi
    mov [out_end], rcx
    mov [in_p], rsi
    add rdx, rsi
    mov [in_end], rdx
    mov qword [bitbuf], 0
    mov dword [bitcnt], 0
    mov dword [inf_err], 0
.block:
    mov ecx, 1
    call getbits
    mov r12d, eax
    mov ecx, 2
    call getbits
    test eax, eax
    jz .stored
    cmp eax, 1
    je .fixed
    cmp eax, 2
    je .dyn
    jmp .bad
.stored:                        ; i byte interi gia' nel serbatoio (letti in anticipo da decode) tornano all'ingresso
    mov eax, [bitcnt]
    shr eax, 3
    sub [in_p], rax
    mov dword [bitcnt], 0
    mov qword [bitbuf], 0
    mov rdx, [in_p]
    lea rax, [rdx + 4]
    cmp rax, [in_end]
    ja .bad
    movzx ecx, word [rdx]
    movzx eax, word [rdx + 2]
    xor eax, 0xFFFF
    cmp eax, ecx
    jne .bad
    add rdx, 4
    lea rax, [rdx + rcx]
    cmp rax, [in_end]
    ja .bad
    mov rax, [out_p]
    add rax, rcx
    cmp rax, [out_end]
    ja .bad
    mov rsi, rdx
    mov rdi, [out_p]
    rep movsb
    mov [out_p], rdi
    mov [in_p], rsi
    jmp .next
.fixed:
    cmp dword [fixed_ok], 0
    jne .fx
    lea rdi, [lens]
    mov ecx, 144
    mov al, 8
    rep stosb
    mov ecx, 112
    mov al, 9
    rep stosb
    mov ecx, 24
    mov al, 7
    rep stosb
    mov ecx, 8
    mov al, 8
    rep stosb
    lea rdi, [h_flen]
    lea rsi, [lens]
    mov edx, 288
    call construct
    lea rdi, [lens]
    mov ecx, 30
    mov al, 5
    rep stosb
    lea rdi, [h_fdist]
    lea rsi, [lens]
    mov edx, 30
    call construct
    mov dword [fixed_ok], 1
.fx:
    lea rbx, [h_flen]
    lea rbp, [h_fdist]
    jmp .codes
.dyn:
    mov ecx, 5
    call getbits
    lea r13d, [rax + 257]       ; nlen
    mov ecx, 5
    call getbits
    lea ebx, [rax + 1]          ; ndist
    mov ecx, 4
    call getbits
    lea ebp, [rax + 4]          ; ncode
    cmp r13d, 286
    ja .bad
    cmp ebx, 30
    ja .bad
    lea rdi, [lens]
    xor eax, eax
    mov ecx, 19
    rep stosb
    xor r8d, r8d
.d1:
    cmp r8d, ebp
    jae .d2
    mov ecx, 3
    call getbits
    movzx ecx, byte [clord + r8]
    mov [lens + rcx], al
    inc r8d
    jmp .d1
.d2:
    lea rdi, [h_cl]
    lea rsi, [lens]
    mov edx, 19
    call construct
    push rbx
    lea ebx, [r13 + rbx]        ; totale
    xor ebp, ebp                ; indice
    lea rdi, [lens + 32]
    xor eax, eax
    mov ecx, 320
    rep stosb
.d3:
    cmp ebp, ebx
    jae .d9
    lea rdi, [h_cl]
    call decode
    test eax, eax
    js .bad2
    cmp eax, 16
    jae .d4
    mov [lens + 32 + rbp], al
    inc ebp
    jmp .d3
.d4:
    je .d5
    cmp eax, 17
    je .d6
    mov ecx, 7
    call getbits
    lea r8d, [rax + 11]
    xor r9d, r9d
    jmp .d7
.d5:
    test ebp, ebp
    jz .bad2
    mov ecx, 2
    call getbits
    lea r8d, [rax + 3]
    movzx r9d, byte [lens + 32 + rbp - 1]
    jmp .d7
.d6:
    mov ecx, 3
    call getbits
    lea r8d, [rax + 3]
    xor r9d, r9d
.d7:
    lea eax, [rbp + r8]
    cmp eax, ebx
    ja .bad2
.d8:
    mov [lens + 32 + rbp], r9b
    inc ebp
    dec r8d
    jnz .d8
    jmp .d3
.d9:
    pop rbx                     ; ndist
    lea rdi, [h_len]
    lea rsi, [lens + 32]
    mov edx, r13d
    call construct
    lea rdi, [h_dist]
    mov edx, ebx
    lea rsi, [lens + 32 + r13]
    call construct
    lea rbx, [h_len]
    lea rbp, [h_dist]
    jmp .codes
.bad2:
    pop rbx
    jmp .bad
.codes:
    mov rdi, rbx
    call decode
    test eax, eax
    js .bad
    cmp eax, 256
    jb .lit
    je .next
    sub eax, 257
    cmp eax, 29
    jae .bad
    movzx ecx, byte [lext + rax]
    movzx r13d, word [lbase + rax * 2]
    call getbits
    add r13d, eax               ; lunghezza
    mov rdi, rbp
    call decode
    cmp eax, 30
    jae .bad
    movzx ecx, byte [dext + rax]
    movzx r8d, word [dbase + rax * 2]
    call getbits
    add r8d, eax                ; distanza
    mov rdi, [out_p]
    mov rsi, rdi
    sub rsi, r8
    cmp rsi, [out_base]
    jb .bad
    lea rax, [rdi + r13]
    cmp rax, [out_end]
    ja .bad
.cp:
    mov al, [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    dec r13d
    jnz .cp
    mov [out_p], rdi
    jmp .codes
.lit:
    mov rdi, [out_p]
    cmp rdi, [out_end]
    jae .bad
    mov [rdi], al
    inc qword [out_p]
    jmp .codes
.next:
    cmp dword [inf_err], 0
    jne .bad
    test r12d, r12d
    jz .block
    mov rax, [out_p]
    sub rax, [out_base]
    jmp .out
.bad:
    mov rax, -1
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------------------
; mmap anonimo: rdi = byte -> rax (0 se fallisce)
img_alloc:
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    mov rsi, rdi
    add rsi, 4095
    and rsi, -4096
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .ok
    xor eax, eax
.ok:
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    ret

; img_free: rdi = pixel, rsi = larghezza*altezza
img_free:
    test rdi, rdi
    jz .r
    lea rsi, [rsi * 4 + 4095]
    and rsi, -4096
    SYS 11
.r:
    ret

; img_decode
img_decode:
    cmp rsi, 4
    jb .no
    cmp dword [rdi], 0x474E5089
    je png_decode
    cmp word [rdi], 0xD8FF
    je jpeg_decode
    cmp dword [rdi], 0x38464947     ; GIF8
    je gif_decode
    cmp word [rdi], 0x4D42          ; BM
    je bmp_decode
    cmp dword [rdi], 0x00010000     ; ICO
    je ico_decode
    cmp dword [rdi], 'RIFF'         ; WebP
    je webp_decode
    xor eax, eax                    ; testo che comincia con '<' (anche dopo spazi o BOM): SVG?
.sv:
    cmp rax, rsi
    jae .no
    cmp rax, 64
    jae .no
    movzx ecx, byte [rdi + rax]
    inc rax
    cmp ecx, ' '
    jbe .sv
    cmp ecx, 0xEF
    je .sv
    cmp ecx, 0xBB
    je .sv
    cmp ecx, 0xBF
    je .sv
    cmp ecx, '<'
    je svg_decode
.no:
    xor eax, eax
    ret

; ---------------------------------------------------------------------------
section .bss
p_w:        resd 1
p_h:        resd 1
p_depth:    resd 1
p_ctype:    resd 1
p_inter:    resd 1
p_chan:     resd 1
p_bpp:      resd 1
p_rb:       resd 1
p_pal:      resb 768
p_trns:     resb 256
p_idat:     resq 1              ; buffer dei dati compressi
p_idatn:    resq 1
p_raw:      resq 1              ; dati decompressi
p_rawsz:    resq 1
p_out:      resq 1
p_src:      resq 1
p_zero:     resq 1
p_first:    resd 1
p_zsz:      resq 1
p_srcend:   resq 1

section .text

; png_sample: rsi = riga, ecx = indice campione -> eax (16 bit: byte alto)
png_sample:
    mov eax, [p_depth]
    cmp eax, 8
    je .b8
    ja .b16
    push rcx
    push rdx
    imul ecx, eax               ; bit
    mov edx, ecx
    shr ecx, 3
    movzx ecx, byte [rsi + rcx]
    and edx, 7
    neg edx
    lea edx, [rdx + 8]
    sub edx, eax                ; shift = 8 - d - (bit & 7)
    xchg ecx, edx
    shr edx, cl
    mov ecx, 1
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    dec eax
    and eax, edx
    pop rdx
    pop rcx
    ret
.b8:
    movzx eax, byte [rsi + rcx]
    ret
.b16:
    movzx eax, byte [rsi + rcx * 2]
    ret

; png_row: converte una riga: rsi = riga filtrata (senza byte di filtro), rdi = destinazione (dword), ecx = numero di pixel, r8d = passo in byte della destinazione
png_row:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, ecx               ; pixel
    xor r13d, r13d              ; x
    mov r14, rdi
.px:
    cmp r13d, r12d
    jae .done
    mov eax, [p_ctype]
    mov r15d, r13d
    imul r15d, [p_chan]         ; indice del primo campione
    cmp eax, 3
    je .pal
    cmp eax, 2
    je .rgb
    cmp eax, 6
    je .rgba
    ; grigio (0) o grigio + alfa (4)
    mov ecx, r15d
    call png_sample
    mov ebx, eax
    cmp dword [p_depth], 8
    jae .g1
    mov ecx, [p_depth]
    mov edx, 1
    shl edx, cl
    dec edx
    imul ebx, ebx, 255
    mov eax, ebx
    xor edx, edx
    mov ecx, [p_depth]
    mov ebx, 1
    shl ebx, cl
    dec ebx
    div ebx
    mov ebx, eax
.g1:
    mov r9d, 255
    cmp dword [p_ctype], 4
    jne .g2
    lea ecx, [r15 + 1]
    call png_sample
    mov r9d, eax
.g2:
    mov eax, ebx
    mov edx, ebx
    jmp .mk
.pal:
    mov ecx, r15d
    call png_sample
    movzx r9d, byte [p_trns + rax]
    lea eax, [rax * 2 + rax]
    movzx edx, byte [p_pal + rax + 2]
    movzx ebx, byte [p_pal + rax + 1]
    movzx eax, byte [p_pal + rax]
    ; eax = r, ebx = g, edx = b
    jmp .mk3
.rgb:
    mov r9d, 255
.rgba:
    mov ecx, r15d
    call png_sample
    mov ebx, eax                ; r
    lea ecx, [r15 + 1]
    call png_sample
    mov edx, eax                ; g
    push rdx
    lea ecx, [r15 + 2]
    call png_sample
    mov r10d, eax               ; b
    pop rdx
    cmp dword [p_ctype], 6
    jne .rgb2
    lea ecx, [r15 + 3]
    call png_sample
    mov r9d, eax
.rgb2:
    mov eax, ebx                ; r
    mov ebx, edx                ; g
    mov edx, r10d               ; b
    jmp .mk3
.mk:                            ; grigio: eax = edx = valore -> r=g=b
    mov ebx, eax
.mk3:                           ; eax = r, ebx = g, edx = b, r9d = a
    shl r9d, 24
    shl eax, 16
    shl ebx, 8
    or eax, r9d
    or eax, ebx
    or eax, edx
    mov [r14], eax
    movsxd rax, r8d
    add r14, rax
    inc r13d
    jmp .px
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; png_unfilter: rdi = inizio dei dati (preceduto da una riga di zeri), ecx = righe, rb = byte per riga; filtra sul posto
; in: rdi = prima riga (byte di filtro), ecx = righe, [p_rb]
png_unfilter:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, ecx
    mov r13d, [p_rb]
    mov r14d, [p_bpp]
    mov rbp, rdi
    mov [p_first], ecx
.row:
    test r12d, r12d
    jz .ok
    movzx eax, byte [rbp]       ; filtro
    lea rsi, [rbp + 1]          ; riga
    mov rdi, rbp
    mov edx, r13d
    inc edx
    sub rdi, rdx
    inc rdi                     ; riga precedente (dopo il suo byte di filtro)
    cmp r12d, [p_first]
    jne .hasprev
    mov rdi, [p_zero]
.hasprev:
    xor ecx, ecx
    cmp eax, 4
    ja .bad
.byte:
    cmp ecx, r13d
    jae .nextrow
    movzx edx, byte [rsi + rcx]
    xor r8d, r8d                ; a
    xor r10d, r10d              ; c
    cmp ecx, r14d
    jb .nb
    mov ebx, ecx
    sub ebx, r14d
    movzx r8d, byte [rsi + rbx]
    movzx r10d, byte [rdi + rbx]
.nb:
    movzx r9d, byte [rdi + rcx] ; b
    cmp eax, 1
    jb .store
    je .sub
    cmp eax, 3
    jb .up
    je .avg
    ; Paeth
    lea ebx, [r8 + r9]
    sub ebx, r10d               ; p
    mov r11d, ebx
    sub r11d, r8d
    jns .pa1
    neg r11d
.pa1:                           ; pa
    mov r15d, ebx
    sub r15d, r9d
    jns .pb1
    neg r15d
.pb1:                           ; pb
    sub ebx, r10d
    jns .pc1
    neg ebx
.pc1:                           ; pc
    cmp r11d, r15d
    jg .p2
    cmp r11d, ebx
    jg .p2
    mov ebx, r8d
    jmp .padd
.p2:
    cmp r15d, ebx
    jg .p3
    mov ebx, r9d
    jmp .padd
.p3:
    mov ebx, r10d
.padd:
    add edx, ebx
    jmp .store
.sub:
    add edx, r8d
    jmp .store
.up:
    add edx, r9d
    jmp .store
.avg:
    lea ebx, [r8 + r9]
    shr ebx, 1
    add edx, ebx
.store:
    mov [rsi + rcx], dl
    inc ecx
    jmp .byte
.nextrow:
    lea rbp, [rbp + r13 + 1]
    dec r12d
    jmp .row
.ok:
    mov eax, 1
    jmp .out
.bad:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

png_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    lea rax, [rdi + rsi]
    mov [p_srcend], rax
    lea rbx, [rdi + 8]          ; primo chunk
    mov [p_src], rbx
    mov dword [p_w], 0
    xor eax, eax
    mov [p_idat], rax
    mov [p_idatn], rax
    mov [p_raw], rax
    mov [p_out], rax
    mov [p_zero], rax
    lea rdi, [p_trns]
    mov eax, 255
    mov ecx, 256
    rep stosb
    ; conteggio dei dati IDAT: prima passata
    xor r12d, r12d              ; totale IDAT
.scan:
    lea rax, [rbx + 12]
    cmp rax, [p_srcend]
    ja .scanned
    mov eax, [rbx]
    bswap eax                   ; lunghezza
    mov ecx, [rbx + 4]
    lea rdx, [rbx + 12]
    add rdx, rax
    cmp rdx, [p_srcend]
    ja .scanned
    cmp ecx, 0x52444849         ; IHDR
    je .ihdr
    cmp ecx, 0x45544C50         ; PLTE
    je .plte
    cmp ecx, 0x534E5274         ; tRNS
    je .trns
    cmp ecx, 0x54414449         ; IDAT
    je .idat
    cmp ecx, 0x444E4549         ; IEND
    je .scanned
    jmp .nextc
.ihdr:
    cmp eax, 13
    jb .fail
    mov ecx, [rbx + 8]
    bswap ecx
    mov [p_w], ecx
    mov ecx, [rbx + 12]
    bswap ecx
    mov [p_h], ecx
    movzx ecx, byte [rbx + 16]
    mov [p_depth], ecx
    movzx ecx, byte [rbx + 17]
    mov [p_ctype], ecx
    movzx ecx, byte [rbx + 20]
    mov [p_inter], ecx
    jmp .nextc
.plte:
    cmp eax, 768
    ja .nextc
    lea rsi, [rbx + 8]
    lea rdi, [p_pal]
    mov ecx, eax
    rep movsb
    jmp .nextc
.trns:
    cmp eax, 256
    ja .nextc
    cmp dword [p_ctype], 3
    jne .nextc
    lea rsi, [rbx + 8]
    lea rdi, [p_trns]
    mov ecx, eax
    rep movsb
    jmp .nextc
.idat:
    add r12d, eax
.nextc:
    mov rbx, rdx
    jmp .scan
.scanned:
    mov eax, [p_w]
    test eax, eax
    jz .fail
    mov r13d, eax               ; w
    mov r14d, [p_h]
    test r14d, r14d
    jz .fail
    mov rax, r13
    imul rax, r14
    cmp rax, MAXPIX
    ja .fail
    mov eax, [p_ctype]
    mov ecx, 1
    cmp eax, 0
    je .ch
    cmp eax, 3
    je .ch
    mov ecx, 2
    cmp eax, 4
    je .ch
    mov ecx, 3
    cmp eax, 2
    je .ch
    mov ecx, 4
    cmp eax, 6
    jne .fail
.ch:
    mov [p_chan], ecx
    mov eax, [p_depth]
    cmp eax, 1
    je .dok
    cmp eax, 2
    je .dok
    cmp eax, 4
    je .dok
    cmp eax, 8
    je .dok
    cmp eax, 16
    jne .fail
.dok:
    imul ecx, eax               ; bit per pixel
    lea eax, [rcx + 7]
    shr eax, 3
    mov [p_bpp], eax            ; byte per pixel (>= 1)
    test r12d, r12d
    jz .fail
    ; seconda passata: raccolgo gli IDAT in un buffer
    mov rdi, r12
    call img_alloc
    test rax, rax
    jz .fail
    mov [p_idat], rax
    mov [p_idatn], r12
    mov r15, rax
    mov rbx, [p_src]
.gather:
    lea rax, [rbx + 12]
    cmp rax, [p_srcend]
    ja .gdone
    mov eax, [rbx]
    bswap eax
    lea rdx, [rbx + 12]         ; come nella prima passata: il blocco deve stare nel file
    add rdx, rax
    cmp rdx, [p_srcend]
    ja .gdone
    cmp dword [rbx + 4], 0x444E4549     ; IEND
    je .gdone
    cmp dword [rbx + 4], 0x54414449
    jne .gnext
    lea rsi, [rbx + 8]
    mov rdi, r15
    mov ecx, eax
    add r15, rax
    rep movsb
.gnext:
    lea rbx, [rbx + rax + 12]
    jmp .gather
.gdone:
    ; spazio per i dati decompressi: righe * (rb + 1) (+ riga di zeri), per l'interlacciato la somma delle passate
    mov ecx, [p_depth]
    imul ecx, [p_chan]
    mov eax, r13d
    imul eax, ecx
    add eax, 7
    shr eax, 3
    mov [p_rb], eax
    inc eax
    mov edx, r14d
    inc edx
    imul rax, rdx
    add rax, 64
    cmp dword [p_inter], 0
    je .sz
    lea rax, [rax + r14 * 8 + 1024]   ; margine per i byte di filtro delle passate
    lea rax, [rax + r13 * 8]
.sz:
    mov [p_rawsz], rax
    mov rdi, rax
    call img_alloc
    test rax, rax
    jz .fail
    mov [p_raw], rax
    mov rdi, r13
    imul rdi, r14
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov [p_out], rax
    lea rdi, [r13 * 8 + 64]
    mov [p_zsz], rdi
    call img_alloc
    test rax, rax
    jz .fail
    mov [p_zero], rax
    ; zlib: salto 2 byte di intestazione (e il dizionario non e' ammesso)
    mov rsi, [p_idat]
    movzx eax, byte [rsi]
    and eax, 15
    cmp eax, 8
    jne .fail
    test byte [rsi + 1], 0x20
    jnz .fail
    mov rdx, [p_idatn]
    sub rdx, 2
    jbe .fail
    add rsi, 2
    mov rdi, [p_raw]
    mov rcx, [p_rawsz]
    call inflate
    test rax, rax
    js .fail
    mov rbx, [p_raw]
    cmp dword [p_inter], 0
    jne .adam
    ; non interlacciato
    mov rdi, rbx
    mov ecx, r14d
    call png_unfilter
    test eax, eax
    jz .fail
    mov rbp, [p_out]
    xor r12d, r12d
.rows:
    cmp r12d, r14d
    jae .done
    mov rsi, rbx
    lea rsi, [rsi + 1]
    mov rdi, rbp
    mov ecx, r13d
    mov r8d, 4
    call png_row
    mov eax, [p_rb]
    inc eax
    add rbx, rax
    lea rbp, [rbp + r13 * 4]
    inc r12d
    jmp .rows
.adam:
    ; interlacciato Adam7: ogni passata ha la sua zona di dati con una riga di zeri davanti
    mov [rsp], rbx              ; puntatore ai dati correnti (lascia posto allo zero iniziale)
    xor r12d, r12d              ; passata
.pass:
    cmp r12d, 7
    jae .done
    movzx eax, byte [adam_x0 + r12]
    movzx ecx, byte [adam_dx + r12]
    mov edx, r13d
    sub edx, eax
    jbe .pnext
    lea edx, [rdx + rcx - 1]
    push rax
    mov eax, edx
    xor edx, edx
    div ecx
    mov r15d, eax               ; pw
    pop rax
    movzx eax, byte [adam_y0 + r12]
    movzx ecx, byte [adam_dy + r12]
    mov edx, r14d
    sub edx, eax
    jbe .pnext
    lea edx, [rdx + rcx - 1]
    mov eax, edx
    xor edx, edx
    div ecx
    mov [rsp + 8], eax          ; ph
    ; byte per riga della passata
    mov eax, [p_depth]
    imul eax, [p_chan]
    imul eax, r15d
    add eax, 7
    shr eax, 3
    mov [p_rb], eax
    mov rbx, [rsp]
    mov rdi, rbx
    mov ecx, [rsp + 8]
    call png_unfilter
    test eax, eax
    jz .fail
    ; copia dei pixel nelle posizioni della passata
    xor ebp, ebp                ; riga della passata
.prow:
    cmp ebp, [rsp + 8]
    jae .pend
    movzx eax, byte [adam_dy + r12]
    imul eax, ebp
    movzx ecx, byte [adam_y0 + r12]
    add eax, ecx                ; y
    imul rax, r13
    movzx ecx, byte [adam_x0 + r12]
    add rax, rcx
    shl rax, 2
    add rax, [p_out]
    mov rdi, rax
    lea rsi, [rbx + 1]
    mov ecx, r15d
    movzx r8d, byte [adam_dx + r12]
    shl r8d, 2
    call png_row
    mov eax, [p_rb]
    inc eax
    add rbx, rax
    inc ebp
    jmp .prow
.pend:
    mov [rsp], rbx
.pnext:
    inc r12d
    jmp .pass
.done:
    mov rdi, [p_zero]
    mov rsi, [p_zsz]
    add rsi, 4095
    and rsi, -4096
    SYS 11
    mov rdi, [p_idat]
    ; libero i buffer temporanei (raw e idat sono mmap)
    mov rsi, [p_idatn]
    add rsi, 4095
    and rsi, -4096
    SYS 11
    mov rdi, [p_raw]
    mov rsi, [p_rawsz]
    add rsi, 4095
    and rsi, -4096
    SYS 11
    mov rax, [p_out]
    mov edx, r13d
    mov ecx, r14d
    jmp .ret
.fail:
    mov rdi, [p_zero]
    test rdi, rdi
    jz .f1
    mov rsi, [p_zsz]
    add rsi, 4095
    and rsi, -4096
    SYS 11
.f1:
    mov rdi, [p_idat]
    test rdi, rdi
    jz .f2
    mov rsi, [p_idatn]
    add rsi, 4095
    and rsi, -4096
    SYS 11
.f2:
    mov rdi, [p_raw]
    test rdi, rdi
    jz .f3
    mov rsi, [p_rawsz]
    add rsi, 4095
    and rsi, -4096
    SYS 11
.f3:
    mov rdi, [p_out]
    test rdi, rdi
    jz .f4
    mov rsi, r13
    imul rsi, r14
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    SYS 11
.f4:
    xor eax, eax
.ret:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------------------
;  Cache delle immagini caricate (per indirizzo); si svuota a ogni nuova pagina
; ---------------------------------------------------------------------------
IC_MAX      equ 1024
section .bss
ic_n:       resd 1
ic_hash:    resq IC_MAX
ic_pix:     resq IC_MAX
ic_w:       resd IC_MAX
ic_h:       resd IC_MAX
ic_wait:    resb IC_MAX         ; 1 = in arrivo da un servente (bg.asm)
img_wait:   resb 1              ; l'ultima img_get ha dato 0 perche' l'immagine e' in arrivo

section .text
global img_wait, img_done
extern bg_add
; img_get: rdi = indirizzo completo (stringa C) -> rax = pixel (0 se non disponibile), edx = larghezza, ecx = altezza
; Con i serventi di bg.asm non aspetta la rete: 0 e img_wait = 1, poi la pagina si reimpagina.
img_get:
    push rbx
    push r12
    push r13
    mov byte [img_wait], 0
    mov r12, rdi
    mov rax, 0xcbf29ce484222325
    mov rcx, 0x100000001b3
.h:
    movzx edx, byte [rdi]
    test edx, edx
    jz .hd
    xor rax, rdx
    imul rax, rcx
    inc rdi
    jmp .h
.hd:
    mov r13, rax
    xor ebx, ebx
.f:
    cmp ebx, [ic_n]
    jae .miss
    cmp [ic_hash + rbx * 8], r13
    je .hit
    inc ebx
    jmp .f
.hit:
    mov al, [ic_wait + rbx]
    mov [img_wait], al
    mov rax, [ic_pix + rbx * 8]
    mov edx, [ic_w + rbx * 4]
    mov ecx, [ic_h + rbx * 4]
    jmp .out
.miss:
    cmp ebx, IC_MAX
    jae .none
    inc dword [ic_n]
    mov [ic_hash + rbx * 8], r13
    mov qword [ic_pix + rbx * 8], 0
    mov dword [ic_w + rbx * 4], 0
    mov dword [ic_h + rbx * 4], 0
    mov byte [ic_wait + rbx], 0
    mov edi, BK_IMG
    mov rsi, r12
    mov rdx, r13
    call bg_add
    test eax, eax
    js .sync
    mov byte [ic_wait + rbx], 1
    mov byte [img_wait], 1
    jmp .none
.sync:
    mov rdi, r12
    call fetch
    test rax, rax
    jz .none
    mov rdi, rax
    mov rsi, rdx
    call img_decode
    test rax, rax
    jz .none
    mov [ic_pix + rbx * 8], rax
    mov [ic_w + rbx * 4], edx
    mov [ic_h + rbx * 4], ecx
    jmp .out
.none:
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
.out:
    pop r13
    pop r12
    pop rbx
    ret

; img_done: un servente ha finito. rdi = impronta, esi = 0 errore, 1 byte da decodificare, 2 pixel;
; rdx = dati, rcx = byte, r8d e r9d = misure (pixel)
img_done:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdx
    mov r13, rcx
    mov r14d, r8d
    mov r15d, r9d
    xor ebx, ebx
.f:
    cmp ebx, [ic_n]
    jae .out
    cmp [ic_hash + rbx * 8], rdi
    je .got
    inc ebx
    jmp .f
.got:
    mov byte [ic_wait + rbx], 0
    cmp esi, 1
    jb .out
    je .raw
    mov rdi, r13
    call img_alloc
    test rax, rax
    jz .out
    mov [ic_pix + rbx * 8], rax
    mov [ic_w + rbx * 4], r14d
    mov [ic_h + rbx * 4], r15d
    mov rdi, rax
    mov rsi, r12
    mov rcx, r13
    rep movsb
    jmp .out
.raw:
    mov rdi, r12
    mov rsi, r13
    call img_decode
    test rax, rax
    jz .out
    mov [ic_pix + rbx * 8], rax
    mov [ic_w + rbx * 4], edx
    mov [ic_h + rbx * 4], ecx
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; data_decode: rdi = "data:..." , rsi = byte -> rax = contenuto (arena della pagina), rdx = byte
; (base64 se prima della virgola c'e' ";base64", altrimenti %xx). rax = 0 se non e' un data:
data_decode:
    push rbx
    push r12
    push r13
    push r14
    cmp rsi, 6
    jb .no
    mov eax, [rdi]
    or eax, 0x20202020
    cmp eax, 'data'
    jne .no
    cmp byte [rdi + 4], ':'
    jne .no
    lea r12, [rdi + rsi]        ; fine
    lea rbx, [rdi + 5]
    xor r14d, r14d              ; 1 = base64
.m:
    cmp rbx, r12
    jae .no
    cmp byte [rbx], ','
    je .md
    lea rax, [rbx + 7]
    cmp rax, r12
    ja .mn
    cmp byte [rbx], ';'
    jne .mn
    mov rax, [rbx]
    mov rcx, 0x00FFFFFFFFFFFFFF
    and rax, rcx
    mov rcx, 0x0020202020202000
    or rax, rcx
    mov rcx, ';base64'
    cmp rax, rcx
    jne .mn
    mov r14d, 1
.mn:
    inc rbx
    jmp .m
.md:
    inc rbx                     ; dati
    mov rdi, r12
    sub rdi, rbx
    inc rdi
    call palloc
    test rax, rax
    jz .no
    mov r13, rax
    mov rdi, rax
    test r14d, r14d
    jz .pct
    xor edx, edx                ; riserva di bit
    xor ecx, ecx                ; quanti
.b:
    cmp rbx, r12
    jae .done
    movzx eax, byte [rbx]
    inc rbx
    cmp al, '='
    je .done
    cmp al, '%'                 ; %3D e simili dentro un base64 (capita negli attributi)
    jne .b1
    lea r8, [rbx + 2]
    cmp r8, r12
    ja .done
    cmp word [rbx], '3D'
    je .done
    add rbx, 2
    jmp .b
.b1:
    lea r8d, [rax - 'A']
    cmp r8d, 26
    jb .bv
    lea r8d, [rax - 'a' + 26]
    cmp eax, 'a'
    jb .b2
    cmp eax, 'z'
    jbe .bv
.b2:
    lea r8d, [rax - '0' + 52]
    cmp eax, '0'
    jb .b3
    cmp eax, '9'
    jbe .bv
.b3:
    mov r8d, 62
    cmp eax, '+'
    je .bv
    cmp eax, '-'
    je .bv
    mov r8d, 63
    cmp eax, '/'
    je .bv
    cmp eax, '_'
    je .bv
    jmp .b                      ; spazi e altro: si saltano
.bv:
    shl edx, 6
    or edx, r8d
    add ecx, 6
    cmp ecx, 8
    jb .b
    sub ecx, 8
    mov eax, edx
    shr eax, cl
    stosb
    jmp .b
.pct:
    cmp rbx, r12
    jae .done
    movzx eax, byte [rbx]
    inc rbx
    cmp al, '%'
    jne .ps
    lea r8, [rbx + 2]
    cmp r8, r12
    ja .ps
    movzx eax, byte [rbx]
    call .hex
    mov r8d, eax
    movzx eax, byte [rbx + 1]
    call .hex
    shl r8d, 4
    or eax, r8d
    add rbx, 2
.ps:
    stosb
    jmp .pct
.done:
    mov rax, r13
    mov rdx, rdi
    sub rdx, r13
    jmp .r
.no:
    xor eax, eax
    xor edx, edx
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.hex:
    or eax, 0x20
    sub eax, '0'
    cmp eax, 10
    jb .hr
    sub eax, 'a' - '0' - 10
    and eax, 15
.hr:
    ret

; img_data: rdi = "data:..." (non terminato), rsi = byte -> come img_get (nella stessa cache)
img_data:
    push rbx
    push r12
    push r13
    push r14
    mov byte [img_wait], 0
    mov r12, rdi
    mov r14, rsi
    mov rax, 0xcbf29ce484222325
    mov rcx, 0x100000001b3
    xor edx, edx
.h:
    cmp rdx, rsi
    jae .hd
    movzx r8d, byte [rdi + rdx]
    xor rax, r8
    imul rax, rcx
    inc rdx
    jmp .h
.hd:
    mov r13, rax
    xor ebx, ebx
.f:
    cmp ebx, [ic_n]
    jae .miss
    cmp [ic_hash + rbx * 8], r13
    je .hit
    inc ebx
    jmp .f
.hit:
    mov rax, [ic_pix + rbx * 8]
    mov edx, [ic_w + rbx * 4]
    mov ecx, [ic_h + rbx * 4]
    jmp .out
.miss:
    cmp ebx, IC_MAX
    jae .none
    inc dword [ic_n]
    mov [ic_hash + rbx * 8], r13
    mov qword [ic_pix + rbx * 8], 0
    mov dword [ic_w + rbx * 4], 0
    mov dword [ic_h + rbx * 4], 0
    mov byte [ic_wait + rbx], 0
    mov rdi, r12
    mov rsi, r14
    call data_decode
    test rax, rax
    jz .none
    mov rdi, rax
    mov rsi, rdx
    call img_decode
    test rax, rax
    jz .none
    mov [ic_pix + rbx * 8], rax
    mov [ic_w + rbx * 4], edx
    mov [ic_h + rbx * 4], ecx
    jmp .out
.none:
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

img_reset:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, [ic_n]
    jae .d
    mov rdi, [ic_pix + rbx * 8]
    mov esi, [ic_w + rbx * 4]
    imul esi, [ic_h + rbx * 4]
    call img_free
    inc ebx
    jmp .l
.d:
    mov dword [ic_n], 0
    call anim_reset
    pop rbx
    ret
