; =============================================================================
;  Girino - jpeg.asm: decodificatore JPEG (baseline, sequenziale esteso e progressivo, Huffman, 8 bit;
;  1 o 3 componenti)
;    jpeg_decode(rdi=dati, rsi=lunghezza) -> rax = pixel ARGB (mmap), edx = larghezza, ecx = altezza; rax = 0 se non supportato
;    (la tabella dell'IDCT e' generata: round(4096 * c(u)/2 * cos((2x+1) u pi / 16)))
; =============================================================================
bits 64
%include "g.inc"

global jpeg_decode
extern img_alloc

HT_SIZE     equ 480

section .rodata
align 16
zz:     db 0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63
idct_t: dd 1448,2009,1892,1703,1448,1138,784,400,1448,1703,784,-400,-1448,-2009,-1892,-1138,1448,1138,-784,-2009,-1448,400,1892,1703,1448,400,-1892,-1138,1448,1703,-784,-2009,1448,-400,-1892,1138,1448,-1703,-784,2009,1448,-1138,-784,2009,-1448,-400,1892,-1703,1448,-1703,784,400,-1448,2009,-1892,1138,1448,-2009,1892,-1703,1448,-1138,784,-400

section .bss
align 16
j_p:        resq 1
j_end:      resq 1
jbuf:       resq 1
jcnt:       resd 1
j_w:        resd 1
j_h:        resd 1
j_nc:       resd 1
j_hmax:     resd 1
j_vmax:     resd 1
j_mcux:     resd 1
j_mcuy:     resd 1
j_ri:       resd 1
j_rgb:      resd 1
j_sof:      resd 1
c_id:       resd 4
c_h:        resd 4
c_v:        resd 4
c_tq:       resd 4
c_td:       resd 4
c_ta:       resd 4
c_pred:     resd 4
c_shx:      resd 4
c_shy:      resd 4
c_stride:   resd 4
c_rows:     resd 4
c_plane:    resq 4
qt:         resd 256            ; 4 tabelle da 64 (ordine a zig-zag)
ht:         resb HT_SIZE * 4
jcoef:      resd 64
jtmp:       resd 64
j_out:      resq 1
j_prog:     resd 1              ; 1 = progressivo (SOF2)
j_setup:    resd 1              ; piani e coefficienti gia' preparati
c_coef:     resq 4              ; progressivo: coefficienti (word, zig-zag, 64 per blocco)
p_ns:       resd 1              ; scansione progressiva: componenti
p_comp:     resd 4
p_ss:       resd 1
p_se:       resd 1
p_ah:       resd 1
p_al:       resd 1
p_eob:      resd 1

section .text

jrefill:
    push rax
    push rdx
    mov rdx, [j_p]
    xor eax, eax
    cmp rdx, [j_end]
    jae .put
    movzx eax, byte [rdx]
    cmp eax, 0xFF
    jne .a1
    lea rax, [rdx + 1]
    cmp rax, [j_end]
    jae .z0
    cmp byte [rdx + 1], 0
    je .stuff
.z0:
    xor eax, eax
    jmp .put
.stuff:
    mov eax, 0xFF
    add qword [j_p], 2
    jmp .put
.a1:
    inc qword [j_p]
.put:
    shl qword [jbuf], 8
    or [jbuf], rax
    add dword [jcnt], 8
    pop rdx
    pop rax
    ret

; jget: ecx = n (0..16) -> eax
jget:
    push rdx
    push rsi
    mov esi, ecx
.l:
    mov eax, [jcnt]
    cmp eax, esi
    jae .ok
    call jrefill
    jmp .l
.ok:
    sub eax, esi
    mov [jcnt], eax
    mov ecx, eax
    mov rax, [jbuf]
    shr rax, cl
    mov ecx, esi
    mov edx, 1
    shl edx, cl
    dec edx
    and eax, edx
    pop rsi
    pop rdx
    ret

; jext: ecx = s (>= 1) -> eax = valore con segno
jext:
    push rdx
    push rsi
    mov esi, ecx
    call jget
    lea ecx, [rsi - 1]
    mov edx, 1
    shl edx, cl
    cmp eax, edx
    jae .p
    mov ecx, esi
    mov edx, 1
    shl edx, cl
    sub eax, edx
    inc eax
.p:
    mov ecx, esi
    pop rsi
    pop rdx
    ret

; huffdec: rdi = tabella -> eax = simbolo
huffdec:
    push rbx
    push rcx
    push rdx
    xor ebx, ebx
    mov edx, 1
.l:
    mov ecx, 1
    call jget
    lea ebx, [rbx * 2 + rax]
    cmp ebx, [rdi + rdx * 4]
    jle .f
    inc edx
    cmp edx, 16
    jbe .l
    xor eax, eax
    jmp .r
