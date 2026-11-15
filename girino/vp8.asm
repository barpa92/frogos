; =============================================================================
;  Girino - vp8.asm: decodificatore video VP8 (RFC 6386)
;
;  Tradotto dal decodificatore di riferimento dell'RFC ("dixie", sezione 20) e
;  confrontato con esso bit per bit (vedi girino/tests/vp8*.ivf).
;
;  vp8_decode(rdi = dati, rsi = byte) -> eax = 0 se il fotogramma e' decodificato, -1 se no.
;      Il risultato: vp8_y/vp8_u/vp8_v (primo pixel visibile), passi vp8_ys/vp8_uvs,
;      dimensioni vp8_w/vp8_h, vp8_shown = 1 se il fotogramma va mostrato.
;  vp8_ivf(rdi = file IVF, rsi = byte) -> eax = 0: decodifica tutti i fotogrammi e li
;      scrive in I420 sull'uscita standard (girino --vp8 FILE, per le prove)
;
;  Organizzazione: un fotogramma si decodifica macroblocco per macroblocco (modi dalla
;  partizione 0, coefficienti dalla partizione della riga, predizione + IDCT); il filtro
;  anti-blocchi passa alla fine su tutto il fotogramma, nello stesso ordine di dixie
;  (che lo fa con una riga di ritardo: la predizione intra usa i pixel non filtrati).
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "vp8tab.inc"
extern vp9_ivf

; --- decodificatore booleano ---------------------------------------------------
BD_PTR      equ 0
BD_END      equ 8
BD_VAL      equ 16
BD_RANGE    equ 20
BD_CNT      equ 24
BD_SIZE     equ 32

; --- informazioni di un macroblocco (come struct mb_info di dixie) ------------
MI_Y        equ 0               ; modo luma (DC_PRED..SPLITMV)
MI_UV       equ 1
MI_SKIP     equ 2
MI_SEG      equ 3
MI_REF      equ 4               ; 0 intra, 1 last, 2 golden, 3 altref
MI_PART     equ 5               ; partizione di SPLITMV
MI_BORDER   equ 6               ; servono pixel fuori dal riferimento
MI_MV       equ 8               ; dword: x (16 bit basso), y (16 bit alto), in quarti di pixel
MI_EOB      equ 12
MI_SPLIT    equ 16              ; 16 dword: modi dei sottoblocchi o i loro vettori
MI_SIZE     equ 80

; modi
B_PRED      equ 4
NEARESTMV   equ 5
NEARMV      equ 6
ZEROMV      equ 7
NEWMV       equ 8
SPLITMV     equ 9

; probabilita' entropiche (contigue, per salvarle e ripristinarle)
E_COEFF     equ 0               ; [4][8][3][11]
E_MV        equ 1056            ; [2][19]
E_YM        equ 1094
E_UVM       equ 1098
E_SIZE      equ 1104

BORDER      equ 32              ; bordo del luma (16 per il croma)

section .rodata
lci:        db 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8
aci:        db 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 4, 5, 4, 5, 6, 7, 6, 7, 8
bandoff:    db 0, 33, 66, 99, 198, 132, 165, 198, 198, 198, 198, 198, 198, 198, 198, 231
zigzag:     db 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15
; bit aggiuntivi delle categorie, dal piu' significativo, terminati da 0
cat1:       db 159, 0
cat2:       db 165, 145, 0
cat3:       db 173, 148, 140, 0
cat4:       db 176, 155, 140, 135, 0
cat5:       db 180, 157, 141, 134, 130, 0
cat6:       db 254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129, 0
ym2b:       db 0, 2, 3, 1       ; DC, V, H, TM -> B_DC, B_VE, B_HE, B_TM
; predizioni 4x4 dai bordi e[0..14] = L3 L3 L2 L1 L0 P A0..A7 A7 (L = sinistra, P = angolo,
; A = sopra): n = media a 3 centrata in n, 0x10|n = media a 2 di e[n], e[n+1], 0x20|n = e[n]
btab:
    db 6, 7, 8, 9,  6, 7, 8, 9,  6, 7, 8, 9,  6, 7, 8, 9                          ; VE
    db 4, 4, 4, 4,  3, 3, 3, 3,  2, 2, 2, 2,  1, 1, 1, 1                          ; HE
    db 7, 8, 9, 10,  8, 9, 10, 11,  9, 10, 11, 12,  10, 11, 12, 13                ; LD
    db 5, 6, 7, 8,  4, 5, 6, 7,  3, 4, 5, 6,  2, 3, 4, 5                          ; RD
    db 0x15, 0x16, 0x17, 0x18,  5, 6, 7, 8,  4, 0x15, 0x16, 0x17,  3, 5, 6, 7     ; VR
    db 0x16, 0x17, 0x18, 0x19,  7, 8, 9, 10,  0x17, 0x18, 0x19, 11,  8, 9, 10, 12 ; VL
    db 0x14, 5, 6, 7,  0x13, 4, 0x14, 5,  0x12, 3, 0x13, 4,  0x11, 2, 0x12, 3     ; HD
    db 0x13, 3, 0x12, 2,  0x12, 2, 0x11, 1,  0x11, 1, 0x21, 0x21,  0x21, 0x21, 0x21, 0x21 ; HU

; filtri per i sottopixel: 6 prese (versione 0) e bilineare (versioni 1-3)
f_six:      dw 0, 0, 128, 0, 0, 0,  0, -6, 123, 12, -1, 0,  2, -11, 108, 36, -8, 1,  0, -9, 93, 50, -6, 0
            dw 3, -16, 77, 77, -16, 3,  0, -6, 50, 93, -9, 0,  1, -8, 36, 108, -11, 2,  0, -1, 12, 123, -6, 0
f_bil:      dw 0, 0, 128, 0, 0, 0,  0, 0, 112, 16, 0, 0,  0, 0, 96, 32, 0, 0,  0, 0, 80, 48, 0, 0
            dw 0, 0, 64, 64, 0, 0,  0, 0, 48, 80, 0, 0,  0, 0, 32, 96, 0, 0,  0, 0, 16, 112, 0, 0

section .bss
alignb 16
v_emul:     resb 16 * 9         ; blocco 9x9 con i bordi del riferimento ripetuti
v_ft:       resb 4 * 9          ; primo passo del filtro
v_near:     resd 4              ; vettori dei vicini: migliore, piu' vicino, vicino
v_cnt:      resd 4
v_cmv:      resd 4              ; vettori del croma
v_mprobs:   resb 4
v_bl:       resd 1              ; limiti dei vettori (ottavi di pixel)
v_br:       resd 1
v_bt:       resd 1
v_bb:       resd 1
v_best:     resd 1
v_sl:       resd 1
v_sa:       resd 1
pb_w:       resd 1
pb_h:       resd 1
pb_base:    resq 1
pb_ry:      resq 1
pb_ru:      resq 1
pb_rv:      resq 1
v_coef:     resw 400            ; coefficienti del macroblocco: 25 blocchi x 16
v_tmp:      resw 16
v_ent:      resb E_SIZE
v_sav:      resb E_SIZE
v_bd0:      resb BD_SIZE
v_bdp:      resb 8 * BD_SIZE
v_left:     resb 16             ; contesti dei coefficienti a sinistra
v_px:       resd 8              ; p3 p2 p1 p0 q0 q1 q2 q3 del filtro
v_e:        resb 16
; intestazioni azzerate a ogni fotogramma chiave
v_hdr:
v_seg_en:   resd 1
v_seg_map:  resd 1
v_seg_data: resd 1
v_seg_abs:  resd 1
v_seg_q:    resd 4
v_seg_lf:   resd 4
v_seg_tp:   resd 1              ; 3 byte
v_lf_simple: resd 1
v_lf_level: resd 1
v_lf_sharp: resd 1
v_lf_delta: resd 1
v_lf_ref:   resd 4
v_lf_mode:  resd 4
v_hdr_end:
v_key:      resd 1
v_ver:      resd 1
v_p0sz:     resd 1
v_nparts:   resd 1
v_q:        resd 1
v_dq:       resd 5              ; y1dc y2dc y2ac uvdc uvac
v_fac:      resd 24             ; [segmento][Y1, UV, Y2][DC, AC]
v_rgf:      resd 1
v_rarf:     resd 1
v_cgf:      resd 1
v_carf:     resd 1
v_sbias:    resd 4
v_rent:     resd 1
v_rlast:    resd 1
v_skip_en:  resd 1
v_skip_p:   resd 1
v_pinter:   resd 1
v_plast:    resd 1
v_pgf:      resd 1
v_mbc:      resd 1
v_mbr:      resd 1
v_row:      resd 1
v_col:      resd 1
v_ref:      resd 4              ; cassetto di ogni riferimento: [0] corrente, last, golden, altref
v_mem:      resq 1
v_memsz:    resq 1
v_sy:       resq 4              ; piani dei 4 cassetti (primo pixel visibile)
v_su:       resq 4
v_sv:       resq 4
v_cy:       resq 1              ; piani del fotogramma corrente
v_cu:       resq 1
v_cv:       resq 1
v_mbi:      resq 1
v_above:    resq 1              ; contesti dei coefficienti sopra: 16 byte per colonna
v_out:      resq 1              ; I420 per vp8_ivf
lf_E:       resd 1
lf_I:       resd 1
lf_H:       resd 1
lf_kind:    resd 1              ; 0 bordo di macroblocco, 1 sottoblocco, 2 semplice
lf_L:       resd 1
global vp8_w, vp8_h, vp8_y, vp8_u, vp8_v, vp8_ys, vp8_uvs, vp8_shown
vp8_w:      resd 1
vp8_h:      resd 1
vp8_shown:  resd 1
vp8_y:      resq 1
vp8_u:      resq 1
vp8_v:      resq 1
vp8_ys:     resq 1
vp8_uvs:    resq 1

section .text
global vp8_decode, vp8_ivf, vp8_dump

; --- limiti -------------------------------------------------------------------
%macro CLAMP 1                  ; 0..255
    cmp %1, 255
    jbe %%ok
    sar %1, 31
    not %1
    and %1, 255
%%ok:
%endmacro
%macro SAT8 1                   ; -128..127
    cmp %1, -128
    jge %%a
    mov %1, -128
%%a:
    cmp %1, 127
    jle %%b
    mov %1, 127
%%b:
%endmacro
%macro CLAMPQ 1                 ; 0..127
    test %1, %1
    jns %%a
    xor %1, %1
%%a:
    cmp %1, 127
    jle %%b
    mov %1, 127
%%b:
%endmacro
%macro CLAMP63 1
    test %1, %1
    jns %%a
    xor %1, %1
%%a:
    cmp %1, 63
    jle %%b
    mov %1, 63
%%b:
%endmacro

; =============================================================================
;  Decodificatore booleano (RFC 6386 sezione 7)
; =============================================================================
; bd_init: rdi = decodificatore, rsi = dati, rdx = byte
bd_init:
    lea rax, [rsi + rdx]
    mov [rdi + BD_END], rax
    mov dword [rdi + BD_RANGE], 255
    mov dword [rdi + BD_CNT], 0
    cmp rdx, 2
    jb .short
    movzx eax, byte [rsi]
    shl eax, 8
    movzx ecx, byte [rsi + 1]
    or eax, ecx
    mov [rdi + BD_VAL], eax
    add rsi, 2
    mov [rdi + BD_PTR], rsi
    ret
.short:
    mov dword [rdi + BD_VAL], 0
    mov [rdi + BD_PTR], rax
    ret

; bd_get: rdi = decodificatore, esi = probabilita' -> eax = bit
; (cambia rcx, rdx, r8, r9; rdi e rsi restano)
bd_get:
    mov r8d, [rdi + BD_RANGE]
    lea eax, [r8 - 1]
    imul eax, esi
    shr eax, 8
    inc eax                     ; split
    mov edx, eax
    shl edx, 8
    mov ecx, [rdi + BD_VAL]
    cmp ecx, edx
    jae .one
    mov r8d, eax
    xor eax, eax
    jmp .norm
.one:
    sub ecx, edx
    sub r8d, eax
    mov eax, 1
.norm:
    cmp r8d, 128
    jae .st
    bsr edx, r8d                ; quanti bit servono per riportare range >= 128
    neg edx
    add edx, 7
    xchg ecx, edx               ; ecx = scorrimento, edx = valore
    shl edx, cl
    shl r8d, cl
    add ecx, [rdi + BD_CNT]
    cmp ecx, 8
    jb .nob
    sub ecx, 8                  ; entra un byte nuovo (dove sarebbe arrivato bit per bit)
    mov [rdi + BD_CNT], ecx
    mov r9, [rdi + BD_PTR]
    cmp r9, [rdi + BD_END]
    jae .eof
    inc qword [rdi + BD_PTR]
    movzx r9d, byte [r9]
    shl r9d, cl
    or edx, r9d
