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
%include "opusmode.inc"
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
f_pi:       dd 3.141592653
f_09375:    dd 0.09375
f_m28:      dd -28.0
f_0001:     dd 0.001
f_32768:    dd 32768.0
f_m32768:   dd -32768.0
f_32767:    dd 32767.0
align 8
d_half:     dq 0.5
f_inv32768: dd 0x38000000
o_silence:  db 0xFF, 0xFF
align 4
comb_gains: dd 0.3066406250, 0.2170410156, 0.1296386719
            dd 0.4638671875, 0.2680664062, 0.0
            dd 0.7998046875, 0.1000976562, 0.0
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

; =============================================================================
;  FFT inversa (kiss_fft.c) e MDCT inversa (mdct.c)
; =============================================================================
global opus_ifft, clt_mdct_backward
KF_NFFT     equ 0
KF_SHIFT    equ 8
KF_FACTORS  equ 12
KF_BITREV   equ 48
KF_TWID     equ 56

; MULC r, i, a, t: (r, i) = a * coniugato(t)   (usa xmm15)
%macro MULC 4
    movss %1, [%3]
    mulss %1, [%4]
    movss xmm15, [%3 + 4]
    mulss xmm15, [%4 + 4]
    addss %1, xmm15
    movss %2, [%3 + 4]
    mulss %2, [%4]
    movss xmm15, [%3]
    mulss xmm15, [%4 + 4]
    subss %2, xmm15
%endmacro

; farfalle: rdi = Fout, esi = fstride, rdx = twiddle, ecx = m, r8d = N, r9d = mm
ki_bfly2:
    push rbx
    push r12
    mov r12d, esi
    shl r12, 3                  ; passo dei twiddle in byte
    xor r10d, r10d              ; i
.i:
    cmp r10d, r8d
    jge .r
    mov eax, r10d
    imul eax, r9d
    lea rax, [rdi + rax * 8]    ; F
    lea rbx, [rax + rcx * 8]    ; F2
    mov r11, rdx                ; tw
    xor esi, esi
.j:
    cmp esi, ecx
    jge .in
    MULC xmm0, xmm1, rbx, r11
    add r11, r12
    movss xmm2, [rax]
    subss xmm2, xmm0
    movss [rbx], xmm2
    movss xmm2, [rax + 4]
    subss xmm2, xmm1
    movss [rbx + 4], xmm2
    movss xmm2, [rax]
    addss xmm2, xmm0
    movss [rax], xmm2
    movss xmm2, [rax + 4]
    addss xmm2, xmm1
    movss [rax + 4], xmm2
    add rax, 8
    add rbx, 8
    inc esi
    jmp .j
.in:
    inc r10d
    jmp .i
.r:
    pop r12
    pop rbx
    ret

ki_bfly4:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, esi
    shl r12, 3                  ; passo tw1
    lea r13, [rcx * 8]          ; m in byte
    xor r10d, r10d
.i:
    cmp r10d, r8d
    jge .r
    mov eax, r10d
    imul eax, r9d
    lea rax, [rdi + rax * 8]    ; F
    mov r11, rdx                ; tw1
    mov r14, rdx                ; tw2
    mov r15, rdx                ; tw3
    xor ebp, ebp
.j:
    cmp ebp, ecx
    jge .in
    lea rbx, [rax + r13]        ; F[m]
    MULC xmm0, xmm1, rbx, r11   ; s0
    lea rbx, [rax + r13 * 2]
    MULC xmm2, xmm3, rbx, r14   ; s1
    add rbx, r13
    MULC xmm4, xmm5, rbx, r15   ; s2
    movss xmm6, [rax]
    subss xmm6, xmm2            ; s5.r
    movss xmm7, [rax + 4]
    subss xmm7, xmm3            ; s5.i
    movss xmm8, [rax]
    addss xmm8, xmm2
    movss [rax], xmm8           ; F0 += s1
    movss xmm8, [rax + 4]
    addss xmm8, xmm3
    movss [rax + 4], xmm8
    movaps xmm8, xmm0
    addss xmm8, xmm4            ; s3.r
    movaps xmm9, xmm1
    addss xmm9, xmm5            ; s3.i
    movaps xmm10, xmm0
    subss xmm10, xmm4           ; s4.r
    movaps xmm11, xmm1
    subss xmm11, xmm5           ; s4.i
    lea rbx, [rax + r13 * 2]
    movss xmm12, [rax]
    subss xmm12, xmm8
    movss [rbx], xmm12          ; F[m2] = F0 - s3
    movss xmm12, [rax + 4]
    subss xmm12, xmm9
    movss [rbx + 4], xmm12
    add r11, r12
    lea r14, [r14 + r12 * 2]
    add r15, r12
    lea r15, [r15 + r12 * 2]
    movss xmm12, [rax]
    addss xmm12, xmm8
    movss [rax], xmm12          ; F0 += s3
    movss xmm12, [rax + 4]
    addss xmm12, xmm9
    movss [rax + 4], xmm12
    lea rbx, [rax + r13]
    movaps xmm12, xmm6
    subss xmm12, xmm11
    movss [rbx], xmm12          ; F[m].r = s5.r - s4.i
    movaps xmm12, xmm7
    addss xmm12, xmm10
    movss [rbx + 4], xmm12      ; F[m].i = s5.i + s4.r
    lea rbx, [rax + r13 * 2]
    add rbx, r13
    movaps xmm12, xmm6
    addss xmm12, xmm11
    movss [rbx], xmm12          ; F[m3].r = s5.r + s4.i
    movaps xmm12, xmm7
    subss xmm12, xmm10
    movss [rbx + 4], xmm12      ; F[m3].i = s5.i - s4.r
    add rax, 8
    inc ebp
    jmp .j
.in:
    inc r10d
    jmp .i
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

ki_bfly3:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12d, esi
    shl r12, 3
    lea r13, [rcx * 8]          ; m in byte
    mov eax, esi                ; epi3 = twiddles[fstride*m]
    imul eax, ecx
    movss xmm14, [rdx + rax * 8 + 4]
    xorps xmm14, [f_signbit]    ; -epi3.i
    xor r10d, r10d
.i:
    cmp r10d, r8d
    jge .r
    mov eax, r10d
    imul eax, r9d
    lea rax, [rdi + rax * 8]
    mov r11, rdx                ; tw1
    mov r14, rdx                ; tw2
    mov ebp, ecx                ; k
.k:
    lea rbx, [rax + r13]
    MULC xmm0, xmm1, rbx, r11   ; s1
    lea rbx, [rax + r13 * 2]
    MULC xmm2, xmm3, rbx, r14   ; s2
    movaps xmm4, xmm0
    addss xmm4, xmm2            ; s3.r
    movaps xmm5, xmm1
    addss xmm5, xmm3            ; s3.i
    subss xmm0, xmm2            ; s0.r
    subss xmm1, xmm3            ; s0.i
    add r11, r12
    lea r14, [r14 + r12 * 2]
    lea rbx, [rax + r13]
    movaps xmm6, xmm4
    mulss xmm6, [f_half]
    movss xmm7, [rax]
    subss xmm7, xmm6            ; F[m].r
    movaps xmm6, xmm5
    mulss xmm6, [f_half]
    movss xmm8, [rax + 4]
    subss xmm8, xmm6            ; F[m].i
    mulss xmm0, xmm14
    mulss xmm1, xmm14
    movss xmm6, [rax]
    addss xmm6, xmm4
    movss [rax], xmm6
    movss xmm6, [rax + 4]
    addss xmm6, xmm5
    movss [rax + 4], xmm6
    lea rbx, [rax + r13 * 2]
    movaps xmm6, xmm7
    addss xmm6, xmm1
    movss [rbx], xmm6           ; F[m2].r = F[m].r + s0.i
    movaps xmm6, xmm8
    subss xmm6, xmm0
    movss [rbx + 4], xmm6       ; F[m2].i = F[m].i - s0.r
    lea rbx, [rax + r13]
    subss xmm7, xmm1
    movss [rbx], xmm7
    addss xmm8, xmm0
    movss [rbx + 4], xmm8
    add rax, 8
    dec ebp
    jnz .k
    inc r10d
    jmp .i
.r:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

ki_bfly5:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov r12d, esi               ; fstride (elementi)
    lea r13, [rcx * 8]          ; m in byte
    mov eax, esi
    imul eax, ecx
    movss xmm0, [rdx + rax * 8]
    movss [rsp], xmm0           ; ya.r
    movss xmm0, [rdx + rax * 8 + 4]
    movss [rsp + 4], xmm0       ; ya.i
    add eax, eax
    movss xmm0, [rdx + rax * 8]
    movss [rsp + 8], xmm0       ; yb.r
    movss xmm0, [rdx + rax * 8 + 4]
    movss [rsp + 12], xmm0      ; yb.i
    xor r10d, r10d
.i:
    cmp r10d, r8d
    jge .r
    mov eax, r10d
    imul eax, r9d
    lea rax, [rdi + rax * 8]    ; F0
    xor ebp, ebp                ; u
.u:
    cmp ebp, ecx
    jge .in
    mov r14d, ebp
    imul r14d, r12d             ; u*fstride
    lea rbx, [rax + r13]
    lea r15, [rdx + r14 * 8]
    MULC xmm1, xmm2, rbx, r15   ; s1
    add rbx, r13
    lea r15, [rdx + r14 * 8]
    add r15, r14
    shl r14, 1
    lea r15, [rdx + r14 * 8]
    MULC xmm3, xmm4, rbx, r15   ; s2
    add rbx, r13
    mov r11, r14
    shr r11, 1
    lea r11, [r11 + r11 * 2]
    lea r15, [rdx + r11 * 8]
    MULC xmm5, xmm6, rbx, r15   ; s3
    add rbx, r13
    shl r14, 1
    lea r15, [rdx + r14 * 8]
    MULC xmm7, xmm8, rbx, r15   ; s4
    movaps xmm9, xmm1
    addss xmm9, xmm7            ; s7.r
    movaps xmm10, xmm2
    addss xmm10, xmm8           ; s7.i
    subss xmm1, xmm7            ; s10.r
    subss xmm2, xmm8            ; s10.i
    movaps xmm11, xmm3
    addss xmm11, xmm5           ; s8.r
    movaps xmm12, xmm4
    addss xmm12, xmm6           ; s8.i
    subss xmm3, xmm5            ; s9.r
    subss xmm4, xmm6            ; s9.i
    movss xmm0, [rax]           ; s0.r
    movss [rsp + 16], xmm0
    movss xmm0, [rax + 4]       ; s0.i
    movss [rsp + 20], xmm0
    movaps xmm0, xmm9
    addss xmm0, xmm11
    addss xmm0, [rax]
    movss [rax], xmm0           ; F0.r += s7.r + s8.r
    movaps xmm0, xmm10
    addss xmm0, xmm12
    addss xmm0, [rax + 4]
    movss [rax + 4], xmm0
    ; s5
    movaps xmm5, xmm9
    mulss xmm5, [rsp]
    addss xmm5, [rsp + 16]
    movaps xmm0, xmm11
    mulss xmm0, [rsp + 8]
    addss xmm5, xmm0            ; s5.r
    movaps xmm6, xmm10
    mulss xmm6, [rsp]
    addss xmm6, [rsp + 20]
    movaps xmm0, xmm12
    mulss xmm0, [rsp + 8]
    addss xmm6, xmm0            ; s5.i
    ; s6
    movaps xmm7, xmm2
    mulss xmm7, [rsp + 4]
    xorps xmm7, [f_signbit]
    movaps xmm0, xmm4
    mulss xmm0, [rsp + 12]
    subss xmm7, xmm0            ; s6.r
    movaps xmm8, xmm1
    mulss xmm8, [rsp + 4]
    movaps xmm0, xmm3
    mulss xmm0, [rsp + 12]
    addss xmm8, xmm0            ; s6.i
    lea rbx, [rax + r13]        ; F1 = s5 - s6
    movaps xmm0, xmm5
    subss xmm0, xmm7
    movss [rbx], xmm0
    movaps xmm0, xmm6
    subss xmm0, xmm8
    movss [rbx + 4], xmm0
    lea rbx, [rax + r13 * 4]    ; F4 = s5 + s6
    addss xmm5, xmm7
    movss [rbx], xmm5
    addss xmm6, xmm8
    movss [rbx + 4], xmm6
    ; s11
    movaps xmm5, xmm9
    mulss xmm5, [rsp + 8]
    addss xmm5, [rsp + 16]
    movaps xmm0, xmm11
    mulss xmm0, [rsp]
    addss xmm5, xmm0            ; s11.r
    movaps xmm6, xmm10
    mulss xmm6, [rsp + 8]
    addss xmm6, [rsp + 20]
    movaps xmm0, xmm12
    mulss xmm0, [rsp]
    addss xmm6, xmm0            ; s11.i
    ; s12
    movaps xmm7, xmm2
    mulss xmm7, [rsp + 12]
    movaps xmm0, xmm4
    mulss xmm0, [rsp + 4]
    subss xmm7, xmm0            ; s12.r
    movaps xmm8, xmm1
    mulss xmm8, [rsp + 12]
    xorps xmm8, [f_signbit]
    movaps xmm0, xmm3
    mulss xmm0, [rsp + 4]
    addss xmm8, xmm0            ; s12.i
    lea rbx, [rax + r13 * 2]    ; F2 = s11 + s12
    movaps xmm0, xmm5
    addss xmm0, xmm7
    movss [rbx], xmm0
    movaps xmm0, xmm6
    addss xmm0, xmm8
    movss [rbx + 4], xmm0
    add rbx, r13                ; F3 = s11 - s12
    subss xmm5, xmm7
    movss [rbx], xmm5
    subss xmm6, xmm8
    movss [rbx + 4], xmm6
    add rax, 8
    inc ebp
    jmp .u
