; =============================================================================
;  Girino - webp.asm: immagini WebP
;
;  webp_decode(rdi = dati, rsi = byte) -> rax = pixel ARGB (img_alloc), edx = larghezza, ecx = altezza
;  - con perdita: il fotogramma chiave VP8 lo decodifica vp8.asm (lo stesso dei video), poi YUV -> RGB
;    come libwebp (sovracampionamento "fancy" del colore, stessi coefficienti);
;  - senza perdita (VP8L): vp8l_decode in vp8l.asm;
;  - VP8X con canale alfa (ALPH): grezzo o compresso VP8L, con i filtri di predizione.
;  Le WebP animate mostrano il primo fotogramma.
; =============================================================================
bits 64
default rel
%include "g.inc"

global webp_decode
extern img_alloc, img_free, vp8_decode, vp8_w, vp8_h, vp8_y, vp8_u, vp8_v, vp8_ys, vp8_uvs
extern vp8l_decode, vp8l_alpha

MAXPIX      equ 16 * 1024 * 1024

section .bss
w_vp8:      resq 1              ; dati del fotogramma VP8 / VP8L
w_vp8n:     resq 1
w_vp8l:     resd 1              ; 1 = senza perdita
w_alph:     resq 1              ; dati ALPH
w_alphn:    resq 1
w_cw:       resd 1              ; misure della tela (VP8X)
w_ch:       resd 1

section .text

; webp_decode
webp_decode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp rsi, 20
    jb .fail
    cmp dword [rdi], 'RIFF'
    jne .fail
    cmp dword [rdi + 8], 'WEBP'
    jne .fail
    xor eax, eax
    mov [w_vp8], rax
    mov [w_alph], rax
    mov [w_vp8l], eax
    mov [w_cw], eax
    lea r12, [rdi + 12]         ; primo pezzo
    lea r13, [rdi + rsi]        ; fine
.chunk:
    lea rax, [r12 + 8]
    cmp rax, r13
    ja .chunks_done
    mov ebx, [r12 + 4]          ; byte del pezzo
    lea r14, [r12 + 8]          ; suoi dati
    lea rax, [r14 + rbx]
    cmp rax, r13
    jbe .inside
    mov rbx, r13                ; troncato: quel che c'e'
    sub rbx, r14
.inside:
    mov eax, [r12]
    cmp eax, 'VP8 '
    je .vp8
    cmp eax, 'VP8L'
    je .vp8l
    cmp eax, 'ALPH'
    je .alph
    cmp eax, 'ANMF'             ; animata: il primo fotogramma (16 byte di intestazione, poi pezzi)
    je .anmf
    jmp .next
.anmf:
    cmp qword [w_vp8], 0
    jne .chunks_done
    lea r12, [r14 + 16]
    jmp .chunk
.vp8:
    cmp qword [w_vp8], 0
    jne .next
    mov [w_vp8], r14
    mov [w_vp8n], rbx
    jmp .next
.vp8l:
    cmp qword [w_vp8], 0
    jne .next
    mov [w_vp8], r14
    mov [w_vp8n], rbx
    mov dword [w_vp8l], 1
    jmp .next
.alph:
    cmp qword [w_alph], 0
    jne .next
    mov [w_alph], r14
    mov [w_alphn], rbx
.next:
    inc rbx                     ; i pezzi sono allineati a 2 byte
    and rbx, -2
    lea r12, [r14 + rbx]
    jmp .chunk
.chunks_done:
    mov rdi, [w_vp8]
    test rdi, rdi
    jz .fail
    mov rsi, [w_vp8n]
    cmp dword [w_vp8l], 0
    je .lossy
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    jmp vp8l_decode
.lossy:
    call vp8_decode
    test eax, eax
    jnz .fail
    mov r12d, [vp8_w]
    mov r13d, [vp8_h]
    mov eax, r12d
    imul eax, r13d
    test eax, eax
    jz .fail
    cmp eax, MAXPIX
    ja .fail
    mov edi, eax
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov r15, rax
    call yuv_fancy
    cmp qword [w_alph], 0
    je .ok
    call alpha_apply