.eof:
    mov [rdi + BD_VAL], edx
    mov [rdi + BD_RANGE], r8d
    ret
.nob:
    mov [rdi + BD_CNT], ecx
    mov [rdi + BD_VAL], edx
    mov [rdi + BD_RANGE], r8d
    ret
.st:
    mov [rdi + BD_VAL], ecx
    mov [rdi + BD_RANGE], r8d
    ret

; bd_lit: rdi, esi = bit -> eax (intero senza segno, dal bit piu' significativo)
bd_lit:
    push rbx
    push r12
    mov r12d, esi
    xor ebx, ebx
.l:
    test r12d, r12d
    jz .d
    mov esi, 128
    call bd_get
    add ebx, ebx
    or ebx, eax
    dec r12d
    jmp .l
.d:
    mov eax, ebx
    pop r12
    pop rbx
    ret

; bd_mint: rdi, esi = bit -> eax: 0 se il primo bit e' 0, altrimenti valore e segno
bd_mint:
    push rbx
    mov ebx, esi
    mov esi, 128
    call bd_get
    test eax, eax
    jz .z
    mov esi, ebx
    call bd_lit
    mov ebx, eax
    mov esi, 128
    call bd_get
    test eax, eax
    jz .p
    neg ebx
.p:
    mov eax, ebx
.z:
    pop rbx
    ret

; bd_tree: rdi, rsi = albero (byte con segno), rdx = probabilita' -> eax = foglia
bd_tree:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    xor ebx, ebx
.l:
    mov eax, ebx
    shr eax, 1
    movzx esi, byte [r13 + rax]
    call bd_get
    add eax, ebx
    movsx ebx, byte [r12 + rax]
    test ebx, ebx
    jg .l
    neg ebx
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret

%macro BIT 0
    lea rdi, [v_bd0]
    mov esi, 128
    call bd_get
%endmacro
%macro LIT 1
    lea rdi, [v_bd0]
    mov esi, %1
    call bd_lit
%endmacro
%macro MINT 1
    lea rdi, [v_bd0]
    mov esi, %1
    call bd_mint
%endmacro

; =============================================================================
;  Memoria: 4 fotogrammi (corrente + 3 riferimenti), informazioni dei macroblocchi
; =============================================================================
; vp8_alloc: eax = larghezza, ecx = altezza -> CF se manca memoria
vp8_alloc:
    push rbx
    push r12
    push r13
    push r14
    mov [vp8_w], eax
    mov [vp8_h], ecx
    add eax, 15
    shr eax, 4
    mov [v_mbc], eax
    add ecx, 15
    shr ecx, 4
    mov [v_mbr], ecx
    mov rdi, [v_mem]
    test rdi, rdi
    jz .a
    mov rsi, [v_memsz]
    SYS 11
    mov qword [v_mem], 0
.a:
    mov eax, [v_mbc]
    shl eax, 4
    add eax, 2 * BORDER + 15
    and eax, ~15
    mov [vp8_ys], rax
    shr eax, 1
    mov [vp8_uvs], rax
    mov eax, [v_mbr]
    shl eax, 4
    add eax, 2 * BORDER
    imul rax, [vp8_ys]
    mov r12, rax                ; byte del luma
    mov eax, [v_mbr]
    shl eax, 3
    add eax, BORDER
    imul rax, [vp8_uvs]
    mov r13, rax                ; byte di un croma
    lea rbx, [r12 + r13 * 2 + 63]
    and rbx, ~63                ; un cassetto
    mov eax, [v_mbc]
    inc eax
    mov ecx, [v_mbr]
    inc ecx
    imul eax, ecx
    inc eax
    imul rax, rax, MI_SIZE
    add rax, 63
    and rax, ~63
    mov r14, rax                ; informazioni dei macroblocchi
    lea rsi, [rbx * 4 + r14]
    mov eax, [v_mbc]
    shl eax, 4
    add rsi, rax                ; contesti sopra
    mov eax, [vp8_w]
    imul eax, [vp8_h]
    add rsi, rax
    mov eax, [vp8_w]
    inc eax
    shr eax, 1
    mov ecx, [vp8_h]
    inc ecx
    shr ecx, 1
    imul eax, ecx
    lea rsi, [rsi + rax * 2 + 64]   ; I420 d'uscita
    mov [v_memsz], rsi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .fail
    mov [v_mem], rax
    xor ecx, ecx
.slot:
    mov rdx, [vp8_ys]           ; y = base + BORDER righe + BORDER colonne
    imul rdx, rdx, BORDER
    lea rdx, [rax + rdx + BORDER]
    lea rdi, [v_sy]
    mov [rdi + rcx * 8], rdx
    mov rdx, [vp8_uvs]
    imul rdx, rdx, BORDER / 2
    lea rdx, [rdx + BORDER / 2]
    lea rsi, [rax + r12]
    add rsi, rdx
    lea rdi, [v_su]
    mov [rdi + rcx * 8], rsi
    add rsi, r13
    lea rdi, [v_sv]
    mov [rdi + rcx * 8], rsi
    add rax, rbx
    inc ecx
    cmp ecx, 4
    jb .slot
    mov [v_mbi], rax
    add rax, r14
    mov [v_above], rax
    mov ecx, [v_mbc]
    shl ecx, 4
    add rax, rcx
    mov [v_out], rax
    mov dword [v_ref], -1
    mov dword [v_ref + 4], -1
    mov dword [v_ref + 8], -1
    mov dword [v_ref + 12], -1
    clc
    jmp .r
.fail:
    mov qword [v_mem], 0
    mov qword [v_mbi], 0
    mov dword [vp8_w], 0
    stc
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Un fotogramma
; =============================================================================
vp8_decode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    cmp r13, 3
    jb .bad
    movzx eax, byte [r12]
    movzx ecx, byte [r12 + 1]
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [r12 + 2]
    shl ecx, 16
    or eax, ecx
    mov ecx, eax
    and ecx, 1
    xor ecx, 1
    mov [v_key], ecx
    mov ecx, eax
    shr ecx, 1
    and ecx, 3
    mov [v_ver], ecx
    test eax, 8                 ; sperimentale
    jnz .bad
    mov ecx, eax
    shr ecx, 4
    and ecx, 1
    mov [vp8_shown], ecx
    shr eax, 5
    mov [v_p0sz], eax
    lea rbx, [r12 + 3]
    sub r13, 3
    cmp dword [v_key], 0
    je .inter
    cmp r13, 7
    jb .bad
    cmp byte [rbx], 0x9d
    jne .bad
    cmp byte [rbx + 1], 0x01
    jne .bad
    cmp byte [rbx + 2], 0x2a
    jne .bad
    movzx eax, word [rbx + 3]
    and eax, 0x3fff
    movzx ecx, word [rbx + 5]
    and ecx, 0x3fff
    test eax, eax
    jz .bad
    test ecx, ecx
    jz .bad
    add rbx, 7
    sub r13, 7
    cmp qword [v_mbi], 0
    je .resize
    cmp eax, [vp8_w]
    jne .resize
    cmp ecx, [vp8_h]
    je .sized
.resize:
    call vp8_alloc
    jc .bad
    jmp .sized
.inter:
    cmp qword [v_mbi], 0        ; nessun fotogramma chiave ancora
    je .bad
    cmp dword [v_ref + 4], 0
    jl .bad
.sized:
    mov eax, [v_p0sz]
    cmp rax, r13
    jae .bad
    lea rdi, [v_bd0]
    mov rsi, rbx
    mov edx, [v_p0sz]
    call bd_init
    cmp dword [v_key], 0
    je .seg
    LIT 2                       ; spazio dei colori e tipo di saturazione: si ignorano
    lea rdi, [v_hdr]
    mov ecx, v_hdr_end - v_hdr
    xor eax, eax
    rep stosb
    ; --- segmentazione
.seg:
    BIT
    mov [v_seg_en], eax
    test eax, eax
    jnz .segon
    mov dword [v_seg_map], 0
    mov dword [v_seg_data], 0
    jmp .lf
.segon:
    BIT
    mov [v_seg_map], eax
    BIT
    mov [v_seg_data], eax
    test eax, eax
    jz .segmap
    BIT
    mov [v_seg_abs], eax
    xor r14d, r14d
.sq:
    MINT 7
    lea rcx, [v_seg_q]
    mov [rcx + r14 * 4], eax
    inc r14d
    cmp r14d, 4
    jb .sq
    xor r14d, r14d
.sl:
    MINT 6
    lea rcx, [v_seg_lf]
    mov [rcx + r14 * 4], eax
    inc r14d
    cmp r14d, 4
    jb .sl
.segmap:
    cmp dword [v_seg_map], 0
    je .lf
    xor r14d, r14d
.stp:
    BIT
    mov ecx, 255
    test eax, eax
    jz .stp1
    LIT 8
    mov ecx, eax
.stp1:
    lea rax, [v_seg_tp]
    mov [rax + r14], cl
    inc r14d
    cmp r14d, 3
    jb .stp
    ; --- filtro anti-blocchi
.lf:
    BIT
    mov [v_lf_simple], eax
    LIT 6
    mov [v_lf_level], eax
    LIT 3
    mov [v_lf_sharp], eax
    BIT
    mov [v_lf_delta], eax
    test eax, eax
    jz .parts
    BIT
    test eax, eax
    jz .parts
    xor r14d, r14d              ; le differenze non aggiornate restano (come libvpx)
.ld:
    BIT
    test eax, eax
    jz .ld1
    LIT 6
    mov r15d, eax
    BIT
    test eax, eax
    jz .ld0
    neg r15d
.ld0:
    lea rcx, [v_lf_ref]
    mov [rcx + r14 * 4], r15d
.ld1:
    inc r14d
    cmp r14d, 8                 ; 4 per riferimento, poi 4 per modo (contigui)
    jb .ld
    ; --- partizioni dei coefficienti
.parts:
    LIT 2
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    mov [v_nparts], eax
    mov ecx, [v_p0sz]
    lea r14, [rbx + rcx]        ; dopo la partizione 0
    sub r13, rcx                ; byte rimasti
    lea eax, [rax + rax * 2 - 3]
    cmp r13, rax
    jb .bad
    lea r15, [r14 + rax]        ; dati della prima partizione
    sub r13, rax
    xor ebp, ebp
.pl:
    mov eax, [v_nparts]
    dec eax
    cmp ebp, eax
    je .plast
    movzx edx, word [r14]
    movzx eax, byte [r14 + 2]
    shl eax, 16
    or edx, eax
    add r14, 3
    jmp .pset
.plast:
    mov rdx, r13
.pset:
    cmp rdx, r13
    ja .bad
    sub r13, rdx
    imul edi, ebp, BD_SIZE
    lea rax, [v_bdp]
    add rdi, rax
    mov rsi, r15
    add r15, rdx
    call bd_init
    inc ebp
    cmp ebp, [v_nparts]
    jb .pl
    ; --- quantizzatori
    LIT 7
    mov [v_q], eax
    xor r14d, r14d
.dq:
    MINT 4
    lea rcx, [v_dq]
    mov [rcx + r14 * 4], eax
    inc r14d
    cmp r14d, 5
    jb .dq
    ; --- riferimenti
    cmp dword [v_key], 0
    je .refi
    mov dword [v_rgf], 1
    mov dword [v_rarf], 1
    mov dword [v_cgf], 0
    mov dword [v_carf], 0
    mov dword [v_sbias + 8], 0
    mov dword [v_sbias + 12], 0
    BIT
    mov [v_rent], eax
    mov dword [v_rlast], 1
    jmp .ent
.refi:
    BIT
    mov [v_rgf], eax
    BIT
    mov [v_rarf], eax
    xor eax, eax
    cmp dword [v_rgf], 0
    jne .cg
    LIT 2
.cg:
    mov [v_cgf], eax
    xor eax, eax
    cmp dword [v_rarf], 0
    jne .ca
    LIT 2
.ca:
    mov [v_carf], eax
    BIT
    mov [v_sbias + 8], eax
    BIT
    mov [v_sbias + 12], eax
    BIT
    mov [v_rent], eax
    BIT
    mov [v_rlast], eax
    ; --- probabilita'
.ent:
    cmp dword [v_key], 0
    je .ent1
    lea rdi, [v_ent + E_COEFF]
    lea rsi, [vt_coeff_def]
    mov ecx, 1056
    rep movsb
    lea rdi, [v_ent + E_MV]
    lea rsi, [vt_mv_def]
    mov ecx, 38
    rep movsb
    lea rdi, [v_ent + E_YM]
    lea rsi, [vt_ymode_def]
    mov ecx, 4
    rep movsb
    lea rdi, [v_ent + E_UVM]
    lea rsi, [vt_uvmode_def]
    mov ecx, 3
    rep movsb
.ent1:
    cmp dword [v_rent], 0
    jne .ent2
    lea rdi, [v_sav]            ; questo fotogramma non le conserva: si salvano
    lea rsi, [v_ent]
    mov ecx, E_SIZE
    rep movsb
.ent2:
    xor r14d, r14d
.cu:
    lea rax, [vt_coeff_upd]
    movzx esi, byte [rax + r14]
    lea rdi, [v_bd0]
    call bd_get
    test eax, eax
    jz .cu1
    LIT 8
    lea rcx, [v_ent + E_COEFF]
    mov [rcx + r14], al
.cu1:
    inc r14d
    cmp r14d, 1056
    jb .cu
    BIT
    mov [v_skip_en], eax
    xor eax, eax
    cmp dword [v_skip_en], 0
    je .sk
    LIT 8
.sk:
    mov [v_skip_p], eax
    cmp dword [v_key], 0
    jne .hdone
    LIT 8
    mov [v_pinter], eax
    LIT 8
    mov [v_plast], eax
    LIT 8
    mov [v_pgf], eax
    BIT
    test eax, eax
    jz .ym
    xor r14d, r14d
.ym1:
    LIT 8
    lea rcx, [v_ent + E_YM]
    mov [rcx + r14], al
    inc r14d
    cmp r14d, 4
    jb .ym1
.ym:
    BIT
    test eax, eax
    jz .uvm
    xor r14d, r14d
.uvm1:
    LIT 8
    lea rcx, [v_ent + E_UVM]
    mov [rcx + r14], al
    inc r14d
    cmp r14d, 3
    jb .uvm1
.uvm:
    xor r14d, r14d
.mvu:
    lea rax, [vt_mv_upd]
    movzx esi, byte [rax + r14]
    lea rdi, [v_bd0]
    call bd_get
    test eax, eax
    jz .mvu1
    LIT 7
    add eax, eax
    jnz .mvu0
    mov eax, 1
.mvu0:
    lea rcx, [v_ent + E_MV]
    mov [rcx + r14], al
.mvu1:
    inc r14d
    cmp r14d, 38
    jb .mvu
.hdone:
    call dequant_init
    ; --- il cassetto del fotogramma corrente: uno che non sia un riferimento
    xor eax, eax
.fs:
    cmp eax, [v_ref + 4]
    je .fs1
    cmp eax, [v_ref + 8]
    je .fs1
    cmp eax, [v_ref + 12]
    jne .fs2
.fs1:
    inc eax
    jmp .fs
.fs2:
    mov [v_ref], eax
    lea rcx, [v_sy]
    mov rdx, [rcx + rax * 8]
    mov [v_cy], rdx
    lea rcx, [v_su]
    mov rdx, [rcx + rax * 8]
    mov [v_cu], rdx
    lea rcx, [v_sv]
    mov rdx, [rcx + rax * 8]
    mov [v_cv], rdx
    ; --- i macroblocchi
    mov rdi, [v_above]
    mov ecx, [v_mbc]
    shl ecx, 4
    xor eax, eax
    rep stosb
    mov dword [v_row], 0
.rowl:
    mov eax, [v_row]
    cmp eax, [v_mbr]
    jae .rows
    xor eax, eax
    mov [v_left], rax
    mov [v_left + 8], rax
    mov dword [v_col], 0
.coll:
    mov eax, [v_col]
    cmp eax, [v_mbc]
    jae .rowend
    call decode_mb
    test eax, eax
    jnz .bad
    inc dword [v_col]
    jmp .coll
.rowend:                        ; 4 pixel a destra dell'ultima riga, per i modi 4x4
    mov eax, [v_row]
    shl eax, 4
    add eax, 15
    imul rax, [vp8_ys]
    add rax, [v_cy]
    mov ecx, [v_mbc]
    shl ecx, 4
    add rax, rcx
    movzx edx, byte [rax - 1]
    imul edx, edx, 0x01010101
    mov [rax], edx
    inc dword [v_row]
    jmp .rowl
.rows:
    cmp dword [v_lf_level], 0
    je .nolf
    call lf_frame
.nolf:
    cmp dword [v_rent], 0
    jne .refs
    lea rdi, [v_ent]
    lea rsi, [v_sav]
    mov ecx, E_SIZE
    rep movsb
    ; --- aggiornamento dei riferimenti (prima altref, poi golden, come libvpx)
.refs:
    mov eax, [v_carf]
    cmp eax, 1
    jne .ca2
    mov eax, [v_ref + 4]
    mov [v_ref + 12], eax
    jmp .cg0
.ca2:
    cmp eax, 2
    jne .cg0
    mov eax, [v_ref + 8]
    mov [v_ref + 12], eax
.cg0:
    mov eax, [v_cgf]
    cmp eax, 1
    jne .cg2
    mov eax, [v_ref + 4]
    mov [v_ref + 8], eax
    jmp .rf
.cg2:
    cmp eax, 2
    jne .rf
    mov eax, [v_ref + 12]
    mov [v_ref + 8], eax
.rf:
    mov eax, [v_ref]
    cmp dword [v_rgf], 0
    je .rf1
    mov [v_ref + 8], eax
.rf1:
    cmp dword [v_rarf], 0
    je .rf2
    mov [v_ref + 12], eax
.rf2:
    cmp dword [v_rlast], 0
    je .rf3
    mov [v_ref + 4], eax
.rf3:
    mov rax, [v_cy]
    mov [vp8_y], rax
    mov rax, [v_cu]
    mov [vp8_u], rax
    mov rax, [v_cv]
    mov [vp8_v], rax
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; dequant_init: fattori per ogni segmento (sempre ricalcolati, come libvpx)
dequant_init:
    push rbx
    xor ebx, ebx
.l:
    mov eax, [v_q]
    cmp dword [v_seg_en], 0
    je .q
    lea rcx, [v_seg_q]
    mov ecx, [rcx + rbx * 4]
    cmp dword [v_seg_abs], 0
    je .rel
    mov eax, ecx
    jmp .q
.rel:
    add eax, ecx
.q:
    imul edi, ebx, 24
    lea rcx, [v_fac]
    add rdi, rcx                ; fattori del segmento
    lea r8, [vt_dcq]
    lea r9, [vt_acq]
    mov ecx, eax                ; Y1 DC
    add ecx, [v_dq]
    CLAMPQ ecx
    movzx edx, word [r8 + rcx * 2]
    mov [rdi], edx
    mov ecx, eax                ; Y1 AC
    CLAMPQ ecx
    movzx edx, word [r9 + rcx * 2]
    mov [rdi + 4], edx
    mov ecx, eax                ; UV DC (al massimo 132)
    add ecx, [v_dq + 12]
    CLAMPQ ecx
    movzx edx, word [r8 + rcx * 2]
    cmp edx, 132
    jbe .uv
    mov edx, 132
.uv:
    mov [rdi + 8], edx
    mov ecx, eax                ; UV AC
    add ecx, [v_dq + 16]
    CLAMPQ ecx
    movzx edx, word [r9 + rcx * 2]
    mov [rdi + 12], edx
    mov ecx, eax                ; Y2 DC * 2
    add ecx, [v_dq + 4]
    CLAMPQ ecx
    movzx edx, word [r8 + rcx * 2]
    add edx, edx
    mov [rdi + 16], edx
    mov ecx, eax                ; Y2 AC * 155 / 100 (almeno 8)
    add ecx, [v_dq + 8]
    CLAMPQ ecx
    movzx eax, word [r9 + rcx * 2]
    imul eax, eax, 155
    xor edx, edx
    mov ecx, 100
    div ecx
    cmp eax, 8
    jge .y2
    mov eax, 8
.y2:
    mov [rdi + 20], eax
    inc ebx
    cmp dword [v_seg_en], 0
    je .r
    cmp ebx, 4
    jb .l
.r:
    pop rbx
    ret

; mb_ptr: eax = riga, ecx = colonna -> rax = informazioni del macroblocco
; (prima di ogni riga e di ogni colonna c'e' un elemento di bordo, a zero)
mb_ptr:
    inc eax
    mov edx, [v_mbc]
    inc edx
    imul eax, edx
    add eax, ecx
    inc eax
    imul rax, rax, MI_SIZE
    add rax, [v_mbi]
    ret

; =============================================================================
;  Un macroblocco: modi, coefficienti, ricostruzione
; =============================================================================
decode_mb:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov eax, [v_row]
    mov ecx, [v_col]
    call mb_ptr
    mov rbx, rax
    cmp dword [v_seg_map], 0
    je .noseg
    lea rdi, [v_bd0]
    movzx esi, byte [v_seg_tp]
    call bd_get
    test eax, eax
    jz .s01
    lea rdi, [v_bd0]
    movzx esi, byte [v_seg_tp + 2]
    call bd_get
    add eax, 2
    jmp .sset
.s01:
    lea rdi, [v_bd0]
    movzx esi, byte [v_seg_tp + 1]
    call bd_get
.sset:
    mov [rbx + MI_SEG], al
.noseg:
    xor eax, eax
    cmp dword [v_skip_en], 0
    je .sk
    lea rdi, [v_bd0]
    mov esi, [v_skip_p]
    call bd_get
.sk:
    mov [rbx + MI_SKIP], al
    cmp dword [v_key], 0
    je .inter
    cmp dword [v_seg_map], 0
    jne .kfm
    mov byte [rbx + MI_SEG], 0
.kfm:
    call kf_modes
    jmp .tok
.inter:
    call inter_modes
.tok:
    lea rdi, [v_coef]
    xor eax, eax
    mov ecx, 100
    rep stosq
    mov ecx, [v_col]
    shl ecx, 4
    mov rdx, [v_above]
    add rdx, rcx
    movzx esi, byte [rbx + MI_Y]
    cmp byte [rbx + MI_SKIP], 0
    je .dec
    mov qword [v_left], 0       ; saltato: i contesti tornano a zero
    mov qword [rdx], 0
    cmp esi, B_PRED
    je .nr
    cmp esi, SPLITMV
    je .nr
    mov byte [v_left + 8], 0
    mov byte [rdx + 8], 0
.nr:
    mov dword [rbx + MI_EOB], 0
    jmp .rec
.dec:
    mov eax, [v_row]
    mov ecx, [v_nparts]
    dec ecx
    and eax, ecx
    imul eax, eax, BD_SIZE
    lea rdi, [v_bdp]
    add rdi, rax
    xor eax, eax
    cmp dword [v_seg_en], 0
    je .f0
    movzx eax, byte [rbx + MI_SEG]
.f0:
    imul eax, eax, 24
    lea r8, [v_fac]
    add r8, rax
    call mb_tokens
    mov [rbx + MI_EOB], eax
.rec:
    call recon
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; --- modi di un fotogramma chiave (rbx = macroblocco) --------------------------
kf_modes:
    push r12
    push r13
    push r14
    lea rdi, [v_bd0]
    lea rsi, [vt_kf_ytree]
    lea rdx, [vt_kf_ymode]
    call bd_tree
    mov [rbx + MI_Y], al
    cmp eax, B_PRED
    jne .uv
    xor r12d, r12d
.bl:
    mov eax, r12d
    call above_bmode
    mov r13d, eax
    mov eax, r12d
    call left_bmode
    imul r13d, r13d, 10
    add r13d, eax
    imul r13d, r13d, 9
    lea rdx, [vt_kf_bmode]
    add rdx, r13
    lea rdi, [v_bd0]
    lea rsi, [vt_btree]
    call bd_tree
    mov [rbx + MI_SPLIT + r12 * 4], eax
    inc r12d
    cmp r12d, 16
    jb .bl
.uv:
    lea rdi, [v_bd0]
    lea rsi, [vt_uvtree]
    lea rdx, [vt_kf_uvmode]
    call bd_tree
    mov [rbx + MI_UV], al
    mov dword [rbx + MI_MV], 0
    mov byte [rbx + MI_REF], 0
    pop r14
    pop r13
    pop r12
    ret

; above_bmode / left_bmode: eax = sottoblocco -> eax = modo 4x4 del vicino (contesto)
above_bmode:
    cmp eax, 4
    jae .own
    mov ecx, [v_mbc]
    inc ecx
    imul ecx, ecx, MI_SIZE
    mov rdx, rbx
    sub rdx, rcx
    movzx ecx, byte [rdx + MI_Y]
    cmp ecx, B_PRED
    je .split
    lea rdx, [ym2b]
    movzx eax, byte [rdx + rcx]
    ret
.split:
    mov eax, [rdx + rax * 4 + MI_SPLIT + 48]
    ret
.own:
    mov eax, [rbx + rax * 4 + MI_SPLIT - 16]
    ret

left_bmode:
    test eax, 3
    jnz .own
    lea rdx, [rbx - MI_SIZE]
    movzx ecx, byte [rdx + MI_Y]
    cmp ecx, B_PRED
    je .split
    lea rdx, [ym2b]
    movzx eax, byte [rdx + rcx]
    ret
.split:
    mov eax, [rdx + rax * 4 + MI_SPLIT + 12]
    ret
.own:
    mov eax, [rbx + rax * 4 + MI_SPLIT - 4]
    ret

; --- modi di un fotogramma inter (rbx = macroblocco) ----------------------------
inter_modes:
    push r12
    push r13
    push r14
    lea rdi, [v_bd0]
    mov esi, [v_pinter]
    call bd_get
    test eax, eax
    jnz .inter
    lea rdi, [v_bd0]            ; intra, con le probabilita' dell'intestazione
    lea rsi, [vt_ytree]
    lea rdx, [v_ent + E_YM]
    call bd_tree
    mov [rbx + MI_Y], al
    cmp eax, B_PRED
    jne .iuv
    xor r12d, r12d
.ib:
    lea rdi, [v_bd0]
    lea rsi, [vt_btree]
    lea rdx, [vt_bmode_def]
    call bd_tree
    mov [rbx + MI_SPLIT + r12 * 4], eax
    inc r12d
    cmp r12d, 16
    jb .ib
.iuv:
    lea rdi, [v_bd0]
    lea rsi, [vt_uvtree]
    lea rdx, [v_ent + E_UVM]
    call bd_tree
    mov [rbx + MI_UV], al
    mov dword [rbx + MI_MV], 0
    mov byte [rbx + MI_REF], 0
    jmp .r
.inter:
    lea rdi, [v_bd0]
    mov esi, [v_plast]
    call bd_get
    mov r12d, 1                 ; last
    test eax, eax
    jz .ref
    lea rdi, [v_bd0]
    mov esi, [v_pgf]
    call bd_get
    lea r12d, [rax + 2]         ; golden o altref
.ref:
    mov [rbx + MI_REF], r12b
    call find_near
    lea rsi, [vt_mvcnt]
    lea rdi, [v_mprobs]
    lea rdx, [v_cnt]
%assign i 0
%rep 4
    mov eax, [rdx + 4 * i]
    movzx eax, byte [rsi + rax * 4 + i]
    mov [rdi + i], al
%assign i i + 1
%endrep
    lea rdi, [v_bd0]
    lea rsi, [vt_mvreftree]
    lea rdx, [v_mprobs]
    call bd_tree
    mov [rbx + MI_Y], al
    mov [rbx + MI_UV], al
    mov r13d, eax
    mov eax, [v_col]            ; limiti: un macroblocco oltre il bordo
    inc eax
    shl eax, 7
    neg eax
    mov [v_bl], eax
    mov eax, [v_mbc]
    sub eax, [v_col]
    shl eax, 7
    mov [v_br], eax
    mov eax, [v_row]
    inc eax
    shl eax, 7
    neg eax
    mov [v_bt], eax
    mov eax, [v_mbr]
    sub eax, [v_row]
    shl eax, 7
    mov [v_bb], eax
    cmp r13d, NEARESTMV
    jne .m1
    mov eax, [v_near + 4]
    call clamp_mv
    jmp .set
.m1:
    cmp r13d, NEARMV
    jne .m2
    mov eax, [v_near + 8]
    call clamp_mv
    jmp .set
.m2:
    xor eax, eax
    cmp r13d, ZEROMV
    je .set
    mov eax, [v_near]
    call clamp_mv
    mov [v_best], eax
    cmp r13d, NEWMV
    jne .split
    call read_mv
    mov ecx, [v_best]
    call mv_add
    jmp .set
.split:
    call split_mv
    mov eax, [rbx + MI_SPLIT + 60]
.set:
    mov [rbx + MI_MV], eax
.r:
    pop r14
    pop r13
    pop r12
    ret

; mv_add: eax + ecx, componente per componente (16 bit)
mv_add:
    mov edx, eax
    add dx, cx
    shr eax, 16
    shr ecx, 16
    add ax, cx
    shl eax, 16
    movzx edx, dx
    or eax, edx
    ret

; clamp_mv: eax = vettore -> eax, dentro v_bl..v_br, v_bt..v_bb
clamp_mv:
    movsx ecx, ax
    cmp ecx, [v_bl]
    jge .x1
    mov ecx, [v_bl]
.x1:
    cmp ecx, [v_br]
    jle .x2
    mov ecx, [v_br]
.x2:
    sar eax, 16
    cmp eax, [v_bt]
    jge .y1
    mov eax, [v_bt]
.y1:
    cmp eax, [v_bb]
    jle .y2
    mov eax, [v_bb]
.y2:
    shl eax, 16
    movzx ecx, cx
    or eax, ecx
    ret

; read_mv -> eax: prima la componente verticale, poi l'orizzontale
read_mv:
    push rbx
    lea rsi, [v_ent + E_MV]
    call mv_comp
    mov ebx, eax
    lea rsi, [v_ent + E_MV + 19]
    call mv_comp
    shl ebx, 16
    movzx eax, ax
    or eax, ebx
    pop rbx
    ret

; mv_comp: rsi = 19 probabilita' -> eax (gia' moltiplicato per 2)
mv_comp:
    push rbx
    push r12
    mov r12, rsi
    lea rdi, [v_bd0]
    movzx esi, byte [r12]
    call bd_get
    test eax, eax
    jz .short
    xor ebx, ebx                ; lungo: bit 0-2, poi 9..4, poi forse il 3
