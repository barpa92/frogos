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
f_one:      dd 1.0
f_eps:      dd 1e-15
spread_factor: dd 15, 10, 5
f_sqrt_half: dd 0.70710678
f_inv32k:   dd 0x38000000          ; 1/32768
f_inv256:   dd 0.00390625
f_6e4:      dd 6e-4
f_two:      dd 2.0
f_sqrt2:    dd 1.41421356
f_m0125:    dd -0.125
align 16
f_signbit:  dd 0x80000000, 0, 0, 0
exp2_table8: dd 16384, 17866, 19483, 21247, 23170, 25267, 27554, 30048
ordery_table: dd 1, 0,  3, 0, 2, 1,  7, 0, 4, 3, 6, 1, 5, 2
            dd 15, 0, 8, 7, 12, 3, 11, 4, 14, 1, 9, 6, 13, 2, 10, 5
bit_interleave: db 0, 1, 1, 1, 2, 3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3
bit_deinterleave: db 0x00, 0x03, 0x0C, 0x0F, 0x30, 0x33, 0x3C, 0x3F, 0xC0, 0xC3, 0xCC, 0xCF, 0xF0, 0xF3, 0xFC, 0xFF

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

; =============================================================================
;  Impulsi (cwrs.c) e quantizzazione vettoriale (vq.c)
; =============================================================================
global decode_pulses, alg_unquant, renormalise_vector

; decode_pulses(y, n, k, dec): il vettore di n interi con somma dei moduli k (percorso generale del C)
decode_pulses:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1032               ; u[0..k+1]
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    lea ebx, [r14 + 2]          ; len
    mov dword [rsp], 0
    mov dword [rsp + 4], 1
    mov ecx, 2
.u0:
    cmp ecx, ebx
    jae .u1
    lea eax, [rcx * 2 - 1]
    mov [rsp + rcx * 4], eax
    inc ecx
    jmp .u0
.u1:
    mov ebp, 2                  ; righe successive: unext(u+1, k+1, 1)
.un:
    cmp ebp, r13d
    jge .und
    mov eax, 1                  ; ui0
    mov ecx, 1
.unj:
    lea edx, [r14 + 1]
    cmp ecx, edx
    jae .unl
    mov edx, [rsp + rcx * 4 + 4]
    add edx, [rsp + rcx * 4]
    add edx, eax                ; ui1
    mov [rsp + rcx * 4], eax
    mov eax, edx
    inc ecx
    jmp .unj
.unl:
    mov [rsp + rcx * 4], eax
    inc ebp
    jmp .un
.und:
    mov esi, [rsp + r14 * 4]
    add esi, [rsp + r14 * 4 + 4]
    mov rdi, r15
    call ec_dec_uint
    ; cwrsi(n, k, i, y, u)
    xor ebp, ebp                ; j
.cj:
    mov ecx, [rsp + r14 * 4 + 4]    ; p = u[k+1]
    xor edx, edx
    cmp eax, ecx
    jb .c1
    mov edx, -1
    sub eax, ecx
.c1:
    mov r8d, r14d               ; yj = k
    mov ecx, [rsp + r14 * 4]
.c2:
    cmp ecx, eax
    jbe .c3
    dec r14d
    mov ecx, [rsp + r14 * 4]
    jmp .c2
.c3:
    sub eax, ecx
    sub r8d, r14d
    add r8d, edx
    xor r8d, edx
    mov [r12 + rbp * 4], r8d
    ; uprev(u, k+2, 0)
    lea r9d, [r14 + 2]
    xor ecx, ecx                ; ui0
    mov r10d, 1
.up:
    cmp r10d, r9d
    jae .upl
    mov r11d, [rsp + r10 * 4]
    sub r11d, [rsp + r10 * 4 - 4]
    sub r11d, ecx
    mov [rsp + r10 * 4 - 4], ecx
    mov ecx, r11d
    inc r10d
    jmp .up
.upl:
    mov [rsp + r10 * 4 - 4], ecx
    inc ebp
    cmp ebp, r13d
    jl .cj
    add rsp, 1032
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; exp_rot1: rdi = X, esi = len, edx = stride, xmm0 = c, xmm1 = s
exp_rot1:
    xor ecx, ecx
    mov eax, esi
    sub eax, edx                ; len - stride
.f:
    cmp ecx, eax
    jge .b0
    lea r8d, [rcx + rdx]
    movss xmm2, [rdi + rcx * 4] ; x1
    movss xmm3, [rdi + r8 * 4]  ; x2
    movaps xmm4, xmm0
    mulss xmm4, xmm3
    movaps xmm5, xmm1
    mulss xmm5, xmm2
    addss xmm4, xmm5
    movss [rdi + r8 * 4], xmm4
    mulss xmm2, xmm0
    mulss xmm3, xmm1
    subss xmm2, xmm3
    movss [rdi + rcx * 4], xmm2
    inc ecx
    jmp .f
.b0:
    mov ecx, esi
    sub ecx, edx
    sub ecx, edx
    dec ecx                     ; len - 2*stride - 1
.b:
    test ecx, ecx
    js .r
    lea r8d, [rcx + rdx]
    movss xmm2, [rdi + rcx * 4]
    movss xmm3, [rdi + r8 * 4]
    movaps xmm4, xmm0
    mulss xmm4, xmm3
    movaps xmm5, xmm1
    mulss xmm5, xmm2
    addss xmm4, xmm5
    movss [rdi + r8 * 4], xmm4
    mulss xmm2, xmm0
    mulss xmm3, xmm1
    subss xmm2, xmm3
    movss [rdi + rcx * 4], xmm2
    dec ecx
    jmp .b
.r:
    ret

; exp_rotation(X, len, dir, stride, K, spread) - qui solo dir < 0 (decodifica)
; rdi = X, esi = len, edx = stride, ecx = K, r8d = spread
exp_rotation_dec:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    lea eax, [rcx * 2]
    cmp eax, esi
    jge .r
    test r8d, r8d
    jz .r
    mov r12, rdi
    mov r13d, esi               ; len
    mov r14d, edx               ; stride
    lea rax, [spread_factor]
    mov eax, [rax + r8 * 4 - 4]
    imul eax, ecx
    add eax, esi
    cvtsi2ss xmm1, eax
    cvtsi2ss xmm0, esi
    divss xmm0, xmm1            ; gain
    mulss xmm0, xmm0
    mulss xmm0, [f_half]        ; theta
    movss [rsp + 8], xmm0
    call frog_cos_norm
    movss [rsp], xmm0           ; c
    movss xmm0, [f_one]
    subss xmm0, [rsp + 8]
    call frog_cos_norm
    movss [rsp + 4], xmm0       ; s
    xor r15d, r15d              ; stride2
    lea eax, [r14 * 8]
    cmp r13d, eax
    jl .s2d
    mov r15d, 1
.s2:
    mov eax, r15d
    imul eax, r15d
    add eax, r15d
    imul eax, r14d
    mov edx, r14d
    sar edx, 2
    add eax, edx
    cmp eax, r13d
    jge .s2d
    inc r15d
    jmp .s2
.s2d:
    mov eax, r13d
    cdq
    idiv r14d
    mov r13d, eax               ; len /= stride
    xor ebx, ebx
.l:
    cmp ebx, r14d
    jge .r
    mov eax, ebx
    imul eax, r13d
    lea rbp, [r12 + rax * 4]
    test r15d, r15d
    jz .l1
    mov rdi, rbp
    mov esi, r13d
    mov edx, r15d
    movss xmm0, [rsp + 4]
    movss xmm1, [rsp]
    call exp_rot1
.l1:
    mov rdi, rbp
    mov esi, r13d
    mov edx, 1
    movss xmm0, [rsp]
    movss xmm1, [rsp + 4]
    call exp_rot1
    inc ebx
    jmp .l
.r:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; alg_unquant(X, N, K, spread, B, dec, gain) -> eax = maschera dei blocchi non vuoti
alg_unquant:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1048               ; iy[N], [rsp+1024] guadagno
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    mov ebx, r8d
    movss [rsp + 1024], xmm0
    mov rdi, rsp
    mov esi, r13d
    mov edx, r14d
    mov rcx, r9
    call decode_pulses
    xorps xmm1, xmm1            ; Ryy
    xor ecx, ecx