.ok:
    mov rax, r15
    mov edx, r12d
    mov ecx, r13d
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; yuv_px: eax = Y, ecx = U, edx = V -> eax = ARGB (come VP8YuvToRgb di libwebp)
yuv_px:
    push rbx
    imul eax, eax, 19077
    shr eax, 8                  ; MultHi(y, 19077)
    mov ebx, edx
    imul ebx, ebx, 26149
    shr ebx, 8
    lea r8d, [rax + rbx - 14234]
    call .clip
    mov r9d, r8d
    shl r9d, 16
    mov ebx, ecx
    imul ebx, ebx, 6419
    shr ebx, 8
    mov r8d, eax
    sub r8d, ebx
    mov ebx, edx
    imul ebx, ebx, 13320
    shr ebx, 8
    sub r8d, ebx
    add r8d, 8708
    call .clip
    shl r8d, 8
    or r9d, r8d
    mov ebx, ecx
    imul ebx, ebx, 33050
    shr ebx, 8
    lea r8d, [rax + rbx - 17685]
    call .clip
    or r9d, r8d
    or r9d, 0xFF000000
    mov eax, r9d
    pop rbx
    ret
.clip:                          ; r8d (6 bit di frazione) -> 0..255
    test r8d, ~((256 << 6) - 1)
    jnz .c1
    shr r8d, 6
    ret
.c1:
    test r8d, r8d
    js .c0
    mov r8d, 255
    ret
.c0:
    xor r8d, r8d
    ret

; yuv_fancy: r12d = larghezza, r13d = altezza, r15 = uscita. Colore sovracampionato come libwebp:
; ogni pixel prende (9 a + 3 b + 3 c + d + 8) / 16 dei quattro campioni U/V piu' vicini
yuv_fancy:
    push rbx
    push rbp
    push r14
    sub rsp, 32
    xor r14d, r14d              ; riga
.row:
    cmp r14d, r13d
    jae .done
    ; righe di colore vicine: cy = (y - 1) / 2 e cy + 1 (dentro i limiti), peso 3:1 secondo la parita'
    mov eax, r14d
    mov ecx, eax
    shr ecx, 1                  ; riga di colore "propria"
    mov edx, ecx                ; l'altra
    test eax, 1
    jz .ev
    inc edx                     ; riga dispari: l'altra e' sotto
    jmp .lim
.ev:
    dec edx                     ; pari: sopra
.lim:
    mov eax, r13d
    inc eax
    shr eax, 1
    dec eax                     ; ultima riga di colore
    test edx, edx
    jns .l1
    xor edx, edx
.l1:
    cmp edx, eax
    jle .l2
    mov edx, eax
.l2:
    mov [rsp], ecx
    mov [rsp + 4], edx
    xor ebx, ebx                ; colonna
.px:
    cmp ebx, r12d
    jae .rn
    mov eax, ebx
    mov ecx, eax
    shr ecx, 1                  ; colonna di colore propria
    mov edx, ecx
    test eax, 1
    jz .cev
    inc edx
    jmp .clim
.cev:
    dec edx
.clim:
    mov eax, r12d
    inc eax
    shr eax, 1
    dec eax
    test edx, edx
    jns .c1
    xor edx, edx
.c1:
    cmp edx, eax
    jle .c2
    mov edx, eax
.c2:
    mov [rsp + 8], ecx
    mov [rsp + 12], edx
    mov rdi, [vp8_u]
    call .samp
    mov [rsp + 16], eax
    mov rdi, [vp8_v]
    call .samp
    mov edx, eax                ; V
    mov ecx, [rsp + 16]         ; U
    mov eax, r14d
    imul rax, [vp8_ys]
    add rax, [vp8_y]
    movzx eax, byte [rax + rbx]
    call yuv_px
    mov ecx, r14d
    imul ecx, r12d
    add ecx, ebx
    mov [r15 + rcx * 4], eax
    inc ebx
    jmp .px
.rn:
    inc r14d
    jmp .row
.done:
    add rsp, 32
    pop r14
    pop rbp
    pop rbx
    ret
