; =============================================================================
;  Girino - opus.asm: decodificatore audio Opus (RFC 6716)
;
;  Tradotto dal codice di riferimento dell'RFC 6716 (libopus, versione in virgola mobile).
;  Le funzioni hanno la stessa interfaccia (System V) e le stesse strutture del C: cosi'
;  durante lo sviluppo si sostituiscono una alla volta dentro il riferimento, che deve dare
;  un'uscita identica bit per bit sui vettori di prova ufficiali.
;  Assemblato con -DREF_ONLY contiene solo frog_exp2 e frog_cos_norm, che il riferimento
;  usa al posto di exp() e cos() della libreria C.
; =============================================================================
bits 64
default rel

%ifndef REF_ONLY
%include "opustab.inc"
%endif

section .rodata
f_half:     dd 0.5
f_m9:       dd -9.0
f_inv16k:   dd 0x38800000          ; 1/16384

section .text
global frog_exp2, frog_cos_norm

; frog_exp2: xmm0 = x (float) -> xmm0 = 2^x (x87, precisione estesa)
frog_exp2:
    sub rsp, 8
    movss [rsp], xmm0
    fld dword [rsp]
    fld st0
    frndint                     ; n  x
    fsub st1, st0               ; n  f
    fxch                        ; f  n
    f2xm1
    fld1
    faddp                       ; 2^f  n
    fscale
    fstp st1
    fstp dword [rsp]
    movss xmm0, [rsp]
    add rsp, 8
    ret

; frog_cos_norm: xmm0 = x -> cos(pi/2 * x)
frog_cos_norm:
    sub rsp, 8
    movss [rsp], xmm0
    fld dword [rsp]
    fldpi
    fmulp
    fmul dword [f_half]
    fcos
    fstp dword [rsp]
    movss xmm0, [rsp]
    add rsp, 8
    ret

%ifndef REF_ONLY

; =============================================================================
;  Decodificatore a intervalli (RFC 6716 sezione 4.1), struttura ec_ctx del C
; =============================================================================
EC_BUF      equ 0
EC_STORAGE  equ 8
EC_ENDOFFS  equ 12
EC_ENDWIN   equ 16
EC_NENDBITS equ 20
EC_NBITS    equ 24
EC_OFFS     equ 28
EC_RNG      equ 32
EC_VAL      equ 36
EC_EXT      equ 40
EC_REM      equ 44
EC_ERROR    equ 48

global ec_dec_init, ec_decode, ec_decode_bin, ec_dec_update, ec_dec_bit_logp, ec_dec_icdf
global ec_dec_uint, ec_dec_bits, ec_tell_frac, ec_laplace_decode

; ec_norm: rdi = ec -> intervallo riportato sopra 2^23, leggendo byte (cambia eax, ecx, edx, r8)
ec_norm:
.l:
    cmp dword [rdi + EC_RNG], 1 << 23
    ja .r
    add dword [rdi + EC_NBITS], 8
    shl dword [rdi + EC_RNG], 8
    mov eax, [rdi + EC_REM]
    mov ecx, [rdi + EC_OFFS]
    xor edx, edx
    cmp ecx, [rdi + EC_STORAGE]
    jae .z
    mov r8, [rdi + EC_BUF]
    movzx edx, byte [r8 + rcx]
    inc ecx
    mov [rdi + EC_OFFS], ecx
.z:
    mov [rdi + EC_REM], edx
    shl eax, 8
    or eax, edx
    shr eax, 1
    not eax
    and eax, 255
    mov ecx, [rdi + EC_VAL]
    shl ecx, 8
    add ecx, eax
    and ecx, 0x7FFFFFFF
    mov [rdi + EC_VAL], ecx
    jmp .l
.r:
    ret

; ec_dec_init(ec, buf, storage)
ec_dec_init:
    mov [rdi + EC_BUF], rsi
    mov [rdi + EC_STORAGE], edx
    xor eax, eax
    mov [rdi + EC_ENDOFFS], eax
    mov [rdi + EC_ENDWIN], eax
    mov [rdi + EC_NENDBITS], eax
    mov [rdi + EC_ERROR], eax
    mov [rdi + EC_EXT], eax
    mov dword [rdi + EC_NBITS], 9
    mov dword [rdi + EC_RNG], 128
    xor ecx, ecx                ; primo byte
    test edx, edx
    jz .b
    movzx ecx, byte [rsi]
    mov eax, 1
.b:
    mov [rdi + EC_OFFS], eax
    mov [rdi + EC_REM], ecx
    shr ecx, 1
    mov eax, 127
    sub eax, ecx
    mov [rdi + EC_VAL], eax
    jmp ec_norm

; ec_decode(ec, ft) -> eax
ec_decode:
    mov eax, [rdi + EC_RNG]
    xor edx, edx
    div esi
    mov [rdi + EC_EXT], eax
    mov ecx, eax
    mov eax, [rdi + EC_VAL]
    xor edx, edx
    div ecx
    inc eax
    cmp eax, esi
    jbe .m
    mov eax, esi
.m:
    neg eax
    add eax, esi
    ret