.f:
    mov eax, [rdi + 72 + rdx * 4]
    add eax, ebx
    sub eax, [rdi + 144 + rdx * 4]
    cmp eax, 255                ; tabella malformata: indice fuori dai 256 simboli
    ja .z
    movzx eax, byte [rdi + 216 + rax]
    jmp .r
.z: xor eax, eax
.r:
    pop rdx
    pop rcx
    pop rbx
    ret

; jblock: edi = componente -> jcoef (dequantizzato, ordine naturale)
jblock:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    lea rdi, [jcoef]
    xor eax, eax
    mov ecx, 64
    rep stosd
    mov eax, [c_tq + r12 * 4]
    shl eax, 8
    lea r14, [qt + rax]         ; tabella di quantizzazione
    mov eax, [c_td + r12 * 4]
    imul eax, HT_SIZE
    lea rdi, [ht + rax]
    call huffdec
    xor edx, edx
    test eax, eax
    jz .nodc
    mov ecx, eax
    call jext
    mov edx, eax
.nodc:
    add edx, [c_pred + r12 * 4]
    mov [c_pred + r12 * 4], edx
    imul edx, [r14]
    mov [jcoef], edx
    mov eax, [c_ta + r12 * 4]
    add eax, 2
    imul eax, HT_SIZE
    lea r13, [ht + rax]
    mov ebx, 1
.ac:
    cmp ebx, 63
    ja .done
    mov rdi, r13
    call huffdec
    mov edx, eax
    and eax, 15
    shr edx, 4
    test eax, eax
    jnz .coef
    cmp edx, 15
    jne .done
    add ebx, 16
    jmp .ac
.coef:
    add ebx, edx
    cmp ebx, 63
    ja .done
    mov ecx, eax
    call jext
    imul eax, [r14 + rbx * 4]
    movzx edx, byte [zz + rbx]
    mov [jcoef + rdx * 4], eax
    inc ebx
    jmp .ac
.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; jidct: rdi = destinazione (byte), esi = passo
; IDCT separabile a matrice; le righe di coefficienti tutte nulle si saltano (risultato identico)
jidct:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r14, rdi
    mov r15d, esi
    xor r10d, r10d              ; righe non nulle (indici in [rsp])
    xor r8d, r8d
.nz:
    mov rax, r8
    shl rax, 5
    lea rsi, [jcoef + rax]
    mov rax, [rsi]
    or rax, [rsi + 8]
    or rax, [rsi + 16]
    or rax, [rsi + 24]
    jz .nzn
    mov [rsp + r10], r8b
    inc r10d
.nzn:
    inc r8d
    cmp r8d, 8
    jb .nz
    xor r11d, r11d
.p1:                            ; tmp[v][x] = somma_u T[x][u] * coef[v][u], solo per le righe non nulle
    cmp r11d, r10d
    jae .p1e
    movzx r8d, byte [rsp + r11]
    mov rax, r8
    shl rax, 5
    lea rsi, [jcoef + rax]
    lea rdi, [jtmp + rax]
    lea rbx, [idct_t]
    xor r9d, r9d
.p1x:
    mov eax, [rbx]
    imul eax, [rsi]
    mov edx, [rbx + 4]
    imul edx, [rsi + 4]
    add eax, edx
    mov edx, [rbx + 8]
    imul edx, [rsi + 8]
    add eax, edx
    mov edx, [rbx + 12]
    imul edx, [rsi + 12]
    add eax, edx
    mov edx, [rbx + 16]
    imul edx, [rsi + 16]
    add eax, edx
    mov edx, [rbx + 20]
    imul edx, [rsi + 20]
    add eax, edx
    mov edx, [rbx + 24]
    imul edx, [rsi + 24]
    add eax, edx
    mov edx, [rbx + 28]
    imul edx, [rsi + 28]
    add eax, edx
    mov [rdi + r9 * 4], eax
    add rbx, 32
    inc r9d
    cmp r9d, 8
    jb .p1x
    inc r11d
    jmp .p1
.p1e:
    xor r8d, r8d                ; y
.p2:
    mov rbx, r8
    shl rbx, 5
    lea rbx, [idct_t + rbx]     ; riga y di T
    mov r12d, r8d
    imul r12d, r15d
    add r12, r14                ; riga di uscita
    xor r9d, r9d                ; x
.p2x:
    xor eax, eax
    xor r11d, r11d
.p2v:
    cmp r11d, r10d
    jae .p2d
    movzx ecx, byte [rsp + r11]
    movsxd rdx, dword [rbx + rcx * 4]
    shl ecx, 3
    add ecx, r9d
    movsxd rsi, dword [jtmp + rcx * 4]
    imul rdx, rsi
    add rax, rdx
    inc r11d
    jmp .p2v
.p2d:
    add rax, 1 << 23
    sar rax, 24
    add eax, 128
    jns .c1
    xor eax, eax
.c1:
    cmp eax, 255
    jbe .c2
    mov eax, 255