.in:
    inc r10d
    jmp .i
.r:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; opus_ifft(st, fin, fout)
opus_ifft:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56                 ; fstride[8], poi i
    mov r12, rdi
    mov r13, rdx
    mov ecx, [r12 + KF_NFFT]    ; permutazione
    mov r8, [r12 + KF_BITREV]
    xor eax, eax
.bi:
    cmp eax, ecx
    jge .bd
    movsx r9, word [r8 + rax * 2]
    mov r10, [rsi + rax * 8]
    mov [r13 + r9 * 8], r10
    inc eax
    jmp .bi
.bd:
    mov dword [rsp], 1
    xor ebx, ebx                ; L
.fl:
    movsx eax, word [r12 + KF_FACTORS + rbx * 4]        ; p
    imul eax, [rsp + rbx * 4]
    mov [rsp + rbx * 4 + 4], eax
    movsx ecx, word [r12 + KF_FACTORS + rbx * 4 + 2]    ; m
    inc ebx
    cmp ecx, 1
    jne .fl
    movsx r14d, word [r12 + KF_FACTORS + rbx * 4 - 2]   ; m = factors[2L-1]
    mov r15d, [r12 + KF_SHIFT]
    test r15d, r15d
    jns .sh
    xor r15d, r15d
.sh:
    lea ebp, [rbx - 1]          ; i
.st:
    test ebp, ebp
    js .r
    mov r9d, 1                  ; m2
    test ebp, ebp
    jz .m2
    movsx r9d, word [r12 + KF_FACTORS + rbp * 4 - 2]
.m2:
    mov [rsp + 40], r9d
    mov rdi, r13
    mov esi, [rsp + rbp * 4]
    mov ecx, r15d
    shl esi, cl                 ; fstride[i] << shift
    mov rdx, [r12 + KF_TWID]
    mov ecx, r14d
    mov r8d, [rsp + rbp * 4]
    movsx eax, word [r12 + KF_FACTORS + rbp * 4]
    cmp eax, 2
    jne .f4
    call ki_bfly2
    jmp .fn
.f4:
    cmp eax, 4
    jne .f3
    call ki_bfly4
    jmp .fn
.f3:
    cmp eax, 3
    jne .f5
    call ki_bfly3
    jmp .fn
.f5:
    call ki_bfly5
.fn:
    mov r14d, [rsp + 40]        ; m = m2
    dec ebp
    jmp .st
.r:
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; clt_mdct_backward(l, in, out, window, overlap, shift, stride)
%define MB_STRIDE   [rbp + 16]
%define MB_N        [rbp - 48]
%define MB_N2       [rbp - 52]
%define MB_N4       [rbp - 56]
%define MB_SINE     [rbp - 60]
%define MB_SHIFT    [rbp - 64]
%define MB_OVL      [rbp - 68]
%define MB_L        [rbp - 80]
%define MB_OUT      [rbp - 88]
%define MB_WIN      [rbp - 96]
MB_F    equ 4000                ; f[960] sotto rbp
MB_F2   equ 8000                ; f2[960]
clt_mdct_backward:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 7960
    mov MB_L, rdi
    mov MB_OUT, rdx
    mov MB_WIN, rcx
    mov MB_OVL, r8d
    mov MB_SHIFT, r9d
    mov eax, [rdi + MD_N]
    mov ecx, r9d
    sar eax, cl
    mov MB_N, eax
    sar eax, 1
    mov MB_N2, eax
    sar eax, 1
    mov MB_N4, eax
    movss xmm0, [f_two]
    mulss xmm0, [f_pi]
    mulss xmm0, [f_m0125]
    xorps xmm0, [f_signbit]     ; * 0.125
    cvtsi2ss xmm1, dword MB_N
    divss xmm0, xmm1
    movss MB_SINE, xmm0
    ; pre-rotazione
    mov r12, [rdi + MD_TRIG]    ; t
    mov r13, rsi                ; xp1
    mov eax, MB_N2
    dec eax
    imul eax, MB_STRIDE
    lea r14, [rsi + rax * 4]    ; xp2
    mov r15d, MB_STRIDE
    shl r15, 3                  ; 2*stride in byte
    lea rbx, [rbp - MB_F2]      ; yp
    xor r8d, r8d                ; i
.pre:
    cmp r8d, MB_N4
    jge .pred
    mov ecx, MB_SHIFT
    mov eax, r8d
    shl eax, cl                 ; i << shift
    mov edx, MB_N4
    sub edx, r8d
    shl edx, cl                 ; (N4-i) << shift
    movss xmm0, [r14]
    mulss xmm0, [r12 + rax * 4]
    xorps xmm0, [f_signbit]
    movss xmm1, [r13]
    mulss xmm1, [r12 + rdx * 4]
    addss xmm0, xmm1            ; yr
    movss xmm1, [r14]
    mulss xmm1, [r12 + rdx * 4]
    xorps xmm1, [f_signbit]
    movss xmm2, [r13]
    mulss xmm2, [r12 + rax * 4]
    subss xmm1, xmm2            ; yi
    movaps xmm2, xmm1
    mulss xmm2, MB_SINE
    movaps xmm3, xmm0
    subss xmm3, xmm2
    movss [rbx], xmm3
    mulss xmm0, MB_SINE
    addss xmm1, xmm0
    movss [rbx + 4], xmm1
    add rbx, 8
    add r13, r15
    sub r14, r15
    inc r8d
    jmp .pre
.pred:
    mov rdi, MB_L               ; FFT inversa di N/4 punti
    mov eax, MB_SHIFT
    mov rdi, [rdi + MD_KFFT + rax * 8]
    lea rsi, [rbp - MB_F2]
    lea rdx, [rbp - MB_F]
    call opus_ifft
    ; post-rotazione
    lea rbx, [rbp - MB_F]
    xor r8d, r8d
.post:
    cmp r8d, MB_N4
    jge .postd
    mov ecx, MB_SHIFT
    mov eax, r8d
    shl eax, cl
    mov edx, MB_N4
    sub edx, r8d
    shl edx, cl
    movss xmm4, [rbx]           ; re
    movss xmm5, [rbx + 4]       ; im
    movaps xmm0, xmm4
    mulss xmm0, [r12 + rax * 4]
    movaps xmm1, xmm5
    mulss xmm1, [r12 + rdx * 4]
    subss xmm0, xmm1            ; yr
    movaps xmm1, xmm5
    mulss xmm1, [r12 + rax * 4]
    movaps xmm2, xmm4
    mulss xmm2, [r12 + rdx * 4]
    addss xmm1, xmm2            ; yi
    movaps xmm2, xmm1
    mulss xmm2, MB_SINE
    movaps xmm3, xmm0
    subss xmm3, xmm2
    movss [rbx], xmm3
    mulss xmm0, MB_SINE
    addss xmm1, xmm0
    movss [rbx + 4], xmm1
    add rbx, 8
    inc r8d
    jmp .post
.postd:
    ; riordino
    lea r8, [rbp - MB_F]        ; fp1
    mov eax, MB_N2
    dec eax
    lea r9, [r8 + rax * 4]      ; fp2
    lea r10, [rbp - MB_F2]      ; yp
    xor ecx, ecx
.ds:
    cmp ecx, MB_N4
    jge .dsd
    movss xmm0, [r8]
    xorps xmm0, [f_signbit]
    movss [r10], xmm0
    movss xmm0, [r9]
    movss [r10 + 4], xmm0
    add r10, 8
    add r8, 8
    sub r9, 8
    inc ecx
    jmp .ds
.dsd:
    mov eax, MB_N2
    sub eax, MB_OVL
    sar eax, 1
    mov rdx, MB_OUT
    shl rax, 2
    sub rdx, rax                ; out -= (N2-overlap) >> 1
    mov r11d, MB_OVL
    sar r11d, 1                 ; overlap/2
    ; specchio 1
    mov eax, MB_N4
    lea r8, [rbp - MB_F2]
    lea r8, [r8 + rax * 4 - 4]  ; fp1 = f2 + N4 - 1
    mov eax, MB_N2
    lea r9, [rdx + rax * 4 - 4] ; xp1 = out + N2 - 1
    mov eax, MB_N4
    sub eax, r11d
    lea r10, [rdx + rax * 4]    ; yp1 = out + N4 - overlap/2
    mov r12, MB_WIN             ; wp1
    mov eax, MB_OVL
    lea r13, [r12 + rax * 4 - 4]    ; wp2
    xor ecx, ecx
    mov ebx, MB_N4
    sub ebx, r11d
.m1:
    cmp ecx, ebx
    jge .m1b
    movss xmm0, [r8]
    movss [r9], xmm0
    sub r9, 4
    sub r8, 4
    inc ecx
    jmp .m1
.m1b:
    cmp ecx, MB_N4
    jge .m2
    movss xmm0, [r8]            ; x1
    sub r8, 4
    movss xmm1, [r12]
    mulss xmm1, xmm0
    movss xmm2, [r10]
    subss xmm2, xmm1
    movss [r10], xmm2
    add r10, 4
    movss xmm1, [r13]
    mulss xmm1, xmm0
    addss xmm1, [r9]
    movss [r9], xmm1
    sub r9, 4
    add r12, 4
    sub r13, 4
    inc ecx
    jmp .m1b
.m2:
    ; specchio 2
    mov eax, MB_N4
    lea r8, [rbp - MB_F2]
    lea r8, [r8 + rax * 4]      ; fp2 = f2 + N4
    mov eax, MB_N2
    lea r9, [rdx + rax * 4]     ; xp2 = out + N2
    mov eax, MB_N
    dec eax
    sub eax, MB_N4
    add eax, r11d
    lea r10, [rdx + rax * 4]    ; yp2 = out + N - 1 - (N4 - overlap/2)
    mov r12, MB_WIN
    mov eax, MB_OVL
    lea r13, [r12 + rax * 4 - 4]
    xor ecx, ecx
.m3:
    cmp ecx, ebx
    jge .m3b
    movss xmm0, [r8]
    movss [r9], xmm0
    add r9, 4
    add r8, 4
    inc ecx
    jmp .m3
.m3b:
    cmp ecx, MB_N4
    jge .md
    movss xmm0, [r8]            ; x2
    add r8, 4
    movss xmm1, [r12]
    mulss xmm1, xmm0
    movss [r10], xmm1
    sub r10, 4
    movss xmm1, [r13]
    mulss xmm1, xmm0
    movss [r9], xmm1
    add r9, 4
    add r12, 4
    sub r13, 4
    inc ecx
    jmp .m3b
.md:
    add rsp, 7960
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; =============================================================================
;  Decodificatore CELT (celt.c): celt_decode_with_ec e funzioni di supporto
; =============================================================================
global celt_decode_with_ec
extern celt_decode_lost

CD_MODE     equ 0
CD_OVERLAP  equ 8
CD_CHANNELS equ 12
CD_STREAMCH equ 16
CD_DOWNS    equ 20
CD_START    equ 24
CD_END      equ 28
CD_RNG      equ 36
CD_ERROR    equ 40
CD_LOSS     equ 48
CD_PP       equ 52              ; postfilter_period
CD_PPO      equ 56
CD_PG       equ 60
CD_PGO      equ 64
CD_PT       equ 68
CD_PTO      equ 72
CD_PREMEM   equ 76
CD_DMEM     equ 84
DECODE_BUFFER_SIZE equ 2048
MAX_PERIOD  equ 1024
LPC_ORDER   equ 24

; tf_decode: edi = start, esi = end, edx = isTransient, rcx = tf_res, r8d = LM, r9 = dec
tf_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [rsp], edi
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov [rsp + 4], r8d
    mov r15, r9
    mov ebx, [r15 + EC_STORAGE]
    shl ebx, 3                  ; budget
    EC_TELL r15
    mov ebp, eax                ; tell
    mov ecx, 4
    test r13d, r13d
    jz .l0
    mov ecx, 2