; ec_decode_bin(ec, bits) -> eax
ec_decode_bin:
    mov ecx, esi
    mov eax, [rdi + EC_RNG]
    shr eax, cl
    mov [rdi + EC_EXT], eax
    mov r8d, eax
    mov eax, [rdi + EC_VAL]
    xor edx, edx
    div r8d
    inc eax
    mov edx, 1
    shl edx, cl
    cmp eax, edx
    jbe .m
    mov eax, edx
.m:
    neg eax
    add eax, edx
    ret

; ec_dec_update(ec, fl, fh, ft)
ec_dec_update:
    mov eax, ecx
    sub eax, edx
    imul eax, [rdi + EC_EXT]    ; s
    sub [rdi + EC_VAL], eax
    test esi, esi
    jz .low
    sub edx, esi
    imul edx, [rdi + EC_EXT]
    mov [rdi + EC_RNG], edx
    jmp ec_norm
.low:
    sub [rdi + EC_RNG], eax
    jmp ec_norm

; ec_dec_bit_logp(ec, logp) -> eax
ec_dec_bit_logp:
    mov ecx, esi
    mov r9d, [rdi + EC_RNG]
    mov eax, r9d
    shr eax, cl                 ; s
    mov edx, [rdi + EC_VAL]
    cmp edx, eax
    jb .one
    sub edx, eax
    mov [rdi + EC_VAL], edx
    sub r9d, eax
    mov [rdi + EC_RNG], r9d
    call ec_norm
    xor eax, eax
    ret
.one:
    mov [rdi + EC_RNG], eax
    call ec_norm
    mov eax, 1
    ret

; ec_dec_icdf(ec, icdf, ftb) -> eax
ec_dec_icdf:
    mov ecx, edx
    mov r9d, [rdi + EC_RNG]     ; s
    mov r10d, r9d
    shr r10d, cl                ; r
    mov r11d, [rdi + EC_VAL]    ; d
    mov eax, -1
.l:
    mov edx, r9d                ; t = s
    inc eax
    movzx ecx, byte [rsi + rax]
    imul ecx, r10d
    mov r9d, ecx
    cmp r11d, r9d
    jb .l
    sub r11d, r9d
    mov [rdi + EC_VAL], r11d
    sub edx, r9d
    mov [rdi + EC_RNG], edx
    push rax
    call ec_norm
    pop rax
    ret

; ec_dec_bits(ec, bits) -> eax (bit grezzi dalla fine del pacchetto)
ec_dec_bits:
    mov r9d, [rdi + EC_ENDWIN]
    mov r10d, [rdi + EC_NENDBITS]
    cmp r10d, esi
    jae .have
.rd:
    mov ecx, [rdi + EC_ENDOFFS]
    xor eax, eax
    cmp ecx, [rdi + EC_STORAGE]
    jae .z
    inc ecx
    mov [rdi + EC_ENDOFFS], ecx
    mov edx, [rdi + EC_STORAGE]
    sub edx, ecx
    mov r8, [rdi + EC_BUF]
    movzx eax, byte [r8 + rdx]
.z:
    mov ecx, r10d
    shl eax, cl
    or r9d, eax
    add r10d, 8
    cmp r10d, 24
    jle .rd
.have:
    mov ecx, esi
    mov eax, 1
    shl eax, cl
    dec eax
    and eax, r9d
    shr r9d, cl
    sub r10d, esi
    mov [rdi + EC_ENDWIN], r9d
    mov [rdi + EC_NENDBITS], r10d
    add [rdi + EC_NBITS], esi
    ret

; ec_dec_uint(ec, ft) -> eax (0..ft-1)
ec_dec_uint:
    push rbx
    push r12
    push r13
    sub rsp, 8
    mov rbx, rdi
    lea r12d, [rsi - 1]         ; ft - 1
    bsr ecx, r12d
    inc ecx                     ; ftb = ilog(ft - 1)
    cmp ecx, 8
    jbe .small
    sub ecx, 8
    mov r13d, ecx               ; bit grezzi
    mov esi, r12d
    shr esi, cl
    inc esi                     ; ft ridotto
    push rsi
    call ec_decode
    pop rcx
    mov esi, eax
    push rax
    lea edx, [rax + 1]
    mov rdi, rbx
    call ec_dec_update
    mov rdi, rbx
    mov esi, r13d
    call ec_dec_bits
    pop rdx
    mov ecx, r13d
    shl edx, cl
    or eax, edx
    cmp eax, r12d
    jbe .r
    mov dword [rbx + EC_ERROR], 1
    mov eax, r12d
    jmp .r
.small:
    lea esi, [r12 + 1]
    call ec_decode
    push rax
    mov esi, eax
    lea edx, [rax + 1]
    lea ecx, [r12 + 1]
    mov rdi, rbx
    call ec_dec_update
    pop rax
.r:
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    ret

; ec_tell_frac(ec) -> eax: bit usati in ottavi
ec_tell_frac:
    mov eax, [rdi + EC_NBITS]
    shl eax, 3
    mov r8d, [rdi + EC_RNG]
    bsr ecx, r8d
    inc ecx                     ; l
    mov r9d, ecx
    sub ecx, 16
    shr r8d, cl                 ; r
%rep 3
    imul r8d, r8d
    shr r8d, 15
    mov edx, r8d
    shr edx, 16                 ; b
    add r9d, r9d
    or r9d, edx
    mov ecx, edx
    shr r8d, cl