%assign i 0
%rep 3
    lea rdi, [v_bd0]
    movzx esi, byte [r12 + 9 + i]
    call bd_get
    shl eax, i
    or ebx, eax
%assign i i + 1
%endrep
%assign i 9
%rep 6
    lea rdi, [v_bd0]
    movzx esi, byte [r12 + 9 + i]
    call bd_get
    shl eax, i
    or ebx, eax
%assign i i - 1
%endrep
    test ebx, 0xFFF0
    jz .add8
    lea rdi, [v_bd0]
    movzx esi, byte [r12 + 12]
    call bd_get
    test eax, eax
    jz .sgn
.add8:
    add ebx, 8
    jmp .sgn
.short:
    lea rdi, [v_bd0]
    lea rsi, [vt_smvtree]
    lea rdx, [r12 + 2]
    call bd_tree
    mov ebx, eax
.sgn:
    test ebx, ebx
    jz .z
    lea rdi, [v_bd0]
    movzx esi, byte [r12 + 1]
    call bd_get
    test eax, eax
    jz .z
    neg ebx
.z:
    lea eax, [rbx * 2]
    pop r12
    pop rbx
    ret

; bias: rdi = vicino, eax = suo vettore -> eax, invertito se i riferimenti hanno segni diversi
bias:
    push r10
    lea r10, [v_sbias]
    movzx ecx, byte [rdi + MI_REF]
    mov ecx, [r10 + rcx * 4]
    movzx edx, byte [rbx + MI_REF]
    xor ecx, [r10 + rdx * 4]
    pop r10
    jz .r
    mov ecx, eax
    neg cx
    shr eax, 16
    neg ax
    shl eax, 16
    movzx ecx, cx
    or eax, ecx