.c2:
    mov [r12 + r9], al
    inc r9d
    cmp r9d, 8
    jb .p2x
    inc r8d
    cmp r8d, 8
    jb .p2
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; jfree: libera i piani
jfree:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, 4
    jae .d
    mov rdi, [c_plane + rbx * 8]
    test rdi, rdi
    jz .n
    mov eax, [c_stride + rbx * 4]
    imul eax, [c_rows + rbx * 4]
    lea rsi, [rax + 4095]
    and rsi, -4096
    SYS 11
    mov qword [c_plane + rbx * 8], 0
.n:
    mov rdi, [c_coef + rbx * 8]
    test rdi, rdi
    jz .n2
    mov eax, [c_stride + rbx * 4]
    imul eax, [c_rows + rbx * 4]
    lea rsi, [rax * 2 + 4095]       ; 64 word per 64 pixel
    and rsi, -4096
    SYS 11
    mov qword [c_coef + rbx * 8], 0
.n2:
    inc ebx
    jmp .l
.d:
    pop rbx
    ret

jpeg_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov [j_p], rdi
    lea rax, [rdi + rsi]
    mov [j_end], rax
    xor eax, eax
    mov [j_out], rax
    mov [j_sof], eax
    mov [j_ri], eax
    mov [j_nc], eax
    mov [j_prog], eax
    mov [j_setup], eax
    lea rdi, [c_plane]
    mov ecx, 4
    rep stosq
    lea rdi, [c_coef]
    mov ecx, 4
    rep stosq
    lea rdi, [ht]
    mov ecx, HT_SIZE * 4 / 8
    rep stosq
    lea rdi, [qt]
    mov ecx, 128
    rep stosq
    mov rsi, [j_p]
    add rsi, 2                  ; dopo SOI
.mk:
    lea rax, [rsi + 4]
    cmp rax, [j_end]
    ja .eod
    cmp byte [rsi], 0xFF
    jne .fail
    movzx eax, byte [rsi + 1]
    cmp eax, 0xFF
    jne .m1
    inc rsi
    jmp .mk
.m1:
    movzx ebx, word [rsi + 2]
    xchg bl, bh                 ; lunghezza del segmento
    lea r12, [rsi + 2]          ; inizio del contenuto (la lunghezza)
    lea r13, [r12 + rbx]        ; fine del segmento
    cmp r13, [j_end]
    ja .fail
    cmp eax, 0xDB
    je .dqt
    cmp eax, 0xC4
    je .dht
    cmp eax, 0xC0
    je .sof
    cmp eax, 0xC1
    je .sof
    cmp eax, 0xC2               ; progressivo
    je .sofp
    cmp eax, 0xC3
    je .fail
    cmp eax, 0xC5
    jb .m2
    cmp eax, 0xCF
    jbe .fail
.m2:
    cmp eax, 0xDD
    je .dri
    cmp eax, 0xDA
    je .sos
    cmp eax, 0xD9
    je .eod
.skip:
    mov rsi, r13
    jmp .mk
.dri:
    movzx eax, word [r12 + 2]
    xchg al, ah
    mov [j_ri], eax
    jmp .skip
.dqt:
    lea rdi, [r12 + 2]
.dq1:
    cmp rdi, r13
    jae .skip
    movzx eax, byte [rdi]
    inc rdi
    mov ecx, eax
    shr ecx, 4                  ; precisione
    and eax, 3
    shl eax, 8
    lea rdx, [qt + rax]
    xor r8d, r8d
.dq2:
    test ecx, ecx
    jnz .dq16
    movzx eax, byte [rdi]
    inc rdi
    jmp .dq3
.dq16:
    movzx eax, word [rdi]
    xchg al, ah
    add rdi, 2
.dq3:
    mov [rdx + r8 * 4], eax
    inc r8d
    cmp r8d, 64
    jb .dq2
    jmp .dq1
.dht:
    lea rdi, [r12 + 2]
.dh1:
    lea rax, [rdi + 17]
    cmp rax, r13
    ja .skip
    movzx eax, byte [rdi]
    inc rdi
    mov edx, eax
    shr edx, 4                  ; classe
    cmp edx, 1
    ja .fail
    and eax, 3
    lea eax, [rax + rdx * 2]
    imul eax, HT_SIZE
    lea r14, [ht + rax]
    xor r8d, r8d                ; k
    xor r9d, r9d                ; code
    mov ecx, 1
.dh2:
    movzx eax, byte [rdi + rcx - 1]
    mov [r14 + 72 + rcx * 4], r8d       ; valptr
    mov [r14 + 144 + rcx * 4], r9d      ; mincode
    add r8d, eax
    add r9d, eax
    test eax, eax
    jnz .dh3
    mov dword [r14 + rcx * 4], -1
    jmp .dh4
.dh3:
    lea edx, [r9 - 1]
    mov [r14 + rcx * 4], edx