%endrep
    sub eax, r9d
    ret

; ec_laplace_decode(ec, fs, decay) -> eax
ec_laplace_decode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi               ; fs
    mov r13d, edx               ; decay
    mov esi, 15
    call ec_decode_bin
    mov r14d, eax               ; fm
    xor r15d, r15d              ; fl
    xor eax, eax                ; val
    cmp r14d, r12d
    jb .upd
    inc eax
    mov r15d, r12d              ; fl = fs
    mov ecx, 32768 - 32
    sub ecx, r12d
    mov edx, 16384
    sub edx, r13d
    imul ecx, edx
    shr ecx, 15
    inc ecx
    mov r12d, ecx               ; fs = freq1 + 1
.dl:
    cmp r12d, 1
    jbe .tail
    lea ecx, [r15 + r12 * 2]
    cmp r14d, ecx
    jb .tail
    add r12d, r12d              ; fs *= 2
    add r15d, r12d              ; fl += fs
    lea ecx, [r12 - 2]
    imul ecx, r13d
    sar ecx, 15
    inc ecx
    mov r12d, ecx
    inc eax
    jmp .dl
.tail:
    cmp r12d, 1
    ja .sign
    mov ecx, r14d
    sub ecx, r15d
    shr ecx, 1                  ; di
    add eax, ecx
    lea r15d, [r15 + rcx * 2]
.sign:
    lea ecx, [r15 + r12]
    cmp r14d, ecx
    jae .pos
    neg eax
    jmp .upd
.pos:
    add r15d, r12d
.upd:
    mov r14d, eax
    lea edx, [r15 + r12]
    cmp edx, 32768
    jbe .u
    mov edx, 32768
.u:
    mov rdi, rbx
    mov esi, r15d
    mov ecx, 32768
    call ec_dec_update
    mov eax, r14d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; strutture del C (offset da offsetof sul riferimento)
M_FS        equ 0
M_OVERLAP   equ 4
M_NBEBANDS  equ 8
M_EFFEBANDS equ 12
M_PREEMPH   equ 16
M_EBANDS    equ 32
M_MAXLM     equ 40
M_NBSHORT   equ 44
M_SHORTSIZE equ 48
M_NBALLOC   equ 52
M_ALLOCVEC  equ 56
M_LOGN      equ 64
M_WINDOW    equ 72
M_MDCT      equ 80              ; mdct_lookup: n, maxshift, kfft[4], trig
M_CACHE     equ 128             ; PulseCache: size, index, bits, caps
MD_N        equ 0
MD_MAXSHIFT equ 4
MD_KFFT     equ 8
MD_TRIG     equ 40
PC_SIZE     equ 0
PC_INDEX    equ 8
PC_BITS     equ 16
PC_CAPS     equ 24

; ec_tell: rdi = ec -> eax = bit usati
%macro EC_TELL 1
    bsr eax, [%1 + EC_RNG]
    inc eax
    neg eax
    add eax, [%1 + EC_NBITS]
%endmacro

; =============================================================================
;  Energie delle bande (quant_bands.c)
; =============================================================================
global unquant_coarse_energy, unquant_fine_energy, unquant_energy_finalise, log2Amp

; unquant_coarse_energy(m, start, end, oldEBands, intra, dec, C, LM)
unquant_coarse_energy:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; [rsp] prev[2], [rsp+8] budget, [rsp+16] modello, [rsp+24] coef, [rsp+28] beta
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r9
    mov eax, [rsp + 104]        ; LM
    imul eax, eax, 84
    lea rcx, [o_e_prob_model]
    add rcx, rax
    test r8d, r8d
    jz .ni
    add rcx, 42
    mov dword [rsp + 24], 0
    mov eax, [o_beta_intra]
    mov [rsp + 28], eax
    jmp .pm
.ni:
    mov eax, [rsp + 104]
    lea rdx, [o_pred_coef]
    mov edx, [rdx + rax * 4]
    mov [rsp + 24], edx
    lea rdx, [o_beta_coef]
    mov edx, [rdx + rax * 4]
    mov [rsp + 28], edx
.pm:
    mov [rsp + 16], rcx
    mov qword [rsp], 0
    mov eax, [rbx + EC_STORAGE]
    shl eax, 3
    mov [rsp + 8], eax
.il:
    cmp r13d, r14d
    jge .done
    xor ebp, ebp
.cl:
    EC_TELL rbx
    mov ecx, [rsp + 8]
    sub ecx, eax
    cmp ecx, 15
    jl .s2
    mov eax, r13d
    cmp eax, 20
    jle .p1
    mov eax, 20
.p1:
    add eax, eax
    mov rcx, [rsp + 16]
    movzx esi, byte [rcx + rax]
    shl esi, 7
    movzx edx, byte [rcx + rax + 1]
    shl edx, 6
    mov rdi, rbx
    call ec_laplace_decode
    jmp .q
.s2:
    cmp ecx, 2
    jl .s1
    mov rdi, rbx
    lea rsi, [o_small_energy_icdf]
    mov edx, 2
    call ec_dec_icdf
    mov ecx, eax
    and ecx, 1
    neg ecx
    sar eax, 1
    xor eax, ecx
    jmp .q