.r:
    ret

; find_near: vettori e conteggi dai vicini sopra, a sinistra e sopra a sinistra
find_near:
    push r12
    push r13
    push r14
    push r15
    lea r8, [v_near]
    lea r9, [v_cnt]
    xor eax, eax
    mov [r8], rax
    mov [r8 + 8], rax
    mov [r9], rax
    mov [r9 + 8], rax
    mov ecx, [v_mbc]
    inc ecx
    imul ecx, ecx, MI_SIZE
    mov r12, rbx
    sub r12, rcx                ; sopra
    lea r13, [rbx - MI_SIZE]    ; sinistra
    lea r14, [r12 - MI_SIZE]    ; sopra a sinistra
    xor r15d, r15d
    cmp byte [r12 + MI_REF], 0
    je .l
    mov eax, [r12 + MI_MV]
    test eax, eax
    jz .a0
    mov rdi, r12
    call bias
    inc r15d
    mov [r8 + r15 * 4], eax
.a0:
    add dword [r9 + r15 * 4], 2
.l:
    cmp byte [r13 + MI_REF], 0
    je .al
    mov eax, [r13 + MI_MV]
    test eax, eax
    jz .l0
    mov rdi, r13
    call bias
    cmp eax, [r8 + r15 * 4]
    je .l1
    inc r15d
    mov [r8 + r15 * 4], eax
.l1:
    add dword [r9 + r15 * 4], 2
    jmp .al
.l0:
    add dword [r9], 2
.al:
    cmp byte [r14 + MI_REF], 0
    je .sp0
    mov eax, [r14 + MI_MV]
    test eax, eax
    jz .x0
    mov rdi, r14
    call bias
    cmp eax, [r8 + r15 * 4]
    je .x1
    inc r15d
    mov [r8 + r15 * 4], eax
.x1:
    add dword [r9 + r15 * 4], 1
    jmp .sp0
.x0:
    add dword [r9], 1
.sp0:
    cmp dword [r9 + 12], 0
    je .sp
    mov eax, [r8 + r15 * 4]
    cmp eax, [r8 + 4]
    jne .sp
    inc dword [r9 + 4]
.sp:
    xor eax, eax
    cmp byte [r12 + MI_Y], SPLITMV
    jne .sp1
    add eax, 2
.sp1:
    cmp byte [r13 + MI_Y], SPLITMV
    jne .sp2
    add eax, 2
.sp2:
    cmp byte [r14 + MI_Y], SPLITMV
    jne .sp3
    inc eax
.sp3:
    mov [r9 + 12], eax
    mov eax, [r9 + 8]
    cmp eax, [r9 + 4]
    jle .ns
    mov ecx, [r9 + 4]
    mov [r9 + 4], eax
    mov [r9 + 8], ecx
    mov eax, [r8 + 4]
    mov ecx, [r8 + 8]
    mov [r8 + 4], ecx
    mov [r8 + 8], eax
.ns:
    mov eax, [r9 + 4]
    cmp eax, [r9]
    jl .r
    mov eax, [r8 + 4]
    mov [r8], eax
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; split_mv: vettori dei sottoblocchi (SPLITMV)
split_mv:
    push r12
    push r13
    push r14
    push r15
    push rbp
    lea rdi, [v_bd0]
    lea rsi, [vt_splittree]
    lea rdx, [vt_split_p]
    call bd_tree
    mov [rbx + MI_PART], al
    shl eax, 4
    lea r12, [vt_mvpart]
    add r12, rax                ; etichetta di ogni sottoblocco
    xor r13d, r13d              ; etichetta corrente
    xor r14d, r14d              ; sottoblocchi gia' assegnati
.l:
    cmp r14d, 65535
    jae .done
    xor ebp, ebp
.fk:
    movzx eax, byte [r12 + rbp]
    cmp eax, r13d
    je .gotk
    inc ebp
    cmp ebp, 16
    jb .fk
    jmp .done
.gotk:
    test ebp, 3                 ; vettore a sinistra
    jnz .lown
    lea rdx, [rbx - MI_SIZE]
    cmp byte [rdx + MI_Y], SPLITMV
    jne .lb
    mov eax, [rdx + rbp * 4 + MI_SPLIT + 12]
    jmp .lg
.lb:
    mov eax, [rdx + MI_MV]
    jmp .lg
.lown:
    mov eax, [rbx + rbp * 4 + MI_SPLIT - 4]
.lg:
    mov r15d, eax
    cmp ebp, 4                  ; vettore sopra
    jae .aown
    mov ecx, [v_mbc]
    inc ecx
    imul ecx, ecx, MI_SIZE
    mov rdx, rbx
    sub rdx, rcx
    cmp byte [rdx + MI_Y], SPLITMV
    jne .ab
    mov eax, [rdx + rbp * 4 + MI_SPLIT + 48]
    jmp .ag
.ab:
    mov eax, [rdx + MI_MV]
    jmp .ag
.aown:
    mov eax, [rbx + rbp * 4 + MI_SPLIT - 16]
.ag:
    mov [v_sa], eax
    mov [v_sl], r15d
    xor ecx, ecx                ; contesto
    cmp r15d, eax
    jne .c1
    mov ecx, 3
    test eax, eax
    jnz .cg
    mov ecx, 4
    jmp .cg
.c1:
    mov ecx, 2
    test eax, eax
    jz .cg
    mov ecx, 1
    test r15d, r15d
    jz .cg
    xor ecx, ecx
.cg:
    lea ecx, [rcx * 2 + rcx]
    lea rdx, [vt_submv_p]
    add rdx, rcx
    lea rdi, [v_bd0]
    lea rsi, [vt_submvtree]
    call bd_tree
    cmp eax, 10
    jne .s1
    mov eax, [v_sl]
    jmp .fill