.dh4:
    add r9d, r9d
    inc ecx
    cmp ecx, 16
    jbe .dh2
    add rdi, 16
    cmp r8d, 256
    ja .fail
    lea rax, [rdi + r8]
    cmp rax, r13
    ja .fail
    mov rsi, rdi
    lea rdi, [r14 + 216]
    mov ecx, r8d
    rep movsb
    mov rdi, rsi
    jmp .dh1
.eod:                           ; fine dei dati: il progressivo ha quel che ha
    cmp dword [j_prog], 0
    je .fail
    cmp dword [j_setup], 0
    je .fail
    call jprog_finish
    jmp .scandone
.sofp:
    mov dword [j_prog], 1
.sof:
    cmp byte [r12 + 2], 8
    jne .fail
    movzx eax, word [r12 + 3]
    xchg al, ah
    mov [j_h], eax
    movzx eax, word [r12 + 5]
    xchg al, ah
    mov [j_w], eax
    movzx eax, byte [r12 + 7]
    mov [j_nc], eax
    cmp eax, 1
    je .sofc
    cmp eax, 3
    jne .fail
.sofc:
    cmp dword [j_w], 0
    je .fail
    cmp dword [j_h], 0
    je .fail
    mov eax, [j_w]
    mov ecx, [j_h]
    imul rax, rcx
    cmp rax, 16 * 1024 * 1024
    ja .fail
    xor ecx, ecx
    mov dword [j_hmax], 1
    mov dword [j_vmax], 1
    lea rdi, [r12 + 8]
.sc:
    cmp ecx, [j_nc]
    jae .scd
    movzx eax, byte [rdi]
    mov [c_id + rcx * 4], eax
    movzx eax, byte [rdi + 1]
    mov edx, eax
    shr eax, 4
    and edx, 15
    mov [c_h + rcx * 4], eax
    mov [c_v + rcx * 4], edx
    test eax, eax
    jz .fail
    test edx, edx
    jz .fail
    cmp eax, 4
    ja .fail
    cmp edx, 4
    ja .fail
    movzx eax, byte [rdi + 2]
    and eax, 3
    mov [c_tq + rcx * 4], eax
    mov eax, [c_h + rcx * 4]
    cmp eax, [j_hmax]
    jbe .sc1
    mov [j_hmax], eax
.sc1:
    mov eax, [c_v + rcx * 4]
    cmp eax, [j_vmax]
    jbe .sc2
    mov [j_vmax], eax
.sc2:
    add rdi, 3
    inc ecx
    jmp .sc
.scd:
    cmp dword [j_nc], 1
    jne .sof2
    mov dword [c_h], 1
    mov dword [c_v], 1
    mov dword [j_hmax], 1
    mov dword [j_vmax], 1
.sof2:
    mov dword [j_sof], 1
    jmp .skip
.sos:
    cmp dword [j_sof], 0
    je .fail
    cmp dword [j_prog], 0
    jne .psos
    movzx eax, byte [r12 + 2]
    cmp eax, [j_nc]
    jne .fail
    xor ecx, ecx
    lea rdi, [r12 + 3]
.ss:
    cmp ecx, [j_nc]
    jae .ssd
    movzx eax, byte [rdi + 1]
    mov edx, eax
    shr eax, 4
    and edx, 15
    and eax, 3
    and edx, 3
    mov [c_td + rcx * 4], eax
    mov [c_ta + rcx * 4], edx
    add rdi, 2
    inc ecx
    jmp .ss
.ssd:
    call jsetup
    jc .fail
    jmp .scan
.psos:
    cmp dword [j_setup], 0
    jne .ps0
    call jsetup
    jc .fail
.ps0:
    movzx ecx, byte [r12 + 2]   ; componenti della scansione
    test ecx, ecx
    jz .fail
    cmp ecx, [j_nc]
    ja .fail
    mov [p_ns], ecx
    lea rdi, [r12 + 3]
    xor r8d, r8d
.ps1:
    cmp r8d, ecx
    jae .ps3
    movzx eax, byte [rdi]
    xor edx, edx                ; quale componente
.ps2:
    cmp edx, [j_nc]
    jae .fail
    cmp [c_id + rdx * 4], eax
    je .ps2f
    inc edx
    jmp .ps2
.ps2f:
    mov [p_comp + r8 * 4], edx
    movzx eax, byte [rdi + 1]
    mov r9d, eax
    shr eax, 4
    and eax, 3
    and r9d, 3
    mov [c_td + rdx * 4], eax
    mov [c_ta + rdx * 4], r9d
    add rdi, 2
    inc r8d
    jmp .ps1
.ps3:
    movzx eax, byte [rdi]
    mov [p_ss], eax
    movzx edx, byte [rdi + 1]
    mov [p_se], edx
    movzx ecx, byte [rdi + 2]
    mov r8d, ecx
    shr ecx, 4
    and r8d, 15
    mov [p_ah], ecx
    mov [p_al], r8d
    cmp edx, 63
    ja .fail
    cmp eax, edx
    ja .fail
    test eax, eax
    jnz .ps4
    test edx, edx               ; DC: solo il coefficiente 0
    jnz .fail
    jmp .ps5