.l0:
    mov [rsp + 8], ecx          ; logp
    xor eax, eax                ; tf_select_rsv
    cmp dword [rsp + 4], 0
    jle .l1
    lea edx, [rbp + rcx + 1]
    cmp edx, ebx
    ja .l1
    mov eax, 1
.l1:
    mov [rsp + 12], eax
    sub ebx, eax
    mov dword [rsp + 16], 0     ; tf_changed
    mov dword [rsp + 20], 0     ; curr
    mov ecx, [rsp]
.i:
    cmp ecx, r12d
    jge .id
    mov eax, ebp
    add eax, [rsp + 8]
    cmp eax, ebx
    ja .i1
    push rcx
    push rcx
    mov rdi, r15
    mov esi, [rsp + 24]
    call ec_dec_bit_logp
    pop rcx
    pop rcx
    xor [rsp + 20], eax
    EC_TELL r15
    mov ebp, eax
    mov eax, [rsp + 20]
    or [rsp + 16], eax
.i1:
    mov eax, [rsp + 20]
    mov [r14 + rcx * 4], eax
    mov eax, 5
    test r13d, r13d
    jz .i2
    mov eax, 4
.i2:
    mov [rsp + 8], eax
    inc ecx
    jmp .i
.id:
    xor ebx, ebx                ; tf_select
    cmp dword [rsp + 12], 0
    je .s
    mov eax, [rsp + 4]
    shl eax, 3
    lea ecx, [r13 * 4]
    add eax, ecx
    add eax, [rsp + 16]
    lea rdx, [o_tf_select]
    movsx ecx, byte [rdx + rax]
    movsx eax, byte [rdx + rax + 2]
    cmp ecx, eax
    je .s
    mov rdi, r15
    mov esi, 1
    call ec_dec_bit_logp
    mov ebx, eax
.s:
    mov ecx, [rsp]
.f:
    cmp ecx, r12d
    jge .r
    mov eax, [rsp + 4]
    shl eax, 3
    lea edx, [r13 * 4]
    add eax, edx
    lea eax, [rax + rbx * 2]
    add eax, [r14 + rcx * 4]
    lea rdx, [o_tf_select]
    movsx eax, byte [rdx + rax]
    mov [r14 + rcx * 4], eax
    inc ecx
    jmp .f
.r:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; compute_inv_mdcts(mode, shortBlocks, X, out_mem[], overlap_mem[], C, LM)
compute_inv_mdcts:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 4440               ; x[N + overlap], locali
    mov [rbp - 48], rdi         ; mode
    mov [rbp - 52], esi         ; shortBlocks
    mov [rbp - 64], rdx         ; X
    mov [rbp - 72], rcx         ; out_mem
    mov [rbp - 80], r8          ; overlap_mem
    mov [rbp - 84], r9d         ; C
    mov ecx, [rbp + 16]         ; LM
    mov [rbp - 88], ecx
    mov r12, rdi
    mov eax, [r12 + M_SHORTSIZE]
    shl eax, cl
    mov [rbp - 92], eax         ; N
    mov dword [rbp - 96], 0     ; c
.c:
    mov eax, [rbp - 96]
    cmp eax, [rbp - 84]
    jge .r
    mov r13d, [rbp - 92]        ; N2
    mov r14d, 1                 ; B
    cmp dword [rbp - 52], 0
    je .c1
    mov r13d, [r12 + M_SHORTSIZE]
    mov r14d, [rbp - 52]
.c1:
    lea rdi, [rsp]
    mov ecx, [r12 + M_OVERLAP]
    xor eax, eax
    rep stosd
    xor r15d, r15d              ; b
.b:
    cmp r15d, r14d
    jge .bd
    lea rdi, [r12 + M_MDCT]
    mov eax, [rbp - 96]
    imul eax, r13d
    imul eax, r14d
    add eax, r15d
    mov rsi, [rbp - 64]
    lea rsi, [rsi + rax * 4]
    mov eax, r13d
    imul eax, r15d
    lea rdx, [rsp + rax * 4]
    mov rcx, [r12 + M_WINDOW]
    mov r8d, [r12 + M_OVERLAP]
    mov r9d, [r12 + M_MAXLM]
    cmp dword [rbp - 52], 0
    jne .b1
    sub r9d, [rbp - 88]
.b1:
    sub rsp, 16
    mov [rsp], r14
    call clt_mdct_backward
    add rsp, 16
    inc r15d
    jmp .b
.bd:
    mov eax, [rbp - 96]
    mov rdx, [rbp - 72]
    mov rdx, [rdx + rax * 8]    ; out_mem[c]
    mov rcx, [rbp - 80]
    mov rcx, [rcx + rax * 8]    ; overlap_mem[c]
    mov r8d, [r12 + M_OVERLAP]
    xor eax, eax
.o1:
    cmp eax, r8d
    jge .o2
    movss xmm0, [rsp + rax * 4]
    addss xmm0, [rcx + rax * 4]
    movss [rdx + rax * 4], xmm0
    inc eax
    jmp .o1
.o2:
    cmp eax, [rbp - 92]
    jge .o3
    movss xmm0, [rsp + rax * 4]
    movss [rdx + rax * 4], xmm0
    inc eax
    jmp .o2
.o3:
    mov r9d, [rbp - 92]
    xor eax, eax
.o4:
    cmp eax, r8d
    jge .cn
    lea r10d, [r9 + rax]
    movss xmm0, [rsp + r10 * 4]
    movss [rcx + rax * 4], xmm0
    inc eax
    jmp .o4
.cn:
    inc dword [rbp - 96]
    jmp .c
.r:
    add rsp, 4440
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; comb_filter(y, x, T0, T1, N, g0, g1, tapset0, tapset1, window, overlap) - g0 in xmm0, g1 in xmm1
comb_filter:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    ; guadagni
    lea rax, [comb_gains]
    imul r9d, r9d, 12
    movaps xmm2, xmm0
    mulss xmm2, [rax + r9]          ; g00
    movaps xmm3, xmm0
    mulss xmm3, [rax + r9 + 4]      ; g01
    movaps xmm4, xmm0
    mulss xmm4, [rax + r9 + 8]      ; g02
    mov r9d, [rsp + 80]             ; tapset1
    imul r9d, r9d, 12
    movaps xmm5, xmm1
    mulss xmm5, [rax + r9]          ; g10
    movaps xmm6, xmm1
    mulss xmm6, [rax + r9 + 4]      ; g11
    movaps xmm7, xmm1
    mulss xmm7, [rax + r9 + 8]      ; g12
    mov r10, [rsp + 88]             ; window
    mov r11d, [rsp + 96]            ; overlap
    movsxd rdx, edx
    movsxd rcx, ecx
    shl rdx, 2                      ; T0 in byte
    shl rcx, 2
    xor eax, eax
.ov:
    cmp eax, r11d
    jge .rest
    movss xmm8, [r10 + rax * 4]
    mulss xmm8, xmm8                ; f
    movss xmm9, [f_one]
    subss xmm9, xmm8                ; 1 - f
    lea r12, [rsi + rax * 4]
    mov r13, r12
    sub r13, rdx                    ; &x[i-T0]
    mov r14, r12
    sub r14, rcx                    ; &x[i-T1]
    movss xmm0, [r12]
%macro CTAP 3                       ; coefficiente a, b, indirizzo: xmm0 += (a*b)*x
    movaps xmm10, %1
    mulss xmm10, %2
    mulss xmm10, %3
    addss xmm0, xmm10
%endmacro
    CTAP xmm9, xmm2, [r13]
    CTAP xmm9, xmm3, [r13 - 4]
    CTAP xmm9, xmm3, [r13 + 4]
    CTAP xmm9, xmm4, [r13 - 8]
    CTAP xmm9, xmm4, [r13 + 8]
    CTAP xmm8, xmm5, [r14]
    CTAP xmm8, xmm6, [r14 - 4]
    CTAP xmm8, xmm6, [r14 + 4]
    CTAP xmm8, xmm7, [r14 - 8]
    CTAP xmm8, xmm7, [r14 + 8]
    movss [rdi + rax * 4], xmm0
    inc eax
    jmp .ov
.rest:
    cmp eax, r8d
    jge .r
    lea r12, [rsi + rax * 4]
    mov r14, r12
    sub r14, rcx
    movss xmm0, [r12]
%macro CTAP2 2
    movaps xmm10, %1
    mulss xmm10, %2
    addss xmm0, xmm10
%endmacro
    CTAP2 xmm5, [r14]
    CTAP2 xmm6, [r14 - 4]
    CTAP2 xmm6, [r14 + 4]
    CTAP2 xmm7, [r14 - 8]
    CTAP2 xmm7, [r14 + 8]
    movss [rdi + rax * 4], xmm0
    inc eax
    jmp .rest
.r:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; deemphasis(in[], pcm, N, C, downsample, coef, mem)
deemphasis:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r10, [rsp + 48]         ; mem
    xor r11d, r11d              ; count
    xor r12d, r12d              ; c
.c:
    movss xmm1, [r10 + r12 * 4] ; m
    mov r13, [rdi + r12 * 8]    ; x
    lea r14, [rsi + r12 * 4]    ; y
    xor r15d, r15d
.j:
    cmp r15d, edx
    jge .jd
    movss xmm2, [r13]           ; *x
    movaps xmm0, xmm2
    addss xmm0, xmm1            ; tmp
    movss xmm1, [r9]
    mulss xmm1, xmm0
    movss xmm3, [r9 + 4]
    mulss xmm3, xmm2
    subss xmm1, xmm3            ; m
    mulss xmm0, [r9 + 12]
    add r13, 4
    test r11d, r11d
    jnz .j1
    mulss xmm0, [f_inv32768]
    movss [r14], xmm0
.j1:
    inc r11d
    cmp r11d, r8d
    jne .j2
    lea r14, [r14 + rcx * 4]
    xor r11d, r11d
.j2:
    inc r15d
    jmp .j
.jd:
    movss [r10 + r12 * 4], xmm1
    inc r12d
    cmp r12d, ecx
    jl .c
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------------
; celt_decode_with_ec(st, data, len, pcm, frame_size, dec) -> campioni per canale, o errore < 0
%define D_ST        [rbp - 48]
%define D_DATA      [rbp - 56]
%define D_PCM       [rbp - 64]
%define D_DEC       [rbp - 72]
%define D_LEN       [rbp - 76]
%define D_FS        [rbp - 80]
%define D_CC        [rbp - 84]
%define D_C         [rbp - 88]
%define D_LM        [rbp - 92]
%define D_M         [rbp - 96]
%define D_N         [rbp - 100]
%define D_EFFEND    [rbp - 104]
%define D_TOTAL     [rbp - 108]
%define D_TELL      [rbp - 112]
%define D_SILENCE   [rbp - 116]
%define D_PGAIN     [rbp - 120]
%define D_PPITCH    [rbp - 124]
%define D_PTAP      [rbp - 128]
%define D_TRANS     [rbp - 132]
%define D_SHORT     [rbp - 136]
%define D_SPREAD    [rbp - 140]
%define D_DLOGP     [rbp - 144]
%define D_I         [rbp - 148]
%define D_TRIM      [rbp - 152]
%define D_BITS      [rbp - 156]
%define D_ACR       [rbp - 160]
%define D_CB        [rbp - 164]
%define D_INTENS    [rbp - 168]
%define D_DUAL      [rbp - 172]
%define D_BAL       [rbp - 176]
%define D_ACO       [rbp - 180]
%define D_START     [rbp - 184]
%define D_END       [rbp - 188]
%define D_MODE      [rbp - 200]
%define D_OLDBE     [rbp - 208]
%define D_OLDLE     [rbp - 216]
%define D_OLDLE2    [rbp - 224]
%define D_BGLE      [rbp - 232]
%define D_DMEM0     [rbp - 240]     ; decode_mem[2]
%define D_DMEM1     [rbp - 248]
%define D_OUTSYN0   [rbp - 256]     ; out_syn[2] (contigui: 0 a -264+8?)
%define D_OVL0      [rbp - 272]     ; overlap_mem[2]
%define D_OVL1      [rbp - 264]
%define D_WIDTH     [rbp - 276]
%define D_QUANTA    [rbp - 280]
%define D_DLL       [rbp - 284]
%define D_BOOST     [rbp - 288]
DEC_EC      equ 352             ; ec_dec locale (56 byte)
DEC_OUTSYN  equ 368             ; out_syn[0], out_syn[1]
DEC_TF      equ 480             ; int[21]
DEC_PULSES  equ 580
DEC_CAP     equ 680
DEC_OFFS    equ 780
DEC_FQ      equ 880
DEC_FP      equ 980
DEC_BANDE   equ 1180            ; float[42]
DEC_CMASK   equ 1240            ; byte[42]
DEC_X       equ 9000            ; float[2*960]
DEC_FREQ    equ 17000           ; float[2*960]