.s1:
    cmp eax, 11
    jne .s2
    mov eax, [v_sa]
    jmp .fill
.s2:
    cmp eax, 12
    jne .s3
    xor eax, eax
    jmp .fill
.s3:
    call read_mv
    mov ecx, [v_best]
    call mv_add
.fill:
    mov ecx, ebp
.fl:
    movzx edx, byte [r12 + rcx]
    cmp edx, r13d
    jne .fn
    mov [rbx + rcx * 4 + MI_SPLIT], eax
    bts r14d, ecx
.fn:
    inc ecx
    cmp ecx, 16
    jb .fl
    inc r13d
    jmp .l
.done:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; =============================================================================
;  Predizione inter (rbx = macroblocco, r12 = luma, r13 = u, r14 = v)
; =============================================================================
; half_trunc: eax / 2^cl verso lo zero
%macro DIVT 2                   ; %1 = registro, %2 = scorrimento
    test %1, %1
    jns %%p
    add %1, (1 << %2) - 1
%%p:
    sar %1, %2
%endmacro

inter_pred:
    push r15
    push rbp
    movzx eax, byte [rbx + MI_REF]
    lea rcx, [v_ref]
    mov eax, [rcx + rax * 4]
    lea rcx, [v_sy]
    mov rdx, [rcx + rax * 8]
    mov [pb_ry], rdx
    lea rcx, [v_su]
    mov rdx, [rcx + rax * 8]
    mov [pb_ru], rdx
    lea rcx, [v_sv]
    mov rdx, [rcx + rax * 8]
    mov [pb_rv], rdx
    ; vettori del croma
    cmp byte [rbx + MI_Y], SPLITMV
    je .csplit
    mov eax, [rbx + MI_MV]
    movsx ecx, ax               ; (v + 1 - 2 * negativo) / 2
    mov edx, ecx
    sar edx, 31
    lea ecx, [rcx + rdx * 2 + 1]
    DIVT ecx, 1
    sar eax, 16
    mov edx, eax
    sar edx, 31
    lea eax, [rax + rdx * 2 + 1]
    DIVT eax, 1
    cmp dword [v_ver], 3
    jne .c0
    and ecx, ~7
    and eax, ~7
.c0:
    shl eax, 16
    movzx ecx, cx
    or eax, ecx
    mov [v_cmv], eax
    mov [v_cmv + 4], eax
    mov [v_cmv + 8], eax
    mov [v_cmv + 12], eax
    jmp .luma
.csplit:
    xor r15d, r15d
.cs:
    lea rax, [.cb]
    movzx ebp, byte [rax + r15]
    lea rdx, [rbx + rbp * 4 + MI_SPLIT]
    xor ecx, ecx                ; somma delle x
    xor eax, eax                ; somma delle y
%assign k 0
%rep 4
%if k == 0
%define OFF 0
%elif k == 1
%define OFF 4
%elif k == 2
%define OFF 16
%else
%define OFF 20
%endif
    movsx r8d, word [rdx + OFF]
    add ecx, r8d
    movsx r8d, word [rdx + OFF + 2]
    add eax, r8d
%assign k k + 1
%endrep
    lea r8d, [rcx + 4]
    lea r9d, [rcx - 4]
    test ecx, ecx
    cmovs r8d, r9d
    DIVT r8d, 3
    lea r9d, [rax + 4]
    lea r10d, [rax - 4]
    test eax, eax
    cmovs r9d, r10d
    DIVT r9d, 3
    cmp dword [v_ver], 3
    jne .cs1
    and r8d, ~7
    and r9d, ~7
.cs1:
    shl r9d, 16
    movzx r8d, r8w
    or r8d, r9d
    lea rax, [v_cmv]
    mov [rax + r15 * 4], r8d
    inc r15d
    cmp r15d, 4
    jb .cs
.luma:
    mov eax, [v_mbc]
    shl eax, 4
    mov [pb_w], eax
    mov eax, [v_mbr]
    shl eax, 4
    mov [pb_h], eax
    mov rax, [pb_ry]
    mov [pb_base], rax
    xor r15d, r15d
.yl:
    mov r9d, [rbx + MI_MV]
    cmp byte [rbx + MI_Y], SPLITMV
    jne .ym
    mov r9d, [rbx + r15 * 4 + MI_SPLIT]
.ym:
    mov ecx, r15d
    and ecx, 3
    shl ecx, 2
    mov r8d, r15d
    shr r8d, 2
    shl r8d, 2
    mov rbp, r8
    imul rbp, [vp8_ys]
    add rbp, rcx
    add rbp, r12                ; destinazione
    mov eax, [v_col]
    shl eax, 4
    add ecx, eax                ; x del blocco
    mov eax, [v_row]
    shl eax, 4
    add r8d, eax                ; y del blocco
    mov rsi, r8
    imul rsi, [vp8_ys]
    add rsi, rcx
    add rsi, [pb_base]
    mov rdi, rbp
    mov rdx, [vp8_ys]
    call pblock
    mov rdi, rbp
    mov rsi, [vp8_ys]
    mov edx, r15d
    shl edx, 5
    lea rax, [v_coef]
    add rdx, rax
    call idct_add
    inc r15d
    cmp r15d, 16
    jb .yl
    mov eax, [v_mbc]
    shl eax, 3
    mov [pb_w], eax
    mov eax, [v_mbr]
    shl eax, 3
    mov [pb_h], eax
    xor r15d, r15d
.cl:
    mov rax, [pb_ru]
    mov [pb_base], rax
    mov rdi, r13
    lea edx, [r15 + 16]
    call .cblock
    mov rax, [pb_rv]
    mov [pb_base], rax
    mov rdi, r14
    lea edx, [r15 + 20]
    call .cblock
    inc r15d
    cmp r15d, 4
    jb .cl
    pop rbp
    pop r15
    ret
; .cblock: rdi = piano di destinazione, edx = blocco dei coefficienti, r15 = 0..3
.cblock:
    push rdx
    mov ecx, r15d
    and ecx, 1
    shl ecx, 2
    mov r8d, r15d
    shr r8d, 1
    shl r8d, 2
    mov rbp, r8
    imul rbp, [vp8_uvs]
    add rbp, rcx
    add rbp, rdi
    mov eax, [v_col]
    shl eax, 3
    add ecx, eax
    mov eax, [v_row]
    shl eax, 3
    add r8d, eax
    mov rsi, r8
    imul rsi, [vp8_uvs]
    add rsi, rcx
    add rsi, [pb_base]
    lea rax, [v_cmv]
    mov r9d, [rax + r15 * 4]
    mov rdi, rbp
    mov rdx, [vp8_uvs]
    call pblock
    pop rdx
    shl edx, 5
    lea rax, [v_coef]
    add rdx, rax
    mov rdi, rbp
    mov rsi, [vp8_uvs]
    jmp idct_add
.cb:    db 0, 2, 8, 10

; pblock: rdi = destinazione, rsi = stesso punto nel riferimento, rdx = passo,
;         ecx = x, r8d = y del blocco 4x4, r9d = vettore (ottavi di pixel)
pblock:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rdx
    mov rbx, rdx                ; passo della sorgente
    test r9d, r9d
    jz .copy
    movsx eax, r9w
    mov r14d, eax
    and r14d, 7                 ; frazione x
    sar eax, 3
    mov edx, r9d
    sar edx, 16
    mov r15d, edx
    and r15d, 7                 ; frazione y
    sar edx, 3
    add ecx, eax
    add r8d, edx
    movsxd rax, eax
    add rsi, rax
    movsxd rdx, edx
    imul rdx, r13
    add rsi, rdx
    cmp ecx, 2                  ; servono pixel fuori dal piano?
    jl .emu
    lea eax, [rcx + 6]
    cmp eax, [pb_w]
    jge .emu
    cmp r8d, 2
    jl .emu
    lea eax, [r8 + 6]
    cmp eax, [pb_h]
    jl .f
.emu:
    call emulate
    lea rsi, [v_emul + 2 * 16 + 2]
    mov ebx, 16
.f:
    mov eax, r14d
    or eax, r15d
    jnz .six
.copy:
%rep 4
    mov eax, [rsi]
    mov [r12], eax
    add rsi, rbx
    add r12, r13
%endrep
    jmp .r
.six:
    mov rdi, r12
    mov rdx, rsi
    mov rsi, r13
    mov rcx, rbx
    mov r8d, r14d
    mov r9d, r15d
    call sixtap
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; emulate: ecx = x, r8d = y, r13 = passo: v_emul = 9x9 pixel da (x-2, y-2) con le coordinate
; limitate al piano (pb_base, pb_w x pb_h): i bordi si ripetono all'infinito
emulate:
    push rbx
    push r12
    push r14
    lea rdi, [v_emul]
    mov r12d, -2
.rl:
    mov eax, r8d
    add eax, r12d
    test eax, eax
    jns .r1
    xor eax, eax
.r1:
    cmp eax, [pb_h]
    jl .r2
    mov eax, [pb_h]
    dec eax
.r2:
    imul rax, r13
    mov rsi, [pb_base]
    add rsi, rax
    mov r14, -2
.cl:
    mov edx, ecx
    add edx, r14d
    test edx, edx
    jns .c1
    xor edx, edx
.c1:
    cmp edx, [pb_w]
    jl .c2
    mov edx, [pb_w]
    dec edx
.c2:
    movzx ebx, byte [rsi + rdx]
    mov [rdi + r14 + 2], bl
    inc r14
    cmp r14, 7
    jl .cl
    add rdi, 16
    inc r12d
    cmp r12d, 7
    jl .rl
    pop r14
    pop r12
    pop rbx
    ret

; TAP: pixel in %1 - 2 * %2 .. %1 + 3 * %2 pesati col filtro %3 -> eax (0..255)
%macro TAP 3
    movzx eax, byte [%1 - 2 * %2]
    movsx edx, word [%3]
    imul eax, edx
%assign t 1
%rep 5
    movzx edx, byte [%1 + (t - 2) * %2]
    movsx r9d, word [%3 + 2 * t]
    imul edx, r9d
    add eax, edx
%assign t t + 1
%endrep
    add eax, 64
    sar eax, 7
    CLAMP eax
%endmacro

; sixtap: rdi = destinazione, rsi = suo passo, rdx = sorgente, rcx = suo passo,
;         r8d = frazione x, r9d = frazione y: blocco 4x4 filtrato in due passi (come dixie)
sixtap:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r15, rcx
    lea rbx, [f_six]
    cmp dword [v_ver], 0
    je .t
    lea rbx, [f_bil]
.t:
    imul eax, r8d, 12
    lea r10, [rbx + rax]
    imul eax, r9d, 12
    lea r11, [rbx + rax]
    mov rsi, rdx                ; orizzontale, righe -2..6
    sub rsi, r15
    sub rsi, r15
    lea rdi, [v_ft]
    mov r8d, 9
.h:
    xor ecx, ecx
.hc:
    TAP rsi + rcx, 1, r10
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, 4
    jb .hc
    add rsi, r15
    add rdi, 4
    dec r8d
    jnz .h
    lea rsi, [v_ft + 8]         ; verticale
    mov rdi, r12
    mov r8d, 4
.v:
    xor ecx, ecx
.vc:
    TAP rsi + rcx, 4, r11
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, 4
    jb .vc
    add rsi, 4
    add rdi, r13
    dec r8d
    jnz .v
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Coefficienti (RFC 6386 sezione 13)
; =============================================================================
; mb_tokens: rdi = decodificatore, esi = modo luma, rdx = contesti sopra, r8 = fattori
;            -> eax = maschera dei blocchi con coefficienti (bit 31: almeno uno)
section .bss
tk_above:   resq 1
tk_fac:     resq 1
tk_eob:     resd 1
tk_type:    resd 1
tk_first:   resd 1
tk_nctx:    resd 1
section .text
mb_tokens:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov [tk_above], rdx
    mov [tk_fac], r8
    mov dword [tk_eob], 0
    cmp esi, B_PRED
    je .noy2
    cmp esi, SPLITMV
    je .noy2
    mov ebp, 24                 ; prima il blocco Y2
    mov dword [tk_type], 1
    call tk_block
    mov dword [tk_type], 0
    jmp .ys
.noy2:
    mov dword [tk_type], 3
.ys:
    xor ebp, ebp
.yl:
    call tk_block
    inc ebp
    cmp ebp, 16
    jb .yl
    mov dword [tk_type], 2
.uvl:
    call tk_block
    inc ebp
    cmp ebp, 24
    jb .uvl
    mov eax, [tk_eob]
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; prob: r11 = probabilita' per (tipo, banda di ebx, contesto %1)
%macro SETP 1
    lea rax, [bandoff]
    movzx eax, byte [rax + rbx]
    lea r11, [r14 + rax + %1]