.ps4:
    cmp dword [p_ns], 1         ; AC: un componente solo
    jne .fail
.ps5:
    mov [j_p], r13
    call jscan_prog
    mov rsi, [j_p]              ; il prossimo marcatore (non RSTn, non riempitivo)
.ps6:
    lea rax, [rsi + 1]
    cmp rax, [j_end]
    jae .eod
    cmp byte [rsi], 0xFF
    jne .ps7
    movzx eax, byte [rsi + 1]
    test eax, eax
    jz .ps7
    cmp eax, 0xFF
    je .ps7
    sub eax, 0xD0
    cmp eax, 7
    ja .mk
.ps7:
    inc rsi
    jmp .ps6
.scan:
    mov [j_p], r13
    mov qword [jbuf], 0
    mov dword [jcnt], 0
    xor eax, eax
    mov [c_pred], eax
    mov [c_pred + 4], eax
    mov [c_pred + 8], eax
    mov [c_pred + 12], eax
    xor r14d, r14d              ; contatore degli MCU
    xor r12d, r12d              ; riga di MCU
.my:
    cmp r12d, [j_mcuy]
    jae .scandone
    xor r13d, r13d              ; colonna di MCU
.mx:
    cmp r13d, [j_mcux]
    jae .mynext
    mov eax, [j_ri]
    test eax, eax
    jz .mcu
    test r14d, r14d
    jz .mcu
    xor edx, edx
    mov eax, r14d
    div dword [j_ri]
    test edx, edx
    jnz .mcu
    mov qword [jbuf], 0         ; restart: salto fino al marcatore RSTn
    mov dword [jcnt], 0
    mov rsi, [j_p]
.rs:
    lea rax, [rsi + 1]
    cmp rax, [j_end]
    jae .rsd
    cmp byte [rsi], 0xFF
    jne .rs1
    movzx eax, byte [rsi + 1]
    sub eax, 0xD0
    cmp eax, 7
    jbe .rsf
.rs1:
    inc rsi
    jmp .rs
.rsf:
    add rsi, 2
.rsd:
    mov [j_p], rsi
    xor eax, eax
    mov [c_pred], eax
    mov [c_pred + 4], eax
    mov [c_pred + 8], eax
    mov [c_pred + 12], eax
.mcu:
    xor ebx, ebx                ; componente
.cc:
    cmp ebx, [j_nc]
    jae .mcud
    xor ebp, ebp                ; v
.cv:
    cmp ebp, [c_v + rbx * 4]
    jae .cnext
    xor r15d, r15d              ; h
.ch:
    cmp r15d, [c_h + rbx * 4]
    jae .cvnext
    mov edi, ebx
    call jblock
    mov eax, r12d
    imul eax, [c_v + rbx * 4]
    add eax, ebp
    shl eax, 3                  ; y
    imul eax, [c_stride + rbx * 4]
    mov ecx, r13d
    imul ecx, [c_h + rbx * 4]
    add ecx, r15d
    shl ecx, 3                  ; x
    add eax, ecx
    mov rdi, [c_plane + rbx * 8]
    add rdi, rax
    mov esi, [c_stride + rbx * 4]
    call jidct
    inc r15d
    jmp .ch
.cvnext:
    inc ebp
    jmp .cv
.cnext:
    inc ebx
    jmp .cc
.mcud:
    inc r14d
    inc r13d
    jmp .mx
.mynext:
    inc r12d
    jmp .my
.scandone:
    mov eax, [j_w]
    imul eax, [j_h]
    shl eax, 2
    mov edi, eax
    call img_alloc
    test rax, rax
    jz .fail
    mov [j_out], rax
    mov r15, rax
    xor r12d, r12d              ; y
.cy:
    cmp r12d, [j_h]
    jae .cdone
    xor r13d, r13d              ; x
.cx:
    cmp r13d, [j_w]
    jae .cynext
    xor ebx, ebx
    call jsample
    mov r8d, eax                ; Y
    cmp dword [j_nc], 1
    jne .c3
    mov edx, r8d
    mov ecx, r8d
    jmp .pack
.c3:
    mov ebx, 1
    call jsample
    mov r9d, eax                ; Cb
    mov ebx, 2
    call jsample
    mov r10d, eax               ; Cr
    cmp dword [j_rgb], 0
    jne .rgbdirect
    sub r9d, 128
    sub r10d, 128
    imul eax, r10d, 91881       ; R = Y + 1.402 Cr
    add eax, 32768
    sar eax, 16
    add eax, r8d
    call jclamp
    mov esi, eax
    imul eax, r9d, -22554       ; G = Y - 0.34414 Cb - 0.71414 Cr
    imul edx, r10d, -46802
    add eax, edx
    add eax, 32768
    sar eax, 16
    add eax, r8d
    call jclamp
    mov edx, eax
    imul eax, r9d, 116130       ; B = Y + 1.772 Cb
    add eax, 32768
    sar eax, 16
    add eax, r8d
    call jclamp
    mov ecx, eax
    mov r8d, esi
    jmp .pack