celt_decode_with_ec:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 17016
    mov D_ST, rdi
    mov D_DATA, rsi
    mov D_LEN, edx
    mov D_PCM, rcx
    mov D_DEC, r9
    mov r12, rdi
    mov rbx, [r12 + CD_MODE]
    mov D_MODE, rbx
    mov eax, [r12 + CD_CHANNELS]
    mov D_CC, eax
    mov eax, [r12 + CD_STREAMCH]
    mov D_C, eax
    mov eax, [r12 + CD_START]
    mov D_START, eax
    mov eax, [r12 + CD_END]
    mov D_END, eax
    imul r8d, [r12 + CD_DOWNS]
    mov D_FS, r8d
    ; memorie
    mov eax, [r12 + CD_OVERLAP]
    add eax, DECODE_BUFFER_SIZE
    shl eax, 2                  ; byte per canale
    lea rcx, [r12 + CD_DMEM]
    mov D_DMEM0, rcx
    lea rdx, [rcx + rax]
    mov D_DMEM1, rdx
    lea rdx, [rcx + DECODE_BUFFER_SIZE * 4]
    mov D_OVL0, rdx
    lea rdx, [rcx + rax + DECODE_BUFFER_SIZE * 4]
    mov D_OVL1, rdx
    imul eax, D_CC
    add rcx, rax                ; lpc
    mov eax, D_CC
    imul eax, LPC_ORDER * 4
    add rcx, rax
    mov D_OLDBE, rcx
    mov eax, [rbx + M_NBEBANDS]
    shl eax, 3                  ; 2*nb float
    add rcx, rax
    mov D_OLDLE, rcx
    add rcx, rax
    mov D_OLDLE2, rcx
    add rcx, rax
    mov D_BGLE, rcx
    ; LM
    xor ecx, ecx
.lm:
    cmp ecx, [rbx + M_MAXLM]
    jg .badarg
    mov eax, [rbx + M_SHORTSIZE]
    shl eax, cl
    cmp eax, D_FS
    je .lmok
    inc ecx
    jmp .lm
.lmok:
    mov D_LM, ecx
    mov eax, 1
    shl eax, cl
    mov D_M, eax
    mov eax, D_LEN
    test eax, eax
    js .badarg
    cmp eax, 1275
    jg .badarg
    cmp qword D_PCM, 0
    je .badarg
    mov eax, D_M
    imul eax, [rbx + M_SHORTSIZE]
    mov D_N, eax
    mov eax, D_END
    cmp eax, [rbx + M_EFFEBANDS]
    jle .ee
    mov eax, [rbx + M_EFFEBANDS]
.ee:
    mov D_EFFEND, eax
    ; X a zero fuori dalle bande
    xor r13d, r13d
.xz:
    cmp r13d, D_C
    jge .xzd
    mov eax, r13d
    imul eax, D_N
    lea r14, [rbp - DEC_X]
    lea r14, [r14 + rax * 4]
    mov rdx, [rbx + M_EBANDS]
    mov ecx, D_START
    movsx eax, word [rdx + rcx * 2]
    imul eax, D_M
    xor ecx, ecx
.xz1:
    cmp ecx, eax
    jge .xz2
    mov dword [r14 + rcx * 4], 0
    inc ecx
    jmp .xz1
.xz2:
    mov ecx, D_EFFEND
    movsx ecx, word [rdx + rcx * 2]
    imul ecx, D_M
.xz3:
    cmp ecx, D_N
    jge .xz4
    mov dword [r14 + rcx * 4], 0
    inc ecx
    jmp .xz3
.xz4:
    inc r13d
    jmp .xz
.xzd:
    cmp qword D_DATA, 0
    je .lost
    cmp dword D_LEN, 1
    jg .notlost
.lost:
    mov rdi, D_ST
    mov rsi, D_PCM
    mov edx, D_N
    mov ecx, D_LM
    call celt_decode_lost
    jmp .retfs
.notlost:
    cmp qword D_DEC, 0
    jne .hd
    lea rdi, [rbp - DEC_EC]
    mov rsi, D_DATA
    mov edx, D_LEN
    call ec_dec_init
    lea rax, [rbp - DEC_EC]
    mov D_DEC, rax
.hd:
    mov r15, D_DEC
    cmp dword D_C, 1
    jne .c2
    mov rcx, D_OLDBE
    mov edx, [rbx + M_NBEBANDS]
    xor eax, eax
.c1:
    cmp eax, edx
    jge .c2
    lea r8d, [rax + rdx]
    movss xmm0, [rcx + rax * 4]
    maxss xmm0, [rcx + r8 * 4]
    movss [rcx + rax * 4], xmm0
    inc eax
    jmp .c1
.c2:
    mov eax, D_LEN
    shl eax, 3
    mov D_TOTAL, eax
    EC_TELL r15
    mov D_TELL, eax
    xor ecx, ecx
    cmp eax, D_TOTAL
    jl .si1
    mov ecx, 1
    jmp .si2
.si1:
    cmp eax, 1
    jne .si2
    mov rdi, r15
    mov esi, 15
    call ec_dec_bit_logp
    mov ecx, eax
.si2:
    mov D_SILENCE, ecx
    test ecx, ecx
    jz .pf
    mov eax, D_LEN
    shl eax, 3
    mov D_TELL, eax
    mov ecx, eax
    EC_TELL r15
    sub ecx, eax
    add [r15 + EC_NBITS], ecx
.pf:
    mov dword D_PGAIN, 0
    mov dword D_PPITCH, 0
    mov dword D_PTAP, 0
    cmp dword D_START, 0
    jne .tr
    mov eax, D_TELL
    add eax, 16
    cmp eax, D_TOTAL
    jg .tr
    mov rdi, r15
    mov esi, 1
    call ec_dec_bit_logp
    test eax, eax
    jz .pf2
    mov rdi, r15
    mov esi, 6
    call ec_dec_uint
    mov r13d, eax               ; octave
    mov rdi, r15
    lea esi, [rax + 4]
    call ec_dec_bits
    mov ecx, r13d
    mov edx, 16
    shl edx, cl
    lea eax, [rax + rdx - 1]
    mov D_PPITCH, eax
    mov rdi, r15
    mov esi, 3
    call ec_dec_bits
    mov r13d, eax               ; qg
    EC_TELL r15
    add eax, 2
    cmp eax, D_TOTAL
    jg .pf1
    mov rdi, r15
    lea rsi, [o_tapset_icdf]
    mov edx, 2
    call ec_dec_icdf
    mov D_PTAP, eax
.pf1:
    inc r13d
    cvtsi2ss xmm0, r13d
    movss xmm1, [f_09375]
    mulss xmm1, xmm0
    movss D_PGAIN, xmm1
.pf2:
    EC_TELL r15
    mov D_TELL, eax
.tr:
    mov dword D_TRANS, 0
    cmp dword D_LM, 0
    jle .tr1
    mov eax, D_TELL
    add eax, 3
    cmp eax, D_TOTAL
    jg .tr1
    mov rdi, r15
    mov esi, 3
    call ec_dec_bit_logp
    mov D_TRANS, eax
    EC_TELL r15
    mov D_TELL, eax
.tr1:
    xor eax, eax
    cmp dword D_TRANS, 0
    je .tr2
    mov eax, D_M
.tr2:
    mov D_SHORT, eax
    xor r8d, r8d                ; intra
    mov eax, D_TELL
    add eax, 3
    cmp eax, D_TOTAL
    jg .in
    mov rdi, r15
    mov esi, 3
    call ec_dec_bit_logp
    mov r8d, eax
.in:
    mov rdi, rbx
    mov esi, D_START
    mov edx, D_END
    mov rcx, D_OLDBE
    mov r9, r15
    sub rsp, 16
    mov eax, D_C
    mov [rsp], rax
    mov eax, D_LM
    mov [rsp + 8], rax
    call unquant_coarse_energy
    add rsp, 16
    mov edi, D_START
    mov esi, D_END
    mov edx, D_TRANS
    lea rcx, [rbp - DEC_TF]
    mov r8d, D_LM
    mov r9, r15
    call tf_decode
    EC_TELL r15
    mov D_TELL, eax
    mov dword D_SPREAD, 2
    add eax, 4
    cmp eax, D_TOTAL
    jg .sp
    mov rdi, r15
    lea rsi, [o_spread_icdf]
    mov edx, 5
    call ec_dec_icdf
    mov D_SPREAD, eax
.sp:
    ; init_caps
    xor ecx, ecx
.cap:
    cmp ecx, [rbx + M_NBEBANDS]
    jge .capd
    mov rdx, [rbx + M_EBANDS]
    movsx eax, word [rdx + rcx * 2 + 2]
    movsx edx, word [rdx + rcx * 2]
    sub eax, edx
    push rcx
    mov ecx, D_LM
    shl eax, cl
    pop rcx
    mov r8d, eax                ; N
    mov eax, D_LM
    add eax, eax
    add eax, D_C
    dec eax
    imul eax, [rbx + M_NBEBANDS]
    add eax, ecx
    mov rdx, [rbx + M_CACHE + PC_CAPS]
    movzx eax, byte [rdx + rax]
    add eax, 64
    imul eax, D_C
    imul eax, r8d
    sar eax, 2
    mov [rbp - DEC_CAP + rcx * 4], eax
    inc ecx
    jmp .cap
.capd:
    mov dword D_DLOGP, 6
    shl dword D_TOTAL, 3
    mov rdi, r15
    call ec_tell_frac
    mov D_TELL, eax
    mov eax, D_START
    mov D_I, eax
.dy:
    mov ecx, D_I
    cmp ecx, D_END
    jge .dyd
    mov rdx, [rbx + M_EBANDS]
    movsx eax, word [rdx + rcx * 2 + 2]
    movsx edx, word [rdx + rcx * 2]
    sub eax, edx
    imul eax, D_C
    mov ecx, D_LM
    shl eax, cl
    mov D_WIDTH, eax
    lea ecx, [rax * 8]
    cmp eax, 48
    jge .dq
    mov eax, 48
.dq:
    cmp eax, ecx
    jle .dq1
    mov eax, ecx
.dq1:
    mov D_QUANTA, eax
    mov eax, D_DLOGP
    mov D_DLL, eax
    mov dword D_BOOST, 0
.dl:
    mov eax, D_DLL
    shl eax, 3
    add eax, D_TELL
    cmp eax, D_TOTAL
    jge .dld
    mov ecx, D_I
    mov eax, D_BOOST
    cmp eax, [rbp - DEC_CAP + rcx * 4]
    jge .dld
    mov rdi, r15
    mov esi, D_DLL
    call ec_dec_bit_logp
    mov r13d, eax
    mov rdi, r15
    call ec_tell_frac
    mov D_TELL, eax
    test r13d, r13d
    jz .dld
    mov eax, D_QUANTA
    add D_BOOST, eax
    sub D_TOTAL, eax
    mov dword D_DLL, 1
    jmp .dl
.dld:
    mov ecx, D_I
    mov eax, D_BOOST
    mov [rbp - DEC_OFFS + rcx * 4], eax
    test eax, eax
    jle .dyn
    mov eax, D_DLOGP
    dec eax
    cmp eax, 2
    jge .dy1
    mov eax, 2
.dy1:
    mov D_DLOGP, eax
.dyn:
    inc dword D_I
    jmp .dy
.dyd:
    mov dword D_TRIM, 5
    mov eax, D_TELL
    add eax, 48
    cmp eax, D_TOTAL
    jg .tm
    mov rdi, r15
    lea rsi, [o_trim_icdf]
    mov edx, 7
    call ec_dec_icdf
    mov D_TRIM, eax
.tm:
    mov rdi, r15
    call ec_tell_frac
    mov ecx, D_LEN
    shl ecx, 6
    sub ecx, eax
    dec ecx
    mov D_BITS, ecx
    xor eax, eax
    cmp dword D_TRANS, 0
    je .ac
    cmp dword D_LM, 2
    jl .ac
    mov edx, D_LM
    add edx, 2
    shl edx, 3
    cmp ecx, edx
    jl .ac
    mov eax, 8