%endmacro
%macro GETP 1
    mov rdi, r12
    movzx esi, byte [r11 + %1]
    call bd_get
    test eax, eax
%endmacro

; tk_block: ebp = blocco (0..24), [tk_type]
tk_block:
    mov eax, [tk_type]
    imul eax, eax, 264
    lea r14, [v_ent + E_COEFF]
    add r14, rax                ; probabilita' del tipo
    mov r15, [tk_fac]           ; Y1
    cmp dword [tk_type], 2
    jne .f1
    add r15, 8                  ; UV
.f1:
    cmp dword [tk_type], 1
    jne .f2
    add r15, 16                 ; Y2
.f2:
    mov r13d, ebp
    shl r13d, 5
    lea rax, [v_coef]
    add r13, rax
    lea rax, [lci]
    movzx eax, byte [rax + rbp]
    lea rdx, [v_left]
    movzx r10d, byte [rdx + rax]
    lea rax, [aci]
    movzx eax, byte [rax + rbp]
    mov rdx, [tk_above]
    movzx eax, byte [rdx + rax]
    add r10d, eax
    imul r10d, r10d, 11         ; contesto iniziale
    xor ebx, ebx
    cmp dword [tk_type], 0
    jne .c0
    inc ebx                     ; i blocchi Y dopo Y2 partono dal secondo coefficiente
.c0:
    mov [tk_first], ebx
    lea rax, [bandoff]
    movzx eax, byte [rax + rbx]
    add eax, r10d
    lea r11, [r14 + rax]
    GETP 0
    jz .fin                     ; fine del blocco
.loop:
    GETP 1
    jz .zero
    GETP 2
    jnz .gt1
    mov r10d, 1
    jmp .sign
.gt1:
    GETP 3
    jnz .hi
    GETP 4
    jnz .t34
    mov r10d, 2
    jmp .sign
.t34:
    GETP 5
    lea r10d, [rax + 3]
    jmp .sign
.hi:
    GETP 6
    jnz .c3456
    GETP 7
    jnz .cat2
    lea rsi, [cat1]
    mov r10d, 5
    jmp .extra
.cat2:
    lea rsi, [cat2]
    mov r10d, 7
    jmp .extra
.c3456:
    GETP 8
    jnz .c56
    GETP 9
    jnz .cat4
    lea rsi, [cat3]
    mov r10d, 11
    jmp .extra
.cat4:
    lea rsi, [cat4]
    mov r10d, 19
    jmp .extra
.c56:
    GETP 10
    jnz .cat6
    lea rsi, [cat5]
    mov r10d, 35
    jmp .extra
.cat6:
    lea rsi, [cat6]
    mov r10d, 67
.extra:
    call tk_extra
    add r10d, eax
.sign:
    mov dword [tk_nctx], 11     ; contesto dopo: 1 se il valore e' 1, altrimenti 2
    cmp r10d, 1
    je .sg
    mov dword [tk_nctx], 22
.sg:
    mov rdi, r12
    mov esi, 128
    call bd_get
    test eax, eax
    jz .pos
    neg r10d
.pos:
    xor eax, eax
    test ebx, ebx
    setnz al
    imul r10d, [r15 + rax * 4]  ; per il fattore DC o AC
    lea rax, [zigzag]
    movzx eax, byte [rax + rbx]
    mov [r13 + rax * 2], r10w
    cmp ebx, 15
    je .fin
    mov ecx, [tk_nctx]
    inc ebx
    lea rax, [bandoff]
    movzx eax, byte [rax + rbx]
    add eax, ecx
    lea r11, [r14 + rax]
    GETP 0
    jz .fin
    jmp .loop
.zero:
    cmp ebx, 15
    je .fin
    inc ebx
    SETP 0
    jmp .loop
.fin:
    cmp ebx, 1                  ; maschera: piu' del solo DC
    jbe .m1
    mov eax, 1
    mov ecx, ebp
    shl eax, cl
    or [tk_eob], eax
.m1:
    xor ecx, ecx
    cmp ebx, [tk_first]
    setne cl
    jz .m2
    or dword [tk_eob], 0x80000000
.m2:
    lea rax, [lci]
    movzx eax, byte [rax + rbp]
    lea rdx, [v_left]
    mov [rdx + rax], cl
    lea rax, [aci]
    movzx eax, byte [rax + rbp]
    mov rdx, [tk_above]
    mov [rdx + rax], cl
    ret

; tk_extra: rsi = probabilita' dei bit aggiuntivi -> eax
tk_extra:
    push rbx
    push r13
    mov r13, rsi
    xor ebx, ebx
.l:
    movzx esi, byte [r13]
    test esi, esi
    jz .d
    mov rdi, r12
    call bd_get
    add ebx, ebx
    or ebx, eax
    inc r13
    jmp .l
.d:
    mov eax, ebx
    pop r13
    pop rbx
    ret

; =============================================================================
;  Ricostruzione (rbx = macroblocco)
; =============================================================================
recon:
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov eax, [v_row]
    shl eax, 4
    imul rax, [vp8_ys]
    add rax, [v_cy]
    mov ecx, [v_col]
    shl ecx, 4
    lea r12, [rax + rcx]        ; luma
    mov eax, [v_row]
    shl eax, 3
    imul rax, [vp8_uvs]
    mov ecx, [v_col]
    shl ecx, 3
    add rax, rcx
    mov r13, [v_cu]
    add r13, rax
    mov r14, [v_cv]
    add r14, rax
    ; pixel fuori dal fotogramma (come dixie: 127 sopra, 129 a sinistra)
    cmp dword [v_col], 0
    jne .fa
    mov rdi, r12
    mov esi, 16
    mov rdx, [vp8_ys]
    mov ecx, [v_row]
    movzx r8d, byte [rbx + MI_Y]
    call fixup_left
    mov rdi, r13
    mov esi, 8
    mov rdx, [vp8_uvs]
    mov ecx, [v_row]
    movzx r8d, byte [rbx + MI_UV]
    call fixup_left
    mov rdi, r14
    mov esi, 8
    mov rdx, [vp8_uvs]
    mov ecx, [v_row]
    movzx r8d, byte [rbx + MI_UV]
    call fixup_left
    cmp dword [v_row], 0
    jne .fa
    mov rax, r12
    sub rax, [vp8_ys]
    mov byte [rax - 1], 127
.fa:
    cmp dword [v_row], 0
    jne .pred
    mov rdi, r12
    mov esi, 16
    mov rdx, [vp8_ys]
    mov ecx, [v_col]
    movzx r8d, byte [rbx + MI_Y]
    call fixup_above
    mov rdi, r13
    mov esi, 8
    mov rdx, [vp8_uvs]
    mov ecx, [v_col]
    movzx r8d, byte [rbx + MI_UV]
    call fixup_above
    mov rdi, r14
    mov esi, 8
    mov rdx, [vp8_uvs]
    mov ecx, [v_col]
    movzx r8d, byte [rbx + MI_UV]
    call fixup_above
.pred:
    movzx eax, byte [rbx + MI_Y]
    cmp eax, B_PRED
    ja .inter
    je .bpred
    mov rdi, r12
    mov rsi, [vp8_ys]
    mov edx, 16
    call pred_nxn
    call walsh
    xor r15d, r15d
.il:
    mov eax, r15d
    shr eax, 2
    shl eax, 2
    imul rax, [vp8_ys]
    mov ecx, r15d
    and ecx, 3
    lea rdi, [r12 + rcx * 4]
    add rdi, rax
    mov rsi, [vp8_ys]
    mov edx, r15d
    shl edx, 5
    lea rax, [v_coef]
    add rdx, rax
    call idct_add
    inc r15d
    cmp r15d, 16
    jb .il
    jmp .chroma
.bpred:                         ; 16 blocchi 4x4, ognuno col suo modo
    mov rsi, [vp8_ys]           ; i 4 pixel sopra a destra servono anche ai blocchi 7, 11, 15
    mov rax, r12
    sub rax, rsi
    mov edx, [rax + 16]
    lea rax, [rsi * 2 + rsi]
    add rax, r12
    mov [rax + 16], edx
    lea rax, [rax + rsi * 4]
    mov [rax + 16], edx
    lea rax, [rax + rsi * 4]
    mov [rax + 16], edx
    xor r15d, r15d
.bl:
    mov eax, r15d
    shr eax, 2
    shl eax, 2
    imul rax, [vp8_ys]
    mov ecx, r15d
    and ecx, 3
    lea rbp, [r12 + rcx * 4]
    add rbp, rax
    mov rdi, rbp
    mov rsi, [vp8_ys]
    mov eax, [rbx + MI_SPLIT + r15 * 4]
    call pred4
    mov rdi, rbp
    mov rsi, [vp8_ys]
    mov edx, r15d
    shl edx, 5
    lea rax, [v_coef]
    add rdx, rax
    call idct_add
    inc r15d
    cmp r15d, 16
    jb .bl
.chroma:
    movzx eax, byte [rbx + MI_UV]
    mov rdi, r13
    mov rsi, [vp8_uvs]
    mov edx, 8
    call pred_nxn
    movzx eax, byte [rbx + MI_UV]
    mov rdi, r14
    mov rsi, [vp8_uvs]
    mov edx, 8
    call pred_nxn
    call chroma_idct
    jmp .r
.inter:
    cmp eax, SPLITMV            ; senza SPLITMV i DC luma vengono dal blocco Y2
    je .ip
    call walsh
.ip:
    call inter_pred
.r:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; chroma_idct: r13 = u, r14 = v: blocchi 16..23
chroma_idct:
    push r15
    xor r15d, r15d
.l:
    mov eax, r15d
    and eax, 3
    mov ecx, eax
    shr eax, 1
    shl eax, 2
    imul rax, [vp8_uvs]
    and ecx, 1
    lea rdi, [r13 + rcx * 4]
    cmp r15d, 4
    jb .u
    lea rdi, [r14 + rcx * 4]
.u:
    add rdi, rax
    mov rsi, [vp8_uvs]
    lea edx, [r15 + 16]
    shl edx, 5
    lea rax, [v_coef]
    add rdx, rax
    call idct_add
    inc r15d
    cmp r15d, 8
    jb .l
    pop r15
    ret

; fixup_left: rdi = blocco, esi = n, rdx = passo, ecx = riga, r8d = modo
fixup_left:
    test r8d, r8d
    jnz .fill
    test ecx, ecx
    jz .fill
    mov rax, rdi                ; DC_PRED: la colonna a sinistra copia la riga sopra
    sub rax, rdx
    lea r9, [rdi - 1]
    xor ecx, ecx
.c:
    movzx r10d, byte [rax + rcx]
    mov [r9], r10b
    add r9, rdx
    inc ecx
    cmp ecx, esi
    jb .c
    ret
.fill:
    lea r9, [rdi - 1]
    sub r9, rdx
    lea ecx, [rsi + 1]
.f:
    mov byte [r9], 129
    add r9, rdx
    dec ecx
    jnz .f
    ret

; fixup_above: rdi = blocco, esi = n, rdx = passo, ecx = colonna, r8d = modo
fixup_above:
    mov rax, rdi
    sub rax, rdx
    test r8d, r8d
    jnz .fill
    test ecx, ecx
    jz .fill
    lea r9, [rdi - 1]           ; DC_PRED: la riga sopra copia la colonna a sinistra
    xor ecx, ecx
.c:
    movzx r10d, byte [r9]
    mov [rax + rcx], r10b
    add r9, rdx
    inc ecx
    cmp ecx, esi
    jb .c
    jmp .ar
.fill:
    lea r9, [rax - 1]
    lea ecx, [rsi + 1]
.f:
    mov byte [r9], 127
    inc r9
    dec ecx
    jnz .f
.ar:
    mov esi, esi
    mov dword [rax + rsi], 0x7f7f7f7f
    ret

; --- predizioni 16x16 e 8x8 -----------------------------------------------------
; pred_nxn: rdi = blocco, rsi = passo, edx = n (16 o 8), eax = modo (DC, V, H, TM)
pred_nxn:
    push rbx
    push r12
    mov r12d, edx
    test eax, eax
    jz .dc
    cmp eax, 1
    je .v
    cmp eax, 2
    je .h
    ; TM: sinistra + sopra - angolo
    mov r8, rdi
    sub r8, rsi                 ; sopra
    movzx r9d, byte [r8 - 1]    ; angolo
    xor ecx, ecx
.tr:
    movzx r10d, byte [rdi - 1]
    sub r10d, r9d
    xor edx, edx
.tc:
    movzx eax, byte [r8 + rdx]
    add eax, r10d
    CLAMP eax
    mov [rdi + rdx], al
    inc edx
    cmp edx, r12d
    jb .tc
    add rdi, rsi
    inc ecx
    cmp ecx, r12d
    jb .tr
    jmp .r