.s1:
    cmp ecx, 1
    jl .s0
    mov rdi, rbx
    mov esi, 1
    call ec_dec_bit_logp
    neg eax
    jmp .q
.s0:
    mov eax, -1
.q:
    cvtsi2ss xmm1, eax          ; q
    mov eax, ebp
    imul eax, [r12 + M_NBEBANDS]
    add eax, r13d
    lea rdx, [r15 + rax * 4]
    movss xmm0, [f_m9]
    maxss xmm0, [rdx]           ; max(-9, old)
    mulss xmm0, [rsp + 24]      ; coef * old
    addss xmm0, [rsp + rbp * 4] ; + prev
    addss xmm0, xmm1            ; + q
    movss [rdx], xmm0
    movss xmm0, [rsp + rbp * 4]
    addss xmm0, xmm1            ; prev + q
    movss xmm2, [rsp + 28]
    mulss xmm2, xmm1            ; beta * q
    subss xmm0, xmm2
    movss [rsp + rbp * 4], xmm0
    inc ebp
    cmp ebp, [rsp + 96]
    jl .cl
    inc r13d
    jmp .il
.done:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; unquant_fine_energy(m, start, end, oldEBands, fine_quant, dec, C)
unquant_fine_energy:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r9
    mov [rsp], r8
.il:
    cmp r13d, r14d
    jge .done
    mov rax, [rsp]
    mov eax, [rax + r13 * 4]
    test eax, eax
    jle .ni
    xor ebp, ebp
.cl:
    mov rdi, rbx
    mov rax, [rsp]
    mov esi, [rax + r13 * 4]
    call ec_dec_bits
    cvtsi2ss xmm0, eax
    addss xmm0, [f_half]
    mov rax, [rsp]
    mov ecx, 14
    sub ecx, [rax + r13 * 4]
    mov eax, 1
    shl eax, cl
    cvtsi2ss xmm1, eax
    mulss xmm0, xmm1
    mulss xmm0, [f_inv16k]
    subss xmm0, [f_half]
    mov eax, ebp
    imul eax, [r12 + M_NBEBANDS]
    add eax, r13d
    lea rdx, [r15 + rax * 4]
    movss xmm1, [rdx]
    addss xmm1, xmm0
    movss [rdx], xmm1
    inc ebp
    cmp ebp, [rsp + 64]
    jl .cl
.ni:
    inc r13d
    jmp .il
.done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; unquant_energy_finalise(m, start, end, oldEBands, fine_quant, fine_priority, bits_left, dec, C)
unquant_energy_finalise:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; [rsp] fine_quant, [rsp+8] fine_priority, [rsp+16] prio
    mov r12, rdi
    mov [rsp + 20], esi         ; start
    mov r14d, edx
    mov r15, rcx
    mov [rsp], r8
    mov [rsp + 8], r9
    mov rbx, [rsp + 88]         ; dec
    mov dword [rsp + 16], 0
.pl:
    mov r13d, [rsp + 20]
.il:
    cmp r13d, r14d
    jge .pn
    mov eax, [rsp + 80]         ; bits_left
    cmp eax, [rsp + 96]         ; >= C
    jl .pn
    mov rax, [rsp]
    cmp dword [rax + r13 * 4], 8
    jge .ni
    mov rax, [rsp + 8]
    mov eax, [rax + r13 * 4]
    cmp eax, [rsp + 16]
    jne .ni
    xor ebp, ebp
.cl:
    mov rdi, rbx
    mov esi, 1
    call ec_dec_bits
    cvtsi2ss xmm0, eax
    subss xmm0, [f_half]
    mov rax, [rsp]
    mov ecx, 13
    sub ecx, [rax + r13 * 4]
    mov eax, 1
    shl eax, cl
    cvtsi2ss xmm1, eax
    mulss xmm0, xmm1
    mulss xmm0, [f_inv16k]
    mov eax, ebp
    imul eax, [r12 + M_NBEBANDS]
    add eax, r13d
    lea rdx, [r15 + rax * 4]
    movss xmm1, [rdx]
    addss xmm1, xmm0
    movss [rdx], xmm1
    dec dword [rsp + 80]
    inc ebp
    cmp ebp, [rsp + 96]
    jl .cl
.ni:
    inc r13d
    jmp .il
.pn:
    inc dword [rsp + 16]
    cmp dword [rsp + 16], 2
    jl .pl
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; log2Amp(m, start, end, eBands, oldEBands, C)
log2Amp:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r8
    mov [rsp], r9d
    xor ebp, ebp                ; c
.cl:
    xor ecx, ecx                ; i
.il:
    cmp ecx, [r12 + M_NBEBANDS]
    jge .cn
    mov eax, ebp
    imul eax, [r12 + M_NBEBANDS]
    add eax, ecx
    cmp ecx, r13d
    jl .zero
    cmp ecx, r14d
    jge .zero
    movss xmm0, [rbx + rax * 4]
    lea rdx, [o_eMeans]
    addss xmm0, [rdx + rcx * 4]
    push rax
    push rcx
    call frog_exp2
    pop rcx
    pop rax
    movss [r15 + rax * 4], xmm0
    jmp .in
.zero:
    mov dword [r15 + rax * 4], 0