.ac:
    mov D_ACR, eax
    sub D_BITS, eax
    ; compute_allocation(mode, start, end, offsets, cap, trim, &intensity, &dual, bits, &balance,
    ;                    pulses, fine_quant, fine_priority, C, LM, dec, 0, 0)
    sub rsp, 96
    lea rax, D_INTENS
    mov [rsp], rax
    lea rax, D_DUAL
    mov [rsp + 8], rax
    mov eax, D_BITS
    mov [rsp + 16], rax
    lea rax, D_BAL
    mov [rsp + 24], rax
    lea rax, [rbp - DEC_PULSES]
    mov [rsp + 32], rax
    lea rax, [rbp - DEC_FQ]
    mov [rsp + 40], rax
    lea rax, [rbp - DEC_FP]
    mov [rsp + 48], rax
    mov eax, D_C
    mov [rsp + 56], rax
    mov eax, D_LM
    mov [rsp + 64], rax
    mov [rsp + 72], r15
    mov qword [rsp + 80], 0
    mov qword [rsp + 88], 0
    mov rdi, rbx
    mov esi, D_START
    mov edx, D_END
    lea rcx, [rbp - DEC_OFFS]
    lea r8, [rbp - DEC_CAP]
    mov r9d, D_TRIM
    call compute_allocation
    add rsp, 96
    mov D_CB, eax
    ; energia fine
    sub rsp, 16
    mov eax, D_C
    mov [rsp], rax
    mov rdi, rbx
    mov esi, D_START
    mov edx, D_END
    mov rcx, D_OLDBE
    lea r8, [rbp - DEC_FQ]
    mov r9, r15
    call unquant_fine_energy
    add rsp, 16
    ; quant_all_bands(0, mode, start, end, X, Y, cmask, NULL, pulses, short, spread, dual, intensity,
    ;                 tf_res, total, balance, dec, LM, codedBands, &rng)
    sub rsp, 112
    lea rax, [rbp - DEC_CMASK]
    mov [rsp], rax
    mov qword [rsp + 8], 0
    lea rax, [rbp - DEC_PULSES]
    mov [rsp + 16], rax
    mov eax, D_SHORT
    mov [rsp + 24], rax
    mov eax, D_SPREAD
    mov [rsp + 32], rax
    mov eax, D_DUAL
    mov [rsp + 40], rax
    mov eax, D_INTENS
    mov [rsp + 48], rax
    lea rax, [rbp - DEC_TF]
    mov [rsp + 56], rax
    mov eax, D_LEN
    shl eax, 6
    sub eax, D_ACR
    mov [rsp + 64], rax
    mov eax, D_BAL
    mov [rsp + 72], rax
    mov [rsp + 80], r15
    mov eax, D_LM
    mov [rsp + 88], rax
    mov eax, D_CB
    mov [rsp + 96], rax
    mov rax, D_ST
    add rax, CD_RNG
    mov [rsp + 104], rax
    xor edi, edi
    mov rsi, rbx
    mov edx, D_START
    mov ecx, D_END
    lea r8, [rbp - DEC_X]
    xor r9d, r9d
    cmp dword D_C, 2
    jne .qa1
    mov eax, D_N
    lea r9, [r8 + rax * 4]
.qa1:
    call quant_all_bands
    add rsp, 112
    mov dword D_ACO, 0
    cmp dword D_ACR, 0
    jle .ef
    mov rdi, r15
    mov esi, 1
    call ec_dec_bits
    mov D_ACO, eax
.ef:
    ; unquant_energy_finalise(mode, start, end, oldBandE, fq, fp, len*8 - tell, dec, C)
    sub rsp, 32
    EC_TELL r15
    mov ecx, D_LEN
    shl ecx, 3
    sub ecx, eax
    mov [rsp], rcx
    mov [rsp + 8], r15
    mov eax, D_C
    mov [rsp + 16], rax
    mov rdi, rbx
    mov esi, D_START
    mov edx, D_END
    mov rcx, D_OLDBE
    lea r8, [rbp - DEC_FQ]
    lea r9, [rbp - DEC_FP]
    call unquant_energy_finalise
    add rsp, 32
    cmp dword D_ACO, 0
    je .l2a
    ; anti_collapse(mode, X, cmask, LM, C, N, start, end, oldBandE, oldLogE, oldLogE2, pulses, rng)
    sub rsp, 64
    mov eax, D_START
    mov [rsp], rax
    mov eax, D_END
    mov [rsp + 8], rax
    mov rax, D_OLDBE
    mov [rsp + 16], rax
    mov rax, D_OLDLE
    mov [rsp + 24], rax
    mov rax, D_OLDLE2
    mov [rsp + 32], rax
    lea rax, [rbp - DEC_PULSES]
    mov [rsp + 40], rax
    mov rax, D_ST
    mov eax, [rax + CD_RNG]
    mov [rsp + 48], rax
    mov rdi, rbx
    lea rsi, [rbp - DEC_X]
    lea rdx, [rbp - DEC_CMASK]
    mov ecx, D_LM
    mov r8d, D_C
    mov r9d, D_N
    call anti_collapse
    add rsp, 64
.l2a:
    mov rdi, rbx
    mov esi, D_START
    mov edx, D_END
    lea rcx, [rbp - DEC_BANDE]
    mov r8, D_OLDBE
    mov r9d, D_C
    call log2Amp
    cmp dword D_SILENCE, 0
    je .syn
    mov ecx, D_C
    imul ecx, [rbx + M_NBEBANDS]
    mov rdx, D_OLDBE
    mov r8d, [f_m28]
    xor eax, eax
.sl:
    cmp eax, ecx
    jge .syn
    mov dword [rbp - DEC_BANDE + rax * 4], 0
    mov [rdx + rax * 4], r8d
    inc eax
    jmp .sl
.syn:
    ; sintesi
    sub rsp, 16
    mov eax, D_M
    mov [rsp], rax
    mov rdi, rbx
    lea rsi, [rbp - DEC_X]
    lea rdx, [rbp - DEC_FREQ]
    lea rcx, [rbp - DEC_BANDE]
    mov r8d, D_EFFEND
    mov r9d, D_C
    call denormalise_bands
    add rsp, 16
    xor r13d, r13d
.mv:
    cmp r13d, D_CC
    jge .mvd
    mov rdi, D_DMEM0
    test r13d, r13d
    jz .mv1
    mov rdi, D_DMEM1
.mv1:
    mov eax, D_N
    lea rsi, [rdi + rax * 4]
    mov ecx, DECODE_BUFFER_SIZE
    sub ecx, eax
    rep movsd
    inc r13d
    jmp .mv
.mvd:
    xor r13d, r13d
.fz:
    cmp r13d, D_C
    jge .fzd
    mov eax, r13d
    imul eax, D_N
    lea r14, [rbp - DEC_FREQ]
    lea r14, [r14 + rax * 4]
    mov rdx, [rbx + M_EBANDS]
    mov ecx, D_START
    movsx eax, word [rdx + rcx * 2]
    imul eax, D_M
    xor ecx, ecx
.fz1:
    cmp ecx, eax
    jge .fz2
    mov dword [r14 + rcx * 4], 0
    inc ecx
    jmp .fz1
.fz2:
    mov ecx, D_EFFEND
    movsx ecx, word [rdx + rcx * 2]
    imul ecx, D_M               ; bound
    mov r8, D_ST
    cmp dword [r8 + CD_DOWNS], 1
    je .fz3
    mov eax, D_N
    cdq
    idiv dword [r8 + CD_DOWNS]
    cmp ecx, eax
    jle .fz3
    mov ecx, eax
.fz3:
    cmp ecx, D_N
    jge .fz4
    mov dword [r14 + rcx * 4], 0
    inc ecx
    jmp .fz3
.fz4:
    inc r13d
    jmp .fz
.fzd:
    mov eax, MAX_PERIOD
    sub eax, D_N
    add eax, DECODE_BUFFER_SIZE - MAX_PERIOD
    mov rcx, D_DMEM0
    lea rcx, [rcx + rax * 4]
    mov [rbp - DEC_OUTSYN], rcx
    mov rcx, D_DMEM1
    lea rcx, [rcx + rax * 4]
    mov [rbp - DEC_OUTSYN + 8], rcx
    mov ecx, D_N
    lea rdx, [rbp - DEC_FREQ]
    cmp dword D_CC, 2
    jne .m1
    cmp dword D_C, 1
    jne .m1
    xor eax, eax
.m0:
    cmp eax, ecx
    jge .m1
    lea r8d, [rax + rcx]
    mov r9d, [rdx + rax * 4]
    mov [rdx + r8 * 4], r9d
    inc eax
    jmp .m0
.m1:
    cmp dword D_CC, 1
    jne .m3
    cmp dword D_C, 2
    jne .m3
    xor eax, eax
.m2:
    cmp eax, ecx
    jge .m3
    lea r8d, [rax + rcx]
    movss xmm0, [rdx + rax * 4]
    addss xmm0, [rdx + r8 * 4]
    mulss xmm0, [f_half]
    movss [rdx + rax * 4], xmm0
    inc eax
    jmp .m2
.m3:
    sub rsp, 16
    mov eax, D_LM
    mov [rsp], rax
    lea r8, [rbp - 272]         ; overlap_mem[0], [1] contigui (D_OVL0, D_OVL1)
    mov rdi, rbx
    mov esi, D_SHORT
    lea rdx, [rbp - DEC_FREQ]
    lea rcx, [rbp - DEC_OUTSYN]
    mov r9d, D_CC
    call compute_inv_mdcts
    add rsp, 16
    ; postfiltro
    mov r12, D_ST
    xor r13d, r13d
.pc:
    cmp r13d, D_CC
    jge .pcd
    mov eax, 15
    cmp [r12 + CD_PP], eax
    jge .pc1
    mov [r12 + CD_PP], eax
.pc1:
    cmp [r12 + CD_PPO], eax
    jge .pc2
    mov [r12 + CD_PPO], eax
.pc2:
    mov r14, [rbp - DEC_OUTSYN + r13 * 8]
    sub rsp, 32
    mov eax, [r12 + CD_PT]
    mov [rsp], rax
    mov rax, [rbx + M_WINDOW]
    mov [rsp + 8], rax
    mov eax, [r12 + CD_OVERLAP]
    mov [rsp + 16], rax
    mov rdi, r14
    mov rsi, r14
    mov edx, [r12 + CD_PPO]
    mov ecx, [r12 + CD_PP]
    mov r8d, [rbx + M_SHORTSIZE]
    movss xmm0, [r12 + CD_PGO]
    movss xmm1, [r12 + CD_PG]
    mov r9d, [r12 + CD_PTO]
    call comb_filter
    add rsp, 32
    cmp dword D_LM, 0
    je .pc3
    sub rsp, 32
    mov eax, D_PTAP
    mov [rsp], rax
    mov rax, [rbx + M_WINDOW]
    mov [rsp + 8], rax
    mov eax, [rbx + M_OVERLAP]
    mov [rsp + 16], rax
    mov eax, [rbx + M_SHORTSIZE]
    lea rdi, [r14 + rax * 4]
    mov rsi, rdi
    mov edx, [r12 + CD_PP]
    mov ecx, D_PPITCH
    mov r8d, D_N
    sub r8d, eax
    movss xmm0, [r12 + CD_PG]
    movss xmm1, D_PGAIN
    mov r9d, [r12 + CD_PT]
    call comb_filter
    add rsp, 32
.pc3:
    inc r13d
    jmp .pc
.pcd:
    mov eax, [r12 + CD_PP]
    mov [r12 + CD_PPO], eax
    mov eax, [r12 + CD_PG]
    mov [r12 + CD_PGO], eax
    mov eax, [r12 + CD_PT]
    mov [r12 + CD_PTO], eax
    mov eax, D_PPITCH
    mov [r12 + CD_PP], eax
    mov eax, D_PGAIN
    mov [r12 + CD_PG], eax
    mov eax, D_PTAP
    mov [r12 + CD_PT], eax
    cmp dword D_LM, 0
    je .pe
    mov eax, D_PPITCH
    mov [r12 + CD_PPO], eax
    mov eax, D_PGAIN
    mov [r12 + CD_PGO], eax
    mov eax, D_PTAP
    mov [r12 + CD_PTO], eax
.pe:
    ; energie per il prossimo fotogramma
    mov ecx, [rbx + M_NBEBANDS]
    mov rdx, D_OLDBE
    cmp dword D_C, 1
    jne .e1
    xor eax, eax
.e0:
    cmp eax, ecx
    jge .e1
    lea r8d, [rax + rcx]
    mov r9d, [rdx + rax * 4]
    mov [rdx + r8 * 4], r9d
    inc eax
    jmp .e0
.e1:
    lea r10d, [rcx * 2]         ; 2*nb
    mov r8, D_OLDLE
    mov r9, D_OLDLE2
    mov r11, D_BGLE
    cmp dword D_TRANS, 0
    jne .e3
    cvtsi2ss xmm2, dword D_M
    mulss xmm2, [f_0001]
    xor eax, eax
.e2:
    cmp eax, r10d
    jge .e4
    mov esi, [r8 + rax * 4]
    mov [r9 + rax * 4], esi
    mov esi, [rdx + rax * 4]
    mov [r8 + rax * 4], esi
    movss xmm0, [r11 + rax * 4]
    addss xmm0, xmm2
    minss xmm0, [rdx + rax * 4]
    movss [r11 + rax * 4], xmm0
    inc eax
    jmp .e2
.e3:
    xor eax, eax