.v:
    mov r8, rdi
    sub r8, rsi
    xor ecx, ecx
.vr:
    xor edx, edx
.vc:
    mov rax, [r8 + rdx]
    mov [rdi + rdx], rax
    add edx, 8
    cmp edx, r12d
    jb .vc
    add rdi, rsi
    inc ecx
    cmp ecx, r12d
    jb .vr
    jmp .r
.h:
    xor ecx, ecx
.hr:
    movzx eax, byte [rdi - 1]
    mov rdx, 0x0101010101010101
    imul rax, rdx
    xor edx, edx
.hc:
    mov [rdi + rdx], rax
    add edx, 8
    cmp edx, r12d
    jb .hc
    add rdi, rsi
    inc ecx
    cmp ecx, r12d
    jb .hr
    jmp .r
.dc:
    mov r8, rdi
    sub r8, rsi
    lea r9, [rdi - 1]
    xor ebx, ebx
    xor ecx, ecx
.ds:
    movzx eax, byte [r8 + rcx]
    add ebx, eax
    movzx eax, byte [r9]
    add ebx, eax
    add r9, rsi
    inc ecx
    cmp ecx, r12d
    jb .ds
    add ebx, r12d               ; (somma + n) >> log2(2n)
    mov ecx, 5
    cmp r12d, 16
    je .dsh
    mov ecx, 4
.dsh:
    shr ebx, cl
    movzx eax, bl
    mov rdx, 0x0101010101010101
    imul rax, rdx
    xor ecx, ecx
.dr:
    xor edx, edx
.dc2:
    mov [rdi + rdx], rax
    add edx, 8
    cmp edx, r12d
    jb .dc2
    add rdi, rsi
    inc ecx
    cmp ecx, r12d
    jb .dr
.r:
    pop r12
    pop rbx
    ret

; --- predizione 4x4: rdi = blocco, rsi = passo, eax = modo (B_DC..B_HU) ---------
pred4:
    push rbx
    lea r8, [v_e]
    lea rcx, [rsi * 2 + rsi]
    movzx edx, byte [rdi + rcx - 1]
    mov [r8], dl                ; L3 (due volte)
    mov [r8 + 1], dl
    movzx edx, byte [rdi + rsi * 2 - 1]
    mov [r8 + 2], dl
    movzx edx, byte [rdi + rsi - 1]
    mov [r8 + 3], dl
    movzx edx, byte [rdi - 1]
    mov [r8 + 4], dl
    mov rcx, rdi
    sub rcx, rsi
    movzx edx, byte [rcx - 1]
    mov [r8 + 5], dl            ; angolo
    mov rdx, [rcx]
    mov [r8 + 6], rdx           ; A0..A7
    shr rdx, 56
    mov [r8 + 14], dl
    test eax, eax
    jz .dc
    cmp eax, 1
    je .tm
    sub eax, 2
    shl eax, 4
    lea r9, [btab]
    add r9, rax
    xor ecx, ecx
.l:
    movzx eax, byte [r9 + rcx]
    mov edx, eax
    and edx, 15
    shr eax, 4
    jz .a3
    cmp eax, 1
    je .a2
    movzx eax, byte [r8 + rdx]
    jmp .st
.a3:
    movzx eax, byte [r8 + rdx - 1]
    movzx ebx, byte [r8 + rdx]
    lea eax, [rax + rbx * 2 + 2]
    movzx ebx, byte [r8 + rdx + 1]
    add eax, ebx
    shr eax, 2
    jmp .st
.a2:
    movzx eax, byte [r8 + rdx]
    movzx ebx, byte [r8 + rdx + 1]
    lea eax, [rax + rbx + 1]
    shr eax, 1
.st:
    mov edx, ecx
    shr edx, 2
    imul rdx, rsi
    mov ebx, ecx
    and ebx, 3
    add rdx, rbx
    mov [rdi + rdx], al
    inc ecx
    cmp ecx, 16
    jb .l
    jmp .r
.dc:
    xor eax, eax
    xor ecx, ecx
.ds:
    movzx edx, byte [r8 + rcx + 1]
    add eax, edx
    movzx edx, byte [r8 + rcx + 6]
    add eax, edx
    inc ecx
    cmp ecx, 4
    jb .ds
    add eax, 4
    shr eax, 3
    imul eax, eax, 0x01010101
    mov [rdi], eax
    mov [rdi + rsi], eax
    mov [rdi + rsi * 2], eax
    lea rcx, [rsi * 2 + rsi]
    mov [rdi + rcx], eax
    jmp .r
.tm:
    xor ecx, ecx                ; riga
.tr:
    mov edx, 4
    sub edx, ecx
    movzx r10d, byte [r8 + rdx] ; L(riga)
    movzx edx, byte [r8 + 5]
    sub r10d, edx
    xor edx, edx
.tc:
    movzx eax, byte [r8 + rdx + 6]
    add eax, r10d
    CLAMP eax
    mov [rdi + rdx], al
    inc edx
    cmp edx, 4
    jb .tc
    add rdi, rsi
    inc ecx
    cmp ecx, 4
    jb .tr
.r:
    pop rbx
    ret

; =============================================================================
;  Trasformate inverse (RFC 6386 sezione 14)
; =============================================================================
; IDCT1: r8d, r9d, r10d, r11d = ingressi 0..3 -> eax, ebx, ecx, r12d = uscite 0..3
%macro IDCT1 0
    lea r13d, [r8 + r10]        ; a1
    mov r14d, r8d
    sub r14d, r10d              ; b1
    imul eax, r9d, 35468
    sar eax, 16
    imul ecx, r11d, 20091
    sar ecx, 16
    add ecx, r11d
    sub eax, ecx
    mov r15d, eax               ; c1
    imul eax, r9d, 20091
    sar eax, 16
    add eax, r9d
    imul ecx, r11d, 35468
    sar ecx, 16
    add eax, ecx                ; d1
    mov r12d, r13d
    sub r12d, eax               ; a1 - d1
    add eax, r13d               ; a1 + d1
    lea ebx, [r14 + r15]        ; b1 + c1
    mov ecx, r14d
    sub ecx, r15d               ; b1 - c1
%endmacro

; idct_add: rdi = pixel (predizione, sovrascritta), rsi = passo, rdx = 16 coefficienti
idct_add:
    push rbx
    push r12
    push r13
    push r14
    push r15
    lea r9, [v_tmp]
%assign i 0
%rep 4
    movsx r8d, word [rdx + 2 * i]
    push r9
    movsx r9d, word [rdx + 2 * (4 + i)]
    movsx r10d, word [rdx + 2 * (8 + i)]
    movsx r11d, word [rdx + 2 * (12 + i)]
    IDCT1
    pop r9
    mov [r9 + 2 * i], ax
    mov [r9 + 2 * (4 + i)], bx
    mov [r9 + 2 * (8 + i)], cx
    mov [r9 + 2 * (12 + i)], r12w
%assign i i + 1
%endrep
%assign i 0
%rep 4
    lea rax, [v_tmp]
    movsx r8d, word [rax + 8 * i]
    movsx r9d, word [rax + 8 * i + 2]
    movsx r10d, word [rax + 8 * i + 4]
    movsx r11d, word [rax + 8 * i + 6]
    IDCT1
    add eax, 4
    sar eax, 3
    movzx edx, byte [rdi]
    add eax, edx
    CLAMP eax
    mov [rdi], al
    add ebx, 4
    sar ebx, 3
    movzx edx, byte [rdi + 1]
    add ebx, edx
    CLAMP ebx
    mov [rdi + 1], bl
    add ecx, 4
    sar ecx, 3
    movzx edx, byte [rdi + 2]
    add ecx, edx
    CLAMP ecx
    mov [rdi + 2], cl
    add r12d, 4
    sar r12d, 3
    movzx edx, byte [rdi + 3]
    add r12d, edx
    CLAMP r12d
    mov [rdi + 3], r12b
    add rdi, rsi
%assign i i + 1
%endrep
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; walsh: Y2 (blocco 24) -> coefficienti DC dei 16 blocchi luma
walsh:
    lea rsi, [v_coef + 24 * 32]
    lea rdi, [v_tmp]
%assign i 0
%rep 4
    movsx eax, word [rsi + 2 * i]
    movsx ecx, word [rsi + 2 * (12 + i)]
    movsx edx, word [rsi + 2 * (4 + i)]
    movsx r8d, word [rsi + 2 * (8 + i)]
    lea r9d, [rax + rcx]        ; a1
    sub eax, ecx                ; d1
    lea r10d, [rdx + r8]        ; b1
    sub edx, r8d                ; c1
    lea r11d, [r9 + r10]
    mov [rdi + 2 * i], r11w
    lea r11d, [rdx + rax]
    mov [rdi + 2 * (4 + i)], r11w
    sub r9d, r10d
    mov [rdi + 2 * (8 + i)], r9w
    sub eax, edx
    mov [rdi + 2 * (12 + i)], ax
%assign i i + 1
%endrep
    lea rsi, [v_coef]
%assign i 0
%rep 4
    movsx eax, word [rdi + 8 * i]
    movsx ecx, word [rdi + 8 * i + 6]
    movsx edx, word [rdi + 8 * i + 2]
    movsx r8d, word [rdi + 8 * i + 4]
    lea r9d, [rax + rcx]        ; a1
    sub eax, ecx                ; d1
    lea r10d, [rdx + r8]        ; b1
    sub edx, r8d                ; c1
    lea r11d, [r9 + r10 + 3]
    sar r11d, 3
    mov [rsi + 32 * (4 * i)], r11w
    lea r11d, [rdx + rax + 3]
    sar r11d, 3
    mov [rsi + 32 * (4 * i + 1)], r11w
    sub r9d, r10d
    add r9d, 3
    sar r9d, 3
    mov [rsi + 32 * (4 * i + 2)], r9w
    sub eax, edx
    add eax, 3
    sar eax, 3
    mov [rsi + 32 * (4 * i + 3)], ax
%assign i i + 1
%endrep
    ret

; =============================================================================
;  Filtro anti-blocchi (RFC 6386 sezione 15)
; =============================================================================
lf_frame:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov dword [v_row], 0
.rl:
    mov eax, [v_row]
    cmp eax, [v_mbr]
    jae .done
    mov dword [v_col], 0
.cl:
    mov eax, [v_col]
    cmp eax, [v_mbc]
    jae .rn
    mov eax, [v_row]
    mov ecx, [v_col]
    call mb_ptr
    mov rbx, rax
    call lf_params
    test eax, eax
    jz .cn
    mov [lf_L], eax
    mov eax, [v_row]
    shl eax, 4
    imul rax, [vp8_ys]
    add rax, [v_cy]
    mov ecx, [v_col]
    shl ecx, 4
    lea r12, [rax + rcx]
    mov eax, [v_row]
    shl eax, 3
    imul rax, [vp8_uvs]
    mov ecx, [v_col]
    shl ecx, 3
    add rax, rcx
    mov r13, [v_cu]
    add r13, rax
    mov r14, [v_cv]
    add r14, rax
    xor ebp, ebp                ; filtrare anche dentro il macroblocco?
    cmp dword [rbx + MI_EOB], 0
    jne .in
    movzx eax, byte [rbx + MI_Y]
    cmp eax, SPLITMV
    je .in
    cmp eax, B_PRED
    jne .noin
.in:
    inc ebp
.noin:
    cmp dword [v_lf_simple], 0
    jne .simple
    ; --- normale
    cmp dword [v_col], 0
    je .n1
    mov dword [lf_kind], 0
    mov eax, [lf_L]
    add eax, 2
    mov [lf_E], eax
    mov rdi, r12
    mov esi, 1
    mov rdx, [vp8_ys]
    mov ecx, 16
    call lf_edge
    mov rdi, r13
    mov esi, 1
    mov rdx, [vp8_uvs]
    mov ecx, 8
    call lf_edge
    mov rdi, r14
    mov esi, 1
    mov rdx, [vp8_uvs]
    mov ecx, 8
    call lf_edge
.n1:
    test ebp, ebp
    jz .n2
    mov dword [lf_kind], 1
    mov eax, [lf_L]
    mov [lf_E], eax
%assign k 4
%rep 3
    lea rdi, [r12 + k]
    mov esi, 1
    mov rdx, [vp8_ys]
    mov ecx, 16
    call lf_edge
%assign k k + 4
%endrep
    lea rdi, [r13 + 4]
    mov esi, 1
    mov rdx, [vp8_uvs]
    mov ecx, 8
    call lf_edge
    lea rdi, [r14 + 4]
    mov esi, 1
    mov rdx, [vp8_uvs]
    mov ecx, 8
    call lf_edge