.rgbdirect:
    mov edx, r9d
    mov ecx, r10d
.pack:
    mov eax, r8d
    shl eax, 16
    shl edx, 8
    or eax, edx
    or eax, ecx
    or eax, 0xFF000000
    mov [r15], eax
    add r15, 4
    inc r13d
    jmp .cx
.cynext:
    inc r12d
    jmp .cy
.cdone:
    call jfree
    mov rax, [j_out]
    mov edx, [j_w]
    mov ecx, [j_h]
    jmp .ret
.fail:
    call jfree
    xor eax, eax
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; jsetup: MCU, piani (e coefficienti se progressivo) -> CF se non va
jsetup:
    push rbx
    mov eax, [j_hmax]
    shl eax, 3
    mov ecx, [j_w]
    add ecx, eax
    dec ecx
    xor edx, edx
    xchg eax, ecx
    div ecx
    mov [j_mcux], eax
    mov eax, [j_vmax]
    shl eax, 3
    mov ecx, [j_h]
    add ecx, eax
    dec ecx
    xor edx, edx
    xchg eax, ecx
    div ecx
    mov [j_mcuy], eax
    xor ebx, ebx
.pl:
    cmp ebx, [j_nc]
    jae .pld
    mov eax, [j_hmax]
    xor edx, edx
    div dword [c_h + rbx * 4]
    test edx, edx
    jnz .bad
    bsf ecx, eax
    mov edx, 1
    shl edx, cl
    cmp edx, eax
    jne .bad
    mov [c_shx + rbx * 4], ecx
    mov eax, [j_vmax]
    xor edx, edx
    div dword [c_v + rbx * 4]
    test edx, edx
    jnz .bad
    bsf ecx, eax
    mov edx, 1
    shl edx, cl
    cmp edx, eax
    jne .bad
    mov [c_shy + rbx * 4], ecx
    mov eax, [j_mcux]
    imul eax, [c_h + rbx * 4]
    shl eax, 3
    mov [c_stride + rbx * 4], eax
    mov ecx, [j_mcuy]
    imul ecx, [c_v + rbx * 4]
    shl ecx, 3
    mov [c_rows + rbx * 4], ecx
    imul eax, ecx
    mov edi, eax
    call img_alloc
    test rax, rax
    jz .bad
    mov [c_plane + rbx * 8], rax
    inc ebx
    jmp .pl
.pld:
    mov dword [j_rgb], 0        ; componenti 'R','G','B': nessuna trasformazione
    cmp dword [j_nc], 3
    jne .ok
    cmp dword [c_id], 'R'
    jne .ok
    cmp dword [c_id + 4], 'G'
    jne .ok
    cmp dword [c_id + 8], 'B'
    jne .ok
    mov dword [j_rgb], 1
.ok:
    cmp dword [j_prog], 0
    je .ok2
    xor ebx, ebx                ; coefficienti: 2 byte per pixel del piano
.cf:
    cmp ebx, [j_nc]
    jae .ok2
    mov edi, [c_stride + rbx * 4]
    imul edi, [c_rows + rbx * 4]
    shl rdi, 1
    call img_alloc
    test rax, rax
    jz .bad
    mov [c_coef + rbx * 8], rax
    inc ebx
    jmp .cf
.ok2:
    mov dword [j_setup], 1
    pop rbx
    clc
    ret
.bad:
    pop rbx
    stc
    ret

; jclamp: eax -> 0..255
jclamp:
    test eax, eax
    jns .a
    xor eax, eax
    ret
.a:
    cmp eax, 255
    jbe .b
    mov eax, 255
.b:
    ret

; jsample: ebx = componente, r13d = x, r12d = y -> eax
jsample:
    push rcx
    push rdx
    mov ecx, [c_shx + rbx * 4]
    mov eax, r13d
    shr eax, cl
    mov ecx, [c_shy + rbx * 4]
    mov edx, r12d
    shr edx, cl
    imul edx, [c_stride + rbx * 4]
    add eax, edx
    mov rdx, [c_plane + rbx * 8]
    movzx eax, byte [rdx + rax]
    pop rdx
    pop rcx
    ret

; ---------------------------------------------------------------------------
;  JPEG progressivo
; ---------------------------------------------------------------------------
; jrestart: al marcatore RSTn successivo, predittori e EOBRUN a zero
jrestart:
    push rsi
    mov qword [jbuf], 0
    mov dword [jcnt], 0
    mov rsi, [j_p]
.rs:
    lea rax, [rsi + 1]
    cmp rax, [j_end]
    jae .rsd
    cmp byte [rsi], 0xFF
    jne .rs1
    movzx eax, byte [rsi + 1]
    sub eax, 0xD0
    cmp eax, 7
    jbe .rsf