.in:
    inc ecx
    jmp .il
.cn:
    inc ebp
    cmp ebp, [rsp]
    jl .cl
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Allocazione dei bit (rate.c: compute_allocation + interp_bits2pulses)
; =============================================================================
global compute_allocation

%define A_INTENS    [rbp + 16]
%define A_DUAL      [rbp + 24]
%define A_TOTAL     [rbp + 32]
%define A_BAL       [rbp + 40]
%define A_PULSES    [rbp + 48]
%define A_EBITS     [rbp + 56]
%define A_FP        [rbp + 64]
%define A_C         [rbp + 72]
%define A_LM        [rbp + 80]
%define A_EC        [rbp + 88]
%define V_START     [rbp - 52]
%define V_END       [rbp - 56]
%define V_OFFS      [rbp - 64]
%define V_CAP       [rbp - 72]
%define V_TRIM      [rbp - 76]
%define V_TOTAL     [rbp - 80]
%define V_LEN       [rbp - 84]
%define V_SKIPS     [rbp - 88]
%define V_SKIPR     [rbp - 92]
%define V_IRSV      [rbp - 96]
%define V_DRSV      [rbp - 100]
%define V_LO        [rbp - 104]
%define V_HI        [rbp - 108]
%define V_CB        [rbp - 112]
%define V_PSUM      [rbp - 116]
%define V_DONE      [rbp - 120]
%define V_MID       [rbp - 124]
%define V_AF        [rbp - 128]   ; alloc_floor = C << 3
%define V_STEREO    [rbp - 132]
%define V_LEFT      [rbp - 136]
%define V_PERC      [rbp - 140]
%define V_BAL       [rbp - 144]
%define V_I         [rbp - 148]
%define V_EXC       [rbp - 152]
%define V_DEN       [rbp - 156]
%define V_OFF       [rbp - 160]
%define V_NCLOGN    [rbp - 164]
%define V_BB        [rbp - 168]
%define B1(r)       [rbp + r * 4 - 600]
%define B2(r)       [rbp + r * 4 - 700]
%define TH(r)       [rbp + r * 4 - 800]
%define TO(r)       [rbp + r * 4 - 900]

; NBAND: ecx = j -> eax = eBands[j+1] - eBands[j] (r13 = eBands)
%macro NBAND 0
    movsx eax, word [r13 + rcx * 2 + 2]
    movsx edx, word [r13 + rcx * 2]
    sub eax, edx
%endmacro

; compute_allocation(m, start, end, offsets, cap, alloc_trim, intensity, dual_stereo, total, balance,
;                    pulses, ebits, fine_priority, C, LM, ec, encode, prev) -> eax = bande codificate
compute_allocation:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 920
    mov r12, rdi
    mov r13, [r12 + M_EBANDS]
    mov rbx, A_PULSES
    mov V_START, esi
    mov V_END, edx
    mov V_OFFS, rcx
    mov V_CAP, r8
    mov V_TRIM, r9d
    mov eax, A_TOTAL
    test eax, eax
    jns .t0
    xor eax, eax
.t0:
    mov ecx, [r12 + M_NBEBANDS]
    mov V_LEN, ecx
    mov V_SKIPS, esi
    xor ecx, ecx
    cmp eax, 8
    jl .t1
    mov ecx, 8
.t1:
    mov V_SKIPR, ecx
    sub eax, ecx
    mov dword V_IRSV, 0
    mov dword V_DRSV, 0
    cmp dword A_C, 2
    jne .t3
    mov ecx, V_END
    sub ecx, V_START
    lea rdx, [o_log2_frac]
    movzx ecx, byte [rdx + rcx]
    cmp ecx, eax
    jg .t3
    sub eax, ecx
    mov V_IRSV, ecx
    xor ecx, ecx
    cmp eax, 8
    jl .t2
    mov ecx, 8
.t2:
    mov V_DRSV, ecx
    sub eax, ecx
.t3:
    mov V_TOTAL, eax
    mov eax, A_C
    shl eax, 3
    mov V_AF, eax
    xor eax, eax
    cmp dword A_C, 1
    setg al
    mov V_STEREO, eax
    ; soglie e inclinazione
    mov ecx, V_START
.th:
    cmp ecx, V_END
    jge .thd
    NBAND
    mov r8d, eax                ; N
    lea eax, [r8 + r8 * 2]
    push rcx
    mov ecx, A_LM
    add ecx, 3
    shl eax, cl
    pop rcx
    sar eax, 4
    mov edx, A_C
    shl edx, 3
    cmp eax, edx
    jge .th1
    mov eax, edx
.th1:
    mov TH(rcx), eax
    mov eax, A_C
    imul eax, r8d
    mov edx, V_TRIM
    sub edx, 5
    sub edx, A_LM
    imul eax, edx
    mov edx, V_END
    sub edx, ecx
    dec edx
    imul eax, edx
    push rcx
    mov ecx, A_LM
    add ecx, 3
    shl eax, cl                 ; * (1 << (LM + 3))
    mov edx, r8d
    mov ecx, A_LM
    shl edx, cl
    pop rcx
    sar eax, 6
    cmp edx, 1
    jne .th2
    mov edx, A_C
    shl edx, 3
    sub eax, edx