.n2:
    cmp dword [v_row], 0
    je .n3
    mov dword [lf_kind], 0
    mov eax, [lf_L]
    add eax, 2
    mov [lf_E], eax
    mov rdi, r12
    mov rsi, [vp8_ys]
    mov edx, 1
    mov ecx, 16
    call lf_edge
    mov rdi, r13
    mov rsi, [vp8_uvs]
    mov edx, 1
    mov ecx, 8
    call lf_edge
    mov rdi, r14
    mov rsi, [vp8_uvs]
    mov edx, 1
    mov ecx, 8
    call lf_edge
.n3:
    test ebp, ebp
    jz .cn
    mov dword [lf_kind], 1
    mov eax, [lf_L]
    mov [lf_E], eax
%assign k 4
%rep 3
    mov rdi, [vp8_ys]
    imul rdi, rdi, k
    add rdi, r12
    mov rsi, [vp8_ys]
    mov edx, 1
    mov ecx, 16
    call lf_edge
%assign k k + 4
%endrep
    mov rdi, [vp8_uvs]
    shl rdi, 2
    add rdi, r13
    mov rsi, [vp8_uvs]
    mov edx, 1
    mov ecx, 8
    call lf_edge
    mov rdi, [vp8_uvs]
    shl rdi, 2
    add rdi, r14
    mov rsi, [vp8_uvs]
    mov edx, 1
    mov ecx, 8
    call lf_edge
    jmp .cn
.simple:                        ; solo luma, limiti gia' combinati
    mov dword [lf_kind], 2
    mov eax, [lf_L]
    lea eax, [rax * 2 + 4]
    add eax, [lf_I]
    mov r15d, eax               ; limite dei bordi di macroblocco
    cmp dword [v_col], 0
    je .s1
    mov [lf_E], r15d
    mov rdi, r12
    mov esi, 1
    mov rdx, [vp8_ys]
    mov ecx, 16
    call lf_edge
.s1:
    mov eax, [lf_L]
    add eax, eax
    add eax, [lf_I]
    mov [lf_E], eax
    test ebp, ebp
    jz .s2
%assign k 4
%rep 3
    lea rdi, [r12 + k]
    mov esi, 1
    mov rdx, [vp8_ys]
    mov ecx, 16
    call lf_edge
%assign k k + 4
%endrep
.s2:
    cmp dword [v_row], 0
    je .s3
    push qword [lf_E]
    mov [lf_E], r15d
    mov rdi, r12
    mov rsi, [vp8_ys]
    mov edx, 1
    mov ecx, 16
    call lf_edge
    pop rax
    mov [lf_E], eax
.s3:
    test ebp, ebp
    jz .cn
%assign k 4
%rep 3
    mov rdi, [vp8_ys]
    imul rdi, rdi, k
    add rdi, r12
    mov rsi, [vp8_ys]
    mov edx, 1
    mov ecx, 16
    call lf_edge
%assign k k + 4
%endrep
.cn:
    inc dword [v_col]
    jmp .cl
.rn:
    inc dword [v_row]
    jmp .rl
.done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; lf_params: rbx = macroblocco -> eax = livello; lf_I, lf_H
lf_params:
    mov eax, [v_lf_level]
    cmp dword [v_seg_en], 0
    je .s
    movzx ecx, byte [rbx + MI_SEG]
    lea rdx, [v_seg_lf]
    mov ecx, [rdx + rcx * 4]
    cmp dword [v_seg_abs], 0
    je .add
    mov eax, ecx
    jmp .s
.add:
    add eax, ecx
.s:
    CLAMP63 eax
    cmp dword [v_lf_delta], 0
    je .nd
    movzx ecx, byte [rbx + MI_REF]
    lea rdx, [v_lf_ref]
    add eax, [rdx + rcx * 4]
    lea rdx, [v_lf_mode]
    movzx esi, byte [rbx + MI_Y]
    test ecx, ecx
    jnz .im
    cmp esi, B_PRED
    jne .nd2
    add eax, [rdx]
    jmp .nd2
.im:
    cmp esi, ZEROMV
    jne .m3
    add eax, [rdx + 4]
    jmp .nd2
.m3:
    cmp esi, SPLITMV
    jne .m2
    add eax, [rdx + 12]
    jmp .nd2
.m2:
    add eax, [rdx + 8]
.nd2:
    CLAMP63 eax
.nd:
    mov ecx, eax                ; limite interno
    mov edx, [v_lf_sharp]
    test edx, edx
    jz .i1
    sar ecx, 1
    cmp edx, 4
    jbe .sh
    sar ecx, 1
.sh:
    mov esi, 9
    sub esi, edx
    cmp ecx, esi
    jle .i1
    mov ecx, esi
.i1:
    cmp ecx, 1
    jge .i2
    mov ecx, 1
.i2:
    mov [lf_I], ecx
    xor ecx, ecx                ; soglia di varianza
    cmp eax, 15
    jl .h
    inc ecx
    cmp eax, 40
    jl .h1
    inc ecx
.h1:
    cmp eax, 20
    jl .h
    cmp dword [v_key], 0
    jne .h
    inc ecx
.h:
    mov [lf_H], ecx
    ret

; lf_edge: rdi = primo pixel dopo il bordo, rsi = passo attraverso il bordo,
;          rdx = passo lungo il bordo, ecx = quanti pixel
lf_edge:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
.l:
    lea rax, [r13 * 4]
    mov rbx, r12
    sub rbx, rax
    lea rcx, [v_px]
%assign k 0
%rep 8
    movzx eax, byte [rbx]
    mov [rcx + 4 * k], eax
    add rbx, r13
%assign k k + 1
%endrep
    call lf_one
    lea rax, [r13 * 2 + r13]
    mov rbx, r12
    sub rbx, rax
    lea rcx, [v_px]
%assign k 1
%rep 6
    mov eax, [rcx + 4 * k]
    mov [rbx], al
    add rbx, r13
%assign k k + 1
%endrep
    add r12, r14
    dec r15d
    jnz .l
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

%macro ABSD 3                   ; %1 = |%2 - %3| (usa edx)
    mov %1, %2
    sub %1, %3
    mov edx, %1
    sar edx, 31
    xor %1, edx
    sub %1, edx
%endmacro

; lf_one: filtra i pixel in v_px secondo lf_kind, lf_E, lf_I, lf_H
lf_one:
    mov r8d, [v_px + 8]         ; p1
    mov r9d, [v_px + 12]        ; p0
    mov r10d, [v_px + 16]       ; q0
    mov r11d, [v_px + 20]       ; q1
    ABSD eax, r9d, r10d
    add eax, eax
    ABSD ecx, r8d, r11d
    shr ecx, 1
    add eax, ecx
    mov ecx, [lf_E]
    cmp dword [lf_kind], 2
    je .simple
    add ecx, ecx
    add ecx, [lf_I]
    cmp eax, ecx
    jg .no
    mov ecx, [lf_I]
    mov esi, [v_px]
    ABSD eax, esi, [v_px + 4]
    cmp eax, ecx
    jg .no
    mov esi, [v_px + 4]
    ABSD eax, esi, r8d
    cmp eax, ecx
    jg .no
    ABSD eax, r8d, r9d
    cmp eax, ecx
    jg .no
    mov esi, [v_px + 28]
    ABSD eax, esi, [v_px + 24]
    cmp eax, ecx
    jg .no
    mov esi, [v_px + 24]
    ABSD eax, esi, r11d
    cmp eax, ecx
    jg .no
    ABSD eax, r11d, r10d
    cmp eax, ecx
    jg .no
    xor esi, esi                ; varianza alta sul bordo?
    mov ecx, [lf_H]
    ABSD eax, r8d, r9d
    cmp eax, ecx
    jg .hev
    ABSD eax, r11d, r10d
    cmp eax, ecx
    jle .nohev
.hev:
    mov esi, 1
.nohev:
    cmp dword [lf_kind], 0
    jne .sub
    test esi, esi
    jz lf_mb
    mov ecx, 1
    jmp lf_common
.sub:
    mov ecx, esi
    jmp lf_common
.simple:
    cmp eax, ecx
    jg .no
    mov ecx, 1
    jmp lf_common
.no:
    ret

; lf_common: ecx = 1 se si usano anche p1 e q1 nel calcolo
lf_common:
    mov eax, r10d
    sub eax, r9d
    lea eax, [rax * 2 + rax]
    test ecx, ecx
    jz .noout
    mov edx, r8d
    sub edx, r11d
    SAT8 edx
    add eax, edx
.noout:
    SAT8 eax
    lea edx, [rax + 4]
    cmp edx, 127
    jle .f1
    mov edx, 127
.f1:
    sar edx, 3                  ; f1
    lea esi, [rax + 3]
    cmp esi, 127
    jle .f2
    mov esi, 127
.f2:
    sar esi, 3                  ; f2
    add r9d, esi
    CLAMP r9d
    mov [v_px + 12], r9d
    sub r10d, edx
    CLAMP r10d
    mov [v_px + 16], r10d
    test ecx, ecx
    jnz .r
    inc edx
    sar edx, 1
    add r8d, edx
    CLAMP r8d
    mov [v_px + 8], r8d
    sub r11d, edx
    CLAMP r11d
    mov [v_px + 20], r11d
.r:
    ret

; lf_mb: filtro dei bordi di macroblocco (modifica 3 pixel per lato)
lf_mb:
    mov eax, r8d
    sub eax, r11d
    SAT8 eax
    mov edx, r10d
    sub edx, r9d
    lea edx, [rdx * 2 + rdx]
    add eax, edx
    SAT8 eax                    ; w
    imul edx, eax, 27
    add edx, 63
    sar edx, 7
    add r9d, edx
    CLAMP r9d
    mov [v_px + 12], r9d
    sub r10d, edx
    CLAMP r10d
    mov [v_px + 16], r10d
    imul edx, eax, 18
    add edx, 63
    sar edx, 7
    add r8d, edx
    CLAMP r8d
    mov [v_px + 8], r8d
    sub r11d, edx
    CLAMP r11d
    mov [v_px + 20], r11d
    imul edx, eax, 9
    add edx, 63
    sar edx, 7
    mov ecx, [v_px + 4]
    add ecx, edx
    CLAMP ecx
    mov [v_px + 4], ecx
    mov ecx, [v_px + 24]
    sub ecx, edx
    CLAMP ecx
    mov [v_px + 24], ecx
    ret

; =============================================================================
;  Prove: girino --vp8 FILE.ivf > fotogrammi.yuv
; =============================================================================
vp8_ivf:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    lea r13, [rdi + rsi]
    cmp rsi, 32
    jb .bad
    cmp dword [r12], 'DKIF'
    jne .bad
    cmp dword [r12 + 8], 'VP90'     ; VP9: altro decodificatore
    je .vp9
    movzx eax, word [r12 + 6]
    add r12, rax
.fr:
    lea rax, [r12 + 12]
    cmp rax, r13
    ja .done
    mov ebx, [r12]
    add r12, 12
    lea rax, [r12 + rbx]
    cmp rax, r13
    ja .done
    mov rdi, r12
    mov rsi, rbx
    call vp8_decode
    test eax, eax
    jnz .bad
    call vp8_dump
    add r12, rbx
    jmp .fr
.done:
    xor eax, eax
    jmp .r
.bad:
    mov eax, 1
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.vp9:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    jmp vp9_ivf

; vp8_dump: il fotogramma in I420 (solo la parte visibile) sull'uscita standard
vp8_dump:
    push rbx
    push r12
    push r13
    push r14
    mov rdi, [v_out]
    mov rsi, [vp8_y]
    mov ecx, [vp8_w]
    mov edx, [vp8_h]
    mov r8, [vp8_ys]
    call .plane
    mov ecx, [vp8_w]
    inc ecx
    shr ecx, 1
    mov edx, [vp8_h]
    inc edx
    shr edx, 1
    push rcx
    push rdx
    mov rsi, [vp8_u]
    mov r8, [vp8_uvs]
    call .plane
    pop rdx
    pop rcx
    mov rsi, [vp8_v]
    mov r8, [vp8_uvs]
    call .plane
    mov rsi, [v_out]            ; scrive tutto
    mov rdx, rdi
    sub rdx, rsi
.w:
    test rdx, rdx
    jle .r
    push rsi
    push rdx
    mov edi, 1
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .r
    add rsi, rax
    sub rdx, rax
    jmp .w
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; .plane: rdi = destinazione (avanza), rsi = piano, ecx = larghezza, edx = righe, r8 = passo
.plane:
    mov r9d, edx
    mov r10d, ecx
.pl:
    test r9d, r9d
    jz .pd
    push rsi
    mov ecx, r10d
    rep movsb
    pop rsi
    add rsi, r8
    dec r9d
    jmp .pl
.pd:
    ret