.rs1:
    inc rsi
    jmp .rs
.rsf:
    add rsi, 2
.rsd:
    mov [j_p], rsi
    xor eax, eax
    mov [c_pred], eax
    mov [c_pred + 4], eax
    mov [c_pred + 8], eax
    mov [c_pred + 12], eax
    mov [p_eob], eax
    pop rsi
    ret

; jscan_prog: una scansione (parametri in p_*), dai dati in j_p
jscan_prog:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov qword [jbuf], 0
    mov dword [jcnt], 0
    xor eax, eax
    mov [c_pred], eax
    mov [c_pred + 4], eax
    mov [c_pred + 8], eax
    mov [c_pred + 12], eax
    mov [p_eob], eax
    xor r14d, r14d              ; unita' decodificate (per i restart)
    cmp dword [p_ns], 1
    jne .inter
    ; un componente: i suoi blocchi, senza il riempimento degli MCU
    mov ebx, [p_comp]
    mov eax, [j_w]
    imul eax, [c_h + rbx * 4]
    add eax, [j_hmax]
    dec eax
    xor edx, edx
    div dword [j_hmax]
    add eax, 7
    shr eax, 3
    mov [rsp], eax              ; blocchi per riga
    mov eax, [j_h]
    imul eax, [c_v + rbx * 4]
    add eax, [j_vmax]
    dec eax
    xor edx, edx
    div dword [j_vmax]
    add eax, 7
    shr eax, 3
    mov [rsp + 4], eax          ; righe di blocchi
    xor r12d, r12d
.y1:
    cmp r12d, [rsp + 4]
    jae .done
    xor r13d, r13d
.x1:
    cmp r13d, [rsp]
    jae .y1n
    call .rst
    mov eax, [c_stride + rbx * 4]
    shr eax, 3                  ; blocchi per riga del piano
    imul eax, r12d
    add eax, r13d
    shl rax, 7
    mov rsi, [c_coef + rbx * 8]
    add rsi, rax
    mov edi, ebx
    call jpblock
    inc r14d
    inc r13d
    jmp .x1
.y1n:
    inc r12d
    jmp .y1
.inter:                         ; piu' componenti (solo DC): per MCU
    xor r12d, r12d
.my:
    cmp r12d, [j_mcuy]
    jae .done
    xor r13d, r13d
.mx:
    cmp r13d, [j_mcux]
    jae .myn
    call .rst
    xor r15d, r15d              ; componente della scansione
.cc:
    cmp r15d, [p_ns]
    jae .mxn
    mov ebx, [p_comp + r15 * 4]
    xor ebp, ebp                ; v
.cv:
    cmp ebp, [c_v + rbx * 4]
    jae .ccn
    mov dword [rsp + 8], 0      ; h
.ch:
    mov eax, [rsp + 8]
    cmp eax, [c_h + rbx * 4]
    jae .cvn
    mov eax, r12d
    imul eax, [c_v + rbx * 4]
    add eax, ebp                ; riga di blocchi
    mov ecx, [c_stride + rbx * 4]
    shr ecx, 3
    imul eax, ecx
    mov ecx, r13d
    imul ecx, [c_h + rbx * 4]
    add ecx, [rsp + 8]
    add eax, ecx
    shl rax, 7
    mov rsi, [c_coef + rbx * 8]
    add rsi, rax
    mov edi, ebx
    call jpblock
    inc dword [rsp + 8]
    jmp .ch
.cvn:
    inc ebp
    jmp .cv
.ccn:
    inc r15d
    jmp .cc
.mxn:
    inc r14d
    inc r13d
    jmp .mx
.myn:
    inc r12d
    jmp .my
.done:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.rst:                           ; restart prima dell'unita' r14d?
    mov eax, [j_ri]
    test eax, eax
    jz .rr
    test r14d, r14d
    jz .rr
    mov eax, r14d
    xor edx, edx
    div dword [j_ri]
    test edx, edx
    jnz .rr
    call jrestart
.rr:
    ret

; jpblock: edi = componente, rsi = blocco (64 word, zig-zag)
jpblock:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rsi
    mov ebx, edi
    mov ecx, [p_al]
    mov r14d, 1
    shl r14d, cl                ; p1
    mov r15d, -1
    shl r15d, cl                ; m1
    cmp dword [p_ss], 0
    jne .ac
    cmp dword [p_ah], 0
    jne .dcref
    mov eax, [c_td + rbx * 4]   ; DC, prima volta
    imul eax, HT_SIZE
    lea rdi, [ht + rax]
    call huffdec
    xor edx, edx
    test eax, eax
    jz .dc1
    cmp eax, 16
    ja .r
    mov ecx, eax
    call jext
    mov edx, eax
.dc1:
    add edx, [c_pred + rbx * 4]
    mov [c_pred + rbx * 4], edx
    mov ecx, [p_al]
    shl edx, cl
    mov [r12], dx
    jmp .r