.e3a:
    cmp eax, r10d
    jge .e4
    movss xmm0, [r8 + rax * 4]
    minss xmm0, [rdx + rax * 4]
    movss [r8 + rax * 4], xmm0
    inc eax
    jmp .e3a
.e4:
    mov esi, [f_m28]
    xor r13d, r13d              ; c < 2
.e5:
    mov eax, r13d
    imul eax, ecx               ; base c*nb
    xor edi, edi
.e6:
    cmp edi, D_START
    jge .e7
    lea r14d, [rax + rdi]
    mov dword [rdx + r14 * 4], 0
    mov [r8 + r14 * 4], esi
    mov [r9 + r14 * 4], esi
    inc edi
    jmp .e6
.e7:
    mov edi, D_END
.e8:
    cmp edi, ecx
    jge .e9
    lea r14d, [rax + rdi]
    mov dword [rdx + r14 * 4], 0
    mov [r8 + r14 * 4], esi
    mov [r9 + r14 * 4], esi
    inc edi
    jmp .e8
.e9:
    inc r13d
    cmp r13d, 2
    jl .e5
    mov eax, [r15 + EC_RNG]
    mov [r12 + CD_RNG], eax
    ; deenfasi
    sub rsp, 16
    lea rax, [r12 + CD_PREMEM]
    mov [rsp], rax
    lea rdi, [rbp - DEC_OUTSYN]
    mov rsi, D_PCM
    mov edx, D_N
    mov ecx, D_CC
    mov r8d, [r12 + CD_DOWNS]
    lea r9, [rbx + M_PREEMPH]
    call deemphasis
    add rsp, 16
    mov dword [r12 + CD_LOSS], 0
    EC_TELL r15
    mov ecx, D_LEN
    shl ecx, 3
    cmp eax, ecx
    jle .ok1
    mov eax, -3
    jmp .ret
.ok1:
    cmp dword [r15 + EC_ERROR], 0
    je .retfs
    mov dword [r12 + CD_ERROR], 1
.retfs:
    mov eax, D_FS
    mov rcx, D_ST
    cdq
    idiv dword [rcx + CD_DOWNS]
    jmp .ret
.badarg:
    mov eax, -1
.ret:
    add rsp, 17016
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; opus_custom_mode_create(Fs, frame_size, err) -> la modalita' statica 48000/960 (l'unica che serve)
global opus_custom_mode_create
opus_custom_mode_create:
    test rdx, rdx
    jz .r
    mov dword [rdx], 0
.r:
    lea rax, [o_mode]
    ret

; =============================================================================
;  Livello Opus (opus_decoder.c, opus.c): pacchetti, fotogrammi, modalita'
; =============================================================================
global celt_decoder_init, opus_decoder_init, opus_decode_native, opus_decode, opus_decode_float
extern silk_Get_Decoder_Size, silk_InitDecoder, silk_Decode

OD_CELTOFF  equ 0
OD_SILKOFF  equ 4
OD_CH       equ 8
OD_FS       equ 12
OD_DC       equ 16              ; silk_DecControlStruct: nChannelsAPI, nChannelsInternal, API_sampleRate,
                                ;   internalSampleRate, payloadSize_ms, prevPitchLag
OD_STREAMCH equ 40
OD_BW       equ 44
OD_MODE     equ 48
OD_PREVMODE equ 52
OD_FSIZE    equ 56
OD_PREVRED  equ 60
OD_RANGE    equ 64
OD_SIZE     equ 72
MODE_SILK   equ 1000
MODE_HYBRID equ 1001
MODE_CELT   equ 1002

; celt_size: esi = canali -> eax = byte del decodificatore CELT
celt_size:
    imul eax, esi, DECODE_BUFFER_SIZE + 120
    dec eax
    shl eax, 2
    add eax, 88 + 4 * 2 * 21 * 4
    imul ecx, esi, LPC_ORDER * 4
    add eax, ecx
    ret

; celt_reset: rdi = decodificatore CELT (OPUS_RESET_STATE)
celt_reset:
    push rdi
    mov esi, [rdi + CD_CHANNELS]
    call celt_size
    pop rdi
    mov r8, rdi
    lea rdx, [rdi + CD_RNG]
    sub eax, CD_RNG
    mov ecx, eax
    mov rdi, rdx
    xor eax, eax
    rep stosb
    ; oldLogE, oldLogE2 = -28
    mov eax, [r8 + CD_OVERLAP]
    add eax, DECODE_BUFFER_SIZE
    imul eax, [r8 + CD_CHANNELS]
    lea rdx, [r8 + CD_DMEM + rax * 4]
    mov eax, [r8 + CD_CHANNELS]
    imul eax, LPC_ORDER * 4
    add rdx, rax                ; oldBandE
    mov rcx, [r8 + CD_MODE]
    mov ecx, [rcx + M_NBEBANDS]
    lea rdx, [rdx + rcx * 8]    ; oldLogE
    shl ecx, 2                  ; 4*nb = oldLogE e oldLogE2
    mov eax, [f_m28]
.l:
    mov [rdx], eax
    add rdx, 4
    dec ecx
    jnz .l
    ret

; celt_decoder_init(st, Fs, channels) -> 0 o errore
celt_decoder_init:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    cmp edx, 2
    ja .bad
    mov esi, edx
    call celt_size
    mov ecx, eax
    mov rdi, rbx
    xor eax, eax
    rep stosb
    xor edi, edi
    xor esi, esi
    xor edx, edx
    call opus_custom_mode_create
    mov [rbx + CD_MODE], rax
    mov ecx, [rax + M_OVERLAP]
    mov [rbx + CD_OVERLAP], ecx
    mov [rbx + CD_CHANNELS], r13d
    mov [rbx + CD_STREAMCH], r13d
    mov ecx, [rax + M_EFFEBANDS]
    mov [rbx + CD_END], ecx
    mov dword [rbx + CD_START], 0
    mov dword [rbx + 32], 1     ; signalling
    mov rdi, rbx
    call celt_reset
    mov eax, 1                  ; fattore di sottocampionamento
    cmp r12d, 48000
    je .ds
    mov eax, 2
    cmp r12d, 24000
    je .ds
    mov eax, 3
    cmp r12d, 16000
    je .ds
    mov eax, 4
    cmp r12d, 12000
    je .ds
    mov eax, 6
    cmp r12d, 8000
    jne .bad
.ds:
    mov [rbx + CD_DOWNS], eax
    xor eax, eax
    jmp .r
.bad:
    mov eax, -1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; opus_decoder_init(st, Fs, channels)
opus_decoder_init:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    lea eax, [rdx - 1]
    cmp eax, 1
    ja .bad
    cmp esi, 48000
    je .ok
    cmp esi, 24000
    je .ok
    cmp esi, 16000
    je .ok
    cmp esi, 12000
    je .ok
    cmp esi, 8000
    jne .bad
.ok:
    lea rdi, [rsp]
    call silk_Get_Decoder_Size
    test eax, eax
    jnz .int
    mov eax, [rsp]
    add eax, 7
    and eax, -8
    mov [rsp + 4], eax          ; silk allineato
    mov esi, r13d
    call celt_size
    add eax, [rsp + 4]
    add eax, OD_SIZE
    mov ecx, eax
    mov rdi, rbx
    xor eax, eax
    rep stosb
    mov dword [rbx + OD_SILKOFF], OD_SIZE
    mov eax, [rsp + 4]
    add eax, OD_SIZE
    mov [rbx + OD_CELTOFF], eax
    mov [rbx + OD_CH], r13d
    mov [rbx + OD_STREAMCH], r13d
    mov [rbx + OD_FS], r12d
    mov [rbx + OD_DC + 8], r12d
    mov [rbx + OD_DC], r13d
    lea rdi, [rbx + OD_SIZE]
    call silk_InitDecoder
    test eax, eax
    jnz .int
    mov eax, [rbx + OD_CELTOFF]
    lea rdi, [rbx + rax]
    mov esi, r12d
    mov edx, r13d
    call celt_decoder_init
    test eax, eax
    jnz .int
    mov eax, [rbx + OD_CELTOFF]
    mov dword [rbx + rax + 32], 0   ; signalling = 0
    mov dword [rbx + OD_PREVMODE], 0
    mov eax, r12d
    xor edx, edx
    mov ecx, 400
    div ecx
    mov [rbx + OD_FSIZE], eax
    xor eax, eax
    jmp .r
.int:
    mov eax, -3
    jmp .r
.bad:
    mov eax, -1
.r:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; smooth_fade(in1, in2, out, overlap, channels, window, Fs)
smooth_fade:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rdx                ; out
    mov r11d, r8d               ; canali
    mov r10d, ecx               ; overlap
    mov eax, 48000
    xor edx, edx
    div dword [rsp + 48]        ; Fs
    mov r12d, eax               ; inc
    xor r13d, r13d              ; c
.c:
    cmp r13d, r11d
    jge .r
    xor r14d, r14d              ; i
.i:
    cmp r14d, r10d
    jge .cn
    mov eax, r14d
    imul eax, r12d
    movss xmm0, [r9 + rax * 4]
    mulss xmm0, xmm0            ; w
    mov eax, r14d
    imul eax, r11d
    add eax, r13d
    movaps xmm1, xmm0
    mulss xmm1, [rsi + rax * 4]
    movss xmm2, [f_one]
    subss xmm2, xmm0
    mulss xmm2, [rdi + rax * 4]
    addss xmm1, xmm2
    movss [r15 + rax * 4], xmm1
    inc r14d
    jmp .i
.cn:
    inc r13d
    jmp .c
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; parse_size: rdi = dati, esi = byte rimasti, rdx = short* -> eax = byte letti (-1 = errore)
parse_size:
    cmp esi, 1
    jl .bad
    movzx eax, byte [rdi]
    cmp eax, 252
    jae .two
    mov [rdx], ax
    mov eax, 1
    ret
.two:
    cmp esi, 2
    jl .bad
    movzx ecx, byte [rdi + 1]
    lea eax, [rax + rcx * 4]
    mov [rdx], ax
    mov eax, 2
    ret
.bad:
    mov word [rdx], -1
    mov eax, -1
    ret

; spf: al = TOC, esi = Fs -> eax = campioni per fotogramma (opus_packet_get_samples_per_frame)
spf:
    movzx ecx, al
    test cl, 0x80
    jz .n1
    shr ecx, 3
    and ecx, 3
    mov eax, esi
    shl eax, cl
    xor edx, edx
    mov ecx, 400
    div ecx
    ret
.n1:
    mov edx, ecx
    and edx, 0x60
    cmp edx, 0x60
    jne .silk
    mov eax, esi
    xor edx, edx
    test cl, 0x08
    jz .h1
    mov ecx, 50
    div ecx
    ret
.h1:
    mov ecx, 100
    div ecx
    ret
.silk:
    shr ecx, 3
    and ecx, 3
    cmp ecx, 3
    jne .s1
    imul eax, esi, 60
    xor edx, edx
    mov ecx, 1000
    div ecx
    ret
.s1:
    mov eax, esi
    shl eax, cl
    xor edx, edx
    mov ecx, 100
    div ecx
    ret

; packet_parse(data, len, self_delimited, out_toc, size[48], payload_offset) -> numero di fotogrammi o errore
; rdi, esi, edx, rcx, r8 = size, r9 = payload_offset
packet_parse:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov r12, rdi                ; data0
    mov [rsp], rcx              ; out_toc
    mov r13, r8                 ; size
    mov [rsp + 8], r9           ; payload_offset
    mov [rsp + 16], edx         ; self_delimited
    mov al, [rdi]
    push rsi
    mov esi, 48000
    call spf
    pop rsi
    mov [rsp + 20], eax         ; framesize
    mov dword [rsp + 24], 0     ; cbr
    movzx eax, byte [r12]
    mov [rsp + 28], eax         ; toc
    lea rbx, [r12 + 1]          ; data
    lea r14d, [rsi - 1]         ; len
    mov r15d, r14d              ; last_size
    and eax, 3
    cmp eax, 1
    je .c1
    cmp eax, 2
    je .c2
    cmp eax, 3
    je .c3
    mov ebp, 1                  ; count
    jmp .sd
.c1:
    mov ebp, 2
    mov dword [rsp + 24], 1
    cmp dword [rsp + 16], 0
    jne .sd
    test r14d, 1
    jnz .inv
    mov eax, r14d
    sar eax, 1
    mov [r13], ax
    mov r15d, eax
    jmp .sd
.c2:
    mov ebp, 2
    mov rdi, rbx
    mov esi, r14d
    mov rdx, r13
    call parse_size
    sub r14d, eax
    movsx ecx, word [r13]
    test ecx, ecx
    js .inv
    cmp ecx, r14d
    jg .inv
    movsxd rax, eax
    add rbx, rax
    mov r15d, r14d
    sub r15d, ecx
    jmp .sd