.th2:
    mov TO(rcx), eax
    inc ecx
    jmp .th
.thd:
    ; ricerca binaria tra i vettori di allocazione
    mov dword V_LO, 1
    mov eax, [r12 + M_NBALLOC]
    dec eax
    mov V_HI, eax
.bs:
    mov dword V_DONE, 0
    mov dword V_PSUM, 0
    mov eax, V_LO
    add eax, V_HI
    sar eax, 1
    mov V_MID, eax
    mov ecx, V_END
.bj:
    dec ecx
    cmp ecx, V_START
    jl .bjd
    mov eax, V_MID
    call .avbits                ; eax = bitsj per il vettore eax
    test eax, eax
    jle .bj1
    add eax, TO(rcx)
    jns .bj1
    xor eax, eax
.bj1:
    mov rdx, V_OFFS
    add eax, [rdx + rcx * 4]
    cmp dword V_DONE, 0
    jne .bj2
    cmp eax, TH(rcx)
    jl .bj3
.bj2:
    mov dword V_DONE, 1
    mov rdx, V_CAP
    cmp eax, [rdx + rcx * 4]
    jle .bj4
    mov eax, [rdx + rcx * 4]
.bj4:
    add V_PSUM, eax
    jmp .bj
.bj3:
    mov edx, V_AF
    cmp eax, edx
    jl .bj
    add V_PSUM, edx
    jmp .bj
.bjd:
    mov eax, V_PSUM
    mov edx, V_MID
    cmp eax, V_TOTAL
    jle .bs1
    dec edx
    mov V_HI, edx
    jmp .bs2
.bs1:
    inc edx
    mov V_LO, edx
.bs2:
    mov eax, V_LO
    cmp eax, V_HI
    jle .bs
    mov V_HI, eax
    dec eax
    mov V_LO, eax
    ; bits1, bits2
    mov ecx, V_START
.b12:
    cmp ecx, V_END
    jge .b12d
    mov eax, V_LO
    call .avbits
    mov r8d, eax                ; bits1j
    mov eax, V_HI
    cmp eax, [r12 + M_NBALLOC]
    jl .b2a
    mov rdx, V_CAP
    mov r9d, [rdx + rcx * 4]
    jmp .b2b
.b2a:
    call .avbits
    mov r9d, eax                ; bits2j
.b2b:
    test r8d, r8d
    jle .b2c
    add r8d, TO(rcx)
    jns .b2c
    xor r8d, r8d
.b2c:
    test r9d, r9d
    jle .b2d
    add r9d, TO(rcx)
    jns .b2d
    xor r9d, r9d
.b2d:
    mov rdx, V_OFFS
    mov edx, [rdx + rcx * 4]
    cmp dword V_LO, 0
    jle .b2e
    add r8d, edx
.b2e:
    add r9d, edx
    test edx, edx
    jle .b2f
    mov V_SKIPS, ecx
.b2f:
    sub r9d, r8d
    jns .b2g
    xor r9d, r9d
.b2g:
    mov B1(rcx), r8d
    mov B2(rcx), r9d
    inc ecx
    jmp .b12
.b12d:
    ; --- interp_bits2pulses: bisezione in 64 passi
    mov dword V_LO, 0
    mov dword V_HI, 64
    mov dword V_I, 0
.ib:
    mov eax, V_LO
    add eax, V_HI
    sar eax, 1
    mov V_MID, eax
    mov dword V_PSUM, 0
    mov dword V_DONE, 0
    mov ecx, V_END
.ibj:
    dec ecx
    cmp ecx, V_START
    jl .ibjd
    mov eax, V_MID
    imul eax, B2(rcx)
    sar eax, 6
    add eax, B1(rcx)
    cmp dword V_DONE, 0
    jne .ib2
    cmp eax, TH(rcx)
    jl .ib3
.ib2:
    mov dword V_DONE, 1
    mov rdx, V_CAP
    cmp eax, [rdx + rcx * 4]
    jle .ib4
    mov eax, [rdx + rcx * 4]
.ib4:
    add V_PSUM, eax
    jmp .ibj
.ib3:
    mov edx, V_AF
    cmp eax, edx
    jl .ibj
    add V_PSUM, edx
    jmp .ibj
.ibjd:
    mov eax, V_PSUM
    mov edx, V_MID
    cmp eax, V_TOTAL
    jle .ib5
    mov V_HI, edx
    jmp .ib6
.ib5:
    mov V_LO, edx
.ib6:
    inc dword V_I
    cmp dword V_I, 6
    jl .ib
    mov dword V_PSUM, 0
    mov dword V_DONE, 0
    mov ecx, V_END
.fj:
    dec ecx
    cmp ecx, V_START
    jl .fjd
    mov eax, V_LO
    imul eax, B2(rcx)
    sar eax, 6
    add eax, B1(rcx)
    cmp eax, TH(rcx)
    jge .fj1
    cmp dword V_DONE, 0
    jne .fj1
    mov edx, V_AF
    cmp eax, edx
    mov eax, 0
    cmovge eax, edx
    jmp .fj2
.fj1:
    mov dword V_DONE, 1
.fj2:
    mov rdx, V_CAP
    cmp eax, [rdx + rcx * 4]
    jle .fj3
    mov eax, [rdx + rcx * 4]
