; =============================================================================
;  Girino - vorbis.asm: decodificatore Vorbis I (specifica Xiph.org)
;
;  vorbis_start(rdi = 6 qword: le tre intestazioni, puntatore e byte ciascuna)
;      -> eax = 0 se va. Legge identificazione e impostazioni (codebook con lookup 1 e 2,
;      floor 0 e 1, residue 0/1/2, mapping con accoppiamento, modi), prepara tabelle e
;      memoria, e azzera lo stato (il primo pacchetto dopo non da' campioni).
;      Dopo: vorbis_ch, vorbis_rate.
;  vorbis_packet(rdi = pacchetto, esi = byte, rdx = uscita s16) -> eax = campioni per canale
;      (0 = niente), ecx = canali in uscita: 1 o 2 (piu' canali: mescolati in stereo), tutti
;      se vorbis_raw = 1. Al piu' blocksize_1 / 2 campioni per canale.
;  vorbis_blocksize(rdi = pacchetto, esi = byte) -> eax = blocco (per contare i campioni).
;  Calcoli in virgola mobile doppia; IMDCT con una FFT complessa di N/4 punti.
;  Fino a 8 canali.
; =============================================================================
bits 64
default rel
%include "g.inc"

MAXCH       equ 8
ARENA       equ 64 << 20

; codebook (64 byte)
B_DIMS      equ 0
B_ENTRIES   equ 4
B_TREE      equ 8               ; nodi: due dword (figlio 0, figlio 1): >0 nodo, <0 foglia ~voce, 0 vuoto
B_FTAB      equ 16              ; tabella veloce: voce | lunghezza << 24, o nodo | bit << 24 | 1 << 31
B_FBITS     equ 24
B_MAXLEN    equ 28
B_VALS      equ 32              ; valori VQ (double, voci x dimensioni) o 0
B_USED      equ 40
B_SINGLE    equ 44
B_SIZE      equ 64

; floor 1
F_TYPE      equ 0
F1_PARTS    equ 4
F1_MULT     equ 8
F1_VALUES   equ 12
F1_PCL      equ 32              ; 32 byte
F1_CDIM     equ 64              ; 16 byte
F1_CSUB     equ 80              ; 16 byte
F1_CMB      equ 96              ; 16 dword
F1_SUBB     equ 160             ; 16 x 8 dword (-1 = nessuno)
F1_X        equ 672             ; 65 dword
F1_LO       equ 936
F1_HI       equ 1196
F1_SORT     equ 1456
F1_SIZE     equ 1728
; floor 0
F0_ORDER    equ 4
F0_RATE     equ 8
F0_BMS      equ 12
F0_AB       equ 16
F0_AO       equ 20
F0_NB       equ 24
F0_BOOKS    equ 32              ; 16 dword
F0_MAP      equ 96              ; 2 qword: mappa di Bark per blocco corto e lungo

; residue
R_TYPE      equ 0
R_BEGIN     equ 4
R_END       equ 8
R_PSIZE     equ 12
R_NCL       equ 16
R_CB        equ 20
R_BOOKS     equ 32              ; 64 x 8 dword
R_SIZE      equ 32 + 64 * 32

; mapping
M_SUB       equ 0
M_COUP      equ 4
M_MAG       equ 8               ; 256 byte
M_ANG       equ 264             ; 256 byte
M_MUX       equ 520             ; 256 byte
M_SF        equ 776             ; 16 byte
M_SR        equ 792             ; 16 byte
M_SIZE      equ 816

section .data
global vorbis_ok, vorbis_raw
vorbis_ok:  db 1
vorbis_raw: db 0
align 8
d_half:     dq 0.5
d_eighth:   dq 0.125
d_one:      dq 1.0
d_two:      dq 2.0
d_four:     dq 4.0
d_quarter:  dq 0.25
d_pi:       dq 3.14159265358979323846
d_2pi:      dq 6.28318530717958647692
d_hpi:      dq 1.57079632679489661923
d_32768:    dq 32768.0
d_dbstep:   dq 0.09083397134457631   ; 0.546875 / 20 * log2(10)
d_k0:       dq 0.11512925
d_b1:       dq 13.1
d_b2:       dq 0.00074
d_b3:       dq 2.24
d_b4:       dq 0.0000000185
d_b5:       dq 0.0001
d_sq:       dq 0.70710678118654752
d_rc:       dq 0.5
d_zero:     dq 0.0
align 16
d_signlo:   dq 0x8000000000000000, 0    ; per cambiare segno alla parte bassa
d_abs:      dq 0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF

section .bss
global vorbis_ch, vorbis_rate
vorbis_ch:  resd 1
vorbis_rate: resd 1
vb_bs:      resd 2              ; blocksize 0 e 1
vb_mem:     resq 1              ; arena
vb_top:     resq 1
vb_lim:     resq 1
vb_dbok:    resd 1
vb_invdb:   resq 256
; lettore di bit (dal bit basso)
vb_p:       resq 1
vb_end:     resq 1
vb_buf:     resq 1
vb_cnt:     resd 1
vb_over:    resd 1
; impostazioni
vb_nbooks:  resd 1
vb_nfloors: resd 1
vb_nres:    resd 1
vb_nmaps:   resd 1
vb_nmodes:  resd 1
vb_modebits: resd 1
vb_books:   resb 256 * B_SIZE
vb_floor:   resq 64
vb_ftype:   resd 64
vb_res:     resq 64
vb_map:     resq 64
vb_mode:    resd 64 * 2         ; blockflag, mapping
vb_marker:  resd 33
; tabelle per blocco (0 corto, 1 lungo)
vb_tc:      resq 2
vb_ts:      resq 2
vb_rev:     resq 2
vb_root:    resq 2
vb_win:     resq 2
vb_z:       resq 1
; per canale
vb_resv:    resq MAXCH
vb_curv:    resq MAXCH
vb_prevv:   resq MAXCH
vb_f0co:    resq MAXCH
vb_f0amp:   resd MAXCH
vb_fy:      resd MAXCH * 65
vb_fuse:    resb MAXCH          ; floor decodificato
vb_nz:      resb MAXCH          ; residuo da decodificare
vb_big:     resq 1              ; residue 2: vettore intrecciato
vb_cls:     resq 1              ; classificazioni
vb_fl:      resq 1              ; curva del floor (interi)
vb_prevn:   resd 1              ; blocco precedente (0 = nessuno)
vb_step2:   resb 72
vb_fyf:     resd 72
vb_dml:     resq MAXCH          ; mescolanza in stereo
vb_dmr:     resq MAXCH
; pacchetto corrente
vb_n:       resd 1
vb_n2:      resd 1
vb_bf:      resd 1
vb_pw:      resd 1
vb_nw:      resd 1
vb_out:     resq 1
; residue: vettori e flag della chiamata
vb_vec:     resq MAXCH
vb_dnd:     resb MAXCH
vb_vcnt:    resd 1
vb_vsize:   resd 1              ; elementi per vettore
vb_cosco:   resq 256

section .text
global vorbis_start, vorbis_packet, vorbis_blocksize

; vorbis_blocksize(rdi = pacchetto, esi = byte) -> eax = misura del blocco (0 se non e' audio),
;   dopo vorbis_start: per contare i campioni senza decodificare (WebM non ha le granule)
vorbis_blocksize:
    mov esi, esi
    test esi, esi
    jz .z
    cmp dword [vb_nmodes], 0
    je .z
    call vb_init
    mov ecx, 1
    call vb_get
    test eax, eax
    jnz .z
    mov ecx, [vb_modebits]
    call vb_get
    cmp eax, [vb_nmodes]
    jae .z
    lea rdx, [vb_mode]
    mov ecx, [rdx + rax * 8]
    lea rdx, [vb_bs]
    mov eax, [rdx + rcx * 4]
    ret
.z:
    xor eax, eax
    ret

; ============================================================================
;  lettore di bit
; ============================================================================
vb_fill:                        ; riempie vb_buf oltre 56 bit (oltre la fine: zeri, in vb_over)
    push rax
    push rcx
    push rdx
    push rsi
    mov rsi, [vb_p]
    mov rdx, [vb_buf]
    mov ecx, [vb_cnt]
.l:
    cmp ecx, 56
    ja .d
    cmp rsi, [vb_end]
    jae .z
    movzx eax, byte [rsi]
    inc rsi
    jmp .s
.z:
    xor eax, eax
    add dword [vb_over], 8
.s:
    shl rax, cl
    or rdx, rax
    add ecx, 8
    jmp .l
.d:
    mov [vb_p], rsi
    mov [vb_buf], rdx
    mov [vb_cnt], ecx
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

vb_init:                        ; rdi = inizio, rsi = byte
    mov [vb_p], rdi
    add rsi, rdi
    mov [vb_end], rsi
    mov qword [vb_buf], 0
    mov dword [vb_cnt], 0
    mov dword [vb_over], 0
    ret

; vb_get: ecx = bit (0..32) -> eax; tocca solo rax, rcx
vb_get:
    cmp ecx, [vb_cnt]
    jbe .ok
    call vb_fill
.ok:
    push rdx
    mov rax, [vb_buf]
    mov rdx, rax
    shr rdx, cl
    mov [vb_buf], rdx
    sub [vb_cnt], ecx
    mov edx, 1
    shl rdx, cl
    dec rdx
    and rax, rdx
    pop rdx
    ret

%macro GET 1
    mov ecx, %1
    call vb_get
%endmacro

; vb_eop: CF = 1 se si sono letti bit oltre la fine
vb_eop:
    push rax
    mov eax, [vb_cnt]
    cmp eax, [vb_over]
    pop rax
    ret

; ilog: eax -> eax = bit necessari (0 -> 0)
ilog:
    test eax, eax
    jz .r
    bsr eax, eax
    inc eax
.r:
    ret

; vb_decode: rbx = codebook -> eax = voce, CF se non valida o oltre la fine; tocca rax, rcx, rdx
vb_decode:
    cmp dword [rbx + B_USED], 1
    jb .bad0
    je .single
    cmp dword [vb_cnt], 32
    jae .h
    call vb_fill
.h:
    mov rax, [vb_buf]
    mov ecx, [rbx + B_FBITS]
    mov edx, 1
    shl edx, cl
    dec edx
    and edx, eax
    mov rcx, [rbx + B_FTAB]
    mov edx, [rcx + rdx * 4]
    cmp edx, -1
    je .bad0
    mov ecx, edx
    shr ecx, 24
    and ecx, 63
    shr rax, cl
    sub [vb_cnt], ecx
    test edx, edx
    js .tree
    and edx, 0xFFFFFF
.leaf:
    mov [vb_buf], rax
    mov eax, edx
    mov ecx, [vb_cnt]
    cmp ecx, [vb_over]
    jb .bad
    ret                         ; CF = 0
.tree:
    and edx, 0xFFFFFF
    mov rcx, [rbx + B_TREE]
    push rsi
.t:
    mov esi, eax
    and esi, 1
    shr rax, 1
    dec dword [vb_cnt]
    lea rsi, [rsi + rdx * 2]
    mov edx, [rcx + rsi * 4]
    test edx, edx
    jg .t
    pop rsi
    jz .badt
    not edx
    jmp .leaf
.badt:
    mov [vb_buf], rax
.bad0:
.bad:
    mov eax, -1
    stc
    ret
.single:
    mov ecx, [rbx + B_MAXLEN]
    call vb_get
    mov eax, [rbx + B_SINGLE]
    call vb_eop
    jc .bad
    ret

; ============================================================================
;  memoria
; ============================================================================
; vb_alloc: rdi = byte -> rax (azzerata, allineata a 16), CF se finita; tocca rax, rcx, rdi
vb_alloc:
    push rdi
    mov rax, [vb_top]
    add rdi, 15
    and rdi, -16
    lea rcx, [rax + rdi]
    cmp rcx, [vb_lim]
    ja .no
    mov [vb_top], rcx
    pop rcx                     ; byte richiesti
    push rax
    mov rdi, rax
    xor eax, eax
    add rcx, 7
    shr rcx, 3
    rep stosq
    pop rax
    clc
    ret
.no:
    pop rdi
    xor eax, eax
    stc
    ret

; ============================================================================
;  funzioni con l'x87 (xmm0 -> xmm0)
; ============================================================================
f_sin:
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fsin
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 8
    ret
f_cos:
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fcos
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 8
    ret
f_atan:
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fld1
    fpatan
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 8
    ret
f_exp2:
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fld st0
    frndint
    fsub st1, st0
    fxch st1
    f2xm1
    fld1
    faddp st1, st0
    fscale
    fstp st1
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 8
    ret
f_exp:                          ; e^x
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fldl2e
    fmulp st1, st0
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 8
    jmp f_exp2

; ============================================================================
;  vorbis_start
; ============================================================================
vorbis_start:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r15, rdi
    cmp qword [vb_mem], 0
    jne .have
    xor edi, edi
    mov esi, ARENA
    mov edx, 3
    mov r10d, 0x4022            ; MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jae .bad
    mov [vb_mem], rax
    add rax, ARENA
    mov [vb_lim], rax
.have:
    mov rax, [vb_mem]
    mov [vb_top], rax
    mov dword [vb_prevn], 0
    cmp dword [vb_dbok], 0
    jne .db
    call make_invdb
.db:
    ; --- identificazione
    mov rdi, [r15]
    mov rsi, [r15 + 8]
    test rdi, rdi
    jz .bad
    cmp rsi, 30
    jb .bad
    call vb_init
    GET 8
    cmp eax, 1
    jne .bad
    call vs_magic
    jc .bad
    GET 32
    test eax, eax
    jnz .bad
    GET 8
    test eax, eax
    jz .bad
    cmp eax, MAXCH
    ja .bad
    mov [vorbis_ch], eax
    GET 32
    test eax, eax
    jz .bad
    mov [vorbis_rate], eax
    GET 32
    GET 32
    GET 32
    GET 4
    mov ebx, eax
    GET 4
    cmp ebx, 6
    jb .bad
    cmp eax, 13
    ja .bad
    cmp ebx, eax
    ja .bad
    mov ecx, ebx
    mov edx, 1
    shl edx, cl
    mov [vb_bs], edx
    mov ecx, eax
    mov edx, 1
    shl edx, cl
    mov [vb_bs + 4], edx
    GET 1
    test eax, eax
    jz .bad
    ; --- impostazioni
    mov rdi, [r15 + 32]
    mov rsi, [r15 + 40]
    test rdi, rdi
    jz .bad
    call vb_init
    GET 8
    cmp eax, 5
    jne .bad
    call vs_magic
    jc .bad
    call read_books
    jc .bad
    GET 6                       ; trasformate nel tempo: solo segnaposto
    lea ebx, [rax + 1]
.tt:
    GET 16
    test eax, eax
    jnz .bad
    dec ebx
    jnz .tt
    call read_floors
    jc .bad
    call read_residues
    jc .bad
    call read_maps
    jc .bad
    call read_modes
    jc .bad
    GET 1
    test eax, eax
    jz .bad
    call vb_eop
    jc .bad
    call setup_tables
    jc .bad
    xor eax, eax
    jmp .out
.bad:
    mov eax, 1
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

vs_magic:                       ; "vorbis" -> CF se no
    push rbx
    xor ebx, ebx
.l:
    GET 8
    lea rcx, [s_vorbis]
    cmp al, [rcx + rbx]
    jne .no
    inc ebx
    cmp ebx, 6
    jb .l
    pop rbx
    clc
    ret
.no:
    pop rbx
    stc
    ret
s_vorbis: db "vorbis"

make_invdb:                     ; 10^((i - 255) * 0.546875 / 20)
    push rbx
    xor ebx, ebx
.l:
    lea eax, [rbx - 255]
    cvtsi2sd xmm0, eax
    mulsd xmm0, [d_dbstep]
    call f_exp2
    lea rax, [vb_invdb]
    movsd [rax + rbx * 8], xmm0
    inc ebx
    cmp ebx, 256
    jb .l
    mov dword [vb_dbok], 1
    pop rbx
    ret

; ---------------------------------------------------------------- codebook
read_books:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    GET 8
    inc eax
    mov [vb_nbooks], eax
    xor r12d, r12d
.book:
    cmp r12d, [vb_nbooks]
    jae .ok
    mov ebx, r12d
    shl ebx, 6
    lea rax, [vb_books]
    add rbx, rax                ; rbx = codebook
    mov rdi, rbx
    mov ecx, B_SIZE / 8
    xor eax, eax
    rep stosq
    GET 24
    cmp eax, 0x564342
    jne .bad
    GET 16
    mov [rbx + B_DIMS], eax
    GET 24
    mov [rbx + B_ENTRIES], eax
    test eax, eax
    jz .bad
    mov edi, eax                ; lunghezze: un byte per voce
    call vb_alloc
    jc .bad
    mov r13, rax
    GET 1
    test eax, eax
    jnz .ordered
    GET 1
    mov r14d, eax               ; sparso
    xor ebp, ebp
.ul:
    cmp ebp, [rbx + B_ENTRIES]
    jae .lens
    test r14d, r14d
    jz .u1
    GET 1
    test eax, eax
    jz .u2
.u1:
    GET 5
    inc eax
    mov [r13 + rbp], al
.u2:
    inc ebp
    jmp .ul
.ordered:
    GET 5
    lea r14d, [rax + 1]         ; lunghezza corrente
    xor ebp, ebp                ; voce corrente
.ol:
    cmp ebp, [rbx + B_ENTRIES]
    jae .lens
    mov eax, [rbx + B_ENTRIES]
    sub eax, ebp
    call ilog
    mov ecx, eax
    call vb_get
    lea edx, [rbp + rax]
    cmp edx, [rbx + B_ENTRIES]
    ja .bad
    cmp r14d, 32
    ja .bad
.of:
    cmp ebp, edx
    jae .on
    mov [r13 + rbp], r14b
    inc ebp
    jmp .of
.on:
    inc r14d
    jmp .ol
.lens:
    call vb_eop
    jc .bad
    ; voci usate e lunghezza massima
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
.cu:
    cmp ecx, [rbx + B_ENTRIES]
    jae .cud
    movzx edi, byte [r13 + rcx]
    test edi, edi
    jz .cun
    inc eax
    mov [rbx + B_SINGLE], ecx
    cmp edi, edx
    jbe .cun
    mov edx, edi
.cun:
    inc ecx
    jmp .cu
.cud:
    mov [rbx + B_USED], eax
    mov [rbx + B_MAXLEN], edx
    cmp eax, 1
    jbe .lookup                 ; 0 o 1 voci: nessun albero
    call build_tree             ; rbx, r13
    jc .bad
.lookup:
    GET 4
    test eax, eax
    jz .next
    cmp eax, 2
    ja .bad
    mov [rsp], eax              ; tipo
    cmp dword [rbx + B_DIMS], 0
    je .bad
    GET 32
    call f32_unpack
    movsd [rsp + 8], xmm0       ; minimo
    GET 32
    call f32_unpack
    movsd [rsp + 16], xmm0      ; delta
    GET 4
    inc eax
    mov [rsp + 24], eax         ; bit per valore
    GET 1
    mov [rsp + 28], eax         ; sequenza
    cmp dword [rsp], 1
    jne .lt2
    mov edi, [rbx + B_ENTRIES]
    mov esi, [rbx + B_DIMS]
    call lookup1
    jmp .lv
.lt2:
    mov eax, [rbx + B_ENTRIES]
    mov ecx, [rbx + B_DIMS]
    imul rax, rcx
.lv:
    test rax, rax
    jz .bad
    cmp rax, 1 << 24
    ja .bad
    mov [rsp + 32], eax         ; valori
    lea rdi, [rax * 4]
    call vb_alloc
    jc .bad
    mov r14, rax                ; moltiplicatori
    xor ebp, ebp
.ml:
    cmp ebp, [rsp + 32]
    jae .md
    mov ecx, [rsp + 24]
    call vb_get
    mov [r14 + rbp * 4], eax
    inc ebp
    jmp .ml
.md:
    call vb_eop
    jc .bad
    ; valori VQ: voci x dimensioni double
    mov eax, [rbx + B_ENTRIES]
    mov ecx, [rbx + B_DIMS]
    imul rax, rcx
    cmp rax, 4 << 20
    ja .bad
    lea rdi, [rax * 8]
    call vb_alloc
    jc .bad
    mov [rbx + B_VALS], rax
    mov r15, rax
    xor ebp, ebp                ; voce
.ve:
    cmp ebp, [rbx + B_ENTRIES]
    jae .next
    xorpd xmm3, xmm3            ; last
    mov r8d, 1                  ; divisore (tipo 1)
    xor r9d, r9d                ; dimensione
.vd:
    cmp r9d, [rbx + B_DIMS]
    jae .ven
    cmp dword [rsp], 1
    jne .vt2
    mov eax, ebp
    xor edx, edx
    div r8d
    xor edx, edx
    div dword [rsp + 32]
    mov eax, edx                ; (voce / divisore) % valori
    mov ecx, [rsp + 32]         ; il divisore cresce (saturato: poi da' sempre 0)
    mov r10d, r8d
    imul r10, rcx
    mov r11d, 0xFFFFFFFF
    cmp r10, r11
    jbe .vdv
    mov r10d, 0xFFFFFFFF
.vdv:
    mov r8d, r10d
    jmp .vv
.vt2:
    mov eax, ebp
    imul eax, [rbx + B_DIMS]
    add eax, r9d
.vv:
    mov eax, [r14 + rax * 4]
    cvtsi2sd xmm0, rax
    mulsd xmm0, [rsp + 16]
    addsd xmm0, [rsp + 8]
    addsd xmm0, xmm3
    cmp dword [rsp + 28], 0
    je .vns
    movapd xmm3, xmm0
.vns:
    movsd [r15], xmm0
    add r15, 8
    inc r9d
    jmp .vd
.ven:
    inc ebp
    jmp .ve
.next:
    inc r12d
    jmp .book
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    lea rsp, [rsp + 40]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; f32_unpack: eax -> xmm0
f32_unpack:
    mov ecx, eax
    and ecx, 0x1FFFFF
    test eax, eax
    jns .p
    neg ecx
.p:
    cvtsi2sd xmm0, ecx
    shr eax, 21
    and eax, 0x3FF
    add eax, 1023 - 788
    shl rax, 52
    movq xmm1, rax
    mulsd xmm0, xmm1
    ret

; lookup1: edi = voci, esi = dimensioni -> rax = il piu' grande r con r^dim <= voci
lookup1:
    push rbx
    xor ebx, ebx                ; lo (valido)
    lea r8d, [rdi + 1]          ; hi (non valido)
.l:
    mov eax, r8d
    sub eax, ebx
    cmp eax, 1
    jbe .d
    lea r9d, [rbx + r8]
    shr r9d, 1                  ; mid
    mov eax, 1
    mov ecx, esi
.p:
    test ecx, ecx
    jz .pc
    imul rax, r9
    cmp rax, rdi
    ja .big
    dec ecx
    jmp .p
.pc:
    cmp rax, rdi
    ja .big
    mov ebx, r9d
    jmp .l
.big:
    mov r8d, r9d
    jmp .l
.d:
    mov eax, ebx
    pop rbx
    ret

; build_tree: rbx = codebook, r13 = lunghezze -> albero e tabella veloce, CF se non valido
build_tree:
    push rbp
    push r12
    push r14
    push r15
    mov edi, [rbx + B_USED]
    lea rdi, [rdi * 2 + 2]
    mov r15d, edi               ; nodi disponibili
    shl rdi, 3
    call vb_alloc
    jc .bad
    mov [rbx + B_TREE], rax
    mov r14, rax
    mov r12d, 1                 ; nodi usati (0 = radice)
    lea rdi, [vb_marker]
    xor eax, eax
    mov ecx, 33
    rep stosd
    xor ebp, ebp                ; voce
.e:
    cmp ebp, [rbx + B_ENTRIES]
    jae .done
    movzx r8d, byte [r13 + rbp] ; lunghezza
    test r8d, r8d
    jz .en
    lea r9, [vb_marker]
    mov r10d, [r9 + r8 * 4]     ; codice
    cmp r8d, 32
    jae .nf
    mov eax, r10d
    mov ecx, r8d
    shr eax, cl
    test eax, eax
    jnz .bad                    ; albero troppo pieno
.nf:
    ; inserisce il codice r10d di r8d bit (dal piu' alto) nell'albero
    xor edx, edx                ; nodo
    mov ecx, r8d
.ins:
    dec ecx
    mov eax, r10d
    shr eax, cl
    and eax, 1
    lea rax, [rax + rdx * 2]
    mov edi, [r14 + rax * 4]
    test ecx, ecx
    jz .leaf
    test edi, edi
    jg .down
    jl .bad
    cmp r12d, r15d
    jae .bad
    mov [r14 + rax * 4], r12d
    mov edi, r12d
    inc r12d
.down:
    mov edx, edi
    jmp .ins
.leaf:
    test edi, edi
    jnz .bad
    mov edi, ebp
    not edi
    mov [r14 + rax * 4], edi
    ; aggiorna i marcatori (come libvorbis)
    mov ecx, r8d
.m1:
    test ecx, ecx
    jz .m2
    mov eax, [r9 + rcx * 4]
    test eax, 1
    jz .m1n
    cmp ecx, 1
    jne .m1j
    inc dword [r9 + 4]
    jmp .m2
.m1j:
    mov eax, [r9 + rcx * 4 - 4]
    shl eax, 1
    mov [r9 + rcx * 4], eax
    jmp .m2
.m1n:
    inc dword [r9 + rcx * 4]
    dec ecx
    jmp .m1
.m2:
    lea ecx, [r8 + 1]
.m3:
    cmp ecx, 33
    jae .en
    mov eax, [r9 + rcx * 4]
    shr eax, 1
    cmp eax, r10d
    jne .en
    mov r10d, [r9 + rcx * 4]
    mov eax, [r9 + rcx * 4 - 4]
    shl eax, 1
    mov [r9 + rcx * 4], eax
    inc ecx
    jmp .m3
.en:
    inc ebp
    jmp .e
.done:
    ; tabella veloce
    mov ecx, [rbx + B_MAXLEN]
    cmp ecx, 10
    jbe .fb
    mov ecx, 10
.fb:
    mov [rbx + B_FBITS], ecx
    mov edi, 1
    shl edi, cl
    mov r15d, edi               ; indici
    shl rdi, 2
    call vb_alloc
    jc .bad
    mov [rbx + B_FTAB], rax
    mov r9, rax
    xor ebp, ebp                ; indice
.fi:
    cmp ebp, r15d
    jae .ok
    xor edx, edx                ; nodo
    xor ecx, ecx                ; profondita'
.fw:
    cmp ecx, [rbx + B_FBITS]
    jae .fnode
    mov eax, ebp
    shr eax, cl
    and eax, 1
    lea rax, [rax + rdx * 2]
    mov edi, [r14 + rax * 4]
    inc ecx
    test edi, edi
    jg .fdn
    jz .finv
    not edi
    shl ecx, 24
    or edi, ecx
    jmp .fput
.fdn:
    mov edx, edi
    jmp .fw
.fnode:
    mov edi, edx
    shl ecx, 24
    or edi, ecx
    bts edi, 31
    jmp .fput
.finv:
    mov edi, -1
.fput:
    mov [r9 + rbp * 4], edi
    inc ebp
    jmp .fi
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r12
    pop rbp
    ret

; ---------------------------------------------------------------- floor
read_floors:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    GET 6
    inc eax
    mov [vb_nfloors], eax
    xor r12d, r12d
.f:
    cmp r12d, [vb_nfloors]
    jae .ok
    GET 16
    lea rcx, [vb_ftype]
    mov [rcx + r12 * 4], eax
    cmp eax, 1
    je .f1
    test eax, eax
    jnz .bad
    ; floor 0
    mov edi, 128
    call vb_alloc
    jc .bad
    mov rbx, rax
    lea rcx, [vb_floor]
    mov [rcx + r12 * 8], rbx
    GET 8
    mov [rbx + F0_ORDER], eax
    test eax, eax
    jz .bad
    GET 16
    mov [rbx + F0_RATE], eax
    GET 16
    mov [rbx + F0_BMS], eax
    test eax, eax
    jz .bad
    GET 6
    mov [rbx + F0_AB], eax
    GET 8
    mov [rbx + F0_AO], eax
    GET 4
    inc eax
    mov [rbx + F0_NB], eax
    xor ebp, ebp
.f0b:
    cmp ebp, [rbx + F0_NB]
    jae .fn
    GET 8
    cmp eax, [vb_nbooks]
    jae .bad
    mov [rbx + F0_BOOKS + rbp * 4], eax
    call book_vq                ; deve avere i valori
    jc .bad
    inc ebp
    jmp .f0b
.f1:
    mov edi, F1_SIZE
    call vb_alloc
    jc .bad
    mov rbx, rax
    lea rcx, [vb_floor]
    mov [rcx + r12 * 8], rbx
    mov dword [rbx + F_TYPE], 1
    GET 5
    mov [rbx + F1_PARTS], eax
    mov r13d, -1                ; classe massima
    xor ebp, ebp
.pc:
    cmp ebp, [rbx + F1_PARTS]
    jae .pcd
    GET 4
    mov [rbx + F1_PCL + rbp], al
    cmp eax, r13d
    jle .pcn
    mov r13d, eax
.pcn:
    inc ebp
    jmp .pc
.pcd:
    xor ebp, ebp                ; classe
.cl:
    cmp ebp, r13d
    jg .cld
    GET 3
    inc eax
    mov [rbx + F1_CDIM + rbp], al
    GET 2
    mov [rbx + F1_CSUB + rbp], al
    mov r14d, eax
    test eax, eax
    jz .nomb
    GET 8
    cmp eax, [vb_nbooks]
    jae .bad
    mov [rbx + F1_CMB + rbp * 4], eax
.nomb:
    mov ecx, r14d
    mov r14d, 1
    shl r14d, cl                ; sottoclassi
    xor edx, edx
.sb:
    cmp edx, r14d
    jae .sbd
    push rdx
    GET 8
    pop rdx
    dec eax
    cmp eax, [vb_nbooks]
    jge .bad
    lea ecx, [rbp * 8 + rdx]
    mov [rbx + F1_SUBB + rcx * 4], eax
    inc edx
    jmp .sb
.sbd:
    inc ebp
    jmp .cl
.cld:
    GET 2
    inc eax
    mov [rbx + F1_MULT], eax
    GET 4
    mov r14d, eax               ; rangebits
    mov dword [rbx + F1_X], 0
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    mov [rbx + F1_X + 4], eax
    mov r13d, 2                 ; valori
    xor ebp, ebp
.xp:
    cmp ebp, [rbx + F1_PARTS]
    jae .xpd
    movzx eax, byte [rbx + F1_PCL + rbp]
    movzx edx, byte [rbx + F1_CDIM + rax]
.xd:
    test edx, edx
    jz .xpn
    cmp r13d, 65
    jae .bad
    mov ecx, r14d
    call vb_get
    mov [rbx + F1_X + r13 * 4], eax
    inc r13d
    dec edx
    jmp .xd
.xpn:
    inc ebp
    jmp .xp
.xpd:
    mov [rbx + F1_VALUES], r13d
    call floor1_prep
    jc .bad
.fn:
    inc r12d
    jmp .f
.ok:
    call vb_eop
    jmp .out                    ; CF dall'eop
.bad:
    stc
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

book_vq:                        ; eax = codebook -> CF se non ha valori VQ
    push rax
    shl eax, 6
    lea rcx, [vb_books]
    cmp qword [rcx + rax + B_VALS], 0
    pop rax
    jne .ok
    stc
    ret
.ok:
    clc
    ret

; floor1_prep: rbx = floor 1 -> vicini (basso, alto) e ordine per X; CF se X ripetute
floor1_prep:
    mov r8d, [rbx + F1_VALUES]
    ; X tutte diverse
    xor ecx, ecx
.u1:
    cmp ecx, r8d
    jae .u3
    lea edx, [rcx + 1]
.u2:
    cmp edx, r8d
    jae .u2d
    mov eax, [rbx + F1_X + rcx * 4]
    cmp eax, [rbx + F1_X + rdx * 4]
    je .bad
    inc edx
    jmp .u2
.u2d:
    inc ecx
    jmp .u1
.u3:
    mov ecx, 2
.nb:
    cmp ecx, r8d
    jae .srt
    mov r9d, [rbx + F1_X + rcx * 4]
    mov r10d, -1                ; basso: la X piu' grande sotto
    mov r11d, -1                ; alto: la X piu' piccola sopra
    xor edx, edx
.nl:
    cmp edx, ecx
    jae .nd
    mov eax, [rbx + F1_X + rdx * 4]
    cmp eax, r9d
    jae .nh
    cmp r10d, -1
    je .nls
    mov esi, [rbx + F1_X + r10 * 4]
    cmp eax, esi
    jbe .nn
.nls:
    mov r10d, edx
    jmp .nn
.nh:
    cmp r11d, -1
    je .nhs
    mov esi, [rbx + F1_X + r11 * 4]
    cmp eax, esi
    jae .nn
.nhs:
    mov r11d, edx
.nn:
    inc edx
    jmp .nl
.nd:
    cmp r10d, -1
    je .bad
    cmp r11d, -1
    je .bad
    mov [rbx + F1_LO + rcx * 4], r10d
    mov [rbx + F1_HI + rcx * 4], r11d
    inc ecx
    jmp .nb
.srt:                           ; ordine per X (inserimento)
    xor ecx, ecx
.s1:
    cmp ecx, r8d
    jae .s3
    mov [rbx + F1_SORT + rcx * 4], ecx
    inc ecx
    jmp .s1
.s3:
    mov ecx, 1
.s4:
    cmp ecx, r8d
    jae .ok
    mov edx, ecx
.s5:
    test edx, edx
    jz .s6
    mov eax, [rbx + F1_SORT + rdx * 4]
    mov esi, [rbx + F1_SORT + rdx * 4 - 4]
    mov r9d, [rbx + F1_X + rax * 4]
    cmp r9d, [rbx + F1_X + rsi * 4]
    jae .s6
    mov [rbx + F1_SORT + rdx * 4], esi
    mov [rbx + F1_SORT + rdx * 4 - 4], eax
    dec edx
    jmp .s5
.s6:
    inc ecx
    jmp .s4
.ok:
    clc
    ret
.bad:
    stc
    ret

; ---------------------------------------------------------------- residue
read_residues:
    push rbx
    push rbp
    push r12
    push r13
    GET 6
    inc eax
    mov [vb_nres], eax
    xor r12d, r12d
.r:
    cmp r12d, [vb_nres]
    jae .ok
    mov edi, R_SIZE
    call vb_alloc
    jc .bad
    mov rbx, rax
    lea rcx, [vb_res]
    mov [rcx + r12 * 8], rbx
    GET 16
    cmp eax, 2
    ja .bad
    mov [rbx + R_TYPE], eax
    GET 24
    mov [rbx + R_BEGIN], eax
    GET 24
    mov [rbx + R_END], eax
    GET 24
    inc eax
    mov [rbx + R_PSIZE], eax
    GET 6
    inc eax
    mov [rbx + R_NCL], eax
    GET 8
    cmp eax, [vb_nbooks]
    jae .bad
    mov [rbx + R_CB], eax
    mov ecx, eax
    shl ecx, 6
    lea rdx, [vb_books]
    mov eax, [rdx + rcx + B_DIMS]
    test eax, eax
    jz .bad
    cmp eax, 256
    ja .bad
    ; cascata
    sub rsp, 64 * 4
    xor ebp, ebp
.c:
    cmp ebp, [rbx + R_NCL]
    jae .cd
    GET 3
    mov r13d, eax
    GET 1
    test eax, eax
    jz .c1
    GET 5
    shl eax, 3
    or r13d, eax
.c1:
    mov [rsp + rbp * 4], r13d
    inc ebp
    jmp .c
.cd:
    xor ebp, ebp
.b:
    cmp ebp, [rbx + R_NCL]
    jae .bd
    xor r13d, r13d
.bj:
    cmp r13d, 8
    jae .bn
    lea edx, [rbp * 8 + r13]
    mov dword [rbx + R_BOOKS + rdx * 4], -1
    mov eax, [rsp + rbp * 4]
    bt eax, r13d
    jnc .bjn
    push rdx
    GET 8
    pop rdx
    cmp eax, [vb_nbooks]
    jae .bad2
    mov [rbx + R_BOOKS + rdx * 4], eax
    call book_vq
    jc .bad2
.bjn:
    inc r13d
    jmp .bj
.bn:
    inc ebp
    jmp .b
.bd:
    add rsp, 64 * 4
    inc r12d
    jmp .r
.bad2:
    add rsp, 64 * 4
    jmp .bad
.ok:
    call vb_eop
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- mapping
read_maps:
    push rbx
    push rbp
    push r12
    push r13
    GET 6
    inc eax
    mov [vb_nmaps], eax
    mov eax, [vorbis_ch]
    dec eax
    call ilog
    mov r13d, eax               ; bit per canale
    xor r12d, r12d
.m:
    cmp r12d, [vb_nmaps]
    jae .ok
    mov edi, M_SIZE
    call vb_alloc
    jc .bad
    mov rbx, rax
    lea rcx, [vb_map]
    mov [rcx + r12 * 8], rbx
    GET 16
    test eax, eax
    jnz .bad
    mov dword [rbx + M_SUB], 1
    GET 1
    test eax, eax
    jz .s1
    GET 4
    inc eax
    mov [rbx + M_SUB], eax
.s1:
    GET 1
    test eax, eax
    jz .c0
    GET 8
    inc eax
    mov [rbx + M_COUP], eax
    xor ebp, ebp
.cp:
    cmp ebp, [rbx + M_COUP]
    jae .c0
    mov ecx, r13d
    call vb_get
    mov edx, eax
    mov ecx, r13d
    call vb_get
    cmp edx, eax
    je .bad
    cmp edx, [vorbis_ch]
    jae .bad
    cmp eax, [vorbis_ch]
    jae .bad
    mov [rbx + M_MAG + rbp], dl
    mov [rbx + M_ANG + rbp], al
    inc ebp
    jmp .cp
.c0:
    GET 2
    test eax, eax
    jnz .bad
    cmp dword [rbx + M_SUB], 1
    jbe .mx
    xor ebp, ebp
.mu:
    cmp ebp, [vorbis_ch]
    jae .mx
    GET 4
    cmp eax, [rbx + M_SUB]
    jae .bad
    mov [rbx + M_MUX + rbp], al
    inc ebp
    jmp .mu
.mx:
    xor ebp, ebp
.sm:
    cmp ebp, [rbx + M_SUB]
    jae .smd
    GET 8
    GET 8
    cmp eax, [vb_nfloors]
    jae .bad
    mov [rbx + M_SF + rbp], al
    GET 8
    cmp eax, [vb_nres]
    jae .bad
    mov [rbx + M_SR + rbp], al
    inc ebp
    jmp .sm
.smd:
    inc r12d
    jmp .m
.ok:
    call vb_eop
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

read_modes:
    push rbx
    GET 6
    inc eax
    mov [vb_nmodes], eax
    dec eax
    call ilog
    mov [vb_modebits], eax
    xor ebx, ebx
.m:
    cmp ebx, [vb_nmodes]
    jae .ok
    GET 1
    lea rdx, [vb_mode]
    mov [rdx + rbx * 8], eax
    GET 16
    test eax, eax
    jnz .bad
    GET 16
    test eax, eax
    jnz .bad
    GET 8
    cmp eax, [vb_nmaps]
    jae .bad
    lea rdx, [vb_mode]
    mov [rdx + rbx * 8 + 4], eax
    inc ebx
    jmp .m
.ok:
    pop rbx
    jmp vb_eop
.bad:
    pop rbx
    stc
    ret

; ---------------------------------------------------------------- tabelle e memoria
setup_tables:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    xor r12d, r12d              ; blocco 0 e 1
.b:
    cmp r12d, 2
    jae .bd
    lea rax, [vb_bs]
    mov r13d, [rax + r12 * 4]   ; n
    mov r14d, r13d
    shr r14d, 2                 ; n4
    ; tc, ts
    lea rdi, [r14 * 8]
    call vb_alloc
    jc .bad
    lea rcx, [vb_tc]
    mov [rcx + r12 * 8], rax
    lea rdi, [r14 * 8]
    call vb_alloc
    jc .bad
    lea rcx, [vb_ts]
    mov [rcx + r12 * 8], rax
    xor ebx, ebx
.tw:
    cmp ebx, r14d
    jae .twd
    cvtsi2sd xmm0, ebx
    addsd xmm0, [d_eighth]
    mulsd xmm0, [d_2pi]
    cvtsi2sd xmm1, r13d
    divsd xmm0, xmm1
    movsd xmm2, xmm0
    call f_sin
    lea rcx, [vb_tc]
    mov rcx, [rcx + r12 * 8]
    movsd [rcx + rbx * 8], xmm0
    movsd xmm0, xmm2
    call f_cos
    xorpd xmm0, [d_signlo]
    lea rcx, [vb_ts]
    mov rcx, [rcx + r12 * 8]
    movsd [rcx + rbx * 8], xmm0
    inc ebx
    jmp .tw
.twd:
    ; inversione dei bit
    lea rdi, [r14 * 4]
    call vb_alloc
    jc .bad
    lea rcx, [vb_rev]
    mov [rcx + r12 * 8], rax
    mov r15, rax
    bsr ecx, r14d               ; bit
    xor ebx, ebx
.rv:
    cmp ebx, r14d
    jae .rvd
    xor eax, eax
    mov edx, ebx
    push rcx
.rb:
    test ecx, ecx
    jz .rbd
    shl eax, 1
    mov esi, edx
    and esi, 1
    or eax, esi
    shr edx, 1
    dec ecx
    jmp .rb
.rbd:
    pop rcx
    mov [r15 + rbx * 4], eax
    inc ebx
    jmp .rv
.rvd:
    ; radici: (cos, cos, -sin, sin) di 2 pi m / n4, m < n4 / 2
    mov edi, r14d
    shl rdi, 4
    call vb_alloc
    jc .bad
    lea rcx, [vb_root]
    mov [rcx + r12 * 8], rax
    mov r15, rax
    xor ebx, ebx
.rt:
    mov eax, r14d
    shr eax, 1
    cmp ebx, eax
    jae .rtd
    cvtsi2sd xmm0, ebx
    mulsd xmm0, [d_2pi]
    cvtsi2sd xmm1, r14d
    divsd xmm0, xmm1
    movsd xmm2, xmm0
    call f_cos
    mov rax, rbx
    shl rax, 5
    movsd [r15 + rax], xmm0
    movsd [r15 + rax + 8], xmm0
    movsd xmm0, xmm2
    call f_sin
    mov rax, rbx
    shl rax, 5
    movsd [r15 + rax + 24], xmm0
    xorpd xmm0, [d_signlo]
    movsd [r15 + rax + 16], xmm0
    inc ebx
    jmp .rt
.rtd:
    ; finestra: n / 2 valori della salita
    mov ebp, r13d
    shr ebp, 1
    lea rdi, [rbp * 8]
    call vb_alloc
    jc .bad
    lea rcx, [vb_win]
    mov [rcx + r12 * 8], rax
    mov r15, rax
    xor ebx, ebx
.wn:
    cmp ebx, ebp
    jae .wnd
    cvtsi2sd xmm0, ebx
    addsd xmm0, [d_half]
    cvtsi2sd xmm1, ebp
    divsd xmm0, xmm1
    mulsd xmm0, [d_hpi]
    call f_sin
    mulsd xmm0, xmm0
    mulsd xmm0, [d_hpi]
    call f_sin
    movsd [r15 + rbx * 8], xmm0
    inc ebx
    jmp .wn
.wnd:
    inc r12d
    jmp .b
.bd:
    ; memoria per i canali
    mov r13d, [vb_bs + 4]       ; n lungo
    mov r14d, [vorbis_ch]
    xor r12d, r12d
.ch:
    cmp r12d, r14d
    jae .chd
    mov edi, r13d
    shl rdi, 2                  ; n / 2 double
    call vb_alloc
    jc .bad
    lea rcx, [vb_resv]
    mov [rcx + r12 * 8], rax
    mov edi, r13d
    shl rdi, 3
    call vb_alloc
    jc .bad
    lea rcx, [vb_curv]
    mov [rcx + r12 * 8], rax
    mov edi, r13d
    shl rdi, 3
    call vb_alloc
    jc .bad
    lea rcx, [vb_prevv]
    mov [rcx + r12 * 8], rax
    mov edi, 256 * 8
    call vb_alloc
    jc .bad
    lea rcx, [vb_f0co]
    mov [rcx + r12 * 8], rax
    inc r12d
    jmp .ch
.chd:
    mov edi, r13d
    shr edi, 1
    imul edi, r14d
    shl rdi, 3
    call vb_alloc               ; residue 2
    jc .bad
    mov [vb_big], rax
    mov edi, r13d
    shr edi, 1
    imul edi, r14d
    add edi, 8 * 256 + 64
    call vb_alloc
    jc .bad
    mov [vb_cls], rax
    mov edi, r13d
    shl rdi, 1                  ; n / 2 dword
    call vb_alloc
    jc .bad
    mov [vb_fl], rax
    mov edi, r13d
    shl rdi, 2                  ; n / 4 complessi
    call vb_alloc
    jc .bad
    mov [vb_z], rax
    call floor0_maps
    jc .bad
    call make_downmix
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; bark(xmm0) -> xmm0 = 13.1 atan(.00074 x) + 2.24 atan(.0000000185 x^2) + .0001 x
bark:
    sub rsp, 24
    movsd [rsp], xmm0
    mulsd xmm0, [d_b2]
    call f_atan
    mulsd xmm0, [d_b1]
    movsd [rsp + 8], xmm0
    movsd xmm0, [rsp]
    mulsd xmm0, xmm0
    mulsd xmm0, [d_b4]
    call f_atan
    mulsd xmm0, [d_b3]
    addsd xmm0, [rsp + 8]
    movsd xmm1, [rsp]
    mulsd xmm1, [d_b5]
    addsd xmm0, xmm1
    add rsp, 24
    ret

; floor0_maps: per ogni floor 0 e blocco la mappa di Bark (n / 2 + 1 dword, l'ultima -1)
floor0_maps:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 16
    xor r12d, r12d
.f:
    cmp r12d, [vb_nfloors]
    jae .ok
    lea rax, [vb_ftype]
    cmp dword [rax + r12 * 4], 0
    jne .fn
    lea rax, [vb_floor]
    mov rbx, [rax + r12 * 8]
    xor r13d, r13d              ; blocco
.b:
    cmp r13d, 2
    jae .fn
    lea rax, [vb_bs]
    mov ebp, [rax + r13 * 4]
    shr ebp, 1                  ; n2
    lea edi, [rbp + 1]
    shl rdi, 2
    call vb_alloc
    jc .bad
    mov [rbx + F0_MAP + r13 * 8], rax
    mov r14, rax
    cvtsi2sd xmm0, dword [rbx + F0_RATE]
    mulsd xmm0, [d_half]
    call bark
    movsd [rsp], xmm0           ; bark(rate / 2)
    xor ecx, ecx
.i:
    cmp ecx, ebp
    jae .id
    push rcx
    cvtsi2sd xmm0, dword [rbx + F0_RATE]
    cvtsi2sd xmm1, ecx
    mulsd xmm0, xmm1
    lea eax, [rbp * 2]
    cvtsi2sd xmm1, eax
    divsd xmm0, xmm1
    call bark
    cvtsi2sd xmm1, dword [rbx + F0_BMS]
    mulsd xmm0, xmm1
    divsd xmm0, [rsp + 8]
    cvttsd2si eax, xmm0         ; positivo: verso il basso
    pop rcx
    mov edx, [rbx + F0_BMS]
    dec edx
    cmp eax, edx
    jle .i1
    mov eax, edx
.i1:
    mov [r14 + rcx * 4], eax
    inc ecx
    jmp .i
.id:
    mov dword [r14 + rbp * 4], -1
    inc r13d
    jmp .b
.fn:
    inc r12d
    jmp .f
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; make_downmix: coefficienti per mescolare 3..8 canali (ordine di Vorbis) in stereo
make_downmix:
    mov ecx, [vorbis_ch]
    cmp ecx, 3
    jb .r
    sub ecx, 3
    imul ecx, ecx, 16
    lea rsi, [dm_tab]
    add rsi, rcx
    xor ecx, ecx
    xorpd xmm2, xmm2            ; somma dei pesi di sinistra
.l:
    cmp ecx, [vorbis_ch]
    jae .n
    movzx eax, byte [rsi + rcx]
    cvtsi2sd xmm0, eax
    divsd xmm0, [d_dm]
    addsd xmm2, xmm0
    lea rax, [vb_dml]
    movsd [rax + rcx * 8], xmm0
    movzx eax, byte [rsi + rcx + 8]
    cvtsi2sd xmm0, eax
    divsd xmm0, [d_dm]
    lea rax, [vb_dmr]
    movsd [rax + rcx * 8], xmm0
    inc ecx
    jmp .l
.n:
    xor ecx, ecx
.k:
    cmp ecx, [vorbis_ch]
    jae .r
    lea rax, [vb_dml]
    movsd xmm0, [rax + rcx * 8]
    divsd xmm0, xmm2
    movsd [rax + rcx * 8], xmm0
    lea rax, [vb_dmr]
    movsd xmm0, [rax + rcx * 8]
    divsd xmm0, xmm2
    movsd [rax + rcx * 8], xmm0
    inc ecx
    jmp .k
.r:
    ret
align 8
d_dm:       dq 100.0
; pesi x 100 (0.71 ~ -3 dB) per sinistra (8 byte) e destra (8 byte)
dm_tab:
    db 100, 71, 0, 0, 0, 0, 0, 0,       0, 71, 100, 0, 0, 0, 0, 0       ; 3: L C R
    db 100, 0, 71, 0, 0, 0, 0, 0,       0, 100, 0, 71, 0, 0, 0, 0       ; 4: FL FR RL RR
    db 100, 71, 0, 71, 0, 0, 0, 0,      0, 71, 100, 0, 71, 0, 0, 0      ; 5: L C R RL RR
    db 100, 71, 0, 71, 0, 0, 0, 0,      0, 71, 100, 0, 71, 0, 0, 0      ; 6: + LFE
    db 100, 71, 0, 71, 0, 50, 0, 0,     0, 71, 100, 0, 71, 50, 0, 0     ; 7: L C R SL SR RC LFE
    db 100, 71, 0, 71, 0, 71, 0, 0,     0, 71, 100, 0, 71, 0, 71, 0     ; 8: L C R SL SR RL RR LFE

; ============================================================================
;  vorbis_packet
; ============================================================================
vorbis_packet:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [vb_out], rdx
    mov esi, esi
    test esi, esi
    jz .zero
    cmp qword [vb_z], 0
    je .zero
    call vb_init
    GET 1
    test eax, eax
    jnz .zero                   ; non e' audio
    mov ecx, [vb_modebits]
    call vb_get
    cmp eax, [vb_nmodes]
    jae .zero
    lea rdx, [vb_mode]
    mov ecx, [rdx + rax * 8]    ; blockflag
    mov r12d, [rdx + rax * 8 + 4]
    lea rdx, [vb_map]
    mov r12, [rdx + r12 * 8]    ; r12 = mapping
    mov [vb_bf], ecx
    lea rdx, [vb_bs]
    mov eax, [rdx + rcx * 4]
    mov [vb_n], eax
    shr eax, 1
    mov [vb_n2], eax
    mov dword [vb_pw], 0
    mov dword [vb_nw], 0
    test ecx, ecx
    jz .nf
    GET 1
    mov [vb_pw], eax
    GET 1
    mov [vb_nw], eax
.nf:
    call vb_eop
    jc .zero
    ; --- floor
    xor ebp, ebp
.fc:
    cmp ebp, [vorbis_ch]
    jae .fcd
    movzx eax, byte [r12 + M_MUX + rbp]
    movzx eax, byte [r12 + M_SF + rax]
    lea rdx, [vb_floor]
    mov rbx, [rdx + rax * 8]
    lea rdx, [vb_ftype]
    mov edi, ebp
    cmp dword [rdx + rax * 4], 1
    jne .f0
    call floor1_decode
    jmp .fs
.f0:
    call floor0_decode
.fs:
    setnc al
    lea rdx, [vb_fuse]
    mov [rdx + rbp], al
    lea rdx, [vb_nz]
    mov [rdx + rbp], al
    inc ebp
    jmp .fc
.fcd:
    ; accoppiamento: se uno dei due canali ha il floor, si decodificano entrambi i residui
    xor ebp, ebp
.np:
    cmp ebp, [r12 + M_COUP]
    jae .npd
    movzx eax, byte [r12 + M_MAG + rbp]
    movzx edx, byte [r12 + M_ANG + rbp]
    lea rcx, [vb_nz]
    mov sil, [rcx + rax]
    or sil, [rcx + rdx]
    mov [rcx + rax], sil
    mov [rcx + rdx], sil
    inc ebp
    jmp .np
.npd:
    ; residui azzerati
    xor ebp, ebp
.rz:
    cmp ebp, [vorbis_ch]
    jae .rzd
    lea rax, [vb_resv]
    mov rdi, [rax + rbp * 8]
    mov ecx, [vb_n2]
    xor eax, eax
    rep stosq
    inc ebp
    jmp .rz
.rzd:
    ; --- residue per sottomappa
    xor r13d, r13d
.sm:
    cmp r13d, [r12 + M_SUB]
    jae .smd
    xor ecx, ecx                ; vettori della sottomappa
    xor ebp, ebp
.sc:
    cmp ebp, [vorbis_ch]
    jae .scd
    movzx eax, byte [r12 + M_MUX + rbp]
    cmp eax, r13d
    jne .scn
    lea rax, [vb_resv]
    mov rax, [rax + rbp * 8]
    lea rdx, [vb_vec]
    mov [rdx + rcx * 8], rax
    lea rax, [vb_nz]
    movzx eax, byte [rax + rbp]
    xor eax, 1
    lea rdx, [vb_dnd]
    mov [rdx + rcx], al
    inc ecx
.scn:
    inc ebp
    jmp .sc
.scd:
    mov [vb_vcnt], ecx
    test ecx, ecx
    jz .smn
    movzx eax, byte [r12 + M_SR + r13]
    lea rdx, [vb_res]
    mov rbx, [rdx + rax * 8]
    call residue_decode
.smn:
    inc r13d
    jmp .sm
.smd:
    ; --- accoppiamento inverso, dall'ultimo passo
    mov ebp, [r12 + M_COUP]
.ic:
    dec ebp
    js .icd
    movzx eax, byte [r12 + M_MAG + rbp]
    movzx edx, byte [r12 + M_ANG + rbp]
    lea rcx, [vb_resv]
    mov rsi, [rcx + rax * 8]    ; magnitudine
    mov rdi, [rcx + rdx * 8]    ; angolo
    mov ecx, [vb_n2]
    xorpd xmm7, xmm7
.icl:
    movsd xmm0, [rsi]           ; M
    movsd xmm1, [rdi]           ; A
    comisd xmm0, xmm7
    jbe .icm
    comisd xmm1, xmm7
    jbe .ic2
    movsd xmm2, xmm0            ; M > 0, A > 0: A = M - A
    subsd xmm2, xmm1
    movsd [rdi], xmm2
    jmp .icn
.ic2:
    movsd xmm2, xmm0            ; M > 0, A <= 0: M = M + A, A = M
    addsd xmm2, xmm1
    movsd [rsi], xmm2
    movsd [rdi], xmm0
    jmp .icn
.icm:
    comisd xmm1, xmm7
    jbe .ic4
    movsd xmm2, xmm0            ; M <= 0, A > 0: A = M + A
    addsd xmm2, xmm1
    movsd [rdi], xmm2
    jmp .icn
.ic4:
    movsd xmm2, xmm0            ; M <= 0, A <= 0: M = M - A, A = M
    subsd xmm2, xmm1
    movsd [rsi], xmm2
    movsd [rdi], xmm0
.icn:
    add rsi, 8
    add rdi, 8
    dec ecx
    jnz .icl
    jmp .ic
.icd:
    ; --- floor x residuo, IMDCT, finestra
    xor ebp, ebp
.oc:
    cmp ebp, [vorbis_ch]
    jae .ocd
    lea rax, [vb_curv]
    mov rdi, [rax + rbp * 8]
    lea rax, [vb_fuse]
    cmp byte [rax + rbp], 0
    jne .ofl
    mov ecx, [vb_n]             ; canale muto
    xor eax, eax
    rep stosq
    jmp .ocn
.ofl:
    movzx eax, byte [r12 + M_MUX + rbp]
    movzx eax, byte [r12 + M_SF + rax]
    lea rdx, [vb_floor]
    mov rbx, [rdx + rax * 8]
    lea rdx, [vb_ftype]
    mov edi, ebp
    cmp dword [rdx + rax * 4], 1
    jne .of0
    call floor1_apply
    jmp .oim
.of0:
    call floor0_apply
.oim:
    lea rax, [vb_resv]
    mov rsi, [rax + rbp * 8]
    lea rax, [vb_curv]
    mov rdi, [rax + rbp * 8]
    mov edx, [vb_bf]
    call imdct
    lea rax, [vb_curv]
    mov rdi, [rax + rbp * 8]
    call apply_window
.ocn:
    inc ebp
    jmp .oc
.ocd:
    ; --- uscita: sovrapposizione col blocco precedente
    mov eax, [vb_prevn]
    test eax, eax
    jz .first
    call output
    mov r13d, eax
    jmp .swap
.first:
    xor r13d, r13d
.swap:
    xor ebp, ebp
.sw:
    cmp ebp, [vorbis_ch]
    jae .swd
    lea rax, [vb_curv]
    lea rdx, [vb_prevv]
    mov rcx, [rax + rbp * 8]
    mov rsi, [rdx + rbp * 8]
    mov [rax + rbp * 8], rsi
    mov [rdx + rbp * 8], rcx
    inc ebp
    jmp .sw
.swd:
    mov eax, [vb_n]
    mov [vb_prevn], eax
    mov eax, r13d
    jmp .out
.zero:
    xor eax, eax
.out:
    mov ecx, [vorbis_ch]
    cmp byte [vorbis_raw], 0
    jne .o2
    cmp ecx, 2
    jbe .o2
    mov ecx, 2
.o2:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- floor 1
; floor1_decode: rbx = floor, edi = canale -> CF se non usato
floor1_decode:
    push rbp
    push r12
    push r13
    push r14
    push r15
    imul eax, edi, 65 * 4
    lea r12, [vb_fy]
    add r12, rax                ; Y del canale
    GET 1
    test eax, eax
    jz .no
    mov eax, [rbx + F1_MULT]
    lea rdx, [f1_rbits]
    movzx r13d, byte [rdx + rax - 1]
    mov ecx, r13d
    call vb_get
    mov [r12], eax
    mov ecx, r13d
    call vb_get
    mov [r12 + 4], eax
    mov r14d, 2                 ; posizione
    xor ebp, ebp                ; partizione
.p:
    cmp ebp, [rbx + F1_PARTS]
    jae .pd
    movzx r15d, byte [rbx + F1_PCL + rbp]     ; classe
    movzx ecx, byte [rbx + F1_CSUB + r15]
    xor r13d, r13d              ; cval
    test ecx, ecx
    jz .nm
    push rbx
    mov eax, [rbx + F1_CMB + r15 * 4]
    shl eax, 6
    lea rbx, [vb_books]
    add rbx, rax
    call vb_decode
    pop rbx
    jc .no
    mov r13d, eax
.nm:
    movzx r8d, byte [rbx + F1_CDIM + r15]
    xor r9d, r9d
.j:
    cmp r9d, r8d
    jae .jd
    movzx ecx, byte [rbx + F1_CSUB + r15]
    mov eax, 1
    shl eax, cl
    dec eax
    and eax, r13d
    shr r13d, cl
    lea eax, [r15 * 8 + rax]
    mov eax, [rbx + F1_SUBB + rax * 4]
    test eax, eax
    js .z
    push rbx
    shl eax, 6
    lea rbx, [vb_books]
    add rbx, rax
    call vb_decode
    pop rbx
    jc .no
    jmp .put
.z:
    xor eax, eax
.put:
    lea ecx, [r14 + r9]
    mov [r12 + rcx * 4], eax
    inc r9d
    jmp .j
.jd:
    add r14d, r8d
    inc ebp
    jmp .p
.pd:
    call vb_eop
    jc .no
    clc
    jmp .out
.no:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret
f1_rbits:   db 8, 7, 7, 6
f1_range:   dd 256, 128, 86, 64

; floor1_apply: rbx = floor, edi = canale: curva del floor x vb_resv[canale]
floor1_apply:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [rsp], edi
    imul eax, edi, 65 * 4
    lea r12, [vb_fy]
    add r12, rax
    mov eax, [rbx + F1_MULT]
    lea rdx, [f1_range]
    mov r13d, [rdx + rax * 4 - 4]   ; range
    lea r14, [vb_fyf]
    lea r15, [vb_step2]
    mov eax, [r12]
    mov [r14], eax
    mov eax, [r12 + 4]
    mov [r14 + 4], eax
    mov byte [r15], 1
    mov byte [r15 + 1], 1
    mov ebp, 2
.v:
    cmp ebp, [rbx + F1_VALUES]
    jae .vd
    mov r8d, [rbx + F1_LO + rbp * 4]
    mov r9d, [rbx + F1_HI + rbp * 4]
    ; render_point(X[lo], fY[lo], X[hi], fY[hi], X[i])
    mov eax, [r14 + r9 * 4]
    sub eax, [r14 + r8 * 4]     ; dy
    mov ecx, eax
    sar ecx, 31
    xor eax, ecx
    sub eax, ecx                ; |dy|
    mov edx, [rbx + F1_X + rbp * 4]
    sub edx, [rbx + F1_X + r8 * 4]
    imul eax, edx               ; err
    mov edi, [rbx + F1_X + r9 * 4]
    sub edi, [rbx + F1_X + r8 * 4]  ; adx
    xor edx, edx
    div edi                     ; off
    mov edx, [r14 + r8 * 4]
    test ecx, ecx
    jz .rp1
    neg eax
.rp1:
    add eax, edx                ; predicted
    mov esi, [r12 + rbp * 4]    ; val
    mov edi, r13d
    sub edi, eax                ; highroom
    mov edx, eax                ; lowroom
    mov ecx, edi
    cmp edi, edx
    jl .rm
    mov ecx, edx
.rm:
    add ecx, ecx                ; room
    test esi, esi
    jz .v0
    mov byte [r15 + r8], 1
    mov byte [r15 + r9], 1
    mov byte [r15 + rbp], 1
    cmp esi, ecx
    jl .vin
    cmp edi, edx
    jle .vlo
    sub esi, edx                ; val - lowroom + predicted
    add eax, esi
    jmp .vst
.vlo:
    sub eax, esi                ; predicted - val + highroom - 1
    add eax, edi
    dec eax
    jmp .vst
.vin:
    test esi, 1
    jz .vev
    inc esi
    shr esi, 1
    sub eax, esi
    jmp .vst
.vev:
    shr esi, 1
    add eax, esi
    jmp .vst
.v0:
    mov byte [r15 + rbp], 0
.vst:
    mov [r14 + rbp * 4], eax
    inc ebp
    jmp .v
.vd:
    ; linee, nell'ordine delle X
    mov eax, [rbx + F1_SORT]
    mov eax, [r14 + rax * 4]
    imul eax, [rbx + F1_MULT]
    mov [rsp + 4], eax          ; ly
    mov dword [rsp + 8], 0      ; lx
    mov dword [rsp + 12], 0     ; hx
    mov dword [rsp + 16], 0     ; hy
    mov ebp, 1
.l:
    cmp ebp, [rbx + F1_VALUES]
    jae .ld
    mov eax, [rbx + F1_SORT + rbp * 4]
    cmp byte [r15 + rax], 0
    je .ln
    mov ecx, [r14 + rax * 4]
    imul ecx, [rbx + F1_MULT]
    mov [rsp + 16], ecx
    mov edx, [rbx + F1_X + rax * 4]
    mov [rsp + 12], edx
    mov edi, [rsp + 8]
    mov esi, [rsp + 4]
    call render_line            ; edi x0, esi y0, edx x1, ecx y1
    mov eax, [rsp + 12]
    mov [rsp + 8], eax
    mov eax, [rsp + 16]
    mov [rsp + 4], eax
.ln:
    inc ebp
    jmp .l
.ld:
    mov edi, [rsp + 12]
    cmp edi, [vb_n2]
    jae .mul
    mov esi, [rsp + 16]
    mov edx, [vb_n2]
    mov ecx, esi
    call render_line
.mul:
    mov eax, [rsp]
    lea rdx, [vb_resv]
    mov rdi, [rdx + rax * 8]
    mov rsi, [vb_fl]
    lea rdx, [vb_invdb]
    mov ecx, [vb_n2]
.m:
    mov eax, [rsi]
    cmp eax, 255
    jbe .m1
    sar eax, 31                 ; < 0 -> 0, > 255 -> 255
    not eax
    and eax, 255
.m1:
    movsd xmm0, [rdi]
    mulsd xmm0, [rdx + rax * 8]
    movsd [rdi], xmm0
    add rsi, 4
    add rdi, 8
    dec ecx
    jnz .m
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; render_line: edi = x0, esi = y0, edx = x1, ecx = y1 -> vb_fl[x0 .. x1 - 1] (solo sotto n2)
render_line:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r14d, edx               ; x1
    mov r8d, edx
    sub r8d, edi                ; adx
    jle .r
    mov r9d, ecx
    sub r9d, esi                ; dy
    mov eax, r9d
    cdq
    idiv r8d                    ; base (verso lo zero)
    mov r10d, eax
    lea r11d, [rax + 1]         ; sy
    test r9d, r9d
    jns .p
    lea r11d, [rax - 1]
.p:
    mov eax, r9d                ; ady - |base| * adx
    cdq
    xor eax, edx
    sub eax, edx
    mov r12d, r10d
    mov ecx, r12d
    sar ecx, 31
    xor r12d, ecx
    sub r12d, ecx
    imul r12d, r8d
    sub eax, r12d
    mov r12d, eax               ; ady
    mov rbx, [vb_fl]
    mov ebp, [vb_n2]
    xor r13d, r13d              ; err
    mov eax, esi                ; y
    mov ecx, edi                ; x
    cmp ecx, ebp
    jae .n0
    mov [rbx + rcx * 4], eax
.n0:
    inc ecx
.l:
    cmp ecx, r14d
    jge .r
    add r13d, r12d
    cmp r13d, r8d
    jl .b
    sub r13d, r8d
    add eax, r11d
    jmp .w
.b:
    add eax, r10d
.w:
    cmp ecx, ebp
    jae .r
    mov [rbx + rcx * 4], eax
    inc ecx
    jmp .l
.r:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- floor 0
; floor0_decode: rbx = floor, edi = canale -> CF se non usato
floor0_decode:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r15d, edi
    mov ecx, [rbx + F0_AB]
    call vb_get
    test eax, eax
    jz .no
    lea rdx, [vb_f0amp]
    mov [rdx + r15 * 4], eax
    mov eax, [rbx + F0_NB]
    call ilog
    mov ecx, eax
    call vb_get
    cmp eax, [rbx + F0_NB]
    jae .no
    mov eax, [rbx + F0_BOOKS + rax * 4]
    shl eax, 6
    lea r12, [vb_books]
    add r12, rax                ; codebook
    lea rdx, [vb_f0co]
    mov r13, [rdx + r15 * 8]    ; coefficienti
    xor r14d, r14d              ; quanti
    xorpd xmm3, xmm3            ; last
.l:
    cmp r14d, [rbx + F0_ORDER]
    jae .ok
    push rbx
    mov rbx, r12
    call vb_decode
    pop rbx
    jc .no
    mov ecx, [r12 + B_DIMS]
    imul eax, ecx
    mov rsi, [r12 + B_VALS]
    lea rsi, [rsi + rax * 8]
    xor edx, edx
.d:
    cmp edx, ecx
    jae .dd
    movsd xmm0, [rsi + rdx * 8]
    addsd xmm0, xmm3
    cmp r14d, [rbx + F0_ORDER]
    jae .ds
    movsd [r13 + r14 * 8], xmm0
.ds:
    inc r14d
    inc edx
    jmp .d
.dd:
    movsd xmm3, xmm0
    jmp .l
.ok:
    call vb_eop
    jc .no
    clc
    jmp .out
.no:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

; floor0_apply: rbx = floor, edi = canale: curva LSP x vb_resv[canale]
floor0_apply:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov r15d, edi
    lea rax, [vb_f0co]
    mov r13, [rax + r15 * 8]
    ; cos dei coefficienti
    xor ebp, ebp
.c:
    cmp ebp, [rbx + F0_ORDER]
    jae .cd
    movsd xmm0, [r13 + rbp * 8]
    call f_cos
    lea rax, [vb_cosco]
    movsd [rax + rbp * 8], xmm0
    inc ebp
    jmp .c
.cd:
    ; ampiezza: amp * ao / (2^ab - 1)
    lea rax, [vb_f0amp]
    cvtsi2sd xmm0, dword [rax + r15 * 4]
    cvtsi2sd xmm1, dword [rbx + F0_AO]
    mulsd xmm0, xmm1
    mov ecx, [rbx + F0_AB]
    mov eax, 1
    shl rax, cl
    dec rax
    cvtsi2sd xmm1, rax
    divsd xmm0, xmm1
    movsd [rsp], xmm0
    mov eax, [vb_bf]
    mov r12, [rbx + F0_MAP + rax * 8]
    lea rax, [vb_resv]
    mov r14, [rax + r15 * 8]
    xor ebp, ebp                ; i
.i:
    cmp ebp, [vb_n2]
    jae .out
    cvtsi2sd xmm0, dword [r12 + rbp * 4]
    mulsd xmm0, [d_pi]
    cvtsi2sd xmm1, dword [rbx + F0_BMS]
    divsd xmm0, xmm1
    call f_cos
    movsd [rsp + 8], xmm0       ; cos w
    mov eax, [rbx + F0_ORDER]
    test eax, 1
    jz .even
    movsd xmm4, [d_one]         ; p = 1 - cos^2
    movsd xmm1, xmm0
    mulsd xmm1, xmm1
    subsd xmm4, xmm1
    movsd xmm5, [d_quarter]     ; q = 1/4
    jmp .prod
.even:
    movsd xmm4, [d_one]         ; p = (1 - cos) / 2
    subsd xmm4, xmm0
    mulsd xmm4, [d_half]
    movsd xmm5, [d_one]         ; q = (1 + cos) / 2
    addsd xmm5, xmm0
    mulsd xmm5, [d_half]
.prod:
    lea rsi, [vb_cosco]
    xor ecx, ecx
.pl:
    cmp ecx, [rbx + F0_ORDER]
    jae .pd
    movsd xmm1, [rsi + rcx * 8]
    subsd xmm1, [rsp + 8]
    mulsd xmm1, xmm1
    mulsd xmm1, [d_four]
    test ecx, 1
    jz .pq
    mulsd xmm4, xmm1            ; dispari -> p
    jmp .pn
.pq:
    mulsd xmm5, xmm1            ; pari -> q
.pn:
    inc ecx
    jmp .pl
.pd:
    addsd xmm4, xmm5
    sqrtsd xmm4, xmm4
    movsd xmm0, [rsp]
    divsd xmm0, xmm4
    cvtsi2sd xmm1, dword [rbx + F0_AO]
    subsd xmm0, xmm1
    mulsd xmm0, [d_k0]
    call f_exp
    mov eax, [r12 + rbp * 4]    ; stesso valore finche' la mappa non cambia
.run:
    movsd xmm1, [r14 + rbp * 8]
    mulsd xmm1, xmm0
    movsd [r14 + rbp * 8], xmm1
    inc ebp
    cmp ebp, [vb_n2]
    jae .out
    cmp [r12 + rbp * 4], eax
    je .run
    jmp .i
.out:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- residue
; residue_decode: rbx = residue, vb_vec/vb_dnd/vb_vcnt
residue_decode:
    push rbx
    push rbp
    push r12
    cmp dword [rbx + R_TYPE], 2
    je .t2
    mov eax, [vb_n2]
    mov [vb_vsize], eax
    mov edx, [rbx + R_TYPE]
    call residue_inner
    jmp .out
.t2:
    mov ecx, [vb_vcnt]          ; tutti muti: niente
    xor eax, eax
.a:
    test ecx, ecx
    jz .out
    dec ecx
    lea rdx, [vb_dnd]
    cmp byte [rdx + rcx], 0
    je .any
    jmp .a
.any:
    mov r12d, [vb_vcnt]
    mov eax, [vb_n2]
    imul eax, r12d
    mov [vb_vsize], eax
    mov rdi, [vb_big]
    mov ecx, eax
    xor eax, eax
    rep stosq
    ; un solo vettore: il grande (si salvano quelli veri)
    sub rsp, MAXCH * 8 + 16
    lea rsi, [vb_vec]
    mov rdi, rsp
    mov ecx, MAXCH
    rep movsq
    mov rax, [vb_big]
    mov [vb_vec], rax
    mov byte [vb_dnd], 0
    mov dword [vb_vcnt], 1
    mov edx, 1
    call residue_inner
    lea rdi, [vb_vec]
    mov rsi, rsp
    mov ecx, MAXCH
    rep movsq
    add rsp, MAXCH * 8 + 16
    mov [vb_vcnt], r12d
    ; separa: vec[j][i] += big[i * ch + j]
    mov rsi, [vb_big]
    xor ecx, ecx                ; i
.si:
    cmp ecx, [vb_n2]
    jae .out
    xor edx, edx
.sj:
    cmp edx, r12d
    jae .sn
    lea rax, [vb_vec]
    mov rdi, [rax + rdx * 8]
    movsd xmm0, [rdi + rcx * 8]
    addsd xmm0, [rsi]
    movsd [rdi + rcx * 8], xmm0
    add rsi, 8
    inc edx
    jmp .sj
.sn:
    inc ecx
    jmp .si
.out:
    pop r12
    pop rbp
    pop rbx
    ret

; residue_inner: rbx = residue, edx = formato (0, 1), vb_vsize elementi per vettore
residue_inner:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56
    mov [rsp], edx              ; formato
    mov eax, [rbx + R_BEGIN]
    mov ecx, [vb_vsize]
    cmp eax, ecx
    jbe .b1
    mov eax, ecx
.b1:
    mov [rsp + 4], eax          ; inizio
    mov edx, [rbx + R_END]
    cmp edx, ecx
    jbe .e1
    mov edx, ecx
.e1:
    sub edx, eax
    jle .out
    mov eax, edx
    xor edx, edx
    div dword [rbx + R_PSIZE]
    test eax, eax
    jz .out
    mov [rsp + 8], eax          ; partizioni
    mov eax, [rbx + R_CB]
    shl eax, 6
    lea r12, [vb_books]
    add r12, rax                ; codebook delle classi
    mov eax, [r12 + B_DIMS]
    mov [rsp + 12], eax         ; classi per parola
    add eax, [rsp + 8]
    mov [rsp + 16], eax         ; passo dell'array delle classi
    xor r13d, r13d              ; passata
.pass:
    cmp r13d, 8
    jae .out
    xor r14d, r14d              ; partizione
.pw:
    cmp r14d, [rsp + 8]
    jae .pn
    test r13d, r13d
    jnz .nocl
    xor r15d, r15d              ; vettore
.cv:
    cmp r15d, [vb_vcnt]
    jae .nocl
    lea rax, [vb_dnd]
    cmp byte [rax + r15], 0
    jne .cvn
    push rbx
    mov rbx, r12
    call vb_decode
    pop rbx
    jc .out
    mov ecx, [rsp + 12]         ; dall'ultima classe alla prima
    mov rdi, [vb_cls]
    mov edx, r15d
    imul edx, [rsp + 16]
    add edx, r14d
    add rdi, rdx
.cl:
    dec ecx
    js .cvn
    xor edx, edx
    div dword [rbx + R_NCL]
    mov [rdi + rcx], dl
    jmp .cl
.cvn:
    inc r15d
    jmp .cv
.nocl:
    xor ebp, ebp                ; i < classi per parola
.ci:
    cmp ebp, [rsp + 12]
    jae .pw
    cmp r14d, [rsp + 8]
    jae .pw
    xor r15d, r15d
.vv:
    cmp r15d, [vb_vcnt]
    jae .vvd
    lea rax, [vb_dnd]
    cmp byte [rax + r15], 0
    jne .vvn
    mov rdi, [vb_cls]
    mov edx, r15d
    imul edx, [rsp + 16]
    add edx, r14d
    movzx eax, byte [rdi + rdx] ; classe
    lea eax, [rax * 8 + r13]
    mov eax, [rbx + R_BOOKS + rax * 4]
    test eax, eax
    js .vvn
    shl eax, 6
    lea rsi, [vb_books]
    add rsi, rax                ; codebook
    mov eax, r14d
    imul eax, [rbx + R_PSIZE]
    add eax, [rsp + 4]          ; offset
    lea rdx, [vb_vec]
    mov rdi, [rdx + r15 * 8]
    mov edx, eax
    mov ecx, [rbx + R_PSIZE]
    mov r8d, [rsp]
    call partition
    jc .out
.vvn:
    inc r15d
    jmp .vv
.vvd:
    inc r14d
    inc ebp
    jmp .ci
.pn:
    inc r13d
    jmp .pass
.out:
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; partition: rsi = codebook, rdi = vettore, edx = offset, ecx = elementi, r8d = formato -> CF se finito
partition:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rsi
    mov r12, rdi
    mov r13d, edx
    mov r14d, ecx
    mov r15d, [rbx + B_DIMS]
    test r8d, r8d
    jnz .f1
    ; formato 0: passo = elementi / dimensioni, v[off + i + j * passo]
    mov eax, r14d
    xor edx, edx
    div r15d
    mov r14d, eax               ; passo
    xor ebp, ebp                ; i
.a:
    cmp ebp, r14d
    jae .ok
    call vb_decode
    jc .bad
    imul eax, r15d
    mov rsi, [rbx + B_VALS]
    lea rsi, [rsi + rax * 8]
    lea eax, [r13 + rbp]
    xor ecx, ecx
.aj:
    cmp ecx, r15d
    jae .an
    cmp eax, [vb_vsize]
    jae .ajn
    movsd xmm0, [r12 + rax * 8]
    addsd xmm0, [rsi + rcx * 8]
    movsd [r12 + rax * 8], xmm0
.ajn:
    add eax, r14d
    inc ecx
    jmp .aj
.an:
    inc ebp
    jmp .a
.f1:
    ; formato 1: in fila
    xor ebp, ebp
.b:
    cmp ebp, r14d
    jae .ok
    call vb_decode
    jc .bad
    imul eax, r15d
    mov rsi, [rbx + B_VALS]
    lea rsi, [rsi + rax * 8]
    xor ecx, ecx
.bj:
    cmp ecx, r15d
    jae .b
    lea eax, [r13 + rbp]
    cmp eax, [vb_vsize]
    jae .bjn
    movsd xmm0, [r12 + rax * 8]
    addsd xmm0, [rsi + rcx * 8]
    movsd [r12 + rax * 8], xmm0
.bjn:
    inc ebp
    inc ecx
    jmp .bj
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- IMDCT
; imdct: rsi = X (n/2 double), rdi = uscita (n double), edx = blocco (0, 1)
imdct:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    push rdi
    lea rax, [vb_bs]
    mov ebp, [rax + rdx * 4]    ; n
    lea rax, [vb_tc]
    mov r8, [rax + rdx * 8]
    lea rax, [vb_ts]
    mov r9, [rax + rdx * 8]
    lea rax, [vb_rev]
    mov r10, [rax + rdx * 8]
    lea rax, [vb_root]
    mov r11, [rax + rdx * 8]
    mov r12, [vb_z]
    mov r13d, ebp
    shr r13d, 2                 ; n4
    mov r14d, ebp
    shr r14d, 1                 ; n2
    ; pre-rotazione: z[rev[k]] = (X[n2-1-2k], X[2k]) * (tc, ts)
    xor ecx, ecx
.pre:
    cmp ecx, r13d
    jae .pred
    lea eax, [rcx * 2]
    movsd xmm1, [rsi + rax * 8]         ; aim
    mov edx, r14d
    sub edx, eax
    dec edx
    movsd xmm0, [rsi + rdx * 8]         ; are
    movsd xmm2, [r8 + rcx * 8]          ; tc
    movsd xmm3, [r9 + rcx * 8]          ; ts
    movsd xmm4, xmm0
    mulsd xmm4, xmm2
    movsd xmm5, xmm1
    mulsd xmm5, xmm3
    subsd xmm4, xmm5                    ; re
    mulsd xmm0, xmm3
    mulsd xmm1, xmm2
    addsd xmm0, xmm1                    ; im
    mov eax, [r10 + rcx * 4]
    shl eax, 4
    movsd [r12 + rax], xmm4
    movsd [r12 + rax + 8], xmm0
    inc ecx
    jmp .pre
.pred:
    ; FFT inversa (e^{+i}), ingresso in ordine di bit invertito
    mov r15d, 2                 ; misura
.fs:
    cmp r15d, r13d
    ja .fd
    mov ebx, r15d
    shr ebx, 1                  ; meta'
    mov eax, r13d
    xor edx, edx
    div r15d
    mov r14d, eax               ; passo nelle radici
    xor ecx, ecx                ; inizio
.fg:
    cmp ecx, r13d
    jae .fn
    xor edx, edx                ; j
    mov rsi, rcx
    shl rsi, 4
    add rsi, r12                ; &z[inizio]
    mov rdi, rbx
    shl rdi, 4
    add rdi, rsi                ; &z[inizio + meta']
    xor eax, eax                ; indice della radice x 32
    mov r10d, r14d
    shl r10d, 5
.fj:
    movapd xmm0, [rdi]          ; b = (br, bi)
    movapd xmm1, xmm0
    shufpd xmm1, xmm1, 1        ; (bi, br)
    mulpd xmm0, [r11 + rax]     ; (br wr, bi wr)
    mulpd xmm1, [r11 + rax + 16]    ; (-bi wi, br wi)
    addpd xmm0, xmm1            ; t
    movapd xmm2, [rsi]
    movapd xmm3, xmm2
    addpd xmm2, xmm0
    subpd xmm3, xmm0
    movapd [rsi], xmm2
    movapd [rdi], xmm3
    add rsi, 16
    add rdi, 16
    add eax, r10d
    inc edx
    cmp edx, ebx
    jb .fj
    add ecx, r15d
    jmp .fg
.fn:
    shl r15d, 1
    jmp .fs
.fd:
    ; post-rotazione
    mov ebx, r13d
    shr ebx, 1                  ; n8
    xor ecx, ecx
.po:
    cmp ecx, ebx
    jae .pod
    mov eax, ebx
    sub eax, ecx
    dec eax                     ; t = n8 - k - 1
    lea edx, [rbx + rcx]        ; u = n8 + k
    mov r14, rax
    shl r14, 4
    add r14, r12                ; &z[t]
    mov r15, rdx
    shl r15, 4
    add r15, r12                ; &z[u]
    ; a: are = im, aim = re
    movsd xmm0, [r14 + 8]       ; are
    movsd xmm1, [r14]           ; aim
    movsd xmm2, xmm0
    mulsd xmm2, [r9 + rax * 8]
    movsd xmm3, xmm1
    mulsd xmm3, [r8 + rax * 8]
    subsd xmm2, xmm3            ; r0
    mulsd xmm0, [r8 + rax * 8]
    mulsd xmm1, [r9 + rax * 8]
    addsd xmm0, xmm1            ; i1
    ; b
    movsd xmm4, [r15 + 8]       ; bre
    movsd xmm5, [r15]           ; bim
    movsd xmm6, xmm4
    mulsd xmm6, [r9 + rdx * 8]
    movsd xmm7, xmm5
    mulsd xmm7, [r8 + rdx * 8]
    subsd xmm6, xmm7            ; r1
    mulsd xmm4, [r8 + rdx * 8]
    mulsd xmm5, [r9 + rdx * 8]
    addsd xmm4, xmm5            ; i0
    movsd [r14], xmm2
    movsd [r14 + 8], xmm4
    movsd [r15], xmm6
    movsd [r15 + 8], xmm0
    inc ecx
    jmp .po
.pod:
    ; uscita: o[n4 .. n4+n2) = z; o[k] = -o[n2-1-k]; o[n-1-k] = o[n2+k]
    pop rdi
    mov r14d, ebp
    shr r14d, 1                 ; n2
    lea rax, [rdi + r13 * 8]
    mov rsi, r12
    xor ecx, ecx
.cp:
    movapd xmm0, [rsi + rcx * 8]
    movupd [rax + rcx * 8], xmm0
    add ecx, 2
    cmp ecx, r14d
    jb .cp
    xor ecx, ecx
.mi:
    cmp ecx, r13d
    jae .mid
    mov eax, r14d
    sub eax, ecx
    dec eax
    movsd xmm0, [rdi + rax * 8]
    xorpd xmm0, [d_signlo]
    movsd [rdi + rcx * 8], xmm0
    lea eax, [r14 + rcx]
    movsd xmm0, [rdi + rax * 8]
    mov eax, ebp
    sub eax, ecx
    dec eax
    movsd [rdi + rax * 8], xmm0
    inc ecx
    jmp .mi
.mid:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; apply_window: rdi = blocco IMDCT (vb_n double)
apply_window:
    push rbx
    mov r8d, [vb_n]
    mov r9d, [vb_bs]
    shr r9d, 2                  ; bs0 / 4
    ; sinistra: inizio r10d, lunghezza r11d, tabella rsi
    mov r10d, r8d
    shr r10d, 2
    sub r10d, r9d
    lea r11d, [r9 * 2]
    mov rsi, [vb_win]
    cmp dword [vb_bf], 0
    je .l
    cmp dword [vb_pw], 0
    je .l
    xor r10d, r10d
    mov r11d, r8d
    shr r11d, 1
    mov rsi, [vb_win + 8]
.l:
    ; destra: inizio edx, lunghezza ebx, tabella rax
    mov edx, r8d
    shr edx, 2
    imul edx, edx, 3
    sub edx, r9d
    lea ebx, [r9 * 2]
    mov rax, [vb_win]
    cmp dword [vb_bf], 0
    je .r
    cmp dword [vb_nw], 0
    je .r
    mov edx, r8d
    shr edx, 1
    mov ebx, edx
    mov rax, [vb_win + 8]
.r:
    xorpd xmm1, xmm1
    xor ecx, ecx
.z1:
    cmp ecx, r10d
    jae .z1d
    movsd [rdi + rcx * 8], xmm1
    inc ecx
    jmp .z1
.z1d:
    xor ecx, ecx
.w1:
    cmp ecx, r11d
    jae .w1d
    lea r9d, [r10 + rcx]
    movsd xmm0, [rdi + r9 * 8]
    mulsd xmm0, [rsi + rcx * 8]
    movsd [rdi + r9 * 8], xmm0
    inc ecx
    jmp .w1
.w1d:
    xor ecx, ecx
.w2:
    cmp ecx, ebx
    jae .w2d
    lea r9d, [rdx + rcx]
    mov r10d, ebx
    sub r10d, ecx
    dec r10d
    movsd xmm0, [rdi + r9 * 8]
    mulsd xmm0, [rax + r10 * 8]
    movsd [rdi + r9 * 8], xmm0
    inc ecx
    jmp .w2
.w2d:
    lea ecx, [rdx + rbx]
.z2:
    cmp ecx, r8d
    jae .out
    movsd [rdi + rcx * 8], xmm1
    inc ecx
    jmp .z2
.out:
    pop rbx
    ret

; sample: ecx = canale, ebx = k -> xmm0 = prev[pn/2 + k] + cur[k - pn/4 + n/4]
;   (r8d = pn / 2, r9d = n / 4 - pn / 4); tocca rax, rdx
sample:
    xorpd xmm0, xmm0
    cmp ebx, r8d
    jae .c
    lea rax, [vb_prevv]
    mov rax, [rax + rcx * 8]
    lea edx, [r8 + rbx]
    addsd xmm0, [rax + rdx * 8]
.c:
    lea edx, [rbx + r9]
    test edx, edx
    js .r
    lea rax, [vb_curv]
    mov rax, [rax + rcx * 8]
    addsd xmm0, [rax + rdx * 8]
.r:
    ret

; to16: xmm0 -> ax (arrotondato, saturato)
to16:
    mulsd xmm0, [d_32768]
    cvtsd2si eax, xmm0
    cmp eax, 32767
    jle .a
    mov eax, 32767
.a:
    cmp eax, -32768
    jge .b
    mov eax, -32768
.b:
    ret

; output: -> eax campioni per canale, in vb_out (vedi vorbis_packet)
output:
    push rbx
    push rbp
    push r12
    push r13
    mov r8d, [vb_prevn]
    mov r12d, r8d
    shr r12d, 2
    mov eax, [vb_n]
    shr eax, 2
    add r12d, eax               ; campioni
    mov r9d, eax
    mov eax, r8d
    shr eax, 2
    sub r9d, eax                ; n/4 - pn/4
    shr r8d, 1                  ; pn / 2
    mov rdi, [vb_out]
    mov r13d, [vorbis_ch]
    xor ebx, ebx
.k:
    cmp ebx, r12d
    jae .d
    cmp byte [vorbis_raw], 0
    jne .all
    cmp r13d, 2
    ja .mix
.all:
    xor ecx, ecx
.c:
    cmp ecx, r13d
    jae .kn
    call sample
    call to16
    mov [rdi], ax
    add rdi, 2
    inc ecx
    jmp .c
.mix:
    xorpd xmm2, xmm2
    xorpd xmm3, xmm3
    xor ecx, ecx
.m:
    cmp ecx, r13d
    jae .md
    call sample
    lea rax, [vb_dml]
    movsd xmm1, [rax + rcx * 8]
    mulsd xmm1, xmm0
    addsd xmm2, xmm1
    lea rax, [vb_dmr]
    mulsd xmm0, [rax + rcx * 8]
    addsd xmm3, xmm0
    inc ecx
    jmp .m
.md:
    movsd xmm0, xmm2
    call to16
    mov [rdi], ax
    movsd xmm0, xmm3
    call to16
    mov [rdi + 2], ax
    add rdi, 4
.kn:
    inc ebx
    jmp .k
.d:
    mov eax, r12d
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