.ry:
    cvtsi2ss xmm2, dword [rsp + rcx * 4]
    mulss xmm2, xmm2
    addss xmm1, xmm2
    inc ecx
    cmp ecx, r13d
    jl .ry
    sqrtss xmm1, xmm1
    movss xmm0, [f_one]
    divss xmm0, xmm1
    mulss xmm0, [rsp + 1024]    ; g
    xor ecx, ecx
.nr:
    cvtsi2ss xmm2, dword [rsp + rcx * 4]
    movaps xmm3, xmm0
    mulss xmm3, xmm2
    movss [r12 + rcx * 4], xmm3
    inc ecx
    cmp ecx, r13d
    jl .nr
    mov rdi, r12
    mov esi, r13d
    mov edx, ebx
    mov ecx, r14d
    mov r8d, r15d
    call exp_rotation_dec
    mov eax, 1                  ; maschera
    cmp ebx, 1
    jle .r
    mov eax, r13d
    cdq
    idiv ebx
    mov r8d, eax                ; N0
    xor eax, eax
    xor ecx, ecx                ; i
.mi:
    mov edx, ecx
    imul edx, r8d
    xor r9d, r9d
.mj:
    lea r10d, [rdx + r9]
    cmp dword [rsp + r10 * 4], 0
    je .mn
    bts eax, ecx
.mn:
    inc r9d
    cmp r9d, r8d
    jl .mj
    inc ecx
    cmp ecx, ebx
    jl .mi
.r:
    add rsp, 1048
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; renormalise_vector(X, N, gain)
renormalise_vector:
    movss xmm1, [f_eps]
    xor ecx, ecx
.e:
    cmp ecx, esi
    jge .g
    movss xmm2, [rdi + rcx * 4]
    mulss xmm2, xmm2
    addss xmm1, xmm2
    inc ecx
    jmp .e
.g:
    sqrtss xmm1, xmm1
    movss xmm2, [f_one]
    divss xmm2, xmm1
    mulss xmm2, xmm0            ; g
    xor ecx, ecx
.s:
    cmp ecx, esi
    jge .r
    movss xmm3, [rdi + rcx * 4]
    mulss xmm3, xmm2
    movss [rdi + rcx * 4], xmm3
    inc ecx
    jmp .s
.r:
    ret

; =============================================================================
;  Bande (bands.c): quant_all_bands per la decodifica, anti_collapse, denormalise_bands
; =============================================================================
global quant_all_bands, anti_collapse, denormalise_bands, haar1