.fj3:
    mov [rbx + rcx * 4], eax
    add V_PSUM, eax
    jmp .fj
.fjd:
    ; --- bande saltate, dalla fine
    mov eax, V_END
    mov V_CB, eax
.sk:
    mov ecx, V_CB
    dec ecx                     ; j
    cmp ecx, V_SKIPS
    jg .sk1
    mov eax, V_SKIPR
    add V_TOTAL, eax
    jmp .skd
.sk1:
    mov eax, V_TOTAL
    sub eax, V_PSUM             ; left
    mov r8d, V_CB
    movsx r9d, word [r13 + r8 * 2]
    mov r10d, V_START
    movsx r10d, word [r13 + r10 * 2]
    sub r9d, r10d               ; eBands[cb] - eBands[start]
    cdq
    idiv r9d                    ; percoeff
    mov r11d, eax
    imul r9d, eax
    mov eax, V_TOTAL
    sub eax, V_PSUM
    sub eax, r9d                ; left
    movsx edx, word [r13 + rcx * 2]
    sub edx, r10d
    sub eax, edx
    jns .sk2
    xor eax, eax                ; rem
.sk2:
    movsx edx, word [r13 + r8 * 2]
    movsx r9d, word [r13 + rcx * 2]
    sub edx, r9d                ; band_width
    imul edx, r11d
    add eax, edx
    add eax, [rbx + rcx * 4]    ; band_bits
    mov V_BB, eax
    mov edx, TH(rcx)
    mov r9d, V_AF
    add r9d, 8
    cmp edx, r9d
    jge .sk3
    mov edx, r9d
.sk3:
    cmp eax, edx
    jl .sk4
    mov rdi, A_EC
    mov esi, 1
    push rcx
    push rcx
    call ec_dec_bit_logp
    pop rcx
    pop rcx
    test eax, eax
    jnz .skd
    add dword V_PSUM, 8
    sub dword V_BB, 8
.sk4:
    mov eax, [rbx + rcx * 4]
    add eax, V_IRSV
    sub V_PSUM, eax
    cmp dword V_IRSV, 0
    jle .sk5
    mov eax, ecx
    sub eax, V_START
    lea rdx, [o_log2_frac]
    movzx eax, byte [rdx + rax]
    mov V_IRSV, eax
.sk5:
    mov eax, V_IRSV
    add V_PSUM, eax
    mov eax, V_BB
    mov edx, V_AF
    cmp eax, edx
    jl .sk6
    add V_PSUM, edx
    mov [rbx + rcx * 4], edx
    jmp .sk7
.sk6:
    mov dword [rbx + rcx * 4], 0
.sk7:
    dec dword V_CB
    jmp .sk
.skd:
    ; --- intensita' e stereo doppio
    mov r14, A_INTENS
    cmp dword V_IRSV, 0
    jle .in0
    mov rdi, A_EC
    mov esi, V_CB
    inc esi
    sub esi, V_START
    call ec_dec_uint
    add eax, V_START
    mov [r14], eax
    jmp .in1
.in0:
    mov dword [r14], 0
.in1:
    mov eax, [r14]
    cmp eax, V_START
    jg .in2
    mov eax, V_DRSV
    add V_TOTAL, eax
    mov dword V_DRSV, 0
.in2:
    mov r15, A_DUAL
    cmp dword V_DRSV, 0
    jle .du0
    mov rdi, A_EC
    mov esi, 1
    call ec_dec_bit_logp
    mov [r15], eax
    jmp .du1
.du0:
    mov dword [r15], 0
.du1:
    ; --- i bit rimasti
    mov eax, V_TOTAL
    sub eax, V_PSUM
    mov r8d, V_CB
    movsx r9d, word [r13 + r8 * 2]
    mov r10d, V_START
    movsx r10d, word [r13 + r10 * 2]
    sub r9d, r10d
    cdq
    idiv r9d
    mov V_PERC, eax
    imul r9d, eax
    mov eax, V_TOTAL
    sub eax, V_PSUM
    sub eax, r9d
    mov V_LEFT, eax
    mov ecx, V_START
.r1:
    cmp ecx, V_CB
    jge .r1d
    NBAND
    imul eax, V_PERC
    add [rbx + rcx * 4], eax
    inc ecx
    jmp .r1
.r1d:
    mov ecx, V_START
.r2:
    cmp ecx, V_CB
    jge .r2d
    NBAND
    cmp eax, V_LEFT
    jle .r2a
    mov eax, V_LEFT
.r2a:
    add [rbx + rcx * 4], eax
    sub V_LEFT, eax
    inc ecx
    jmp .r2
.r2d:
    ; --- energia fine e bit dei PVQ
    mov dword V_BAL, 0
    mov r14, A_EBITS
    mov r15, A_FP
    mov ecx, V_START
.e:
    cmp ecx, V_CB
    jge .ed
    NBAND
    mov r8d, eax                ; N0
    push rcx
    mov ecx, A_LM
    shl r8d, cl                 ; N
    pop rcx
    mov eax, V_BAL
    add [rbx + rcx * 4], eax
    cmp r8d, 1
    jle .e1
    mov eax, [rbx + rcx * 4]
    mov rdx, V_CAP
    sub eax, [rdx + rcx * 4]
    jns .ea
    xor eax, eax