.c3:
    cmp r14d, 1
    jl .inv
    movzx eax, byte [rbx]
    inc rbx
    mov ebp, eax
    and ebp, 0x3F
    jz .inv
    mov ecx, [rsp + 20]
    imul ecx, ebp
    cmp ecx, 5760
    jg .inv
    dec r14d
    mov [rsp + 32], eax         ; ch
    test eax, 0x40
    jz .np
    xor edx, edx                ; padding
.pd:
    cmp r14d, 0
    jle .inv
    movzx ecx, byte [rbx]
    inc rbx
    dec r14d
    cmp ecx, 255
    jne .pd1
    add edx, 254
    jmp .pd
.pd1:
    add edx, ecx
    sub r14d, edx
.np:
    test r14d, r14d
    js .inv
    xor eax, eax
    test dword [rsp + 32], 0x80
    setz al
    mov [rsp + 24], eax         ; cbr
    test eax, eax
    jnz .cbr
    mov r15d, r14d
    xor ecx, ecx
.vb:
    lea eax, [rbp - 1]
    cmp ecx, eax
    jge .vbd
    push rcx
    push rcx
    mov rdi, rbx
    mov esi, r14d
    lea rdx, [r13 + rcx * 2]
    call parse_size
    pop rcx
    pop rcx
    sub r14d, eax
    movsx edx, word [r13 + rcx * 2]
    test edx, edx
    js .inv
    cmp edx, r14d
    jg .inv
    movsxd rax, eax
    add rbx, rax
    sub r15d, eax
    sub r15d, edx
    inc ecx
    jmp .vb
.vbd:
    test r15d, r15d
    js .inv
    jmp .sd
.cbr:
    cmp dword [rsp + 16], 0
    jne .sd
    mov eax, r14d
    cdq
    idiv ebp
    mov r15d, eax
    imul eax, ebp
    cmp eax, r14d
    jne .inv
    xor ecx, ecx
.cb:
    lea eax, [rbp - 1]
    cmp ecx, eax
    jge .sd
    mov [r13 + rcx * 2], r15w
    inc ecx
    jmp .cb
.sd:
    cmp dword [rsp + 16], 0
    je .nsd
    lea rdx, [r13 + rbp * 2 - 2]
    mov rdi, rbx
    mov esi, r14d
    call parse_size
    sub r14d, eax
    movsx ecx, word [r13 + rbp * 2 - 2]
    test ecx, ecx
    js .inv
    cmp ecx, r14d
    jg .inv
    movsxd rax, eax
    add rbx, rax
    cmp dword [rsp + 24], 0
    je .sd2
    imul ecx, ebp
    cmp ecx, r14d
    jg .inv
    movzx eax, word [r13 + rbp * 2 - 2]
    xor ecx, ecx
.sd1:
    lea edx, [rbp - 1]
    cmp ecx, edx
    jge .fin
    mov [r13 + rcx * 2], ax
    inc ecx
    jmp .sd1
.sd2:
    cmp ecx, r15d
    jg .inv
    jmp .fin
.nsd:
    cmp r15d, 1275
    jg .inv
    mov [r13 + rbp * 2 - 2], r15w
.fin:
    mov rax, [rsp]
    test rax, rax
    jz .f1
    mov ecx, [rsp + 28]
    mov [rax], cl
.f1:
    mov rax, [rsp + 8]
    test rax, rax
    jz .f2
    mov rcx, rbx
    sub rcx, r12
    mov [rax], ecx
.f2:
    mov eax, ebp
    jmp .r
.inv:
    mov eax, -4
.r:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------------------------
; opus_decode_frame(st, data, len, pcm, frame_size, decode_fec) -> campioni o errore
%define S_ST        [rbp - 48]
%define S_DATA      [rbp - 56]
%define S_PCM       [rbp - 64]
%define S_LEN       [rbp - 68]
%define S_FSZ       [rbp - 72]
%define S_FEC       [rbp - 76]
%define S_F20       [rbp - 80]
%define S_F10       [rbp - 84]
%define S_F5        [rbp - 88]
%define S_F25       [rbp - 92]
%define S_AUDIO     [rbp - 96]
%define S_MODE      [rbp - 100]
%define S_TRANS     [rbp - 104]
%define S_START     [rbp - 108]
%define S_RED       [rbp - 112]
%define S_REDB      [rbp - 116]
%define S_C2S       [rbp - 120]
%define S_RRNG      [rbp - 124]
%define S_CELTRET   [rbp - 128]
%define S_SILK      [rbp - 136]
%define S_CELT      [rbp - 144]
%define S_DECODED   [rbp - 148]
%define S_PCMPTR    [rbp - 160]
%define S_SFS       [rbp - 164]
%define S_CH        [rbp - 168]
%define S_NB        [rbp - 172]
FR_DEC      equ 240             ; ec_dec locale
FR_TRANS    equ 2400            ; pcm_transition (float)
FR_RED      equ 4400            ; redundant_audio (float)
FR_SILK     equ 16000           ; pcm_silk (int16)

opus_decode_frame:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 15976
    mov S_ST, rdi
    mov S_DATA, rsi
    mov S_LEN, edx
    mov S_PCM, rcx
    mov S_FSZ, r8d
    mov S_FEC, r9d
    mov r12, rdi
    mov eax, [r12 + OD_CELTOFF]
    lea rax, [r12 + rax]
    mov S_CELT, rax
    mov eax, [r12 + OD_SILKOFF]
    lea rax, [r12 + rax]
    mov S_SILK, rax
    mov eax, [r12 + OD_CH]
    mov S_CH, eax
    mov eax, [r12 + OD_FS]
    xor edx, edx
    mov ecx, 50
    div ecx
    mov S_F20, eax
    sar eax, 1
    mov S_F10, eax
    sar eax, 1
    mov S_F5, eax
    sar eax, 1
    mov S_F25, eax
    mov ecx, S_FSZ
    cmp ecx, eax
    jl .small
    cmp dword S_LEN, 1
    jg .l1
    mov qword S_DATA, 0
    mov eax, [r12 + OD_FSIZE]
    cmp ecx, eax
    jle .l1
    mov S_FSZ, eax
.l1:
    cmp qword S_DATA, 0
    je .nodata
    mov eax, [r12 + OD_FSIZE]
    mov S_AUDIO, eax
    mov eax, [r12 + OD_MODE]
    mov S_MODE, eax
    lea rdi, [rbp - FR_DEC]
    mov rsi, S_DATA
    mov edx, S_LEN
    call ec_dec_init
    jmp .l2
.nodata:
    mov eax, S_FSZ
    mov S_AUDIO, eax
    mov eax, [r12 + OD_PREVMODE]
    test eax, eax
    jnz .nd1
    mov ecx, S_AUDIO            ; nessun fotogramma prima: silenzio
    imul ecx, S_CH
    mov rdi, S_PCM
    xor eax, eax
    rep stosd
    mov eax, S_AUDIO
    jmp .ret
.nd1:
    mov S_MODE, eax
    mov eax, S_FSZ
    cmp eax, S_F20
    jle .l2
    cmp dword S_MODE, MODE_SILK
    je .l2
    mov dword S_NB, 0           ; perdita lunga: a pezzi di 20 ms
.nd2:
    mov rdi, S_ST
    xor esi, esi
    xor edx, edx
    mov rcx, S_PCM
    mov r8d, S_F20
    xor r9d, r9d
    call opus_decode_frame
    cmp eax, S_F20
    jne .int
    imul eax, S_CH
    shl rax, 2
    add S_PCM, rax
    mov eax, S_F20
    add S_NB, eax
    mov eax, S_NB
    cmp eax, S_FSZ
    jl .nd2
    mov eax, S_FSZ
    jmp .ret
.l2:
    mov dword S_TRANS, 0
    cmp qword S_DATA, 0
    je .l3
    mov eax, [r12 + OD_PREVMODE]
    test eax, eax
    jle .l3
    cmp dword S_MODE, MODE_CELT
    jne .t1
    cmp eax, MODE_CELT
    je .l3
    cmp dword [r12 + OD_PREVRED], 0
    jne .l3
    jmp .t2
.t1:
    cmp eax, MODE_CELT
    jne .l3
.t2:
    mov dword S_TRANS, 1
    cmp dword S_MODE, MODE_CELT
    jne .l3
    mov r8d, S_F5
    cmp r8d, S_AUDIO
    jle .t3
    mov r8d, S_AUDIO
.t3:
    mov rdi, S_ST
    xor esi, esi
    xor edx, edx
    lea rcx, [rbp - FR_TRANS]
    xor r9d, r9d
    call opus_decode_frame
.l3:
    mov eax, S_AUDIO
    cmp eax, S_FSZ
    jg .badarg
    mov S_FSZ, eax
    ; --- SILK
    cmp dword S_MODE, MODE_CELT
    je .nosilk
    cmp dword [r12 + OD_PREVMODE], MODE_CELT
    jne .s1
    mov rdi, S_SILK
    call silk_InitDecoder
.s1:
    mov eax, S_AUDIO
    imul eax, eax, 1000
    xor edx, edx
    div dword [r12 + OD_FS]
    cmp eax, 10
    jge .s2
    mov eax, 10
.s2:
    mov [r12 + OD_DC + 16], eax     ; payloadSize_ms
    cmp qword S_DATA, 0
    je .s4
    mov eax, [r12 + OD_STREAMCH]
    mov [r12 + OD_DC + 4], eax      ; nChannelsInternal
    mov eax, 16000
    cmp dword S_MODE, MODE_SILK
    jne .s3
    mov ecx, [r12 + OD_BW]
    cmp ecx, 1101
    jne .s3a
    mov eax, 8000
    jmp .s3
.s3a:
    cmp ecx, 1102
    jne .s3
    mov eax, 12000
.s3:
    mov [r12 + OD_DC + 12], eax     ; internalSampleRate
.s4:
    mov r14d, 1                     ; lost_flag
    cmp qword S_DATA, 0
    je .s5
    mov r14d, S_FEC
    add r14d, r14d
.s5:
    mov dword S_DECODED, 0
    lea rax, [rbp - FR_SILK]
    mov S_PCMPTR, rax
.sl:
    xor ecx, ecx
    cmp dword S_DECODED, 0
    sete cl
    sub rsp, 16
    lea rax, S_SFS
    mov [rsp], rax
    mov rdi, S_SILK
    lea rsi, [r12 + OD_DC]
    mov edx, r14d
    lea r8, [rbp - FR_DEC]
    mov r9, S_PCMPTR
    call silk_Decode
    add rsp, 16
    test eax, eax
    jz .sl2
    test r14d, r14d
    jz .invpk
    mov eax, S_FSZ
    mov S_SFS, eax
    imul eax, S_CH
    mov ecx, eax
    mov rdi, S_PCMPTR
    xor eax, eax
    rep stosw
.sl2:
    mov eax, S_SFS
    imul eax, S_CH
    add rax, rax
    add S_PCMPTR, rax
    mov eax, S_SFS
    add S_DECODED, eax
    mov eax, S_DECODED
    cmp eax, S_FSZ
    jl .sl
.nosilk:
    ; --- ridondanza
    mov dword S_START, 0
    mov dword S_RED, 0
    mov dword S_REDB, 0
    mov dword S_C2S, 0
    mov dword S_RRNG, 0
    cmp dword S_FEC, 0
    jne .r9
    cmp dword S_MODE, MODE_CELT
    je .r9
    cmp qword S_DATA, 0
    je .r9
    lea rdi, [rbp - FR_DEC]
    EC_TELL rdi
    add eax, 17
    cmp dword [r12 + OD_MODE], MODE_HYBRID
    jne .r1
    add eax, 20
.r1:
    mov ecx, S_LEN
    shl ecx, 3
    cmp eax, ecx
    jg .r9
    mov dword S_RED, 1
    cmp dword S_MODE, MODE_HYBRID
    jne .r2
    lea rdi, [rbp - FR_DEC]
    mov esi, 12
    call ec_dec_bit_logp
    mov S_RED, eax
.r2:
    cmp dword S_RED, 0
    je .r9
    lea rdi, [rbp - FR_DEC]
    mov esi, 1
    call ec_dec_bit_logp
    mov S_C2S, eax
    cmp dword S_MODE, MODE_HYBRID
    jne .r3
    lea rdi, [rbp - FR_DEC]
    mov esi, 256
    call ec_dec_uint
    add eax, 2
    jmp .r4
.r3:
    lea rdi, [rbp - FR_DEC]
    EC_TELL rdi
    add eax, 7
    sar eax, 3
    mov ecx, S_LEN
    sub ecx, eax
    mov eax, ecx
.r4:
    mov S_REDB, eax
    sub S_LEN, eax
    lea rdi, [rbp - FR_DEC]
    EC_TELL rdi
    mov ecx, S_LEN
    shl ecx, 3
    cmp ecx, eax
    jge .r5
    mov dword S_LEN, 0
    mov dword S_REDB, 0
    mov dword S_RED, 0