section .bss
alignb 8
; costanti per tutta la ricorsione di qband
g_m:        resq 1
g_ec:       resq 1
g_scratch:  resq 1
g_seedp:    resq 1
g_band:     resd 1
g_spread:   resd 1
g_intens:   resd 1
g_tf:       resd 1
g_rem:      resd 1              ; remaining_bits
; parametri della prossima chiamata di qband (copiati all'ingresso)
qa_X:       resq 1
qa_Y:       resq 1
qa_low:     resq 1
qa_lowout:  resq 1
qa_N:       resd 1
qa_b:       resd 1
qa_B:       resd 1
qa_LM:      resd 1
qa_level:   resd 1
qa_fill:    resd 1
qa_gain:    resd 1
section .text

; FRAC_MUL16: %1 = %1 * %2 in Q15 con arrotondamento, argomenti troncati a 16 bit (usa edx)
%macro FMUL16 2
    shl %1, 16
    sar %1, 16
    movsx edx, %2
    imul %1, edx
    add %1, 16384
    sar %1, 15
%endmacro

; bitexact_cos: eax = x -> eax
bitexact_cos:
    push rbx
    movsx eax, ax
    imul eax, eax
    add eax, 4096
    sar eax, 13
    movsx ebx, ax               ; x2
    mov ecx, -626
    FMUL16 ecx, bx              ; FRAC_MUL16(-626, x2)
    add ecx, 8277
    mov eax, ebx
    FMUL16 eax, cx              ; FRAC_MUL16(x2, 8277 + ...)
    add eax, -7651
    mov ecx, ebx
    FMUL16 ecx, ax              ; FRAC_MUL16(x2, -7651 + ...)
    mov eax, 32767
    sub eax, ebx
    add eax, ecx
    movsx eax, ax
    inc eax
    movsx eax, ax
    pop rbx
    ret

; bitexact_log2tan: eax = isin, ecx = icos -> eax
bitexact_log2tan:
    push rbx
    push r12
    push r13
    bsr r8d, ecx
    inc r8d                     ; lc
    bsr r9d, eax
    inc r9d                     ; ls
    mov r12d, eax
    mov r13d, ecx
    mov ecx, 15
    sub ecx, r9d
    shl r12d, cl                ; isin
    mov ecx, 15
    sub ecx, r8d
    shl r13d, cl                ; icos
    mov ebx, r9d
    sub ebx, r8d
    shl ebx, 11
    mov eax, r12d
    mov ecx, -2597
    FMUL16 eax, cx
    add eax, 7932
    mov ecx, r12d
    FMUL16 ecx, ax
    add ebx, ecx
    mov eax, r13d
    mov ecx, -2597
    FMUL16 eax, cx
    add eax, 7932
    mov ecx, r13d
    FMUL16 ecx, ax
    sub ebx, ecx
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret

; isqrt: eax -> eax = parte intera della radice
isqrt:
    cvtsi2sd xmm0, rax
    sqrtsd xmm0, xmm0
    cvttsd2si eax, xmm0
    ret

; haar1(X, N0, stride)
haar1:
    sar esi, 1
    xor ecx, ecx                ; i
.i:
    cmp ecx, edx
    jge .r
    xor r8d, r8d                ; j
.j:
    cmp r8d, esi
    jge .in
    lea eax, [r8 * 2]
    imul eax, edx
    add eax, ecx                ; stride*2j + i
    lea r9d, [rax + rdx]        ; stride*(2j+1) + i
    movss xmm0, [rdi + rax * 4]
    mulss xmm0, [f_sqrt_half]
    movss xmm1, [rdi + r9 * 4]
    mulss xmm1, [f_sqrt_half]
    movaps xmm2, xmm0
    addss xmm2, xmm1
    subss xmm0, xmm1
    movss [rdi + rax * 4], xmm2
    movss [rdi + r9 * 4], xmm0
    inc r8d
    jmp .j
.in:
    inc ecx
    jmp .i
.r:
    ret

; hadamard_order: rdi = X, esi = N0, edx = stride, ecx = hadamard, r8d = 0 deinterleave / 1 interleave
hadamard_order:
    push rbx
    push r12
    sub rsp, 1032
    mov r12d, esi
    imul r12d, edx              ; N
    xor r9d, r9d                ; i
.i:
    cmp r9d, edx
    jge .cp
    mov r10d, r9d               ; riga di destinazione: ordery[i] o i
    test ecx, ecx
    jz .o
    lea rax, [ordery_table]
    lea r11d, [rdx + r9 - 2]
    mov r10d, [rax + r11 * 4]
.o:
    xor r11d, r11d              ; j
.j:
    cmp r11d, esi
    jge .in
    mov eax, r10d
    imul eax, esi
    add eax, r11d               ; ordery[i]*N0 + j
    mov ebx, r11d
    imul ebx, edx
    add ebx, r9d                ; j*stride + i
    test r8d, r8d
    jnz .il
    movss xmm0, [rdi + rbx * 4]
    movss [rsp + rax * 4], xmm0
    jmp .jn
.il:
    movss xmm0, [rdi + rax * 4]
    movss [rsp + rbx * 4], xmm0
.jn:
    inc r11d
    jmp .j
.in:
    inc r9d
    jmp .i
.cp:
    xor eax, eax
.c:
    cmp eax, r12d
    jge .r
    movss xmm0, [rsp + rax * 4]
    movss [rdi + rax * 4], xmm0
    inc eax
    jmp .c
.r:
    add rsp, 1032
    pop r12
    pop rbx
    ret

; cache_of: esi = LM (gia' +1) -> rax = cache dei bit della banda g_band
cache_of:
    mov r8, [g_m]
    mov eax, esi
    imul eax, [r8 + M_NBEBANDS]
    add eax, [g_band]
    mov rdx, [r8 + M_CACHE + PC_INDEX]
    movsx rax, word [rdx + rax * 2]
    add rax, [r8 + M_CACHE + PC_BITS]
    ret

; bits2pulses: esi = LM, edx = bit -> eax
bits2pulses:
    push rdx
    inc esi
    call cache_of
    pop rdx
    dec edx                     ; bits--
    xor r8d, r8d                ; lo
    movzx r9d, byte [rax]       ; hi
    mov ecx, 6
.l:
    lea r10d, [r8 + r9 + 1]
    shr r10d, 1
    movzx r11d, byte [rax + r10]
    cmp r11d, edx
    jl .lo
    mov r9d, r10d
    jmp .n
.lo:
    mov r8d, r10d
.n:
    dec ecx
    jnz .l
    mov ecx, -1
    test r8d, r8d
    jz .c
    movzx ecx, byte [rax + r8]
.c:
    mov r10d, edx
    sub r10d, ecx               ; bits - cache[lo]
    movzx r11d, byte [rax + r9]
    sub r11d, edx               ; cache[hi] - bits
    mov eax, r8d
    cmp r10d, r11d
    jle .r
    mov eax, r9d
.r:
    ret

; pulses2bits: esi = LM, edx = impulsi -> eax
pulses2bits:
    xor eax, eax
    test edx, edx
    jz .r
    push rdx
    inc esi
    call cache_of
    pop rdx
    movzx eax, byte [rax + rdx]
    inc eax
.r:
    ret

; compute_qn: edi = N, esi = b, edx = offset, ecx = pulse_cap, r8d = stereo -> eax
compute_qn:
    lea r9d, [rdi * 2 - 1]      ; N2
    test r8d, r8d
    jz .a
    cmp edi, 2
    jne .a
    dec r9d
.a:
    mov r10d, esi
    sub r10d, ecx
    sub r10d, 32                ; b - pulse_cap - (4 << 3)
    mov eax, r9d
    imul eax, edx
    add eax, esi
    cdq
    idiv r9d
    cmp eax, r10d
    jle .b
    mov eax, r10d
.b:
    cmp eax, 64
    jle .c
    mov eax, 64
.c:
    cmp eax, 4
    jge .d
    mov eax, 1
    ret
.d:
    mov ecx, eax
    and eax, 7
    lea rdx, [exp2_table8]
    mov eax, [rdx + rax * 4]
    sar ecx, 3
    neg ecx
    add ecx, 14
    sar eax, cl
    inc eax
    sar eax, 1
    shl eax, 1
    ret

; stereo_merge: rdi = X, rsi = Y, xmm0 = mid, edx = N
stereo_merge:
    xorps xmm1, xmm1            ; xp
    xorps xmm2, xmm2            ; side
    xor ecx, ecx
.s:
    cmp ecx, edx
    jge .s1
    movss xmm3, [rdi + rcx * 4]
    mulss xmm3, [rsi + rcx * 4]
    addss xmm1, xmm3
    movss xmm3, [rsi + rcx * 4]
    mulss xmm3, xmm3
    addss xmm2, xmm3
    inc ecx
    jmp .s
.s1:
    mulss xmm1, xmm0            ; xp = mid * xp
    addss xmm1, xmm1            ; 2 * xp
    movaps xmm3, xmm0
    mulss xmm3, xmm0
    addss xmm3, xmm2            ; mid2*mid2 + side
    movaps xmm4, xmm3
    subss xmm4, xmm1            ; El
    addss xmm3, xmm1            ; Er
    movss xmm5, [f_6e4]
    comiss xmm3, xmm5
    jb .copy
    comiss xmm4, xmm5
    jb .copy
    sqrtss xmm4, xmm4
    movss xmm1, [f_one]
    divss xmm1, xmm4            ; lgain
    sqrtss xmm3, xmm3
    movss xmm2, [f_one]
    divss xmm2, xmm3            ; rgain
    xor ecx, ecx
.m:
    cmp ecx, edx
    jge .r
    movss xmm3, [rdi + rcx * 4]
    mulss xmm3, xmm0            ; l
    movss xmm4, [rsi + rcx * 4] ; r
    movaps xmm5, xmm3
    subss xmm5, xmm4
    mulss xmm5, xmm1
    movss [rdi + rcx * 4], xmm5
    addss xmm3, xmm4
    mulss xmm3, xmm2
    movss [rsi + rcx * 4], xmm3
    inc ecx
    jmp .m
.copy:
    xor ecx, ecx
.c:
    cmp ecx, edx
    jge .r
    movss xmm3, [rdi + rcx * 4]
    movss [rsi + rcx * 4], xmm3
    inc ecx
    jmp .c
.r:
    ret

; ---------------------------------------------------------------------------------
; qband: quant_band del C, solo decodifica. Parametri in qa_*, -> eax = maschera
%define F_X         [rbp - 48]
%define F_Y         [rbp - 56]
%define F_LOW       [rbp - 64]
%define F_LOWOUT    [rbp - 72]
%define F_N         [rbp - 76]
%define F_b         [rbp - 80]
%define F_B         [rbp - 84]
%define F_LM        [rbp - 88]
%define F_LEVEL     [rbp - 92]
%define F_FILL      [rbp - 96]
%define F_GAIN      [rbp - 100]
%define F_N0        [rbp - 104]
%define F_NB        [rbp - 108]
%define F_NB0       [rbp - 112]
%define F_B0        [rbp - 116]
%define F_TD        [rbp - 120]
%define F_REC       [rbp - 124]
%define F_INV       [rbp - 128]
%define F_MID       [rbp - 132]
%define F_SIDE      [rbp - 136]
%define F_LONG      [rbp - 140]
%define F_CM        [rbp - 144]
%define F_STEREO    [rbp - 148]
%define F_SPLIT     [rbp - 152]
%define F_ITHETA    [rbp - 156]
%define F_QN        [rbp - 160]
%define F_MBITS     [rbp - 164]
%define F_SBITS     [rbp - 168]
%define F_DELTA     [rbp - 172]
%define F_QALLOC    [rbp - 176]
%define F_OFFSET    [rbp - 180]
%define F_OFILL     [rbp - 184]
%define F_TELL      [rbp - 188]
%define F_REBAL     [rbp - 192]
%define F_NLOW2     [rbp - 200]
%define F_NLOWOUT1  [rbp - 208]
%define F_NLEVEL    [rbp - 212]
%define F_SIGN      [rbp - 216]
%define F_Q         [rbp - 220]
%define F_CURR      [rbp - 224]
%define F_X2        [rbp - 232]
%define F_Y2        [rbp - 240]
%define F_PCAP      [rbp - 244]
%define F_TF        [rbp - 248]
%define F_FT        [rbp - 252]

; QCALL X, Y, N, b, low, lowout, level, gainmem/reg?, fill: chiamata ricorsiva (valori gia' in registri/memoria)
qband:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 216
    mov rax, [qa_X]
    mov F_X, rax
    mov rax, [qa_Y]
    mov F_Y, rax
    mov rax, [qa_low]
    mov F_LOW, rax
    mov rax, [qa_lowout]
    mov F_LOWOUT, rax
    mov eax, [qa_N]
    mov F_N, eax
    mov F_N0, eax
    mov eax, [qa_b]
    mov F_b, eax
    mov eax, [qa_B]
    mov F_B, eax
    mov F_B0, eax
    mov eax, [qa_LM]
    mov F_LM, eax
    mov eax, [qa_level]
    mov F_LEVEL, eax
    mov eax, [qa_fill]
    mov F_FILL, eax
    mov eax, [qa_gain]
    mov F_GAIN, eax
    mov eax, [g_tf]
    mov F_TF, eax
    xor eax, eax
    mov F_TD, eax
    mov F_REC, eax
    mov F_INV, eax
    mov F_MID, eax
    mov F_SIDE, eax
    mov F_CM, eax
    mov F_ITHETA, eax
    xor eax, eax
    cmp dword F_B0, 1
    sete al
    mov F_LONG, eax
    mov eax, F_N
    cdq
    idiv dword F_B
    mov F_NB, eax
    mov F_NB0, eax
    xor eax, eax
    cmp qword F_Y, 0
    setne al
    mov F_STEREO, eax
    mov F_SPLIT, eax
    ; --- un solo campione
    cmp dword F_N, 1
    jne .n1
    mov r12, F_X
    xor r13d, r13d              ; c
.one:
    xor eax, eax
    cmp dword [g_rem], 8
    jl .one1
    mov rdi, [g_ec]
    mov esi, 1
    call ec_dec_bits
    sub dword [g_rem], 8
    sub dword F_b, 8
.one1:
    mov ecx, 0x3f800000         ; 1.0
    test eax, eax
    jz .one2
    mov ecx, 0xbf800000         ; -1.0
.one2:
    mov [r12], ecx
    mov r12, F_Y
    inc r13d
    cmp r13d, F_STEREO
    jle .one
    mov rax, F_LOWOUT
    test rax, rax
    jz .one3
    mov rcx, F_X
    mov ecx, [rcx]
    mov [rax], ecx
.one3:
    mov eax, 1
    jmp .ret
.n1:
    ; --- livello 0, mono: ricombinazione e divisione nel tempo
    cmp dword F_STEREO, 0
    jne .sp0
    cmp dword F_LEVEL, 0
    jne .sp0
    mov eax, F_TF
    test eax, eax
    jle .r0
    mov F_REC, eax
.r0:
    cmp qword F_LOW, 0
    je .r2
    cmp dword F_REC, 0
    jne .r1
    cmp dword F_B0, 1
    jg .r1
    test dword F_NB, 1
    jnz .r2
    cmp dword F_TF, 0
    jge .r2
.r1:
    mov rsi, F_LOW              ; copia di lowband nello spazio di lavoro
    mov rdi, [g_scratch]
    mov ecx, F_N
    rep movsd
    mov rax, [g_scratch]
    mov F_LOW, rax
.r2:
    xor r12d, r12d              ; k
.r3:
    cmp r12d, F_REC
    jge .r4
    mov rdi, F_LOW
    test rdi, rdi
    jz .r3a
    mov esi, F_N
    mov ecx, r12d
    sar esi, cl
    mov edx, 1
    shl edx, cl
    call haar1
.r3a:
    mov eax, F_FILL
    mov ecx, eax
    and eax, 15
    shr ecx, 4
    lea rdx, [bit_interleave]
    movzx eax, byte [rdx + rax]
    movzx ecx, byte [rdx + rcx]
    shl ecx, 2
    or eax, ecx
    mov F_FILL, eax
    inc r12d
    jmp .r3
.r4:
    mov ecx, F_REC
    sar dword F_B, cl
    shl dword F_NB, cl
.r5:
    test dword F_NB, 1
    jnz .r6
    cmp dword F_TF, 0
    jge .r6
    mov rdi, F_LOW
    test rdi, rdi
    jz .r5a
    mov esi, F_NB
    mov edx, F_B
    call haar1
.r5a:
    mov eax, F_FILL
    mov ecx, F_B
    shl eax, cl
    or F_FILL, eax
    shl dword F_B, 1
    sar dword F_NB, 1
    inc dword F_TD
    inc dword F_TF
    jmp .r5
.r6:
    mov eax, F_B
    mov F_B0, eax
    mov eax, F_NB
    mov F_NB0, eax
    cmp dword F_B0, 1
    jle .sp0
    mov rdi, F_LOW
    test rdi, rdi
    jz .sp0
    mov esi, F_NB
    mov ecx, F_REC
    sar esi, cl
    mov edx, F_B0
    shl edx, cl
    mov ecx, F_LONG
    xor r8d, r8d
    call hadamard_order
.sp0:
    ; --- divisione della banda in due?
    cmp dword F_STEREO, 0
    jne .spl
    cmp dword F_LM, -1
    je .spl
    cmp dword F_N, 2
    jle .spl
    mov esi, F_LM
    inc esi
    call cache_of
    movzx ecx, byte [rax]
    movzx ecx, byte [rax + rcx]
    add ecx, 12
    cmp F_b, ecx
    jle .spl
    sar dword F_N, 1
    mov eax, F_N
    mov rcx, F_X
    lea rcx, [rcx + rax * 4]
    mov F_Y, rcx
    mov dword F_SPLIT, 1
    dec dword F_LM
    cmp dword F_B, 1
    jne .sp1
    mov eax, F_FILL
    mov ecx, eax
    and eax, 1
    shl ecx, 1
    or eax, ecx
    mov F_FILL, eax
.sp1:
    mov eax, F_B
    inc eax
    sar eax, 1
    mov F_B, eax
.spl:
    cmp dword F_SPLIT, 0
    je .nosplit
    ; --- angolo theta
    mov r8, [g_m]
    mov rax, [r8 + M_LOGN]
    mov ecx, [g_band]
    movsx eax, word [rax + rcx * 2]
    mov ecx, F_LM
    shl ecx, 3
    add eax, ecx
    mov F_PCAP, eax
    sar eax, 1
    mov ecx, 4
    cmp dword F_STEREO, 0
    je .of
    cmp dword F_N, 2
    jne .of
    mov ecx, 16
.of:
    sub eax, ecx
    mov F_OFFSET, eax
    mov edi, F_N
    mov esi, F_b
    mov edx, eax
    mov ecx, F_PCAP
    mov r8d, F_STEREO
    call compute_qn
    mov F_QN, eax
    cmp dword F_STEREO, 0
    je .qn1
    mov ecx, [g_band]
    cmp ecx, [g_intens]
    jl .qn1
    mov dword F_QN, 1
.qn1:
    mov rdi, [g_ec]
    call ec_tell_frac
    mov F_TELL, eax
    cmp dword F_QN, 1
    je .qn_one
    cmp dword F_STEREO, 0
    je .tri0
    cmp dword F_N, 2
    jle .tri0
    ; gradino (stereo, N > 2): p0 = 3
    mov eax, F_QN
    sar eax, 1
    mov r12d, eax               ; x0
    lea eax, [rax * 4 + 3]      ; 3*(x0+1) + x0
    mov F_FT, eax
    mov rdi, [g_ec]
    mov esi, eax
    call ec_decode
    lea ecx, [r12 * 2 + r12 + 3]    ; (x0+1)*3
    cmp eax, ecx
    jge .st1
    xor edx, edx
    mov r8d, 3
    div r8d
    jmp .st2
.st1:
    sub eax, ecx
    lea eax, [rax + r12 + 1]
.st2:
    mov F_ITHETA, eax
    lea r9d, [r12 * 2 + r12 + 3]    ; (x0+1)*p0
    cmp eax, r12d
    jg .st3
    lea esi, [rax * 2 + rax]
    lea edx, [rsi + 3]
    jmp .st4
.st3:
    lea esi, [rax - 1]
    sub esi, r12d
    add esi, r9d
    mov edx, eax
    sub edx, r12d
    add edx, r9d
.st4:
    mov rdi, [g_ec]
    mov ecx, F_FT
    call ec_dec_update
    jmp .th
.tri0:
    cmp dword F_B0, 1
    jg .uni
    cmp dword F_STEREO, 0
    jne .uni
    ; triangolare
    mov eax, F_QN
    sar eax, 1
    inc eax
    imul eax, eax
    mov F_FT, eax
    mov rdi, [g_ec]
    mov esi, eax
    call ec_decode
    mov r12d, eax               ; fm
    mov ecx, F_QN
    sar ecx, 1
    lea edx, [rcx + 1]
    imul ecx, edx
    sar ecx, 1
    cmp r12d, ecx
    jge .tr2
    lea eax, [r12 * 8 + 1]
    call isqrt
    dec eax
    sar eax, 1
    mov F_ITHETA, eax
    lea edx, [rax + 1]          ; fs
    imul eax, edx
    sar eax, 1                  ; fl
    mov esi, eax
    add edx, eax
    jmp .tr3
.tr2:
    mov eax, F_FT
    sub eax, r12d
    dec eax
    lea eax, [rax * 8 + 1]
    call isqrt
    mov ecx, F_QN
    inc ecx
    add ecx, ecx
    sub ecx, eax
    sar ecx, 1
    mov F_ITHETA, ecx
    mov edx, F_QN
    inc edx
    sub edx, ecx                ; fs = qn+1-itheta
    mov eax, F_QN
    add eax, 2
    sub eax, ecx
    imul eax, edx
    sar eax, 1
    mov esi, F_FT
    sub esi, eax                ; fl
    add edx, esi
.tr3:
    mov rdi, [g_ec]
    mov ecx, F_FT
    call ec_dec_update
    jmp .th
.uni:
    mov rdi, [g_ec]
    mov esi, F_QN
    inc esi
    call ec_dec_uint
    mov F_ITHETA, eax
.th:
    mov eax, F_ITHETA
    shl eax, 14
    cdq
    idiv dword F_QN
    mov F_ITHETA, eax
    jmp .qa
.qn_one:
    cmp dword F_STEREO, 0
    je .qa
    mov dword F_INV, 0
    cmp dword F_b, 16
    jle .qo1
    cmp dword [g_rem], 16
    jle .qo1
    mov rdi, [g_ec]
    mov esi, 2
    call ec_dec_bit_logp
    mov F_INV, eax
.qo1:
    mov dword F_ITHETA, 0
.qa:
    mov rdi, [g_ec]
    call ec_tell_frac
    sub eax, F_TELL
    mov F_QALLOC, eax
    sub F_b, eax
    mov eax, F_FILL
    mov F_OFILL, eax
    mov eax, F_ITHETA
    test eax, eax
    jnz .t1
    mov r12d, 32767             ; imid
    xor r13d, r13d              ; iside
    mov ecx, F_B
    mov eax, 1
    shl eax, cl
    dec eax
    and F_FILL, eax
    mov dword F_DELTA, -16384
    jmp .t3
.t1:
    cmp eax, 16384
    jne .t2
    xor r12d, r12d
    mov r13d, 32767
    mov ecx, F_B
    mov eax, 1
    shl eax, cl
    dec eax
    shl eax, cl
    and F_FILL, eax
    mov dword F_DELTA, 16384
    jmp .t3
.t2:
    call bitexact_cos
    mov r12d, eax
    mov eax, 16384
    sub eax, F_ITHETA
    call bitexact_cos
    mov r13d, eax
    mov ecx, r12d
    call bitexact_log2tan       ; (iside, imid)
    mov ecx, F_N
    dec ecx
    shl ecx, 7
    FMUL16 ecx, ax
    mov F_DELTA, ecx
.t3:
    cvtsi2ss xmm0, r12d
    mulss xmm0, [f_inv32k]
    movss F_MID, xmm0
    cvtsi2ss xmm0, r13d
    mulss xmm0, [f_inv32k]
    movss F_SIDE, xmm0
    cmp dword F_N, 2
    jne .normal
    cmp dword F_STEREO, 0
    je .normal
    ; --- caso speciale N = 2 stereo
    mov eax, F_b
    xor ecx, ecx
    mov edx, F_ITHETA
    test edx, edx
    jz .n2a
    cmp edx, 16384
    je .n2a
    mov ecx, 8
.n2a:
    mov F_SBITS, ecx
    sub eax, ecx
    mov F_MBITS, eax
    mov eax, F_QALLOC
    add eax, ecx
    sub [g_rem], eax
    mov rax, F_X
    mov rcx, F_Y
    cmp dword F_ITHETA, 8192
    jle .n2b
    xchg rax, rcx
.n2b:
    mov F_X2, rax
    mov F_Y2, rcx
    xor eax, eax
    cmp dword F_SBITS, 0
    je .n2c
    mov rdi, [g_ec]
    mov esi, 1
    call ec_dec_bits
.n2c:
    add eax, eax
    neg eax
    inc eax
    mov F_SIGN, eax             ; 1 - 2*sign
    mov rax, F_X2
    mov [qa_X], rax
    mov qword [qa_Y], 0
    mov eax, F_N
    mov [qa_N], eax
    mov eax, F_MBITS
    mov [qa_b], eax
    mov eax, F_B
    mov [qa_B], eax
    mov rax, F_LOW
    mov [qa_low], rax
    mov eax, F_LM
    mov [qa_LM], eax
    mov rax, F_LOWOUT
    mov [qa_lowout], rax
    mov eax, F_LEVEL
    mov [qa_level], eax
    mov eax, F_GAIN
    mov [qa_gain], eax
    mov eax, F_OFILL
    mov [qa_fill], eax
    call qband
    mov F_CM, eax
    mov rax, F_X2
    mov rcx, F_Y2
    mov edx, F_SIGN
    neg edx
    cvtsi2ss xmm0, edx
    mulss xmm0, [rax + 4]
    movss [rcx], xmm0           ; y2[0] = -sign*x2[1]
    cvtsi2ss xmm0, dword F_SIGN
    mulss xmm0, [rax]
    movss [rcx + 4], xmm0       ; y2[1] = sign*x2[0]
    mov rax, F_X
    mov rcx, F_Y
    movss xmm2, F_MID
    movss xmm3, F_SIDE
%assign k 0
%rep 2
    movss xmm0, [rax + k]
    mulss xmm0, xmm2
    movss xmm1, [rcx + k]
    mulss xmm1, xmm3
    movaps xmm4, xmm0
    subss xmm4, xmm1
    movss [rax + k], xmm4
    addss xmm0, xmm1
    movss [rcx + k], xmm0
%assign k k + 4
%endrep
    jmp .resynth
.normal:
    mov qword F_NLOW2, 0
    mov qword F_NLOWOUT1, 0
    mov dword F_NLEVEL, 0
    cmp dword F_B0, 1
    jle .nm1
    cmp dword F_STEREO, 0
    jne .nm1
    test dword F_ITHETA, 0x3fff
    jz .nm1
    cmp dword F_ITHETA, 8192
    jle .nm0
    mov eax, F_DELTA
    mov ecx, 4
    sub ecx, F_LM
    sar eax, cl
    sub F_DELTA, eax
    jmp .nm1
.nm0:
    mov eax, F_N
    shl eax, 3
    mov ecx, 5
    sub ecx, F_LM
    sar eax, cl
    add eax, F_DELTA
    test eax, eax
    jle .nm0a
    xor eax, eax
.nm0a:
    mov F_DELTA, eax
.nm1:
    mov eax, F_b
    sub eax, F_DELTA
    cdq
    mov ecx, 2
    idiv ecx
    cmp eax, F_b
    jle .nm2
    mov eax, F_b
.nm2:
    test eax, eax
    jns .nm3
    xor eax, eax
.nm3:
    mov F_MBITS, eax
    mov ecx, F_b
    sub ecx, eax
    mov F_SBITS, ecx
    mov eax, F_QALLOC
    sub [g_rem], eax
    cmp qword F_LOW, 0
    je .nm4
    cmp dword F_STEREO, 0
    jne .nm4
    mov eax, F_N
    mov rcx, F_LOW
    lea rcx, [rcx + rax * 4]
    mov F_NLOW2, rcx
.nm4:
    cmp dword F_STEREO, 0
    je .nm5
    mov rax, F_LOWOUT
    mov F_NLOWOUT1, rax
    jmp .nm6
.nm5:
    mov eax, F_LEVEL
    inc eax
    mov F_NLEVEL, eax
.nm6:
    mov eax, [g_rem]
    mov F_REBAL, eax
    mov eax, F_MBITS
    cmp eax, F_SBITS
    jl .side_first
    call .q_mid
    mov F_CM, eax
    mov eax, F_REBAL
    sub eax, [g_rem]
    neg eax
    add eax, F_MBITS
    cmp eax, 24
    jle .nm7
    cmp dword F_ITHETA, 0
    je .nm7
    sub eax, 24
    add F_SBITS, eax
.nm7:
    call .q_side
    or F_CM, eax
    jmp .resynth
.side_first:
    call .q_side
    mov F_CM, eax
    mov eax, F_REBAL
    sub eax, [g_rem]
    neg eax
    add eax, F_SBITS
    cmp eax, 24
    jle .nm8
    cmp dword F_ITHETA, 16384
    je .nm8
    sub eax, 24
    add F_MBITS, eax
.nm8:
    call .q_mid
    or F_CM, eax
    jmp .resynth
.nosplit:
    ; --- nessuna divisione: impulsi
    mov esi, F_LM
    mov edx, F_b
    call bits2pulses
    mov F_Q, eax
    mov esi, F_LM
    mov edx, eax
    call pulses2bits
    mov F_CURR, eax
    sub [g_rem], eax
.ns1:
    cmp dword [g_rem], 0
    jge .ns2
    cmp dword F_Q, 0
    jle .ns2
    mov eax, F_CURR
    add [g_rem], eax
    dec dword F_Q
    mov esi, F_LM
    mov edx, F_Q
    call pulses2bits
    mov F_CURR, eax
    sub [g_rem], eax
    jmp .ns1
.ns2:
    mov eax, F_Q
    test eax, eax
    jz .nopulse
    cmp eax, 8                  ; get_pulses
    jl .gp
    mov ecx, eax
    and eax, 7
    add eax, 8
    sar ecx, 3
    dec ecx
    shl eax, cl
.gp:
    mov rdi, F_X
    mov esi, F_N
    mov edx, eax
    mov ecx, [g_spread]
    mov r8d, F_B
    mov r9, [g_ec]
    movss xmm0, F_GAIN
    call alg_unquant
    mov F_CM, eax
    jmp .resynth
.nopulse:
    mov ecx, F_B
    mov r12d, 1
    shl r12d, cl
    dec r12d                    ; cm_mask
    and F_FILL, r12d
    mov rdi, F_X
    mov ecx, F_N
    cmp dword F_FILL, 0
    jne .np1
    xor eax, eax
    rep stosd
    jmp .resynth
.np1:
    mov r13, [g_seedp]
    mov r14, F_LOW
    xor r15d, r15d
.np2:
    cmp r15d, F_N
    jge .np4
    imul eax, [r13], 1664525
    add eax, 1013904223
    mov [r13], eax
    test r14, r14
    jnz .np3
    sar eax, 20
    cvtsi2ss xmm0, eax
    movss [rdi + r15 * 4], xmm0
    inc r15d
    jmp .np2
.np3:
    movss xmm0, [f_inv256]
    test eax, 0x8000
    jnz .np3a
    xorps xmm1, xmm1
    subss xmm1, xmm0
    movaps xmm0, xmm1
.np3a:
    movss xmm1, [r14 + r15 * 4]
    addss xmm1, xmm0
    movss [rdi + r15 * 4], xmm1
    inc r15d
    jmp .np2
.np4:
    mov eax, r12d
    test r14, r14
    jz .np5
    mov eax, F_FILL
.np5:
    mov F_CM, eax
    mov esi, F_N
    movss xmm0, F_GAIN
    call renormalise_vector
.resynth:
    cmp dword F_STEREO, 0
    je .rs_mono
    cmp dword F_N, 2
    je .rs1
    mov rdi, F_X
    mov rsi, F_Y
    movss xmm0, F_MID
    mov edx, F_N
    call stereo_merge
.rs1:
    cmp dword F_INV, 0
    je .done
    mov rdi, F_Y
    xor ecx, ecx
.rs2:
    cmp ecx, F_N
    jge .done
    xor dword [rdi + rcx * 4], 0x80000000
    inc ecx
    jmp .rs2
.rs_mono:
    cmp dword F_LEVEL, 0
    jne .done
    cmp dword F_B0, 1
    jle .rs3
    mov rdi, F_X
    mov esi, F_NB
    mov ecx, F_REC
    sar esi, cl
    mov edx, F_B0
    shl edx, cl
    mov ecx, F_LONG
    mov r8d, 1
    call hadamard_order
.rs3:
    mov eax, F_NB0
    mov F_NB, eax
    mov eax, F_B0
    mov F_B, eax
    xor r12d, r12d
.rs4:
    cmp r12d, F_TD
    jge .rs5
    sar dword F_B, 1
    shl dword F_NB, 1
    mov eax, F_CM
    mov ecx, F_B
    shr eax, cl
    or F_CM, eax
    mov rdi, F_X
    mov esi, F_NB
    mov edx, F_B
    call haar1
    inc r12d
    jmp .rs4
.rs5:
    xor r12d, r12d
.rs6:
    cmp r12d, F_REC
    jge .rs7
    mov eax, F_CM
    lea rcx, [bit_deinterleave]
    movzx eax, byte [rcx + rax]
    mov F_CM, eax
    mov rdi, F_X
    mov esi, F_N0
    mov ecx, r12d
    sar esi, cl
    mov edx, 1
    shl edx, cl
    call haar1
    inc r12d
    jmp .rs6
.rs7:
    mov ecx, F_REC
    shl dword F_B, cl
    mov rax, F_LOWOUT
    test rax, rax
    jz .rs9
    cvtsi2sd xmm0, dword F_N0
    sqrtsd xmm0, xmm0
    cvtsd2ss xmm0, xmm0         ; n
    mov rcx, F_X
    xor edx, edx
.rs8:
    cmp edx, F_N0
    jge .rs9
    movss xmm1, [rcx + rdx * 4]
    mulss xmm1, xmm0
    movss [rax + rdx * 4], xmm1
    inc edx
    jmp .rs8
.rs9:
    mov ecx, F_B
    mov eax, 1
    shl eax, cl
    dec eax
    and F_CM, eax
.done:
    mov eax, F_CM
.ret:
    add rsp, 216
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
; .q_mid / .q_side: le due meta' (stesso frame: rbp e' quello di qband)
.q_mid:
    mov rax, F_X
    mov [qa_X], rax
    mov qword [qa_Y], 0
    mov eax, F_N
    mov [qa_N], eax
    mov eax, F_MBITS
    mov [qa_b], eax
    mov eax, F_B
    mov [qa_B], eax
    mov rax, F_LOW
    mov [qa_low], rax
    mov eax, F_LM
    mov [qa_LM], eax
    mov rax, F_NLOWOUT1
    mov [qa_lowout], rax
    mov eax, F_NLEVEL
    mov [qa_level], eax
    mov eax, 0x3f800000
    cmp dword F_STEREO, 0
    jne .qm1
    movss xmm0, F_GAIN
    mulss xmm0, F_MID
    movd eax, xmm0
.qm1:
    mov [qa_gain], eax
    mov eax, F_FILL
    mov [qa_fill], eax
    jmp qband
.q_side:
    mov rax, F_Y
    mov [qa_X], rax
    mov qword [qa_Y], 0
    mov eax, F_N
    mov [qa_N], eax
    mov eax, F_SBITS
    mov [qa_b], eax
    mov eax, F_B
    mov [qa_B], eax
    mov rax, F_NLOW2
    mov [qa_low], rax
    mov eax, F_LM
    mov [qa_LM], eax
    mov qword [qa_lowout], 0
    mov eax, F_NLEVEL
    mov [qa_level], eax
    movss xmm0, F_GAIN
    mulss xmm0, F_SIDE
    movss [qa_gain], xmm0
    mov eax, F_FILL
    mov ecx, F_B
    shr eax, cl
    mov [qa_fill], eax
    call qband
    mov ecx, F_B0
    sar ecx, 1
    mov edx, F_STEREO
    dec edx
    and ecx, edx
    shl eax, cl
    ret

; ---------------------------------------------------------------------------------
; quant_all_bands(encode, m, start, end, X_, Y_, collapse_masks, bandE, pulses, shortBlocks, spread,
;                 dual_stereo, intensity, tf_res, total_bits, balance, ec, LM, codedBands, seed)
%define QA_CMASK    [rbp + 16]
%define QA_PULSES   [rbp + 32]
%define QA_SHORT    [rbp + 40]
%define QA_SPREAD   [rbp + 48]
%define QA_DUAL     [rbp + 56]
%define QA_INTENS   [rbp + 64]
%define QA_TFRES    [rbp + 72]
%define QA_TOTAL    [rbp + 80]
%define QA_BAL      [rbp + 88]
%define QA_EC       [rbp + 96]
%define QA_LM       [rbp + 104]
%define QA_CB       [rbp + 112]
%define QA_SEED     [rbp + 120]
%define L_START     [rbp - 48]
%define L_END       [rbp - 52]
%define L_X         [rbp - 64]
%define L_Y         [rbp - 72]
%define L_C         [rbp - 76]
%define L_M         [rbp - 80]
%define L_B         [rbp - 84]
%define L_LOWOFF    [rbp - 88]
%define L_UPD       [rbp - 92]
%define L_I         [rbp - 96]
%define L_N         [rbp - 100]
%define L_TELL      [rbp - 104]
%define L_b         [rbp - 108]
%define L_EFF       [rbp - 112]
%define L_XCM       [rbp - 116]
%define L_YCM       [rbp - 120]
%define L_BXp       [rbp - 128]
%define L_BYp       [rbp - 136]
%define L_NORM2     [rbp - 144]
%define L_BAL       [rbp - 148]
%define L_DUAL      [rbp - 152]
NORM_OFF equ 8000               ; norm[2*8*100] sotto rbp
SCR_OFF equ 9000                ; lowband_scratch[176]

quant_all_bands:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 9016
    mov [g_m], rsi
    mov r12, rsi
    mov r13, [r12 + M_EBANDS]
    mov L_START, edx
    mov L_END, ecx
    mov L_X, r8
    mov L_Y, r9
    xor eax, eax
    test r9, r9
    setnz al
    inc eax
    mov L_C, eax
    mov rax, QA_EC
    mov [g_ec], rax
    mov rax, QA_SEED
    mov [g_seedp], rax
    lea rax, [rbp - SCR_OFF]
    mov [g_scratch], rax
    mov eax, QA_SPREAD
    mov [g_spread], eax
    mov eax, QA_INTENS
    mov [g_intens], eax
    mov eax, QA_BAL
    mov L_BAL, eax
    mov eax, QA_DUAL
    mov L_DUAL, eax
    mov ecx, QA_LM
    mov eax, 1
    shl eax, cl
    mov L_M, eax
    mov edx, 1
    cmp dword QA_SHORT, 0
    cmove eax, edx
    mov L_B, eax
    mov ecx, [r12 + M_NBEBANDS]
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M
    lea rcx, [rbp - NORM_OFF]
    lea rcx, [rcx + rax * 4]
    mov L_NORM2, rcx
    mov dword L_LOWOFF, 0
    mov dword L_UPD, 1
    mov eax, L_START
    mov L_I, eax
.band:
    mov ecx, L_I
    cmp ecx, L_END
    jge .fine
    mov [g_band], ecx
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M               ; M*eBands[i]
    mov rdx, L_X
    lea rdx, [rdx + rax * 4]
    mov L_BXp, rdx
    mov qword L_BYp, 0
    mov rdx, L_Y
    test rdx, rdx
    jz .b1
    lea rdx, [rdx + rax * 4]
    mov L_BYp, rdx
.b1:
    movsx edx, word [r13 + rcx * 2 + 2]
    imul edx, L_M
    sub edx, eax
    mov L_N, edx
    mov rdi, QA_EC
    call ec_tell_frac
    mov L_TELL, eax
    mov ecx, L_I
    cmp ecx, L_START
    je .b2
    sub L_BAL, eax
.b2:
    mov edx, QA_TOTAL
    sub edx, eax
    dec edx
    mov [g_rem], edx
    xor eax, eax                ; b
    mov ecx, L_I
    mov r8d, QA_CB
    dec r8d
    cmp ecx, r8d
    jg .b3
    mov r8d, QA_CB
    sub r8d, ecx
    cmp r8d, 3
    jle .b2a
    mov r8d, 3
.b2a:
    mov eax, L_BAL
    cdq
    idiv r8d                    ; curr_balance
    mov rdx, QA_PULSES
    add eax, [rdx + rcx * 4]
    mov edx, [g_rem]
    inc edx
    cmp eax, edx
    jle .b2b
    mov eax, edx
.b2b:
    cmp eax, 16383
    jle .b2c
    mov eax, 16383
.b2c:
    test eax, eax
    jns .b3
    xor eax, eax
.b3:
    mov L_b, eax
    ; posizione del ripiegamento
    mov ecx, L_I
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M
    sub eax, L_N
    mov edx, L_START
    movsx edx, word [r13 + rdx * 2]
    imul edx, L_M
    cmp eax, edx
    jl .b4
    cmp dword L_UPD, 0
    jne .b3a
    cmp dword L_LOWOFF, 0
    jne .b4
.b3a:
    mov L_LOWOFF, ecx
.b4:
    mov rdx, QA_TFRES
    mov eax, [rdx + rcx * 4]
    mov [g_tf], eax
    cmp ecx, [r12 + M_EFFEBANDS]
    jl .b5
    lea rax, [rbp - NORM_OFF]
    mov L_BXp, rax
    cmp qword L_Y, 0
    je .b5
    mov L_BYp, rax
.b5:
    mov dword L_EFF, -1
    cmp dword L_LOWOFF, 0
    je .b6x
    cmp dword QA_SPREAD, 3
    jne .b6
    cmp dword L_B, 1
    jg .b6
    cmp dword [g_tf], 0
    jge .b6x
.b6:
    mov ecx, L_LOWOFF
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M
    sub eax, L_N
    mov edx, L_START
    movsx edx, word [r13 + rdx * 2]
    imul edx, L_M
    cmp eax, edx
    jge .b6a
    mov eax, edx
.b6a:
    mov L_EFF, eax
    mov r8d, ecx                ; fold_start
.fs:
    dec r8d
    movsx edx, word [r13 + r8 * 2]
    imul edx, L_M
    cmp edx, eax
    jg .fs
    lea r9d, [rcx - 1]          ; fold_end
    mov r10d, eax
    add r10d, L_N
.fe:
    inc r9d
    movsx edx, word [r13 + r9 * 2]
    imul edx, L_M
    cmp edx, r10d
    jl .fe
    xor eax, eax
    xor edx, edx
    mov r11, QA_CMASK
.fi:
    mov r10d, r8d
    imul r10d, L_C
    movzx ecx, byte [r11 + r10]
    or eax, ecx
    add r10d, L_C
    dec r10d
    movzx ecx, byte [r11 + r10]
    or edx, ecx
    inc r8d
    cmp r8d, r9d
    jl .fi
    mov L_XCM, eax
    mov L_YCM, edx
    jmp .b7
.b6x:
    mov ecx, L_B
    mov eax, 1
    shl eax, cl
    dec eax
    mov L_XCM, eax
    mov L_YCM, eax
.b7:
    ; stereo doppio che diventa intensita'
    cmp dword L_DUAL, 0
    je .b8
    mov ecx, L_I
    cmp ecx, QA_INTENS
    jne .b8
    mov dword L_DUAL, 0
    mov edx, L_START
    movsx eax, word [r13 + rdx * 2]
    imul eax, L_M               ; j
    movsx edx, word [r13 + rcx * 2]
    imul edx, L_M
    lea r8, [rbp - NORM_OFF]
    mov r9, L_NORM2
.b7a:
    cmp eax, edx
    jge .b8
    movss xmm0, [r8 + rax * 4]
    addss xmm0, [r9 + rax * 4]
    mulss xmm0, [f_half]
    movss [r8 + rax * 4], xmm0
    inc eax
    jmp .b7a
.b8:
    ; la banda
    mov ecx, L_I
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M
    lea rdx, [rbp - NORM_OFF]
    lea rdx, [rdx + rax * 4]
    mov [qa_lowout], rdx        ; norm + M*eBands[i]
    mov eax, L_N
    mov [qa_N], eax
    mov eax, L_B
    mov [qa_B], eax
    mov eax, QA_LM
    mov [qa_LM], eax
    mov dword [qa_level], 0
    mov dword [qa_gain], 0x3f800000
    mov qword [qa_low], 0
    mov eax, L_EFF
    cmp eax, -1
    je .b8a
    lea rdx, [rbp - NORM_OFF]
    lea rdx, [rdx + rax * 4]
    mov [qa_low], rdx
.b8a:
    mov rax, L_BXp
    mov [qa_X], rax
    cmp dword L_DUAL, 0
    je .b9
    mov qword [qa_Y], 0
    mov eax, L_b
    sar eax, 1
    test dword L_b, 0x80000000  ; b/2 verso lo zero (b >= 0 comunque)
    mov [qa_b], eax
    mov eax, L_XCM
    mov [qa_fill], eax
    call qband
    mov L_XCM, eax
    mov rax, L_BYp
    mov [qa_X], rax
    mov qword [qa_Y], 0
    mov eax, L_N
    mov [qa_N], eax
    mov eax, L_b
    sar eax, 1
    mov [qa_b], eax
    mov eax, L_B
    mov [qa_B], eax
    mov eax, QA_LM
    mov [qa_LM], eax
    mov dword [qa_level], 0
    mov dword [qa_gain], 0x3f800000
    mov qword [qa_low], 0
    mov eax, L_EFF
    cmp eax, -1
    je .b8b
    mov rdx, L_NORM2
    lea rdx, [rdx + rax * 4]
    mov [qa_low], rdx
.b8b:
    mov ecx, L_I
    movsx eax, word [r13 + rcx * 2]
    imul eax, L_M
    mov rdx, L_NORM2
    lea rdx, [rdx + rax * 4]
    mov [qa_lowout], rdx
    mov eax, L_YCM
    mov [qa_fill], eax
    call qband
    mov L_YCM, eax
    jmp .b10
.b9:
    mov rax, L_BYp
    mov [qa_Y], rax
    mov eax, L_b
    mov [qa_b], eax
    mov eax, L_XCM
    or eax, L_YCM
    mov [qa_fill], eax
    call qband
    mov L_XCM, eax
    mov L_YCM, eax
.b10:
    mov ecx, L_I
    mov eax, ecx
    imul eax, L_C
    mov rdx, QA_CMASK
    mov r8d, L_XCM
    mov [rdx + rax], r8b
    add eax, L_C
    dec eax
    mov r8d, L_YCM
    mov [rdx + rax], r8b
    mov rdx, QA_PULSES
    mov eax, [rdx + rcx * 4]
    add eax, L_TELL
    add L_BAL, eax
    mov eax, L_N
    shl eax, 3
    xor edx, edx
    cmp L_b, eax
    setg dl
    mov L_UPD, edx
    inc dword L_I
    jmp .band
.fine:
    add rsp, 9016
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; anti_collapse(m, X_, collapse_masks, LM, C, size, start, end, logE, prev1logE, prev2logE, pulses, seed)
%define AC_START    [rbp + 16]
%define AC_END      [rbp + 24]
%define AC_LOGE     [rbp + 32]
%define AC_P1       [rbp + 40]
%define AC_P2       [rbp + 48]
%define AC_PULSES   [rbp + 56]
%define AC_SEED     [rbp + 64]
%define K_M         [rbp - 48]
%define K_X         [rbp - 56]
%define K_CMASK     [rbp - 64]
%define K_LM        [rbp - 68]
%define K_C         [rbp - 72]
%define K_SIZE      [rbp - 76]
%define K_I         [rbp - 80]
%define K_N0        [rbp - 84]
%define K_THRESH    [rbp - 88]
%define K_SQRT1     [rbp - 92]
%define K_CC        [rbp - 96]
%define K_R         [rbp - 100]
%define K_REN       [rbp - 104]
anti_collapse:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72
    mov K_M, rdi
    mov K_X, rsi
    mov K_CMASK, rdx
    mov K_LM, ecx
    mov K_C, r8d
    mov K_SIZE, r9d
    mov r12, rdi
    mov r13, [r12 + M_EBANDS]
    mov eax, AC_START
    mov K_I, eax
.i:
    mov ecx, K_I
    cmp ecx, AC_END
    jge .r
    movsx eax, word [r13 + rcx * 2 + 2]
    movsx edx, word [r13 + rcx * 2]
    sub eax, edx
    mov K_N0, eax
    mov ecx, K_LM
    shl eax, cl
    mov r8d, eax                ; N0 << LM
    mov ecx, K_I
    mov rdx, AC_PULSES
    mov eax, [rdx + rcx * 4]
    inc eax
    cdq
    idiv r8d                    ; depth
    cvtsi2ss xmm0, eax
    mulss xmm0, [f_m0125]
    push r8
    push r8
    call frog_exp2
    pop r8
    pop r8
    mulss xmm0, [f_half]
    movss K_THRESH, xmm0
    cvtsi2sd xmm0, r8d
    sqrtsd xmm0, xmm0
    cvtsd2ss xmm0, xmm0
    movss xmm1, [f_one]
    divss xmm1, xmm0
    movss K_SQRT1, xmm1
    mov dword K_CC, 0
.c:
    mov eax, K_CC
    imul eax, [r12 + M_NBEBANDS]
    add eax, K_I
    mov rdx, AC_P1
    movss xmm1, [rdx + rax * 4] ; prev1
    mov rdx, AC_P2
    movss xmm2, [rdx + rax * 4] ; prev2
    cmp dword K_C, 1
    jne .c1
    mov ecx, [r12 + M_NBEBANDS]
    add ecx, K_I
    mov rdx, AC_P1
    maxss xmm1, [rdx + rcx * 4]
    mov rdx, AC_P2
    maxss xmm2, [rdx + rcx * 4]
.c1:
    minss xmm1, xmm2
    mov rdx, AC_LOGE
    movss xmm0, [rdx + rax * 4]
    subss xmm0, xmm1            ; Ediff
    xorps xmm1, xmm1
    maxss xmm1, xmm0            ; max(0, Ediff)
    xorps xmm0, xmm0
    subss xmm0, xmm1
    call frog_exp2
    mulss xmm0, [f_two]
    cmp dword K_LM, 3
    jne .c2
    mulss xmm0, [f_sqrt2]
.c2:
    movss xmm1, K_THRESH
    minss xmm1, xmm0
    mulss xmm1, K_SQRT1
    movss K_R, xmm1
    mov eax, K_CC
    imul eax, K_SIZE
    mov ecx, K_I
    movsx edx, word [r13 + rcx * 2]
    mov ecx, K_LM
    shl edx, cl
    add eax, edx
    mov r14, K_X
    lea r14, [r14 + rax * 4]    ; X
    mov dword K_REN, 0
    xor r15d, r15d              ; k
.k:
    mov ecx, K_LM
    mov eax, 1
    shl eax, cl
    cmp r15d, eax
    jge .kd
    mov eax, K_I
    imul eax, K_C
    add eax, K_CC
    mov rdx, K_CMASK
    movzx eax, byte [rdx + rax]
    bt eax, r15d
    jc .kn
    mov dword K_REN, 1
    xor ebx, ebx                ; j
.j:
    cmp ebx, K_N0
    jge .kn
    mov eax, AC_SEED
    imul eax, eax, 1664525
    add eax, 1013904223
    mov AC_SEED, eax
    movss xmm0, K_R
    test eax, 0x8000
    jnz .j1
    xorps xmm0, [f_signbit]
.j1:
    mov eax, ebx
    mov ecx, K_LM
    shl eax, cl
    add eax, r15d
    movss [r14 + rax * 4], xmm0
    inc ebx
    jmp .j
.kn:
    inc r15d
    jmp .k
.kd:
    cmp dword K_REN, 0
    je .cn
    mov rdi, r14
    mov esi, K_N0
    mov ecx, K_LM
    shl esi, cl
    movss xmm0, [f_one]
    call renormalise_vector
.cn:
    inc dword K_CC
    mov eax, K_CC
    cmp eax, K_C
    jl .c
    inc dword K_I
    jmp .i
.r:
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; denormalise_bands(m, X, freq, bandE, end, C, M)
denormalise_bands:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbp, rdx                ; freq
    mov r10d, [rsp + 56]        ; M
    mov r11, [rdi + M_EBANDS]
    mov r12d, [rdi + M_SHORTSIZE]
    imul r12d, r10d             ; N
    xor r13d, r13d              ; c
.c:
    mov eax, r13d
    imul eax, r12d
    lea r14, [rbp + rax * 4]    ; f
    lea r15, [rsi + rax * 4]    ; x
    xor ebx, ebx                ; i
.i:
    cmp ebx, r8d
    jge .z
    mov eax, r13d
    imul eax, [rdi + M_NBEBANDS]
    add eax, ebx
    movss xmm0, [rcx + rax * 4] ; g
    movsx eax, word [r11 + rbx * 2]
    imul eax, r10d
    movsx edx, word [r11 + rbx * 2 + 2]
    imul edx, r10d              ; fine banda
    push rdx
.j:
    movss xmm1, [r15]
    mulss xmm1, xmm0
    movss [r14], xmm1
    add r15, 4
    add r14, 4
    inc eax
    cmp eax, [rsp]
    jl .j
    pop rdx
    inc ebx
    jmp .i
.z:
    movsx eax, word [r11 + r8 * 2]
    imul eax, r10d
.zl:
    cmp eax, r12d
    jge .cn
    mov dword [r14], 0
    add r14, 4
    inc eax
    jmp .zl
.cn:
    inc r13d
    cmp r13d, r9d
    jl .c
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

%endif