.ea:
    mov V_EXC, eax
    sub [rbx + rcx * 4], eax
    mov eax, A_C                ; den
    imul eax, r8d
    cmp dword A_C, 2
    jne .eb
    cmp r8d, 2
    jle .eb
    mov rdx, A_DUAL
    cmp dword [rdx], 0
    jne .eb
    mov rdx, A_INTENS
    cmp ecx, [rdx]
    jge .eb
    inc eax
.eb:
    mov V_DEN, eax
    mov rdx, [r12 + M_LOGN]
    movsx edx, word [rdx + rcx * 2]
    mov r9d, A_LM
    shl r9d, 3
    add edx, r9d
    imul edx, eax
    mov V_NCLOGN, edx
    sar edx, 1
    imul r9d, eax, 21
    sub edx, r9d                ; offset
    cmp r8d, 2
    jne .ec
    lea r9d, [rax * 8]
    sar r9d, 2
    add edx, r9d
.ec:
    mov r9d, [rbx + rcx * 4]
    add r9d, edx                ; bits + offset
    lea r10d, [rax * 8]
    add r10d, r10d              ; den * 2 << 3
    cmp r9d, r10d
    jge .ec1
    mov r10d, V_NCLOGN
    sar r10d, 2
    add edx, r10d
    jmp .ec2
.ec1:
    imul r10d, eax, 24          ; den * 3 << 3
    cmp r9d, r10d
    jge .ec2
    mov r10d, V_NCLOGN
    sar r10d, 3
    add edx, r10d
.ec2:
    mov V_OFF, edx
    mov r9d, [rbx + rcx * 4]
    add r9d, edx
    lea r10d, [rax * 4]
    add r9d, r10d               ; + (den << 2)
    lea r10d, [rax * 8]         ; den << 3
    mov eax, r9d
    cdq
    idiv r10d
    test eax, eax
    jns .ed1
    xor eax, eax
.ed1:
    mov r9d, [rbx + rcx * 4]
    sar r9d, 3
    mov edx, eax
    imul edx, A_C
    cmp edx, r9d
    jle .ed2
    mov eax, [rbx + rcx * 4]
    push rcx
    mov ecx, V_STEREO
    sar eax, cl
    pop rcx
    sar eax, 3
.ed2:
    cmp eax, 8
    jle .ed3
    mov eax, 8
.ed3:
    mov [r14 + rcx * 4], eax
    mov edx, V_DEN
    shl edx, 3
    imul edx, eax
    mov r9d, [rbx + rcx * 4]
    add r9d, V_OFF
    xor r10d, r10d
    cmp edx, r9d
    setge r10b
    mov [r15 + rcx * 4], r10d
    imul eax, A_C
    shl eax, 3
    sub [rbx + rcx * 4], eax
    jmp .ex
.e1:
    mov eax, [rbx + rcx * 4]
    mov edx, A_C
    shl edx, 3
    sub eax, edx
    jns .e1a
    xor eax, eax
.e1a:
    mov V_EXC, eax
    sub [rbx + rcx * 4], eax
    mov dword [r14 + rcx * 4], 0
    mov dword [r15 + rcx * 4], 1
.ex:
    mov eax, V_EXC
    test eax, eax
    jle .ex1
    push rcx
    mov ecx, V_STEREO
    add ecx, 3
    sar eax, cl
    pop rcx
    mov edx, 8
    sub edx, [r14 + rcx * 4]
    cmp eax, edx
    jle .exa
    mov eax, edx                ; extra_fine
.exa:
    add [r14 + rcx * 4], eax
    imul eax, A_C
    shl eax, 3                  ; extra_bits
    mov edx, V_EXC
    sub edx, V_BAL
    xor r9d, r9d
    cmp eax, edx
    setge r9b
    mov [r15 + rcx * 4], r9d
    sub V_EXC, eax
.ex1:
    mov eax, V_EXC
    mov V_BAL, eax
    inc ecx
    jmp .e
.ed:
    mov rdx, A_BAL
    mov eax, V_BAL
    mov [rdx], eax
.sb:                            ; bande saltate: tutto all'energia fine
    cmp ecx, V_END
    jge .done
    mov eax, [rbx + rcx * 4]
    push rcx
    mov ecx, V_STEREO
    sar eax, cl
    pop rcx
    sar eax, 3
    mov [r14 + rcx * 4], eax
    mov dword [rbx + rcx * 4], 0
    xor edx, edx
    cmp eax, 1
    setl dl
    mov [r15 + rcx * 4], edx
    inc ecx
    jmp .sb
.done:
    mov eax, V_CB
    add rsp, 920
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
; .avbits: eax = vettore, ecx = j -> eax = C*N*allocVectors[v*len+j] << LM >> 2 (cambia edx, r9)
.avbits:
    imul eax, V_LEN
    add eax, ecx
    mov rdx, [r12 + M_ALLOCVEC]
    movzx r9d, byte [rdx + rax]
    NBAND
    imul eax, A_C
    imul eax, r9d
    push rcx
    mov ecx, A_LM
    shl eax, cl
    pop rcx
    sar eax, 2
    ret

%endif