.dcref:
    mov ecx, 1
    call jget
    test eax, eax
    jz .r
    or [r12], r14w
    jmp .r
.ac:
    mov eax, [c_ta + rbx * 4]
    add eax, 2
    imul eax, HT_SIZE
    lea r13, [ht + rax]
    mov ebx, [p_ss]             ; k
    cmp dword [p_ah], 0
    jne .acref
    cmp dword [p_eob], 0        ; AC, prima volta
    je .af
    dec dword [p_eob]
    jmp .r
.af:
    cmp ebx, [p_se]
    ja .r
    mov rdi, r13
    call huffdec
    mov ebp, eax
    shr ebp, 4                  ; r
    and eax, 15                 ; s
    jnz .afc
    cmp ebp, 15
    je .afz
    mov eax, 1                  ; EOBRUN
    mov ecx, ebp
    shl eax, cl
    dec eax
    mov [p_eob], eax
    test ebp, ebp
    jz .r
    call jget
    add [p_eob], eax
    jmp .r
.afz:
    add ebx, 16
    jmp .af
.afc:
    add ebx, ebp
    cmp ebx, 63
    ja .r
    mov ecx, eax
    call jext
    mov ecx, [p_al]
    shl eax, cl
    mov [r12 + rbx * 2], ax
    inc ebx
    jmp .af
.acref:
    cmp dword [p_eob], 0
    jne .eobp
.lp:
    cmp ebx, [p_se]
    ja .r
    mov rdi, r13
    call huffdec
    mov ebp, eax
    shr ebp, 4                  ; r
    and eax, 15                 ; s
    jz .s0
    mov ecx, 1
    call jget
    test eax, eax
    mov eax, r14d
    jnz .s1
    mov eax, r15d
.s1:
    mov [rsp], eax
    jmp .dw
.s0:
    mov dword [rsp], 0
    cmp ebp, 15
    je .dw
    mov eax, 1                  ; EOBRUN
    mov ecx, ebp
    shl eax, cl
    mov [p_eob], eax
    test ebp, ebp
    jz .eobp
    call jget
    add [p_eob], eax
    jmp .eobp
.dw:                            ; si saltano r coefficienti nulli, raffinando quelli non nulli
    movsx eax, word [r12 + rbx * 2]
    test eax, eax
    jz .zc
    call .refine
    jmp .nx
.zc:
    dec ebp
    js .brk
.nx:
    inc ebx
    cmp ebx, [p_se]
    jbe .dw
.brk:
    mov eax, [rsp]
    test eax, eax
    jz .nxs
    cmp ebx, 63
    ja .nxs
    mov [r12 + rbx * 2], ax
.nxs:
    inc ebx
    jmp .lp
.eobp:
    cmp ebx, [p_se]
    ja .eobd
    movsx eax, word [r12 + rbx * 2]
    test eax, eax
    jz .en
    call .refine
.en:
    inc ebx
    jmp .eobp
.eobd:
    dec dword [p_eob]
.r:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.refine:                        ; eax = coefficiente non nullo in k = ebx: un bit di correzione
    push rax
    mov ecx, 1
    call jget
    test eax, eax
    pop rax
    jz .rf
    test eax, r14d
    jnz .rf
    test eax, eax
    js .rneg
    add eax, r14d
    jmp .rs
.rneg:
    add eax, r15d
.rs:
    mov [r12 + rbx * 2], ax
.rf:
    ret

; jprog_finish: dequantizza e trasforma tutti i blocchi nei piani
jprog_finish:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    xor ebx, ebx
.c:
    cmp ebx, [j_nc]
    jae .d
    mov eax, [c_tq + rbx * 4]
    shl eax, 8
    lea r14, [qt + rax]
    xor r12d, r12d              ; riga di blocchi
.y:
    mov eax, [c_rows + rbx * 4]
    shr eax, 3
    cmp r12d, eax
    jae .cn
    xor r13d, r13d
.x:
    mov eax, [c_stride + rbx * 4]
    shr eax, 3
    cmp r13d, eax
    jae .yn
    imul eax, r12d
    add eax, r13d
    shl rax, 7
    mov rsi, [c_coef + rbx * 8]
    add rsi, rax
    xor ecx, ecx
.k:
    movsx eax, word [rsi + rcx * 2]
    imul eax, [r14 + rcx * 4]
    movzx edx, byte [zz + rcx]
    mov [jcoef + rdx * 4], eax
    inc ecx
    cmp ecx, 64
    jb .k
    mov eax, r12d
    shl eax, 3
    imul eax, [c_stride + rbx * 4]
    mov ecx, r13d
    shl ecx, 3
    add eax, ecx
    mov rdi, [c_plane + rbx * 8]
    add rdi, rax
    mov esi, [c_stride + rbx * 4]
    call jidct
    inc r13d
    jmp .x
.yn:
    inc r12d
    jmp .y
.cn:
    inc ebx
    jmp .c
.d:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