.r5:
    mov eax, S_REDB
    sub [rbp - FR_DEC + EC_STORAGE], eax
.r9:
    cmp dword S_MODE, MODE_CELT
    je .eb
    mov dword S_START, 17
.eb:
    mov eax, 21
    mov ecx, [r12 + OD_BW]
    cmp ecx, 1101
    jne .eb1
    mov eax, 13
    jmp .eb3
.eb1:
    cmp ecx, 1102
    je .eb2
    cmp ecx, 1103
    jne .eb2a
.eb2:
    mov eax, 17
    jmp .eb3
.eb2a:
    cmp ecx, 1104
    jne .eb3
    mov eax, 19
.eb3:
    mov r13, S_CELT
    mov [r13 + CD_END], eax
    mov eax, [r12 + OD_STREAMCH]
    mov [r13 + CD_STREAMCH], eax
    cmp dword S_RED, 0
    je .tr0
    mov dword S_TRANS, 0
.tr0:
    cmp dword S_TRANS, 0
    je .tr1
    cmp dword S_MODE, MODE_CELT
    je .tr1
    mov r8d, S_F5
    cmp r8d, S_AUDIO
    jle .tr0a
    mov r8d, S_AUDIO
.tr0a:
    mov rdi, S_ST
    xor esi, esi
    xor edx, edx
    lea rcx, [rbp - FR_TRANS]
    xor r9d, r9d
    call opus_decode_frame
.tr1:
    cmp dword S_RED, 0
    je .cs
    cmp dword S_C2S, 0
    je .cs
    mov dword [r13 + CD_START], 0
    call .redundant
.cs:
    mov eax, S_START
    mov [r13 + CD_START], eax
    cmp dword S_MODE, MODE_SILK
    je .silkonly
    mov r8d, S_F20
    cmp r8d, S_FSZ
    jle .cs1
    mov r8d, S_FSZ
.cs1:
    mov eax, S_MODE
    cmp eax, [r12 + OD_PREVMODE]
    je .cs2
    cmp dword [r12 + OD_PREVMODE], 0
    jle .cs2
    cmp dword [r12 + OD_PREVRED], 0
    jne .cs2
    push r8
    push r8
    mov rdi, r13
    call celt_reset
    pop r8
    pop r8
.cs2:
    mov rdi, r13
    mov rsi, S_DATA
    cmp dword S_FEC, 0
    je .cs3
    xor esi, esi
.cs3:
    mov edx, S_LEN
    mov rcx, S_PCM
    lea r9, [rbp - FR_DEC]
    call celt_decode_with_ec
    mov S_CELTRET, eax
    jmp .mix
.silkonly:
    mov dword S_CELTRET, 0
    mov ecx, S_FSZ
    imul ecx, S_CH
    mov rdi, S_PCM
    xor eax, eax
    rep stosd
    cmp dword [r12 + OD_PREVMODE], MODE_HYBRID
    jne .mix
    cmp dword S_RED, 0
    je .so1
    cmp dword S_C2S, 0
    je .so1
    cmp dword [r12 + OD_PREVRED], 0
    jne .mix
.so1:
    mov dword [r13 + CD_START], 0
    mov rdi, r13
    lea rsi, [o_silence]
    mov edx, 2
    mov rcx, S_PCM
    mov r8d, S_F25
    xor r9d, r9d
    call celt_decode_with_ec
.mix:
    cmp dword S_MODE, MODE_CELT
    je .w
    mov ecx, S_FSZ
    imul ecx, S_CH
    mov rdi, S_PCM
    xor eax, eax
.mx:
    cmp eax, ecx
    jge .w
    movsx edx, word [rbp - FR_SILK + rax * 2]
    cvtsi2ss xmm0, edx
    mulss xmm0, [f_inv32768]
    addss xmm0, [rdi + rax * 4]
    movss [rdi + rax * 4], xmm0
    inc eax
    jmp .mx
.w:
    mov rax, [r13 + CD_MODE]
    mov r15, [rax + M_WINDOW]   ; finestra
    cmp dword S_RED, 0
    je .w2
    cmp dword S_C2S, 0
    jne .w1
    mov rdi, r13
    call celt_reset
    mov dword [r13 + CD_START], 0
    call .redundant
    ; smooth_fade(pcm + ch*(fsz - F25), red + ch*F25, pcm + ch*(fsz - F25), F25, ch, window, Fs)
    mov eax, S_FSZ
    sub eax, S_F25
    imul eax, S_CH
    mov rdi, S_PCM
    lea rdi, [rdi + rax * 4]
    mov rdx, rdi
    mov eax, S_F25
    imul eax, S_CH
    lea rsi, [rbp - FR_RED]
    lea rsi, [rsi + rax * 4]
    call .fade
    jmp .w2
.w1:
    mov ecx, S_F25
    imul ecx, S_CH
    lea rsi, [rbp - FR_RED]
    mov rdi, S_PCM
    rep movsd
    mov eax, S_F25
    imul eax, S_CH
    lea rdi, [rbp - FR_RED]
    lea rdi, [rdi + rax * 4]
    mov rsi, S_PCM
    lea rsi, [rsi + rax * 4]
    mov rdx, rsi
    call .fade
.w2:
    cmp dword S_TRANS, 0
    je .fin
    mov eax, S_AUDIO
    cmp eax, S_F5
    jl .w3
    mov ecx, S_F25
    imul ecx, S_CH
    lea rsi, [rbp - FR_TRANS]
    mov rdi, S_PCM
    rep movsd
    mov eax, S_F25
    imul eax, S_CH
    lea rdi, [rbp - FR_TRANS]
    lea rdi, [rdi + rax * 4]
    mov rsi, S_PCM
    lea rsi, [rsi + rax * 4]
    mov rdx, rsi
    call .fade
    jmp .fin
.w3:
    lea rdi, [rbp - FR_TRANS]
    mov rsi, S_PCM
    mov rdx, rsi
    call .fade
.fin:
    xor eax, eax
    cmp dword S_LEN, 1
    jle .fin1
    mov eax, [rbp - FR_DEC + EC_RNG]
    xor eax, S_RRNG
.fin1:
    mov [r12 + OD_RANGE], eax
    mov eax, S_MODE
    mov [r12 + OD_PREVMODE], eax
    xor eax, eax
    cmp dword S_RED, 0
    je .fin2
    cmp dword S_C2S, 0
    jne .fin2
    mov eax, 1
.fin2:
    mov [r12 + OD_PREVRED], eax
    mov eax, S_CELTRET
    test eax, eax
    js .ret
    mov eax, S_AUDIO
    jmp .ret
.small:
    mov eax, -2
    jmp .ret
.badarg:
    mov eax, -1
    jmp .ret
.int:
    mov eax, -3
    jmp .ret
.invpk:
    mov eax, -4
.ret:
    add rsp, 15976
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
; .redundant: decodifica il fotogramma CELT ridondante in FR_RED (r13 = CELT)
.redundant:
    sub rsp, 8
    mov rdi, r13
    mov rsi, S_DATA
    mov eax, S_LEN
    add rsi, rax
    mov edx, S_REDB
    lea rcx, [rbp - FR_RED]
    mov r8d, S_F5
    xor r9d, r9d
    call celt_decode_with_ec
    mov eax, [r13 + CD_RNG]
    mov S_RRNG, eax
    add rsp, 8
    ret
; .fade: rdi = in1, rsi = in2, rdx = out, per F25 campioni (finestra in r15)
.fade:
    sub rsp, 24
    mov eax, [r12 + OD_FS]
    mov [rsp], rax
    mov ecx, S_F25
    mov r8d, S_CH
    mov r9, r15
    call smooth_fade
    add rsp, 24
    ret

; opus_decode_native(st, data, len, pcm, frame_size, decode_fec, self_delimited, packet_offset)
opus_decode_native:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 152                ; size[48] e locali
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov r15, rcx
    mov [rbp - 48], r8d         ; frame_size
    mov [rbp - 52], r9d         ; decode_fec
    cmp r9d, 1
    ja .bad
    test r14d, r14d
    jz .lost
    test r13, r13
    jz .lost
    test r14d, r14d
    js .bad
    mov al, [r13]               ; modo, banda, campioni, canali dal TOC
    mov ecx, MODE_CELT
    test al, 0x80
    jnz .m1
    mov ecx, MODE_SILK
    mov dl, al
    and dl, 0x60
    cmp dl, 0x60
    jne .m1
    mov ecx, MODE_HYBRID
.m1:
    mov [r12 + OD_MODE], ecx
    movzx eax, byte [r13]
    test al, 0x80
    jz .b1
    mov ecx, eax
    shr ecx, 5
    and ecx, 3
    add ecx, 1102
    cmp ecx, 1102
    jne .b3
    mov ecx, 1101
    jmp .b3
.b1:
    mov edx, eax
    and edx, 0x60
    cmp edx, 0x60
    jne .b2
    mov ecx, 1104
    test al, 0x10
    jz .b3
    mov ecx, 1105
    jmp .b3
.b2:
    mov ecx, eax
    shr ecx, 5
    and ecx, 3
    add ecx, 1101
.b3:
    mov [r12 + OD_BW], ecx
    mov al, [r13]
    mov esi, [r12 + OD_FS]
    call spf
    mov [r12 + OD_FSIZE], eax
    movzx eax, byte [r13]
    shr eax, 2
    and eax, 1
    inc eax
    mov [r12 + OD_STREAMCH], eax
    mov rdi, r13
    mov esi, r14d
    mov edx, [rbp + 16]         ; self_delimited
    lea rcx, [rbp - 56]         ; toc
    lea r8, [rbp - 160]         ; size[48]
    lea r9, [rbp - 60]          ; offset
    call packet_parse
    test eax, eax
    js .r
    mov [rbp - 64], eax         ; count
    mov ecx, [rbp - 60]
    add r13, rcx
    mov [rbp - 68], ecx         ; tot_offset
    imul eax, [r12 + OD_FSIZE]
    cmp eax, [rbp - 48]
    jg .small
    mov dword [rbp - 72], 0     ; nb_samples
    xor ebx, ebx
.f:
    cmp ebx, [rbp - 64]
    jge .fd
    mov rdi, r12
    mov rsi, r13
    movsx edx, word [rbp - 160 + rbx * 2]
    mov rcx, r15
    mov r8d, [rbp - 48]
    sub r8d, [rbp - 72]
    mov r9d, [rbp - 52]
    call opus_decode_frame
    test eax, eax
    js .r
    movsx rdx, word [rbp - 160 + rbx * 2]
    add r13, rdx
    add [rbp - 68], edx
    mov ecx, eax
    imul ecx, [r12 + OD_CH]
    lea r15, [r15 + rcx * 4]
    add [rbp - 72], eax
    inc ebx
    jmp .f
.fd:
    mov rax, [rbp + 24]         ; packet_offset
    test rax, rax
    jz .fd1
    mov ecx, [rbp - 68]
    mov [rax], ecx
.fd1:
    mov eax, [rbp - 72]
    jmp .r
.lost:
    mov rdi, r12
    xor esi, esi
    xor edx, edx
    mov rcx, r15
    mov r8d, [rbp - 48]
    xor r9d, r9d
    call opus_decode_frame
    jmp .r
.small:
    mov eax, -2
    jmp .r
.bad:
    mov eax, -1
.r:
    add rsp, 152
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; opus_decode_float(st, data, len, pcm, frame_size, decode_fec)
opus_decode_float:
    sub rsp, 24
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    call opus_decode_native
    add rsp, 24
    ret

; opus_decode(st, data, len, pcm16, frame_size, decode_fec): come sopra, poi in interi a 16 bit
opus_decode:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    sub rsp, 46104              ; float[5760*2]
    test r8d, r8d
    js .bad
    mov r12, rcx
    mov r13, rdi
    lea rcx, [rsp + 16]
    sub rsp, 16
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    call opus_decode_native
    add rsp, 16
    test eax, eax
    jle .r
    mov ecx, eax
    imul ecx, [r13 + OD_CH]
    xor edx, edx
.c:
    cmp edx, ecx
    jge .r
    movss xmm0, [rsp + 16 + rdx * 4]
    mulss xmm0, [f_32768]
    maxss xmm0, [f_m32768]
    minss xmm0, [f_32767]
    cvtss2sd xmm0, xmm0         ; floor(x + 0.5) come il riferimento
    addsd xmm0, [d_half]
    cvttsd2si r8d, xmm0
    cvtsi2sd xmm1, r8d
    comisd xmm1, xmm0
    jbe .c1
    dec r8d
.c1:
    mov [r12 + rdx * 2], r8w
    inc edx
    jmp .c
.bad:
    mov eax, -1
.r:
    add rsp, 46104
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

%endif