; .samp: rdi = piano -> eax = (9 a + 3 b + 3 c + d + 8) >> 4 (stack: +8 per il ritorno)
.samp:
    mov eax, [rsp + 8]          ; riga propria
    imul rax, [vp8_uvs]
    lea rsi, [rdi + rax]
    mov eax, [rsp + 8 + 4]      ; l'altra riga
    imul rax, [vp8_uvs]
    lea rdx, [rdi + rax]
    mov ecx, [rsp + 8 + 8]      ; colonna propria
    mov r8d, [rsp + 8 + 12]     ; l'altra
    movzx eax, byte [rsi + rcx]
    imul eax, eax, 9
    movzx r9d, byte [rsi + r8]
    lea r9d, [r9 + r9 * 2]
    add eax, r9d
    movzx r9d, byte [rdx + rcx]
    lea r9d, [r9 + r9 * 2]
    add eax, r9d
    movzx r9d, byte [rdx + r8]
    add eax, r9d
    add eax, 8
    shr eax, 4
    ret

; ---------------------------------------------------------------------------
; alpha_apply: pezzo ALPH (w_alph) -> canale alfa dei pixel r15 (r12d x r13d)
; intestazione: bit 0-1 compressione (0 grezzo, 1 VP8L), 2-3 filtro, 4-5 pre-elaborazione
alpha_apply:
    push rbx
    push rbp
    push r14
    mov rsi, [w_alph]
    mov rcx, [w_alphn]
    test rcx, rcx
    jz .r
    movzx ebx, byte [rsi]       ; intestazione
    inc rsi
    dec rcx
    mov eax, r12d
    imul eax, r13d
    mov ebp, eax
    mov edi, eax
    call img_alloc              ; un byte per pixel
    test rax, rax
    jz .r
    mov r14, rax
    mov eax, ebx
    and eax, 3
    jz .raw
    cmp eax, 1
    jne .free
    ; VP8L: solo il verde, misure gia' note
    mov rdi, rsi
    mov rsi, rcx
    mov edx, r12d
    mov ecx, r13d
    mov r8, r14
    call vp8l_alpha
    test eax, eax
    jz .free
    jmp .filter
.raw:
    cmp rcx, rbp
    jb .free
    mov rdi, r14
    mov ecx, ebp
    rep movsb
.filter:
    mov eax, ebx
    shr eax, 2
    and eax, 3
    jz .apply
    call alpha_unfilter
.apply:
    xor ecx, ecx
.a:
    cmp ecx, ebp
    jae .free
    movzx eax, byte [r14 + rcx]
    shl eax, 24
    mov edx, [r15 + rcx * 4]
    and edx, 0xFFFFFF
    or edx, eax
    mov [r15 + rcx * 4], edx
    inc ecx
    jmp .a
.free:
    mov rdi, r14
    mov esi, ebp
    add esi, 3
    shr esi, 2                  ; img_free conta pixel da 4 byte
    call img_free
.r:
    pop r14
    pop rbp
    pop rbx
    ret

; alpha_unfilter: eax = filtro (1 orizzontale, 2 verticale, 3 gradiente), r14 = alfa (r12d x r13d)
alpha_unfilter:
    push rbx
    mov ebx, eax
    xor r8d, r8d                ; riga
.row:
    cmp r8d, r13d
    jae .r
    mov eax, r8d
    imul eax, r12d
    lea rsi, [r14 + rax]        ; riga attuale
    mov rdi, rsi
    sub rdi, r12                ; quella sopra
    xor ecx, ecx
.px:
    cmp ecx, r12d
    jae .rn
    ; predittore: prima riga = sinistro (il primo pixel: 0); prima colonna = sopra
    test r8d, r8d
    jnz .nr0
    test ecx, ecx
    jz .p0
    movzx eax, byte [rsi + rcx - 1]
    jmp .add
.p0:
    xor eax, eax
    jmp .add
.nr0:
    test ecx, ecx
    jnz .nc0
    movzx eax, byte [rdi]
    jmp .add
.nc0:
    cmp ebx, 1
    je .h
    cmp ebx, 2
    je .v
    movzx eax, byte [rsi + rcx - 1]     ; gradiente: a + b - c (0..255)
    movzx edx, byte [rdi + rcx]
    add eax, edx
    movzx edx, byte [rdi + rcx - 1]
    sub eax, edx
    jns .g1
    xor eax, eax
.g1:
    cmp eax, 255
    jle .add
    mov eax, 255
    jmp .add
.h:
    movzx eax, byte [rsi + rcx - 1]
    jmp .add
.v:
    movzx eax, byte [rdi + rcx]
.add:
    add [rsi + rcx], al
    inc ecx
    jmp .px
.rn:
    inc r8d
    jmp .row
.r:
    pop rbx
    ret
