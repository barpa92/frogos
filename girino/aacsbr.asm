; =============================================================================
;  Girino - aacsbr.asm: SBR dell'AAC (HE-AAC, ISO/IEC 14496-3 4.6.18)
;
;  Traduzione di tools/aac/sbrc.c: banchi QMF della norma (matrici calcolate
;  all'avvio), tabelle delle frequenze, filtro inverso, guadagni, rumore e
;  sinusoidi come FFmpeg; stesse operazioni in doppia precisione nello stesso
;  ordine del modello. Il PS (HE-AACv2) e' in aacps.asm.
;  Usato solo da aac.asm: sbr_init(rdi = stato), sbr_extension(rdi = stato,
;  rsi = elemento, edx = crc, ecx = byte), sbr_apply(rdi = stato, rsi = elemento).
; =============================================================================
bits 64
default rel

%include "aacst.inc"

AAC_MAXCH   equ 8
AAC_MAXEL   equ 8

extern aac_gb, aac_huff
extern cos512, sbr_offset, sbr_qmfwin, sbr_noise
extern hsbr0, hsbr1, hsbr2, hsbr3, hsbr4, hsbr5, hsbr6, hsbr7, hsbr8, hsbr9
extern ps_read, ps_apply
global sbr_init, sbr_extension, sbr_apply

%macro GB 1
    mov ecx, %1
    call aac_gb
%endmacro

; arrotonda xmm a float e torna in double
%macro F32 1
    cvtsd2ss %1, %1
    cvtss2sd %1, %1
%endmacro

section .rodata
align 16
s_sign:     dq 0x8000000000000000, 0
s_zero:     dq 0
s_one:      dq 1.0
s_two:      dq 2.0
s_half:     dq 0.5
s_1_64:     dq 0.015625
s_sqrt2:    dq 1.4142135623730951
s_log2e:    dq 1.4426950408889634
s_ln2:      dq 0.6931471805599453
s_iw:       dq 0.76923076923076923077
s_warped:   dq 1.32715174233856803909, 1.18509277094158210129, 1.11987160404675912501
s_bwtab:    dq 0.0, 0.75, 0.9, 0.98
s_0_6:      dq 0.6
s_0_75:     dq 0.75
s_0_25:     dq 0.25
s_0_90625:  dq 0.90625
s_0_09375:  dq 0.09375
s_1e20:     dq 1e20
s_1_000001: dq 1.000001
s_16:       dq 16.0
s_limgain:  dq 0.70795, 1.0, 1.41254, 10000000000.0
s_fltmin:   dq 1.17549435082228750797e-38
s_flteps:   dq 1.1920928955078125e-07
s_1e5:      dq 100000.0
s_boost:    dq 1.584893192
s_hsmooth:  dq 0.33333333333333, 0.30150283239582, 0.21816949906249
            dq 0.11516383427084, 0.03183050093751
s_cl2:      db 0, 1, 2, 2, 3, 3

section .bss
alignb 16
sbr_qa:     resq 32*64*2            ; analisi: 2 exp(i pi (k+1/2)(2n-1/2)/64)
sbr_qs:     resq 128*64*2           ; sintesi: exp(i pi (k+1/2)(2n-255)/128) / 64
sbr_q_ok:   resd 1

section .text

; ---------------------------------------------------------------- avvio
; turnoff(rdi = h, rsi = d0, rdx = d1)
turnoff:
    mov dword [rdi+SH_start], 0
    mov dword [rdi+SH_ready], 0
    mov dword [rdi+SH_kx+4], 32
    mov dword [rdi+SH_m+4], 0
    mov dword [rsi+SC_e_a+4], -1
    mov dword [rdx+SC_e_a+4], -1
    mov dword [rdi+SH_start_freq], -1
    mov dword [rdi+SH_stop_freq], -1
    mov dword [rdi+SH_xover], -1
    mov dword [rdi+SH_freq_scale], -1
    mov dword [rdi+SH_alter_scale], -1
    mov dword [rdi+SH_noise_bands], -1
    ret

; sbr_init(rdi = stato)
sbr_init:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    cmp dword [sbr_q_ok], 0
    jne .q
    lea r8, [cos512]
    lea rdi, [sbr_qa]
    xor r12d, r12d                  ; k
.ak:
    xor r13d, r13d                  ; n
.an:
    lea eax, [r12*2+1]
    lea ecx, [r13*4-1]
    imul eax, ecx
    and eax, 511
    movsd xmm0, [r8+rax*8]
    mulsd xmm0, [s_two]
    movsd [rdi], xmm0
    sub eax, 128
    and eax, 511
    movsd xmm0, [r8+rax*8]
    mulsd xmm0, [s_two]
    movsd [rdi+8], xmm0
    add rdi, 16
    inc r13d
    cmp r13d, 64
    jl .an
    inc r12d
    cmp r12d, 32
    jl .ak
    lea rdi, [sbr_qs]
    xor r13d, r13d                  ; n
.sn:
    xor r12d, r12d                  ; k
.sk:
    lea eax, [r12*2+1]
    lea ecx, [r13*2-255]
    imul eax, ecx
    and eax, 511
    movsd xmm0, [r8+rax*8]
    mulsd xmm0, [s_1_64]
    movsd [rdi], xmm0
    sub eax, 128
    and eax, 511
    movsd xmm0, [r8+rax*8]
    mulsd xmm0, [s_1_64]
    movsd [rdi+8], xmm0
    add rdi, 16
    inc r12d
    cmp r12d, 64
    jl .sk
    inc r13d
    cmp r13d, 128
    jl .sn
    mov dword [sbr_q_ok], 1
.q: xor r12d, r12d
.h: imul eax, r12d, SH_SIZE
    lea rdi, [rbx+A_sh+rax]
    mov dword [rdi+SH_kx], 32
    lea rsi, [rbx+A_sc]
    mov rdx, rsi
    call turnoff
    inc r12d
    cmp r12d, AAC_MAXEL
    jl .h
    xor r12d, r12d
.c: imul rax, r12, SC_SIZE
    mov dword [rbx+A_sc+SC_e_a+4+rax], -1
    inc r12d
    cmp r12d, AAC_MAXCH
    jl .c
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- matematica
; sort16(rdi = uint16 v, esi = n), sorts16 (int16): inserzione
sort16:
    mov ecx, 1
.i: cmp ecx, esi
    jge .r
    mov edx, ecx
.j: test edx, edx
    jz .n
    movzx eax, word [rdi+rdx*2-2]
    movzx r8d, word [rdi+rdx*2]
    cmp eax, r8d
    jbe .n
    mov [rdi+rdx*2], ax
    mov [rdi+rdx*2-2], r8w
    dec edx
    jmp .j
.n: inc ecx
    jmp .i
.r: ret

sorts16:
    mov ecx, 1
.i: cmp ecx, esi
    jge .r
    mov edx, ecx
.j: test edx, edx
    jz .n
    movsx eax, word [rdi+rdx*2-2]
    movsx r8d, word [rdi+rdx*2]
    cmp eax, r8d
    jle .n
    mov [rdi+rdx*2], ax
    mov [rdi+rdx*2-2], r8w
    dec edx
    jmp .j
.n: inc ecx
    jmp .i
.r: ret

; dlog2(xmm0 > 0) -> xmm0; usa rax, rcx, rdx, xmm1-6
dlog2:
    movq rax, xmm0
    mov rcx, rax
    shr rcx, 52
    and ecx, 0x7ff
    sub ecx, 1023                   ; e
    mov rdx, 0x000fffffffffffff
    and rax, rdx
    mov rdx, 0x3ff0000000000000
    or rax, rdx
    movq xmm1, rax                  ; m
    ucomisd xmm1, [s_sqrt2]
    jbe .a
    mulsd xmm1, [s_half]
    inc ecx
.a: movapd xmm2, xmm1
    subsd xmm2, [s_one]
    addsd xmm1, [s_one]
    divsd xmm2, xmm1                ; t
    movapd xmm3, xmm2
    mulsd xmm3, xmm2                ; t2
    xorpd xmm4, xmm4                ; s
    mov edx, 27
.k: mulsd xmm4, xmm3
    movsd xmm5, [s_one]
    cvtsi2sd xmm6, edx
    divsd xmm5, xmm6
    addsd xmm4, xmm5
    sub edx, 2
    jg .k
    cvtsi2sd xmm0, ecx
    movsd xmm5, [s_two]
    mulsd xmm5, xmm2
    mulsd xmm5, xmm4
    mulsd xmm5, [s_log2e]
    addsd xmm0, xmm5
    ret

; dexp2(xmm0) -> xmm0; usa rax, rdx, xmm1-5
dexp2:
    cvttsd2si eax, xmm0
    cvtsi2sd xmm1, eax
    ucomisd xmm1, xmm0
    jbe .a
    dec eax
.a: cvtsi2sd xmm1, eax
    movapd xmm2, xmm0
    subsd xmm2, xmm1
    mulsd xmm2, [s_ln2]             ; x
    movsd xmm3, [s_one]             ; s
    mov edx, 20
.k: mulsd xmm3, xmm2
    cvtsi2sd xmm5, edx
    divsd xmm3, xmm5
    addsd xmm3, [s_one]
    dec edx
    jnz .k
    add eax, 1023
    shl rax, 52
    movq xmm0, rax
    mulsd xmm0, xmm3
    ret

; make_bands(rdi = int16 bande, esi = inizio, edx = fine, ecx = quante)
make_bands:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    cvtsi2sd xmm0, r13d
    cvtsi2sd xmm1, r12d
    divsd xmm0, xmm1
    F32 xmm0                        ; f32(stop / start)
    movsd xmm1, [s_one]
    cvtsi2sd xmm2, r14d
    divsd xmm1, xmm2
    F32 xmm1                        ; f32(1 / num)
    movsd [rsp], xmm1
    call dlog2
    mulsd xmm0, [rsp]               ; y * log2(b)
    call dexp2
    F32 xmm0
    movapd xmm7, xmm0               ; base
    cvtsi2sd xmm6, r12d             ; prod
    mov r8d, r12d                   ; prev
    xor ecx, ecx
    lea r9d, [r14-1]
.k: cmp ecx, r9d
    jge .d
    mulsd xmm6, xmm7
    F32 xmm6
    cvtsd2si eax, xmm6
    mov edx, eax
    sub edx, r8d
    mov [rbx+rcx*2], dx
    mov r8d, eax
    inc ecx
    jmp .k
.d: mov eax, r13d
    sub eax, r8d
    mov [rbx+r9*2], ax
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; log2b(edi = num, esi = den, xmm0 = mul) -> eax = lrint(f32(mul * f32(log2(f32(num / den)))))
log2b:
    sub rsp, 8
    movsd [rsp], xmm0
    cvtsi2sd xmm0, edi
    cvtsi2sd xmm1, esi
    divsd xmm0, xmm1
    F32 xmm0
    call dlog2
    F32 xmm0
    mulsd xmm0, [rsp]
    F32 xmm0
    cvtsd2si eax, xmm0
    add rsp, 8
    ret

; in_tab(rdi = int16 t, esi = ultimo, edx = v) -> eax
in_tab:
    xor ecx, ecx
.l: cmp ecx, esi
    jg .no
    movsx eax, word [rdi+rcx*2]
    cmp eax, edx
    je .si
    inc ecx
    jmp .l
.si:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; make_lim(rdi = h)
make_lim:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 32                     ; pb[7] int16
    mov rbx, rdi
    mov eax, [rbx+SH_lim_bands]
    test eax, eax
    jle .one
    lea rdx, [s_warped]
    movsd xmm7, [rdx+rax*8-8]
    F32 xmm7                        ; w
    movsd [rsp+16], xmm7
    mov eax, [rbx+SH_kx+4]
    mov [rsp], ax
    mov ecx, 1
.pb:
    cmp ecx, [rbx+SH_num_patches]
    jg .pbd
    movzx edx, byte [rbx+SH_patch_num+rcx-1]
    add dx, [rsp+rcx*2-2]
    mov [rsp+rcx*2], dx
    inc ecx
    jmp .pb
.pbd:
    mov ecx, [rbx+SH_n]             ; n[0]
    xor edx, edx
.cp:
    cmp edx, ecx
    jg .cpd
    mov ax, [rbx+SH_f_low+rdx*2]
    mov [rbx+SH_f_lim+rdx*2], ax
    inc edx
    jmp .cp
.cpd:
    mov edx, 1
.cp2:
    cmp edx, [rbx+SH_num_patches]
    jge .cp3
    mov ax, [rsp+rdx*2]
    lea r8d, [rcx+rdx]
    mov [rbx+SH_f_lim+r8*2], ax
    inc edx
    jmp .cp2
.cp3:
    lea rdi, [rbx+SH_f_lim]
    mov esi, [rbx+SH_num_patches]
    add esi, ecx
    call sort16
    mov eax, [rbx+SH_n]
    add eax, [rbx+SH_num_patches]
    dec eax
    mov [rbx+SH_n_lim], eax
    lea r12, [rbx+SH_f_lim+2]       ; in
    lea r13, [rbx+SH_f_lim]         ; out
.lp:
    mov eax, [rbx+SH_n_lim]
    lea rax, [rbx+SH_f_lim+rax*2]
    cmp r13, rax
    jae .ret
    movzx ebp, word [r12]           ; *in
    movzx eax, word [r13]           ; *out
    cvtsi2sd xmm0, eax
    mulsd xmm0, [rsp+16]
    F32 xmm0
    cvtsi2sd xmm1, ebp
    ucomisd xmm1, xmm0
    jb .c2
    add r13, 2
    mov [r13], bp
    add r12, 2
    jmp .lp
.c2:
    cmp ebp, eax
    je .c2y
    mov rdi, rsp
    mov esi, [rbx+SH_num_patches]
    mov edx, ebp
    call in_tab
    test eax, eax
    jnz .c3
.c2y:
    add r12, 2
    dec dword [rbx+SH_n_lim]
    jmp .lp
.c3:
    mov rdi, rsp
    mov esi, [rbx+SH_num_patches]
    movzx edx, word [r13]
    call in_tab
    test eax, eax
    jnz .c4
    mov [r13], bp
    add r12, 2
    dec dword [rbx+SH_n_lim]
    jmp .lp
.c4:
    add r13, 2
    mov [r13], bp
    add r12, 2
    jmp .lp
.one:
    mov ax, [rbx+SH_f_low]
    mov [rbx+SH_f_lim], ax
    mov eax, [rbx+SH_n]
    mov ax, [rbx+SH_f_low+rax*2]
    mov [rbx+SH_f_lim+2], ax
    mov dword [rbx+SH_n_lim], 1
.ret:
    add rsp, 32
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; make_master(rdi = h, esi = frequenza) -> eax = 0, -1
MM_DK   equ 0                       ; int16 dk[13] / vk0[49]
MM_VK0  equ 0
MM_VK1  equ 112
MM_HALF equ 224
MM_TWO  equ 228
MM_NB0  equ 232
MM_MAX  equ 236
MM_NB1  equ 240
MM_X    equ 248
MM_SIZE equ 264
make_master:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, MM_SIZE
    mov rbx, rdi
    mov ebp, esi                    ; rate
    lea r8, [sbr_offset]
    cmp esi, 16000
    je .o0
    cmp esi, 22050
    je .o1
    cmp esi, 24000
    je .o2
    cmp esi, 32000
    je .o3
    cmp esi, 44100
    je .o4
    cmp esi, 48000
    je .o4
    cmp esi, 64000
    je .o4
    cmp esi, 88200
    je .o5
    cmp esi, 96000
    je .o5
    cmp esi, 128000
    je .o5
    cmp esi, 176400
    je .o5
    cmp esi, 192000
    je .o5
    jmp .err
.o5: add r8, 16
.o4: add r8, 16
.o3: add r8, 16
.o2: add r8, 16
.o1: add r8, 16
.o0:
    mov ecx, 3000
    cmp ebp, 32000
    jl .t
    mov ecx, 4000
    cmp ebp, 64000
    jl .t
    mov ecx, 5000
.t: mov eax, ecx
    shl eax, 7
    mov edx, ebp
    shr edx, 1
    add eax, edx
    xor edx, edx
    div ebp
    mov r12d, eax                   ; start_min
    mov eax, ecx
    shl eax, 8
    mov edx, ebp
    shr edx, 1
    add eax, edx
    xor edx, edx
    div ebp
    mov r13d, eax                   ; stop_min
    mov eax, [rbx+SH_start_freq]
    movsx eax, byte [r8+rax]
    add eax, r12d
    mov [rbx+SH_k], eax
    mov eax, [rbx+SH_stop_freq]
    cmp eax, 14
    jl .s13
    je .s14
    mov eax, [rbx+SH_k]
    imul eax, eax, 3
    mov [rbx+SH_k+8], eax
    jmp .s
.s14:
    mov eax, [rbx+SH_k]
    add eax, eax
    mov [rbx+SH_k+8], eax
    jmp .s
.s13:
    mov [rbx+SH_k+8], r13d
    lea rdi, [rsp+MM_DK]
    mov esi, r13d
    mov edx, 64
    mov ecx, 13
    call make_bands
    lea rdi, [rsp+MM_DK]
    mov esi, 13
    call sorts16
    xor ecx, ecx
.s1:
    cmp ecx, [rbx+SH_stop_freq]
    jge .s
    movsx eax, word [rsp+MM_DK+rcx*2]
    add [rbx+SH_k+8], eax
    inc ecx
    jmp .s1
.s: cmp dword [rbx+SH_k+8], 64
    jle .s2
    mov dword [rbx+SH_k+8], 64
.s2:
    mov ecx, 48
    cmp ebp, 32000
    jle .mq
    mov ecx, 35
    cmp ebp, 44100
    je .mq
    mov ecx, 32
.mq:
    mov eax, [rbx+SH_k+8]
    sub eax, [rbx+SH_k]
    cmp eax, ecx
    jg .err
    cmp dword [rbx+SH_freq_scale], 0
    jne .fs
    ; scala lineare
    mov r12d, [rbx+SH_alter_scale]
    inc r12d                        ; dk
    mov eax, [rbx+SH_k+8]
    sub eax, [rbx+SH_k]
    mov edx, r12d
    and edx, 2
    add eax, edx
    mov ecx, r12d
    sar eax, cl
    add eax, eax
    mov [rbx+SH_n_master], eax
    test eax, eax
    jle .err
    cmp [rbx+SH_xover], eax
    jge .err
    mov ecx, 1
.l1:
    cmp ecx, eax
    jg .l2
    mov [rbx+SH_f_master+rcx*2], r12w
    inc ecx
    jmp .l1
.l2:
    mov edx, [rbx+SH_k+8]
    sub edx, [rbx+SH_k]
    imul eax, r12d
    sub edx, eax                    ; diff
    jge .l3
    dec word [rbx+SH_f_master+2]
    cmp edx, -1
    jge .l4
    dec word [rbx+SH_f_master+4]
    jmp .l4
.l3:
    jz .l4
    mov eax, [rbx+SH_n_master]
    inc word [rbx+SH_f_master+rax*2]
.l4:
    mov eax, [rbx+SH_k]
    mov [rbx+SH_f_master], ax
    mov ecx, 1
.l5:
    cmp ecx, [rbx+SH_n_master]
    jg .ok
    mov ax, [rbx+SH_f_master+rcx*2-2]
    add [rbx+SH_f_master+rcx*2], ax
    inc ecx
    jmp .l5
.fs:                                ; scala logaritmica
    mov eax, 7
    sub eax, [rbx+SH_freq_scale]
    mov [rsp+MM_HALF], eax
    mov eax, [rbx+SH_k+8]
    imul eax, eax, 49
    mov edx, [rbx+SH_k]
    imul edx, edx, 110
    mov dword [rsp+MM_TWO], 0
    mov ecx, [rbx+SH_k+8]
    cmp eax, edx
    jle .f1
    mov dword [rsp+MM_TWO], 1
    mov ecx, [rbx+SH_k]
    add ecx, ecx
.f1:
    mov [rbx+SH_k+4], ecx
    mov edi, ecx
    mov esi, [rbx+SH_k]
    cvtsi2sd xmm0, dword [rsp+MM_HALF]
    call log2b
    add eax, eax
    mov [rsp+MM_NB0], eax
    test eax, eax
    jle .err
    mov word [rsp+MM_VK0], 0
    lea rdi, [rsp+MM_VK0+2]
    mov esi, [rbx+SH_k]
    mov edx, [rbx+SH_k+4]
    mov ecx, eax
    call make_bands
    lea rdi, [rsp+MM_VK0+2]
    mov esi, [rsp+MM_NB0]
    call sorts16
    mov ecx, [rsp+MM_NB0]
    movsx eax, word [rsp+MM_VK0+rcx*2]
    mov [rsp+MM_MAX], eax
    mov eax, [rbx+SH_k]
    mov [rsp+MM_VK0], ax
    mov ecx, 1
.f2:
    cmp ecx, [rsp+MM_NB0]
    jg .f3
    movsx eax, word [rsp+MM_VK0+rcx*2]
    test eax, eax
    jle .err
    add ax, [rsp+MM_VK0+rcx*2-2]
    mov [rsp+MM_VK0+rcx*2], ax
    inc ecx
    jmp .f2
.f3:
    cmp dword [rsp+MM_TWO], 0
    je .one
    movsd xmm0, [s_one]             ; iw
    cmp dword [rbx+SH_alter_scale], 0
    je .f4
    movsd xmm0, [s_iw]
    F32 xmm0
.f4:
    cvtsi2sd xmm1, dword [rsp+MM_HALF]
    mulsd xmm1, xmm0
    F32 xmm1
    movsd [rsp+MM_X], xmm1
    cvtsi2sd xmm0, dword [rbx+SH_k+8]
    cvtsi2sd xmm1, dword [rbx+SH_k+4]
    divsd xmm0, xmm1
    F32 xmm0                        ; r
    call dlog2
    F32 xmm0
    mulsd xmm0, [rsp+MM_X]
    F32 xmm0
    cvtsd2si eax, xmm0
    add eax, eax
    mov [rsp+MM_NB1], eax
    lea rdi, [rsp+MM_VK1+2]
    mov esi, [rbx+SH_k+4]
    mov edx, [rbx+SH_k+8]
    mov ecx, eax
    call make_bands
    movsx r12d, word [rsp+MM_VK1+2] ; vdk1_min
    mov ecx, 2
.f5:
    cmp ecx, [rsp+MM_NB1]
    jg .f6
    movsx eax, word [rsp+MM_VK1+rcx*2]
    cmp eax, r12d
    jge .f5n
    mov r12d, eax
.f5n:
    inc ecx
    jmp .f5
.f6:
    cmp r12d, [rsp+MM_MAX]
    jge .f7
    lea rdi, [rsp+MM_VK1+2]
    mov esi, [rsp+MM_NB1]
    call sorts16
    mov ecx, [rsp+MM_NB1]
    movsx eax, word [rsp+MM_VK1+2]
    mov edx, [rsp+MM_MAX]
    sub edx, eax                    ; ch
    movsx r8d, word [rsp+MM_VK1+rcx*2]
    sub r8d, eax
    sar r8d, 1                      ; c2
    cmp r8d, edx
    jge .f6a
    mov edx, r8d
.f6a:
    add [rsp+MM_VK1+2], dx
    sub [rsp+MM_VK1+rcx*2], dx
.f7:
    lea rdi, [rsp+MM_VK1+2]
    mov esi, [rsp+MM_NB1]
    call sorts16
    mov eax, [rbx+SH_k+4]
    mov [rsp+MM_VK1], ax
    mov ecx, 1
.f8:
    cmp ecx, [rsp+MM_NB1]
    jg .f9
    movsx eax, word [rsp+MM_VK1+rcx*2]
    test eax, eax
    jle .err
    add ax, [rsp+MM_VK1+rcx*2-2]
    mov [rsp+MM_VK1+rcx*2], ax
    inc ecx
    jmp .f8
.f9:
    mov eax, [rsp+MM_NB0]
    add eax, [rsp+MM_NB1]
    mov [rbx+SH_n_master], eax
    cmp [rbx+SH_xover], eax
    jge .err
    xor ecx, ecx
.f10:
    cmp ecx, [rsp+MM_NB0]
    jg .f11
    mov ax, [rsp+MM_VK0+rcx*2]
    mov [rbx+SH_f_master+rcx*2], ax
    inc ecx
    jmp .f10
.f11:
    mov ecx, 1
    mov edx, [rsp+MM_NB0]
.f12:
    cmp ecx, [rsp+MM_NB1]
    jg .ok
    mov ax, [rsp+MM_VK1+rcx*2]
    lea r8d, [rdx+rcx]
    mov [rbx+SH_f_master+r8*2], ax
    inc ecx
    jmp .f12
.one:
    mov eax, [rsp+MM_NB0]
    mov [rbx+SH_n_master], eax
    cmp [rbx+SH_xover], eax
    jge .err
    xor ecx, ecx
.f13:
    cmp ecx, [rsp+MM_NB0]
    jg .ok
    mov ax, [rsp+MM_VK0+rcx*2]
    mov [rbx+SH_f_master+rcx*2], ax
    inc ecx
    jmp .f13
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, MM_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; patches(rdi = h, esi = frequenza) -> eax
patches:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov eax, 1000 << 11
    mov ecx, esi
    shr ecx, 1
    add eax, ecx
    xor edx, edx
    div esi
    mov r8d, eax                    ; goal
    mov r12d, -1                    ; last_k
    mov r13d, -1                    ; last_msb
    xor ebp, ebp                    ; sb
    mov r14d, [rbx+SH_k]            ; msb
    mov r15d, [rbx+SH_kx+4]         ; usb
    mov dword [rbx+SH_num_patches], 0
    mov eax, [rbx+SH_kx+4]
    add eax, [rbx+SH_m+4]
    mov r9d, [rbx+SH_n_master]      ; k
    cmp r8d, eax
    jge .lp
    xor r9d, r9d
.g: movzx eax, word [rbx+SH_f_master+r9*2]
    cmp eax, r8d
    jge .lp
    inc r9d
    jmp .g
.lp:
    xor r10d, r10d                  ; odd
    cmp r9d, r12d
    jne .a
    cmp r14d, r13d
    je .err
.a: mov r12d, r9d
    mov r13d, r14d
    mov ecx, r9d                    ; i
.i: cmp ecx, r9d
    je .ib
    mov eax, [rbx+SH_k]
    dec eax
    add eax, r14d
    sub eax, r10d
    cmp ebp, eax
    jle .id
.ib:
    movzx ebp, word [rbx+SH_f_master+rcx*2]
    mov r10d, ebp
    add r10d, [rbx+SH_k]
    and r10d, 1
    dec ecx
    jmp .i
.id:
    mov edx, [rbx+SH_num_patches]
    cmp edx, 5
    jg .err
    mov eax, ebp
    sub eax, r15d
    jg .n
    xor eax, eax
.n: mov [rbx+SH_patch_num+rdx], al
    mov r11d, [rbx+SH_k]
    sub r11d, r10d
    sub r11d, eax
    mov [rbx+SH_patch_start+rdx], r11b
    test eax, eax
    jle .n0
    mov r15d, ebp
    mov r14d, ebp
    inc dword [rbx+SH_num_patches]
    jmp .n1
.n0:
    mov r14d, [rbx+SH_kx+4]
.n1:
    movzx eax, word [rbx+SH_f_master+r9*2]
    sub eax, ebp
    cmp eax, 3
    jge .n2
    mov r9d, [rbx+SH_n_master]
.n2:
    mov eax, [rbx+SH_kx+4]
    add eax, [rbx+SH_m+4]
    cmp ebp, eax
    jne .lp
    mov edx, [rbx+SH_num_patches]
    cmp edx, 1
    jle .ok
    cmp byte [rbx+SH_patch_num+rdx-1], 3
    jae .ok
    dec dword [rbx+SH_num_patches]
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; make_derived(rdi = h, esi = frequenza, rdx = d0, rcx = d1) -> eax
make_derived:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov ebp, esi
    mov r12, rdx
    mov r13, rcx
    mov eax, [rbx+SH_n_master]
    sub eax, [rbx+SH_xover]
    mov [rbx+SH_n+4], eax
    lea ecx, [rax+1]
    sar ecx, 1
    mov [rbx+SH_n], ecx
    mov edx, [rbx+SH_xover]
    xor ecx, ecx
.c: cmp ecx, eax
    jg .cd
    lea r8d, [rdx+rcx]
    mov r9w, [rbx+SH_f_master+r8*2]
    mov [rbx+SH_f_high+rcx*2], r9w
    inc ecx
    jmp .c
.cd:
    movzx ecx, word [rbx+SH_f_high+rax*2]
    movzx edx, word [rbx+SH_f_high]
    sub ecx, edx
    mov [rbx+SH_m+4], ecx
    mov [rbx+SH_kx+4], edx
    add ecx, edx
    cmp ecx, 64
    jg .err
    cmp edx, 32
    jg .err
    mov [rbx+SH_f_low], dx
    and eax, 1                      ; temp
    mov ecx, 1
.l: cmp ecx, [rbx+SH_n]
    jg .ld
    lea r8d, [rcx*2]
    sub r8d, eax
    mov r9w, [rbx+SH_f_high+r8*2]
    mov [rbx+SH_f_low+rcx*2], r9w
    inc ecx
    jmp .l
.ld:
    mov edi, [rbx+SH_k+8]
    mov esi, [rbx+SH_kx+4]
    cvtsi2sd xmm0, dword [rbx+SH_noise_bands]
    call log2b
    cmp eax, 1
    jge .q1
    mov eax, 1
.q1:
    mov [rbx+SH_n_q], eax
    cmp eax, 5
    jle .q2
    mov dword [rbx+SH_n_q], 1
    jmp .err
.q2:
    mov ax, [rbx+SH_f_low]
    mov [rbx+SH_f_noise], ax
    xor r14d, r14d                  ; temp
    mov ecx, 1
.q3:
    cmp ecx, [rbx+SH_n_q]
    jg .q4
    mov eax, [rbx+SH_n]
    sub eax, r14d
    mov r8d, [rbx+SH_n_q]
    inc r8d
    sub r8d, ecx
    cdq
    idiv r8d
    add r14d, eax
    mov ax, [rbx+SH_f_low+r14*2]
    mov [rbx+SH_f_noise+rcx*2], ax
    inc ecx
    jmp .q3
.q4:
    mov rdi, rbx
    mov esi, ebp
    call patches
    test eax, eax
    jnz .err
    mov rdi, rbx
    call make_lim
    mov dword [r12+SC_f_noise], 0
    mov dword [r13+SC_f_noise], 0
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- lettura
; read_header(rdi = h); r15 = stato
read_header:
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov rbx, rdi
    mov r12d, [rbx+SH_lim_bands]    ; vecchio lim_bands
    movdqu xmm0, [rbx+SH_start_freq]
    movdqu [rsp], xmm0
    mov rax, [rbx+SH_start_freq+16]
    mov [rsp+16], rax
    mov dword [rbx+SH_start], 1
    mov dword [rbx+SH_ready], 0
    GB 1
    mov [rbx+SH_amp_res_hdr], eax
    GB 4
    mov [rbx+SH_start_freq], eax
    GB 4
    mov [rbx+SH_stop_freq], eax
    GB 3
    mov [rbx+SH_xover], eax
    GB 2
    GB 1
    mov r13d, eax                   ; x1
    GB 1
    shl eax, 1
    or r13d, eax                    ; x2 nel bit 1
    test r13d, 1
    jz .d1
    GB 2
    mov [rbx+SH_freq_scale], eax
    GB 1
    mov [rbx+SH_alter_scale], eax
    GB 2
    mov [rbx+SH_noise_bands], eax
    jmp .c
.d1:
    mov dword [rbx+SH_freq_scale], 2
    mov dword [rbx+SH_alter_scale], 1
    mov dword [rbx+SH_noise_bands], 2
.c: xor ecx, ecx
.cl:
    mov eax, [rsp+rcx*4]
    cmp eax, [rbx+SH_start_freq+rcx*4]
    jne .rs
    inc ecx
    cmp ecx, 6
    jl .cl
    jmp .x2
.rs:
    mov dword [rbx+SH_reset], 1
.x2:
    test r13d, 2
    jz .d2
    GB 2
    mov [rbx+SH_lim_bands], eax
    GB 2
    mov [rbx+SH_lim_gains], eax
    GB 1
    mov [rbx+SH_interpol], eax
    GB 1
    mov [rbx+SH_smoothing], eax
    jmp .e
.d2:
    mov dword [rbx+SH_lim_bands], 2
    mov dword [rbx+SH_lim_gains], 2
    mov dword [rbx+SH_interpol], 1
    mov dword [rbx+SH_smoothing], 1
.e: cmp [rbx+SH_lim_bands], r12d
    je .r
    cmp dword [rbx+SH_reset], 0
    jne .r
    mov rdi, rbx
    call make_lim
.r: add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

; helper di read_grid (rbx = d, r12d = ptr, ebp = lead)
ptr_bits:
    mov eax, [rbx+SC_num_env]
    lea rcx, [s_cl2]
    movzx ecx, byte [rcx+rax]
    call aac_gb
    mov r12d, eax
    ret
lead_env:                           ; t_env[i+1] = t_env[i] + 2 gb(2) + 2, i < lead
    xor r10d, r10d
.l: cmp r10d, ebp
    jge .r
    GB 2
    mov dl, [rbx+SC_t_env+r10]
    add eax, eax
    add dl, al
    add dl, 2
    mov [rbx+SC_t_env+r10+1], dl
    inc r10d
    jmp .l
.r: ret
freq_res_fw:                        ; freq_res[i+1] = gb(1), i < num_env
    xor r10d, r10d
.l: cmp r10d, [rbx+SC_num_env]
    jge .r
    GB 1
    mov [rbx+SC_freq_res+r10+1], al
    inc r10d
    jmp .l
.r: ret

; read_grid(rdi = h, rsi = d) -> eax = 0, -1
read_grid:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 16                     ; [rsp] old
    mov rbx, rsi                    ; d
    xor r12d, r12d                  ; ptr
    mov r13d, 16                    ; trail
    mov ebp, [rbx+SC_num_env]
    mov [rsp], ebp
    mov al, [rbx+SC_freq_res+rbp]
    mov [rbx+SC_freq_res], al
    mov eax, [rdi+SH_amp_res_hdr]
    mov [rbx+SC_amp_res], eax
    mov al, [rbx+SC_t_env+rbp]
    mov [rbx+SC_t_env_old], al
    GB 2
    mov r14d, eax                   ; fc
    cmp eax, 1
    je .fv
    cmp eax, 2
    je .vf
    cmp eax, 3
    je .vv
    ; FIXFIX
    GB 2
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    cmp eax, 5
    jg .err
    mov [rbx+SC_num_env], eax
    cmp eax, 1
    jne .ff1
    mov dword [rbx+SC_amp_res], 0
.ff1:
    mov byte [rbx+SC_t_env], 0
    mov byte [rbx+SC_t_env+rax], 16
    mov ecx, eax
    shr ecx, 1
    add ecx, 16
    xchg eax, ecx
    xor edx, edx
    div ecx                         ; trail
    xor edx, edx                    ; i
    lea r8d, [rcx-1]                ; lead
.ff2:
    cmp edx, r8d
    jge .ff3
    mov r9b, [rbx+SC_t_env+rdx]
    add r9b, al
    mov [rbx+SC_t_env+rdx+1], r9b
    inc edx
    jmp .ff2
.ff3:
    GB 1
    mov [rbx+SC_freq_res+1], al
    mov ecx, 1
.ff4:
    cmp ecx, [rbx+SC_num_env]
    jge .grid
    mov [rbx+SC_freq_res+rcx+1], al
    inc ecx
    jmp .ff4
.fv:                                ; FIXVAR
    GB 2
    add r13d, eax
    GB 2
    mov ebp, eax                    ; rtrail
    lea eax, [rbp+1]
    mov [rbx+SC_num_env], eax
    mov byte [rbx+SC_t_env], 0
    mov [rbx+SC_t_env+rax], r13b
.fv1:
    test ebp, ebp
    jle .fv2
    GB 2
    mov dl, [rbx+SC_t_env+rbp+1]
    add eax, eax
    sub dl, al
    sub dl, 2
    mov [rbx+SC_t_env+rbp], dl
    dec ebp
    jmp .fv1
.fv2:
    call ptr_bits
    xor r10d, r10d
.fv3:
    cmp r10d, [rbx+SC_num_env]
    jge .grid
    GB 1
    mov edx, [rbx+SC_num_env]
    sub edx, r10d
    mov [rbx+SC_freq_res+rdx], al
    inc r10d
    jmp .fv3
.vf:                                ; VARFIX
    GB 2
    mov [rbx+SC_t_env], al
    GB 2
    mov ebp, eax                    ; lead
    lea eax, [rbp+1]
    mov [rbx+SC_num_env], eax
    mov [rbx+SC_t_env+rax], r13b
    call lead_env
    call ptr_bits
    call freq_res_fw
    jmp .grid
.vv:                                ; VARVAR
    GB 2
    mov [rbx+SC_t_env], al
    GB 2
    add r13d, eax
    GB 2
    mov ebp, eax                    ; lead
    GB 2
    mov r11d, eax                   ; rtrail
    lea eax, [rbp+r11+1]
    cmp eax, 5
    jg .err
    mov [rbx+SC_num_env], eax
    mov [rbx+SC_t_env+rax], r13b
    call lead_env
    mov ebp, [rbx+SC_num_env]
    dec ebp                         ; i = nenv - 1
    mov r10d, [rbx+SC_num_env]
    sub r10d, r11d                  ; nenv - rtrail
.vv1:
    cmp ebp, r10d
    jl .vv2
    GB 2
    mov dl, [rbx+SC_t_env+rbp+1]
    add eax, eax
    sub dl, al
    sub dl, 2
    mov [rbx+SC_t_env+rbp], dl
    dec ebp
    jmp .vv1
.vv2:
    call ptr_bits
    call freq_res_fw
.grid:
    mov [rbx+SC_frame_class], r14d
    mov eax, [rbx+SC_num_env]
    inc eax
    cmp r12d, eax
    jg .err
    mov ecx, 1
.g1:
    cmp ecx, [rbx+SC_num_env]
    jg .g2
    mov al, [rbx+SC_t_env+rcx-1]
    cmp al, [rbx+SC_t_env+rcx]
    jae .err
    inc ecx
    jmp .g1
.g2:
    mov ecx, [rbx+SC_num_env]
    xor eax, eax
    cmp ecx, 1
    setg al
    inc eax
    mov [rbx+SC_num_noise], eax
    mov dl, [rbx+SC_t_env]
    mov [rbx+SC_t_q], dl
    mov dl, [rbx+SC_t_env+rcx]
    mov [rbx+SC_t_q+rax], dl
    cmp eax, 1
    jle .g3
    test r14d, r14d
    jnz .g4
    mov edx, ecx
    shr edx, 1
    jmp .g6
.g4:
    test r14d, 1
    jz .g5
    lea edx, [r12-1]
    cmp edx, 1
    jge .g4a
    mov edx, 1
.g4a:
    neg edx
    add edx, ecx
    jmp .g6
.g5:
    mov edx, 1
    test r12d, r12d
    jz .g6
    lea edx, [rcx-1]
    cmp r12d, 1
    je .g6
    lea edx, [r12-1]
.g6:
    mov dl, [rbx+SC_t_env+rdx]
    mov [rbx+SC_t_q+1], dl
.g3:
    xor eax, eax
    mov edx, [rbx+SC_e_a+4]
    cmp edx, [rsp]
    setne al
    neg eax
    mov [rbx+SC_e_a], eax
    mov dword [rbx+SC_e_a+4], -1
    test r12d, r12d
    jz .g8
    test r14d, 1
    jz .g7
    mov eax, ecx
    inc eax
    sub eax, r12d
    mov [rbx+SC_e_a+4], eax
    jmp .g8
.g7:
    cmp r14d, 2
    jne .g8
    cmp r12d, 1
    jle .g8
    lea eax, [r12-1]
    mov [rbx+SC_e_a+4], eax
.g8:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; copy_grid(rdi = dst, rsi = src)
copy_grid:
    mov ecx, [rdi+SC_num_env]
    mov al, [rdi+SC_freq_res+rcx]
    mov [rdi+SC_freq_res], al
    mov al, [rdi+SC_t_env+rcx]
    mov [rdi+SC_t_env_old], al
    xor eax, eax
    cmp [rdi+SC_e_a+4], ecx
    setne al
    neg eax
    mov [rdi+SC_e_a], eax
    mov rax, [rsi+SC_freq_res+1]
    mov [rdi+SC_freq_res+1], rax
    mov rax, [rsi+SC_t_env]
    mov [rdi+SC_t_env], rax
    mov al, [rsi+SC_t_env+8]
    mov [rdi+SC_t_env+8], al
    mov ax, [rsi+SC_t_q]
    mov [rdi+SC_t_q], ax
    mov al, [rsi+SC_t_q+2]
    mov [rdi+SC_t_q+2], al
    mov eax, [rsi+SC_num_env]
    mov [rdi+SC_num_env], eax
    mov eax, [rsi+SC_amp_res]
    mov [rdi+SC_amp_res], eax
    mov eax, [rsi+SC_num_noise]
    mov [rdi+SC_num_noise], eax
    mov eax, [rsi+SC_frame_class]
    mov [rdi+SC_frame_class], eax
    mov eax, [rsi+SC_e_a+4]
    mov [rdi+SC_e_a+4], eax
    ret

; read_dtdf(rdi = d)
read_dtdf:
    push rbx
    mov rbx, rdi
    xor r10d, r10d
.e: cmp r10d, [rbx+SC_num_env]
    jge .n
    GB 1
    mov [rbx+SC_df_env+r10], al
    inc r10d
    jmp .e
.n: xor r10d, r10d
.n1:
    cmp r10d, [rbx+SC_num_noise]
    jge .r
    GB 1
    mov [rbx+SC_df_noise+r10], al
    inc r10d
    jmp .n1
.r: pop rbx
    ret

; read_invf(rdi = h, rsi = d)
read_invf:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, rsi
    mov eax, [rbx+SC_invf]
    mov [rbx+SC_invf+5], eax
    mov al, [rbx+SC_invf+4]
    mov [rbx+SC_invf+9], al
    xor r10d, r10d
.l: cmp r10d, [r12+SH_n_q]
    jge .r
    GB 2
    mov [rbx+SC_invf+r10], al
    inc r10d
    jmp .l
.r: pop r12
    pop rbx
    ret

; read_env(rdi = h, rsi = d, edx = ch) -> eax = 0, -1
RE_BITS equ 0
RE_TH   equ 8
RE_FH   equ 16
RE_DELTA equ 24
RE_ODD  equ 28
RE_I    equ 32
RE_NB   equ 36
RE_SIZE equ 48
read_env:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, RE_SIZE
    mov r12, rdi                    ; h
    mov rbx, rsi                    ; d
    xor eax, eax
    cmp edx, 1
    jne .d
    cmp dword [r12+SH_coupling], 1
    sete al
.d: inc eax
    mov [rsp+RE_DELTA], eax
    mov eax, [r12+SH_n+4]
    and eax, 1
    mov [rsp+RE_ODD], eax
    cmp dword [r12+SH_coupling], 0
    je .nc
    test edx, edx
    jz .nc
    cmp dword [rbx+SC_amp_res], 0
    je .c1
    mov dword [rsp+RE_BITS], 5
    lea rax, [hsbr6]
    lea rcx, [hsbr7]
    jmp .t
.c1:
    mov dword [rsp+RE_BITS], 6
    lea rax, [hsbr2]
    lea rcx, [hsbr3]
    jmp .t
.nc:
    cmp dword [rbx+SC_amp_res], 0
    je .c2
    mov dword [rsp+RE_BITS], 6
    lea rax, [hsbr4]
    lea rcx, [hsbr5]
    jmp .t
.c2:
    mov dword [rsp+RE_BITS], 7
    lea rax, [hsbr0]
    lea rcx, [hsbr1]
.t: mov [rsp+RE_TH], rax
    mov [rsp+RE_FH], rcx
    mov dword [rsp+RE_I], 0
.i: mov ebp, [rsp+RE_I]
    cmp ebp, [rbx+SC_num_env]
    jge .done
    movzx eax, byte [rbx+SC_freq_res+rbp+1]
    mov eax, [r12+SH_n+rax*4]
    mov [rsp+RE_NB], eax
    imul r13d, ebp, 48              ; riga i
    lea r13, [rbx+SC_env_q+r13]     ; env_q[i]
    cmp byte [rbx+SC_df_env+rbp], 0
    je .df
    xor r14d, r14d                  ; j
.tj:
    cmp r14d, [rsp+RE_NB]
    jge .in
    movzx eax, byte [rbx+SC_freq_res+rbp+1]
    movzx ecx, byte [rbx+SC_freq_res+rbp]
    mov edx, r14d                   ; k = j
    cmp eax, ecx
    je .tk
    test eax, eax
    jz .tk0
    mov edx, r14d
    add edx, [rsp+RE_ODD]
    shr edx, 1
    jmp .tk
.tk0:
    xor edx, edx
    test r14d, r14d
    jz .tk
    lea edx, [r14*2]
    sub edx, [rsp+RE_ODD]
.tk:
    movzx r11d, byte [r13+rdx]
    mov rsi, [rsp+RE_TH]
    call aac_huff
    sub eax, 128
    imul eax, [rsp+RE_DELTA]
    add eax, r11d
    cmp eax, 127
    ja .err
    mov [r13+48+r14], al
    inc r14d
    jmp .tj
.df:
    mov ecx, [rsp+RE_BITS]
    call aac_gb
    imul eax, [rsp+RE_DELTA]
    mov [r13+48], al
    mov r14d, 1
.fj:
    cmp r14d, [rsp+RE_NB]
    jge .in
    movzx r11d, byte [r13+48+r14-1]
    mov rsi, [rsp+RE_FH]
    call aac_huff
    sub eax, 128
    imul eax, [rsp+RE_DELTA]
    add eax, r11d
    cmp eax, 127
    ja .err
    mov [r13+48+r14], al
    inc r14d
    jmp .fj
.in:
    inc dword [rsp+RE_I]
    jmp .i
.done:
    imul eax, [rbx+SC_num_env], 48
    lea rsi, [rbx+SC_env_q+rax]
    lea rdi, [rbx+SC_env_q]
    mov ecx, 48
    rep movsb
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, RE_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; read_noise(rdi = h, rsi = d, edx = ch) -> eax
read_noise:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, RE_SIZE
    mov r12, rdi
    mov rbx, rsi
    xor eax, eax
    cmp edx, 1
    jne .d
    cmp dword [r12+SH_coupling], 1
    sete al
.d: inc eax
    mov [rsp+RE_DELTA], eax
    lea rax, [hsbr8]
    lea rcx, [hsbr5]
    cmp dword [r12+SH_coupling], 0
    je .t
    test edx, edx
    jz .t
    lea rax, [hsbr9]
    lea rcx, [hsbr7]
.t: mov [rsp+RE_TH], rax
    mov [rsp+RE_FH], rcx
    xor ebp, ebp                    ; i
.i: cmp ebp, [rbx+SC_num_noise]
    jge .done
    lea r13d, [rbp*4+rbp]
    lea r13, [rbx+SC_noise_q+r13]   ; noise_q[i]
    cmp byte [rbx+SC_df_noise+rbp], 0
    je .df
    xor r14d, r14d
.tj:
    cmp r14d, [r12+SH_n_q]
    jge .in
    movzx r11d, byte [r13+r14]
    mov rsi, [rsp+RE_TH]
    call aac_huff
    sub eax, 128
    imul eax, [rsp+RE_DELTA]
    add eax, r11d
    cmp eax, 30
    ja .err
    mov [r13+5+r14], al
    inc r14d
    jmp .tj
.df:
    GB 5
    imul eax, [rsp+RE_DELTA]
    mov [r13+5], al
    mov r14d, 1
.fj:
    cmp r14d, [r12+SH_n_q]
    jge .in
    movzx r11d, byte [r13+5+r14-1]
    mov rsi, [rsp+RE_FH]
    call aac_huff
    sub eax, 128
    imul eax, [rsp+RE_DELTA]
    add eax, r11d
    cmp eax, 30
    ja .err
    mov [r13+5+r14], al
    inc r14d
    jmp .fj
.in:
    inc ebp
    jmp .i
.done:
    mov eax, [rbx+SC_num_noise]
    lea eax, [rax*4+rax]
    mov ecx, [rbx+SC_noise_q+rax]
    mov [rbx+SC_noise_q], ecx
    mov cl, [rbx+SC_noise_q+rax+4]
    mov [rbx+SC_noise_q+4], cl
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, RE_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; read_harm(rdi = h, rsi = d)
read_harm:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, rsi
    GB 1
    mov [rbx+SC_add_harm_flag], eax
    test eax, eax
    jz .r
    xor r10d, r10d
.l: cmp r10d, [r12+SH_n+4]
    jge .r
    GB 1
    mov [rbx+SC_add_harm+r10], al
    inc r10d
    jmp .l
.r: pop r12
    pop rbx
    ret

; read_data(rdi = h, rsi = d0, rdx = d1, ecx = id) -> eax = 0, -1 griglia, -2 inviluppo
read_data:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rbx+SH_id], ecx
    mov dword [rbx+SH_ready], 1
    test ecx, ecx
    jz .sce
    cmp ecx, 1
    jne .e1
    GB 1
    test eax, eax
    jz .c0
    GB 8
.c0:
    GB 1
    mov [rbx+SH_coupling], eax
    test eax, eax
    jz .nc
    mov rdi, rbx
    mov rsi, r12
    call read_grid
    test eax, eax
    jnz .e1
    mov rdi, r13
    mov rsi, r12
    call copy_grid
    mov rdi, r12
    call read_dtdf
    mov rdi, r13
    call read_dtdf
    mov rdi, rbx
    mov rsi, r12
    call read_invf
    mov eax, [r13+SC_invf]          ; d1->invf[1] = d1->invf[0]
    mov [r13+SC_invf+5], eax
    mov al, [r13+SC_invf+4]
    mov [r13+SC_invf+9], al
    mov eax, [r12+SC_invf]          ; d1->invf[0] = d0->invf[0]
    mov [r13+SC_invf], eax
    mov al, [r12+SC_invf+4]
    mov [r13+SC_invf+4], al
    mov rsi, r12
    xor edx, edx
    call .env
    jnz .e2
    mov rsi, r12
    xor edx, edx
    call .noise
    jnz .e2
    mov rsi, r13
    mov edx, 1
    call .env
    jnz .e2
    mov rsi, r13
    mov edx, 1
    call .noise
    jnz .e2
    jmp .harm2
.nc:
    mov rdi, rbx
    mov rsi, r12
    call read_grid
    test eax, eax
    jnz .e1
    mov rdi, rbx
    mov rsi, r13
    call read_grid
    test eax, eax
    jnz .e1
    mov rdi, r12
    call read_dtdf
    mov rdi, r13
    call read_dtdf
    mov rdi, rbx
    mov rsi, r12
    call read_invf
    mov rdi, rbx
    mov rsi, r13
    call read_invf
    mov rsi, r12
    xor edx, edx
    call .env
    jnz .e2
    mov rsi, r13
    mov edx, 1
    call .env
    jnz .e2
    mov rsi, r12
    xor edx, edx
    call .noise
    jnz .e2
    mov rsi, r13
    mov edx, 1
    call .noise
    jnz .e2
.harm2:
    mov rdi, rbx
    mov rsi, r12
    call read_harm
    mov rdi, rbx
    mov rsi, r13
    call read_harm
    jmp .ext
.sce:
    GB 1
    test eax, eax
    jz .s0
    GB 4
.s0:
    mov rdi, rbx
    mov rsi, r12
    call read_grid
    test eax, eax
    jnz .e1
    mov rdi, r12
    call read_dtdf
    mov rdi, rbx
    mov rsi, r12
    call read_invf
    mov rsi, r12
    xor edx, edx
    call .env
    jnz .e2
    mov rsi, r12
    xor edx, edx
    call .noise
    jnz .e2
    mov rdi, rbx
    mov rsi, r12
    call read_harm
.ext:
    GB 1
    test eax, eax
    jz .ok
    GB 4
    mov ebp, eax
    cmp eax, 15
    jne .x1
    GB 8
    add ebp, eax
.x1:
    shl ebp, 3                      ; left
.x2:
    cmp ebp, 7
    jle .x4
    sub ebp, 2
    GB 2
    cmp eax, 2
    jne .x3
    cmp dword [r15+A_ps], 0
    je .x3
    mov rdi, r15
    mov esi, ebp
    call ps_read
    sub ebp, eax
    jmp .x2
.x3:
    movsxd rax, ebp
    add [r15+A_pos], rax
    xor ebp, ebp
    jmp .x2
.x4:
    test ebp, ebp
    jle .ok
    movsxd rax, ebp
    add [r15+A_pos], rax
.ok:
    xor eax, eax
    jmp .ret
.e1:
    mov eax, -1
    jmp .ret
.e2:
    mov eax, -2
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.env:                               ; rsi = d, edx = ch -> ZF = riuscito
    mov rdi, rbx
    call read_env
    test eax, eax
    ret
.noise:
    mov rdi, rbx
    call read_noise
    test eax, eax
    ret

; sbr_extension(rdi = stato, rsi = elemento, edx = crc, ecx = byte) -> eax = 0
sbr_extension:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r15, rdi
    mov [rsp], ecx                  ; cnt
    mov rax, rsi
    lea rcx, [r15+A_el]
    sub rax, rcx
    shr eax, 4                      ; e
    imul eax, eax, SH_SIZE
    lea rbx, [r15+A_sh+rax]         ; h
    mov eax, [rsi+EL_ch]
    imul rax, rax, SC_SIZE
    lea r12, [r15+A_sc+rax]         ; d0
    lea r13, [r15+A_sc+AAC_MAXCH*SC_SIZE]
    mov ebp, [rsi+EL_type]
    cmp ebp, 1
    jne .d1
    lea r13, [r12+SC_SIZE]          ; d1
.d1:
    mov rax, [r15+A_pos]
    mov [rsp+8], rax                ; p0
    mov dword [rbx+SH_reset], 0
    test edx, edx
    jz .c
    add qword [r15+A_pos], 10
.c: mov eax, [rbx+SH_kx+4]
    mov [rbx+SH_kx], eax
    mov eax, [rbx+SH_m+4]
    mov [rbx+SH_m], eax
    mov dword [rbx+SH_pushed], 1
    GB 1
    test eax, eax
    jz .h
    mov rdi, rbx
    call read_header
.h: cmp dword [rbx+SH_reset], 0
    je .s
    mov rdi, rbx
    mov esi, [r15+A_rate]
    add esi, esi
    call make_master
    test eax, eax
    jnz .off
    mov rdi, rbx
    mov esi, [r15+A_rate]
    add esi, esi
    mov rdx, r12
    mov rcx, r13
    call make_derived
    test eax, eax
    jz .s
.off:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call turnoff
.s: cmp dword [rbx+SH_start], 0
    je .b
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov ecx, ebp
    call read_data
    test eax, eax
    jz .b
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call turnoff
.b: mov rax, [r15+A_pos]
    sub rax, [rsp+8]                ; nb
    mov ecx, [rsp]
    shl ecx, 3
    sub ecx, 4
    sub ecx, eax
    and ecx, 7                      ; al
    add ecx, eax
    add ecx, 4
    shr ecx, 3
    cmp ecx, [rsp]
    jle .r
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call turnoff
.r: xor eax, eax
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- QMF
; qmf_analysis(rdi = d, rsi = ingresso (1024), rdx = W[32][32][2])
qmf_analysis:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 512                    ; u[64]
    mov rbx, rdi
    mov rbp, rsi
    mov r12, rdx
    xor r13d, r13d                  ; l
.l: ; ana[i+32] = ana[i], dall'alto
    mov ecx, 286
.mv:
    movupd xmm0, [rbx+SC_ana+rcx*8]
    movupd [rbx+SC_ana+rcx*8+256], xmm0
    sub ecx, 2
    jge .mv
    mov eax, r13d
    shl eax, 5
    lea rsi, [rbp+rax*8]
    xor ecx, ecx
.in:
    mov edx, 31
    sub edx, ecx
    movsd xmm0, [rsi+rcx*8]
    movsd [rbx+SC_ana+rdx*8], xmm0
    inc ecx
    cmp ecx, 32
    jl .in
    lea r8, [sbr_qmfwin]
    xor ecx, ecx                    ; n
.u: xorpd xmm0, xmm0
    mov edx, ecx
    xor eax, eax
.uj:
    movsd xmm1, [rbx+SC_ana+rdx*8]
    lea r9d, [rdx+rdx]
    mulsd xmm1, [r8+r9*8]
    addsd xmm0, xmm1
    add edx, 64
    inc eax
    cmp eax, 5
    jl .uj
    movsd [rsp+rcx*8], xmm0
    inc ecx
    cmp ecx, 64
    jl .u
    lea r9, [sbr_qa]
    mov eax, r13d
    shl eax, 9
    lea r10, [r12+rax]              ; W[l]
    xor ecx, ecx                    ; k
.k: xorpd xmm0, xmm0                ; (re, im)
    xor edx, edx
.kn:
    movsd xmm1, [rsp+rdx*8]
    unpcklpd xmm1, xmm1
    mulpd xmm1, [r9]
    addpd xmm0, xmm1
    add r9, 16
    inc edx
    cmp edx, 64
    jl .kn
    movupd [r10], xmm0
    add r10, 16
    inc ecx
    cmp ecx, 32
    jl .k
    inc r13d
    cmp r13d, 32
    jl .l
    add rsp, 512
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; qmf_synthesis(rdi = d, rsi = X[38][64][2], rdx = uscita (2048))
qmf_synthesis:
    push rbx
    push rbp
    push r12
    push r13
    mov rbx, rdi
    mov rbp, rsi
    mov r12, rdx
    xor r13d, r13d                  ; l
.l: mov ecx, 1150
.mv:
    movupd xmm0, [rbx+SC_syn+rcx*8]
    movupd [rbx+SC_syn+rcx*8+1024], xmm0
    sub ecx, 2
    jge .mv
    mov eax, r13d
    shl eax, 10
    lea rsi, [rbp+rax]              ; X[l]
    lea r9, [sbr_qs]
    xor ecx, ecx                    ; n
.n: xorpd xmm0, xmm0
    xor edx, edx
.nk:
    movupd xmm1, [rsi+rdx]          ; (Xr, Xi)
    movupd xmm2, [r9]
    mulpd xmm1, xmm2                ; (Xr qr, Xi qi)
    movapd xmm2, xmm1
    unpckhpd xmm2, xmm2
    subsd xmm1, xmm2
    addsd xmm0, xmm1
    add r9, 16
    add edx, 16
    cmp edx, 1024
    jl .nk
    movsd [rbx+SC_syn+rcx*8], xmm0
    inc ecx
    cmp ecx, 128
    jl .n
    lea r8, [sbr_qmfwin]
    mov eax, r13d
    shl eax, 6
    lea r10, [r12+rax*8]
    xor ecx, ecx                    ; n
.o: xorpd xmm0, xmm0
    xor eax, eax                    ; i
.oi:
    mov edx, eax
    shl edx, 8
    add edx, ecx
    movsd xmm1, [rbx+SC_syn+rdx*8]
    mov r11d, eax
    shl r11d, 7
    add r11d, ecx
    mulsd xmm1, [r8+r11*8]
    addsd xmm0, xmm1
    movsd xmm1, [rbx+SC_syn+rdx*8+192*8]
    mulsd xmm1, [r8+r11*8+64*8]
    addsd xmm0, xmm1
    inc eax
    cmp eax, 5
    jl .oi
    movsd [r10+rcx*8], xmm0
    inc ecx
    cmp ecx, 64
    jl .o
    inc r13d
    cmp r13d, 32
    jl .l
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- generazione e regolazione
; p2(eax = esponente) -> xmm0 = 2^eax; usa rax
%macro P2 2                         ; P2 xmm, reg32 (distrutto)
    add %2, 1023
    shl r%2, 52
%endmacro

; pow2i(eax) -> xmm0 = 2^eax
pow2i:
    add eax, 1023
    shl rax, 52
    movq xmm0, rax
    ret

; pow2h(eax = q) -> xmm0 = 2^((q >> 1) + base) * (q & 1 ? sqrt2 : 1); ecx = base
pow2h:
    push rax
    sar eax, 1
    add eax, ecx
    call pow2i
    pop rax
    test eax, 1
    jz .r
    mulsd xmm0, [s_sqrt2]
    ret
.r: mulsd xmm0, [s_one]
    ret

; dequant(rdi = h, rsi = d0, rdx = d1, ecx = id)
dequant:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp ecx, 1
    jne .un
    cmp dword [rbx+SH_coupling], 0
    je .un2
    mov ebp, 24                     ; pan
    cmp dword [r12+SC_amp_res], 0
    je .c0
    mov ebp, 12
.c0:
    mov r14d, 1                     ; e
.ce:
    cmp r14d, [r12+SC_num_env]
    jg .cn
    xor r8d, r8d                    ; k
.ck:
    movzx eax, byte [r12+SC_freq_res+r14]
    cmp r8d, [rbx+SH_n+rax*4]
    jge .cen
    imul r9d, r14d, 48
    add r9d, r8d                    ; [e][k]
    movzx r10d, byte [r12+SC_env_q+r9]
    movzx r11d, byte [r13+SC_env_q+r9]
    cmp dword [r12+SC_amp_res], 0
    je .c1
    lea eax, [r10+7]
    call pow2i
    movapd xmm6, xmm0               ; t1
    mov eax, ebp
    sub eax, r11d
    call pow2i
    movapd xmm7, xmm0               ; t2
    jmp .c2
.c1:
    mov eax, r10d
    mov ecx, 7
    call pow2h
    movapd xmm6, xmm0
    mov eax, ebp
    sub eax, r11d
    xor ecx, ecx
    call pow2h
    movapd xmm7, xmm0
.c2:
    ucomisd xmm6, [s_1e20]
    jbe .c3
    movsd xmm6, [s_one]
.c3:
    movsd xmm1, [s_one]
    addsd xmm1, xmm7
    divsd xmm6, xmm1                ; fac
    movsd [r12+SC_env+r9*8], xmm6
    mulsd xmm6, xmm7
    movsd [r13+SC_env+r9*8], xmm6
    inc r8d
    jmp .ck
.cen:
    inc r14d
    jmp .ce
.cn:
    mov r14d, 1
.cne:
    cmp r14d, [r12+SC_num_noise]
    jg .ret
    xor r8d, r8d
.cnk:
    cmp r8d, [rbx+SH_n_q]
    jge .cnen
    lea r9d, [r14*4+r14]
    add r9d, r8d
    movzx r10d, byte [r12+SC_noise_q+r9]
    movzx r11d, byte [r13+SC_noise_q+r9]
    mov eax, 7
    sub eax, r10d
    call pow2i
    movapd xmm6, xmm0
    mov eax, 12
    sub eax, r11d
    call pow2i
    movapd xmm7, xmm0
    movsd xmm1, [s_one]
    addsd xmm1, xmm7
    divsd xmm6, xmm1
    movsd [r12+SC_noise+r9*8], xmm6
    mulsd xmm6, xmm7
    movsd [r13+SC_noise+r9*8], xmm6
    inc r8d
    jmp .cnk
.cnen:
    inc r14d
    jmp .cne
.un2:
    mov rdi, r12
    call .one
    mov rdi, r13
    call .one
    jmp .ret
.un:
    mov rdi, r12
    call .one
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.one:                               ; rdi = d, rbx = h
    mov r14d, 1
.oe:
    cmp r14d, [rdi+SC_num_env]
    jg .on
    xor r8d, r8d
.ok:
    movzx eax, byte [rdi+SC_freq_res+r14]
    cmp r8d, [rbx+SH_n+rax*4]
    jge .oen
    imul r9d, r14d, 48
    add r9d, r8d
    movzx eax, byte [rdi+SC_env_q+r9]
    cmp dword [rdi+SC_amp_res], 0
    je .o1
    add eax, 6
    call pow2i
    jmp .o2
.o1:
    mov ecx, 6
    call pow2h
.o2:
    ucomisd xmm0, [s_1e20]
    jbe .o3
    movsd xmm0, [s_one]
.o3:
    movsd [rdi+SC_env+r9*8], xmm0
    inc r8d
    jmp .ok
.oen:
    inc r14d
    jmp .oe
.on:
    mov r14d, 1
.one2:
    cmp r14d, [rdi+SC_num_noise]
    jg .or
    xor r8d, r8d
.onk:
    cmp r8d, [rbx+SH_n_q]
    jge .onen
    lea r9d, [r14*4+r14]
    add r9d, r8d
    movzx ecx, byte [rdi+SC_noise_q+r9]
    mov eax, 6
    sub eax, ecx
    call pow2i
    movsd [rdi+SC_noise+r9*8], xmm0
    inc r8d
    jmp .onk
.onen:
    inc r14d
    jmp .one2
.or:
    ret

; inverse_filter(esi = k0); r15 = stato
inverse_filter:
    xor ecx, ecx                    ; k
.k: cmp ecx, esi
    jl .go
    ret
.go:
    imul eax, ecx, 640
    lea rdi, [r15+A_X_low+rax]      ; x
    ; r2, i2 iniziali
    movsd xmm8, [rdi]               ; x0r
    movsd xmm9, [rdi+8]             ; x0i
    movsd xmm10, xmm8
    mulsd xmm10, [rdi+32]
    movsd xmm0, xmm9
    mulsd xmm0, [rdi+40]
    addsd xmm10, xmm0               ; r2
    movsd xmm11, xmm8
    mulsd xmm11, [rdi+40]
    movsd xmm0, xmm9
    mulsd xmm0, [rdi+32]
    subsd xmm11, xmm0               ; i2
    xorpd xmm12, xmm12              ; r1
    xorpd xmm13, xmm13              ; i1
    xorpd xmm14, xmm14              ; r0
    mov edx, 1
.i: mov eax, edx
    shl eax, 4
    movsd xmm2, [rdi+rax]           ; xr
    movsd xmm3, [rdi+rax+8]         ; xi
    movsd xmm0, xmm2
    mulsd xmm0, xmm2
    movsd xmm1, xmm3
    mulsd xmm1, xmm3
    addsd xmm0, xmm1
    addsd xmm14, xmm0
    movsd xmm4, [rdi+rax+16]        ; x(i+1)
    movsd xmm5, [rdi+rax+24]
    movsd xmm0, xmm2
    mulsd xmm0, xmm4
    movsd xmm1, xmm3
    mulsd xmm1, xmm5
    addsd xmm0, xmm1
    addsd xmm12, xmm0
    movsd xmm0, xmm2
    mulsd xmm0, xmm5
    movsd xmm1, xmm3
    mulsd xmm1, xmm4
    subsd xmm0, xmm1
    addsd xmm13, xmm0
    movsd xmm4, [rdi+rax+32]        ; x(i+2)
    movsd xmm5, [rdi+rax+40]
    movsd xmm0, xmm2
    mulsd xmm0, xmm4
    movsd xmm1, xmm3
    mulsd xmm1, xmm5
    addsd xmm0, xmm1
    addsd xmm10, xmm0
    movsd xmm0, xmm2
    mulsd xmm0, xmm5
    movsd xmm1, xmm3
    mulsd xmm1, xmm4
    subsd xmm0, xmm1
    addsd xmm11, xmm0
    inc edx
    cmp edx, 38
    jl .i
    ; phi: xmm10/11 = phi01; xmm2 = phi21r; xmm3 = phi10r; xmm4/5 = phi11; xmm6/7 = phi00
    movsd xmm0, xmm8
    mulsd xmm0, xmm8
    movsd xmm1, xmm9
    mulsd xmm1, xmm9
    addsd xmm0, xmm1
    movsd xmm2, xmm14
    addsd xmm2, xmm0                ; phi21r
    movsd xmm0, [rdi+38*16]
    mulsd xmm0, xmm0
    movsd xmm1, [rdi+38*16+8]
    mulsd xmm1, xmm1
    addsd xmm0, xmm1
    movsd xmm3, xmm14
    addsd xmm3, xmm0                ; phi10r
    movsd xmm0, xmm8
    mulsd xmm0, [rdi+16]
    movsd xmm1, xmm9
    mulsd xmm1, [rdi+24]
    addsd xmm0, xmm1
    movsd xmm4, xmm12
    addsd xmm4, xmm0                ; phi11r
    movsd xmm0, xmm8
    mulsd xmm0, [rdi+24]
    movsd xmm1, xmm9
    mulsd xmm1, [rdi+16]
    subsd xmm0, xmm1
    movsd xmm5, xmm13
    addsd xmm5, xmm0                ; phi11i
    movsd xmm8, [rdi+38*16]
    movsd xmm9, [rdi+38*16+8]
    movsd xmm0, xmm8
    mulsd xmm0, [rdi+39*16]
    movsd xmm1, xmm9
    mulsd xmm1, [rdi+39*16+8]
    addsd xmm0, xmm1
    movsd xmm6, xmm12
    addsd xmm6, xmm0                ; phi00r
    movsd xmm0, xmm8
    mulsd xmm0, [rdi+39*16+8]
    movsd xmm1, xmm9
    mulsd xmm1, [rdi+39*16]
    subsd xmm0, xmm1
    movsd xmm7, xmm13
    addsd xmm7, xmm0                ; phi00i
    ; dk
    movsd xmm0, xmm2
    mulsd xmm0, xmm3
    movsd xmm1, xmm4
    mulsd xmm1, xmm4
    movsd xmm8, xmm5
    mulsd xmm8, xmm5
    addsd xmm1, xmm8
    divsd xmm1, [s_1_000001]
    subsd xmm0, xmm1                ; dk
    mov eax, ecx
    shl eax, 4
    lea r8, [r15+A_alpha1+rax]
    lea r9, [r15+A_alpha0+rax]
    xorpd xmm12, xmm12              ; a1r
    xorpd xmm13, xmm13              ; a1i
    ucomisd xmm0, [s_zero]
    jne .a1
    jnp .a1z
.a1:
    movsd xmm12, xmm6
    mulsd xmm12, xmm4
    movsd xmm1, xmm7
    mulsd xmm1, xmm5
    subsd xmm12, xmm1
    movsd xmm1, xmm10
    mulsd xmm1, xmm3
    subsd xmm12, xmm1
    divsd xmm12, xmm0
    movsd xmm13, xmm6
    mulsd xmm13, xmm5
    movsd xmm1, xmm7
    mulsd xmm1, xmm4
    addsd xmm13, xmm1
    movsd xmm1, xmm11
    mulsd xmm1, xmm3
    subsd xmm13, xmm1
    divsd xmm13, xmm0
.a1z:
    movsd [r8], xmm12
    movsd [r8+8], xmm13
    xorpd xmm14, xmm14              ; a0r
    xorpd xmm15, xmm15              ; a0i
    ucomisd xmm3, [s_zero]
    jne .a0
    jnp .a0z
.a0:
    movsd xmm14, xmm12
    mulsd xmm14, xmm4
    addsd xmm14, xmm6
    movsd xmm1, xmm13
    mulsd xmm1, xmm5
    addsd xmm14, xmm1
    xorpd xmm14, [s_sign]
    divsd xmm14, xmm3
    movsd xmm15, xmm13
    mulsd xmm15, xmm4
    addsd xmm15, xmm7
    movsd xmm1, xmm12
    mulsd xmm1, xmm5
    subsd xmm15, xmm1
    xorpd xmm15, [s_sign]
    divsd xmm15, xmm3
.a0z:
    movsd [r9], xmm14
    movsd [r9+8], xmm15
    movsd xmm0, xmm12
    mulsd xmm0, xmm12
    movsd xmm1, xmm13
    mulsd xmm1, xmm13
    addsd xmm0, xmm1
    ucomisd xmm0, [s_16]
    jae .z
    movsd xmm0, xmm14
    mulsd xmm0, xmm14
    movsd xmm1, xmm15
    mulsd xmm1, xmm15
    addsd xmm0, xmm1
    ucomisd xmm0, [s_16]
    jb .nx
.z: xorpd xmm0, xmm0
    movupd [r8], xmm0
    movupd [r9], xmm0
.nx:
    inc ecx
    jmp .k

; chirp(rdi = h, rsi = d)
chirp:
    xor ecx, ecx
.l: cmp ecx, [rdi+SH_n_q]
    jge .r
    movzx eax, byte [rsi+SC_invf+rcx]
    movzx edx, byte [rsi+SC_invf+5+rcx]
    add edx, eax
    lea r8, [s_bwtab]
    movsd xmm0, [r8+rax*8]
    cmp edx, 1
    jne .a
    movsd xmm0, [s_0_6]
.a: movsd xmm1, [rsi+SC_bw+rcx*8]
    ucomisd xmm0, xmm1
    jae .b
    mulsd xmm0, [s_0_75]
    mulsd xmm1, [s_0_25]
    jmp .c
.b: mulsd xmm0, [s_0_90625]
    mulsd xmm1, [s_0_09375]
.c: addsd xmm0, xmm1
    ucomisd xmm0, [s_1_64]
    jae .d
    xorpd xmm0, xmm0
.d: movsd [rsi+SC_bw+rcx*8], xmm0
    inc ecx
    jmp .l
.r: ret

; hf_gen(rdi = h, rsi = d) -> eax
hf_gen:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov rbp, rsi
    xor r12d, r12d                  ; g
    mov r13d, [rbx+SH_kx+4]         ; k
    xor r14d, r14d                  ; j
.j: cmp r14d, [rbx+SH_num_patches]
    jge .z
    xor r11d, r11d                  ; x
.x: movzx eax, byte [rbx+SH_patch_num+r14]
    cmp r11d, eax
    jge .jn
    movzx r10d, byte [rbx+SH_patch_start+r14]
    add r10d, r11d                  ; p
.g: cmp r12d, [rbx+SH_n_q]
    jg .g2
    movzx eax, word [rbx+SH_f_noise+r12*2]
    cmp r13d, eax
    jl .g2
    inc r12d
    jmp .g
.g2:
    dec r12d
    js .err
    movsd xmm7, [rbp+SC_bw+r12*8]   ; bw
    shl r10d, 4
    movsd xmm0, [r15+A_alpha1+r10]
    mulsd xmm0, xmm7
    mulsd xmm0, xmm7                ; al0
    movsd xmm1, [r15+A_alpha1+r10+8]
    mulsd xmm1, xmm7
    mulsd xmm1, xmm7                ; al1
    movsd xmm2, [r15+A_alpha0+r10]
    mulsd xmm2, xmm7                ; al2
    movsd xmm3, [r15+A_alpha0+r10+8]
    mulsd xmm3, xmm7                ; al3
    shr r10d, 4
    imul eax, r13d, 640
    lea rdi, [r15+A_X_high+rax+32]  ; xh
    imul eax, r10d, 640
    lea rsi, [r15+A_X_low+rax+32]   ; xl
    movzx ecx, byte [rbp+SC_t_env]
    add ecx, ecx
    mov edx, [rbp+SC_num_env]
    movzx edx, byte [rbp+SC_t_env+rdx]
    add edx, edx
.i: cmp ecx, edx
    jge .xn
    mov eax, ecx
    shl eax, 4
    movsd xmm4, [rsi+rax-32]
    mulsd xmm4, xmm0
    movsd xmm5, [rsi+rax-24]
    mulsd xmm5, xmm1
    subsd xmm4, xmm5
    movsd xmm5, [rsi+rax-16]
    mulsd xmm5, xmm2
    addsd xmm4, xmm5
    movsd xmm5, [rsi+rax-8]
    mulsd xmm5, xmm3
    subsd xmm4, xmm5
    addsd xmm4, [rsi+rax]
    movsd [rdi+rax], xmm4
    movsd xmm4, [rsi+rax-24]
    mulsd xmm4, xmm0
    movsd xmm5, [rsi+rax-32]
    mulsd xmm5, xmm1
    addsd xmm4, xmm5
    movsd xmm5, [rsi+rax-8]
    mulsd xmm5, xmm2
    addsd xmm4, xmm5
    movsd xmm5, [rsi+rax-16]
    mulsd xmm5, xmm3
    addsd xmm4, xmm5
    addsd xmm4, [rsi+rax+8]
    movsd [rdi+rax+8], xmm4
    inc ecx
    jmp .i
.xn:
    inc r11d
    inc r13d
    jmp .x
.jn:
    inc r14d
    jmp .j
.z: mov eax, [rbx+SH_m+4]
    add eax, [rbx+SH_kx+4]
.zl:
    cmp r13d, eax
    jge .ok
    imul ecx, r13d, 640
    lea rdi, [r15+A_X_high+rcx]
    xor edx, edx
.zz:
    mov qword [rdi+rdx*8], 0
    inc edx
    cmp edx, 80
    jl .zz
    inc r13d
    jmp .zl
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mapping(rdi = h, rsi = d) -> eax = 0, -1
mapping:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov rbp, rsi
    lea rdi, [rbp+SC_s_idx+48]
    xor eax, eax
    mov ecx, 7*48
    rep stosb
    xor r12d, r12d                  ; e
.e: cmp r12d, [rbp+SC_num_env]
    jge .done
    movzx eax, byte [rbp+SC_freq_res+r12+1]
    mov r13d, [rbx+SH_n+rax*4]      ; ilim
    lea r14, [rbx+SH_f_low]
    test eax, eax
    jz .t
    lea r14, [rbx+SH_f_high]        ; t
.t: mov r11d, [rbx+SH_kx+4]         ; kx
    movzx eax, word [r14]
    cmp eax, r11d
    jne .err
    ; e_orig
    imul r10d, r12d, 48*8
    lea rdi, [r15+A_e_orig+r10]
    lea eax, [r12+1]
    imul eax, eax, 48*8
    lea rsi, [rbp+SC_env+rax]
    xor ecx, ecx                    ; i
.o1:
    cmp ecx, r13d
    jge .o2
    movsd xmm0, [rsi+rcx*8]
    movzx eax, word [r14+rcx*2]
    movzx edx, word [r14+rcx*2+2]
.o1m:
    cmp eax, edx
    jge .o1n
    mov r8d, eax
    sub r8d, r11d
    movsd [rdi+r8*8], xmm0
    inc eax
    jmp .o1m
.o1n:
    inc ecx
    jmp .o1
.o2:                                ; q_map
    xor r9d, r9d                    ; k
    cmp dword [rbp+SC_num_noise], 1
    jle .o3
    movzx eax, byte [rbp+SC_t_env+r12]
    movzx edx, byte [rbp+SC_t_q+1]
    cmp eax, edx
    jl .o3
    mov r9d, 1
.o3:
    lea rdi, [r15+A_q_map+r10]
    lea eax, [r9+1]
    imul eax, eax, 40
    lea rsi, [rbp+SC_noise+rax]
    xor ecx, ecx
.q1:
    cmp ecx, [rbx+SH_n_q]
    jge .q2
    movsd xmm0, [rsi+rcx*8]
    movzx eax, word [rbx+SH_f_noise+rcx*2]
    movzx edx, word [rbx+SH_f_noise+rcx*2+2]
.q1m:
    cmp eax, edx
    jge .q1n
    mov r8d, eax
    sub r8d, r11d
    movsd [rdi+r8*8], xmm0
    inc eax
    jmp .q1m
.q1n:
    inc ecx
    jmp .q1
.q2:                                ; sinusoidi
    cmp dword [rbp+SC_add_harm_flag], 0
    je .s
    xor ecx, ecx
.h1:
    cmp ecx, [rbx+SH_n+4]
    jge .s
    movzx eax, word [rbx+SH_f_high+rcx*2]
    movzx edx, word [rbx+SH_f_high+rcx*2+2]
    add eax, edx
    shr eax, 1
    sub eax, r11d                   ; mid - kx
    xor edx, edx
    cmp r12d, [rbp+SC_e_a+4]
    jge .h2
    cmp byte [rbp+SC_s_idx+rax], 1
    jne .h3
.h2:
    movzx edx, byte [rbp+SC_add_harm+rcx]
.h3:
    lea r8d, [r12+1]
    imul r8d, r8d, 48
    add r8d, eax
    mov [rbp+SC_s_idx+r8], dl
    inc ecx
    jmp .h1
.s: lea eax, [r12+1]
    imul eax, eax, 48
    lea rsi, [rbp+SC_s_idx+rax]     ; s_idx[e+1]
    imul eax, r12d, 48
    lea rdi, [r15+A_s_map+rax]      ; s_map[e]
    xor ecx, ecx
.s1:
    cmp ecx, r13d
    jge .en
    movzx eax, word [r14+rcx*2]
    movzx edx, word [r14+rcx*2+2]
    xor r9d, r9d                    ; add
    mov r8d, eax
.s2:
    cmp r8d, edx
    jge .s3
    mov r10d, r8d
    sub r10d, r11d
    cmp byte [rsi+r10], 0
    jne .s2y
    inc r8d
    jmp .s2
.s2y:
    mov r9d, 1
.s3:
    cmp eax, edx
    jge .s4
    mov r10d, eax
    sub r10d, r11d
    mov [rdi+r10], r9b
    inc eax
    jmp .s3
.s4:
    inc ecx
    jmp .s1
.en:
    inc r12d
    jmp .e
.done:
    mov eax, [rbp+SC_num_env]
    imul eax, eax, 48
    lea rsi, [rbp+SC_s_idx+rax]
    lea rdi, [rbp+SC_s_idx]
    mov ecx, 48
    rep movsb
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sum_square(rdi = x, ecx = n) -> xmm0; usa xmm1, xmm2
sum_square:
    xorpd xmm1, xmm1
    test ecx, ecx
    jle .r
.l: movupd xmm2, [rdi]
    mulpd xmm2, xmm2
    addpd xmm1, xmm2
    movupd xmm2, [rdi+16]
    mulpd xmm2, xmm2
    addpd xmm1, xmm2
    add rdi, 32
    sub ecx, 2
    jg .l
.r: movapd xmm0, xmm1
    unpckhpd xmm1, xmm1
    addsd xmm0, xmm1
    ret

; env_estimate(rdi = h, rsi = d)
env_estimate:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov rbp, rsi
    mov r14d, [rbx+SH_kx+4]
    xor r12d, r12d                  ; e
.e: cmp r12d, [rbp+SC_num_env]
    jge .ret
    movzx r8d, byte [rbp+SC_t_env+r12]
    movzx r9d, byte [rbp+SC_t_env+r12+1]
    lea r10d, [r8*2+2]              ; ilb
    lea r11d, [r9*2+2]              ; iub
    cmp r10d, 40
    jge .ret
    cmp dword [rbx+SH_interpol], 0
    je .ni
    mov eax, r9d
    sub eax, r8d
    cvtsi2sd xmm1, eax
    movsd xmm7, [s_half]
    divsd xmm7, xmm1                ; rs
    xor r13d, r13d                  ; m
.im:
    cmp r13d, [rbx+SH_m+4]
    jge .en
    lea eax, [r13+r14]
    imul eax, eax, 640
    lea rdi, [r15+A_X_high+rax]
    mov eax, r10d
    shl eax, 4
    add rdi, rax
    mov ecx, r11d
    sub ecx, r10d
    call sum_square
    mulsd xmm0, xmm7
    imul eax, r12d, 48
    add eax, r13d
    movsd [r15+A_e_curr+rax*8], xmm0
    inc r13d
    jmp .im
.ni:
    movzx eax, byte [rbp+SC_freq_res+r12+1]
    mov r13d, [rbx+SH_n+rax*4]      ; bande
    lea rsi, [rbx+SH_f_low]
    test eax, eax
    jz .n1
    lea rsi, [rbx+SH_f_high]
.n1:
    mov eax, r9d
    sub eax, r8d
    add eax, eax
    mov r9d, eax                    ; size
    xor r8d, r8d                    ; p
.np:
    cmp r8d, r13d
    jge .en
    movzx eax, word [rsi+r8*2]      ; t[p]
    movzx edx, word [rsi+r8*2+2]    ; t[p+1]
    xorpd xmm6, xmm6                ; s
    push rax
    push rdx
.nk:
    cmp eax, edx
    jge .nk2
    push rax
    imul eax, eax, 640
    lea rdi, [r15+A_X_high+rax]
    mov ecx, r10d
    shl ecx, 4
    add rdi, rcx
    mov ecx, r11d
    sub ecx, r10d
    call sum_square
    addsd xmm6, xmm0
    pop rax
    inc eax
    jmp .nk
.nk2:
    pop rdx
    pop rax
    mov ecx, edx
    sub ecx, eax
    imul ecx, r9d
    cvtsi2sd xmm1, ecx
    divsd xmm6, xmm1
.nk3:
    cmp eax, edx
    jge .nk4
    mov ecx, eax
    sub ecx, r14d
    imul edi, r12d, 48
    add ecx, edi
    movsd [r15+A_e_curr+rcx*8], xmm6
    inc eax
    jmp .nk3
.nk4:
    inc r8d
    jmp .np
.en:
    inc r12d
    jmp .e
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; gain_calc(rdi = h, rsi = d)
gain_calc:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 16
    mov rbx, rdi
    mov rbp, rsi
    xor r12d, r12d                  ; e
.e: cmp r12d, [rbp+SC_num_env]
    jge .ret
    xor eax, eax
    cmp r12d, [rbp+SC_e_a+4]
    je .d
    cmp r12d, [rbp+SC_e_a]
    je .d
    inc eax
.d: cvtsi2sd xmm15, eax             ; delta (double)
    mov [rsp], eax
    imul r14d, r12d, 48             ; riga e
    lea eax, [r12+1]
    imul eax, eax, 48
    lea r11, [rbp+SC_s_idx+rax]     ; s_idx[e+1]
    xor r13d, r13d                  ; k
.k: cmp r13d, [rbx+SH_n_lim]
    jge .en
    movzx r8d, word [rbx+SH_f_lim+r13*2]
    movzx r9d, word [rbx+SH_f_lim+r13*2+2]
    sub r8d, [rbx+SH_kx+4]          ; m0
    sub r9d, [rbx+SH_kx+4]          ; m1
    mov ecx, r8d
.m1:
    cmp ecx, r9d
    jge .m1d
    lea eax, [r14+rcx]
    movsd xmm0, [r15+A_e_orig+rax*8]
    movsd xmm1, [r15+A_q_map+rax*8]
    movsd xmm2, [s_one]
    addsd xmm2, xmm1
    movapd xmm3, xmm0
    divsd xmm3, xmm2                ; t
    movapd xmm4, xmm3
    mulsd xmm4, xmm1
    sqrtsd xmm4, xmm4
    movsd [r15+A_q_m+rax*8], xmm4
    movzx edx, byte [r11+rcx]
    cvtsi2sd xmm4, edx
    mulsd xmm4, xmm3
    sqrtsd xmm4, xmm4
    movsd [r15+A_s_m+rax*8], xmm4
    movsd xmm5, [s_one]
    addsd xmm5, [r15+A_e_curr+rax*8] ; 1 + e_curr
    cmp byte [r15+A_s_map+rax], 0
    jne .sm
    movapd xmm6, xmm1
    mulsd xmm6, xmm15
    addsd xmm6, [s_one]
    mulsd xmm5, xmm6
    divsd xmm0, xmm5
    jmp .g
.sm:
    mulsd xmm0, xmm1
    mulsd xmm5, xmm2
    divsd xmm0, xmm5
.g: sqrtsd xmm0, xmm0
    addsd xmm0, [s_fltmin]
    movsd [r15+A_gain+rax*8], xmm0
    inc ecx
    jmp .m1
.m1d:
    xorpd xmm0, xmm0                ; s0
    xorpd xmm1, xmm1                ; s1
    mov ecx, r8d
.m2:
    cmp ecx, r9d
    jge .m2d
    lea eax, [r14+rcx]
    addsd xmm0, [r15+A_e_orig+rax*8]
    addsd xmm1, [r15+A_e_curr+rax*8]
    inc ecx
    jmp .m2
.m2d:
    addsd xmm0, [s_flteps]
    addsd xmm1, [s_flteps]
    divsd xmm0, xmm1
    sqrtsd xmm0, xmm0
    mov eax, [rbx+SH_lim_gains]
    lea rdx, [s_limgain]
    movsd xmm7, [rdx+rax*8]
    mulsd xmm7, xmm0                ; gmax
    minsd xmm7, [s_1e5]
    mov ecx, r8d
.m3:
    cmp ecx, r9d
    jge .m3d
    lea eax, [r14+rcx]
    movsd xmm0, [r15+A_q_m+rax*8]
    movapd xmm1, xmm0
    mulsd xmm1, xmm7
    movsd xmm2, [r15+A_gain+rax*8]
    divsd xmm1, xmm2                ; qmax
    ucomisd xmm1, xmm0
    jae .m3a
    movsd [r15+A_q_m+rax*8], xmm1
.m3a:
    ucomisd xmm7, xmm2
    jae .m3b
    movsd [r15+A_gain+rax*8], xmm7
.m3b:
    inc ecx
    jmp .m3
.m3d:
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
    mov ecx, r8d
.m4:
    cmp ecx, r9d
    jge .m4d
    lea eax, [r14+rcx]
    addsd xmm0, [r15+A_e_orig+rax*8]
    movsd xmm2, [r15+A_e_curr+rax*8]
    movsd xmm3, [r15+A_gain+rax*8]
    mulsd xmm2, xmm3
    mulsd xmm2, xmm3
    movsd xmm4, [r15+A_s_m+rax*8]
    movapd xmm5, xmm4
    mulsd xmm5, xmm4
    addsd xmm2, xmm5
    xor edx, edx
    cmp dword [rsp], 0
    je .m4a
    ucomisd xmm4, [s_zero]
    jne .m4a
    jp .m4a
    mov edx, 1
.m4a:
    cvtsi2sd xmm5, edx
    movsd xmm6, [r15+A_q_m+rax*8]
    mulsd xmm5, xmm6
    mulsd xmm5, xmm6
    addsd xmm2, xmm5
    addsd xmm1, xmm2
    inc ecx
    jmp .m4
.m4d:
    addsd xmm0, [s_flteps]
    addsd xmm1, [s_flteps]
    divsd xmm0, xmm1
    sqrtsd xmm0, xmm0
    minsd xmm0, [s_boost]           ; boost
    mov ecx, r8d
.m5:
    cmp ecx, r9d
    jge .kn
    lea eax, [r14+rcx]
    movsd xmm1, [r15+A_gain+rax*8]
    mulsd xmm1, xmm0
    movsd [r15+A_gain+rax*8], xmm1
    movsd xmm1, [r15+A_q_m+rax*8]
    mulsd xmm1, xmm0
    movsd [r15+A_q_m+rax*8], xmm1
    movsd xmm1, [r15+A_s_m+rax*8]
    mulsd xmm1, xmm0
    movsd [r15+A_s_m+rax*8], xmm1
    inc ecx
    jmp .m5
.kn:
    inc r13d
    jmp .k
.en:
    inc r12d
    jmp .e
.ret:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; hf_assemble(rdi = h, rsi = d, rdx = Y1[38][64][2])
HA_HSL  equ 0
HA_KX   equ 4
HA_MMAX equ 8
HA_IN   equ 12
HA_IS   equ 16
HA_E    equ 20
HA_EA   equ 24
HA_END  equ 28
HA_Y1   equ 32
HA_GF   equ 48                      ; gf[48]
HA_QF   equ 48+384
HA_SIZE equ 48+768
hf_assemble:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, HA_SIZE
    mov rbx, rdi
    mov rbp, rsi
    mov [rsp+HA_Y1], rdx
    xor eax, eax
    cmp dword [rbx+SH_smoothing], 0
    jne .h
    mov eax, 4
.h: mov [rsp+HA_HSL], eax
    mov eax, [rbx+SH_kx+4]
    mov [rsp+HA_KX], eax
    mov eax, [rbx+SH_m+4]
    mov [rsp+HA_MMAX], eax
    mov eax, [rbp+SC_f_noise]
    mov [rsp+HA_IN], eax
    mov eax, [rbp+SC_f_sine]
    mov [rsp+HA_IS], eax
    movzx r12d, byte [rbp+SC_t_env]
    add r12d, r12d                  ; 2 t_env[0]
    cmp dword [rbx+SH_reset], 0
    je .nr
    xor r13d, r13d
.r1:
    cmp r13d, [rsp+HA_HSL]
    jge .fill
    lea eax, [r12+r13]
    imul eax, eax, 384
    lea rdi, [rbp+SC_g_temp+rax]
    lea rsi, [r15+A_gain]
    mov ecx, [rsp+HA_MMAX]
    rep movsq
    lea rdi, [rbp+SC_q_temp+rax]
    lea rsi, [r15+A_q_m]
    mov ecx, [rsp+HA_MMAX]
    rep movsq
    inc r13d
    jmp .r1
.nr:
    cmp dword [rsp+HA_HSL], 0
    je .fill
    movzx r14d, byte [rbp+SC_t_env_old]
    add r14d, r14d
    xor r13d, r13d
.r2:
    lea eax, [r12+r13]
    imul eax, eax, 384
    lea edx, [r14+r13]
    imul edx, edx, 384
    lea rdi, [rbp+SC_g_temp+rax]
    lea rsi, [rbp+SC_g_temp+rdx]
    mov ecx, 48
    rep movsq
    lea rdi, [rbp+SC_q_temp+rax]
    lea rsi, [rbp+SC_q_temp+rdx]
    mov ecx, 48
    rep movsq
    inc r13d
    cmp r13d, 4
    jl .r2
.fill:
    xor r12d, r12d                  ; e
.f1:
    cmp r12d, [rbp+SC_num_env]
    jge .asm
    movzx r13d, byte [rbp+SC_t_env+r12]
    add r13d, r13d
    movzx r14d, byte [rbp+SC_t_env+r12+1]
    add r14d, r14d
.f2:
    cmp r13d, r14d
    jge .f3
    mov eax, r13d
    add eax, [rsp+HA_HSL]
    imul eax, eax, 384
    imul edx, r12d, 384
    lea rdi, [rbp+SC_g_temp+rax]
    lea rsi, [r15+A_gain+rdx]
    mov ecx, [rsp+HA_MMAX]
    rep movsq
    lea rdi, [rbp+SC_q_temp+rax]
    lea rsi, [r15+A_q_m+rdx]
    mov ecx, [rsp+HA_MMAX]
    rep movsq
    inc r13d
    jmp .f2
.f3:
    inc r12d
    jmp .f1
.asm:
    mov dword [rsp+HA_E], 0
.e: mov r12d, [rsp+HA_E]
    cmp r12d, [rbp+SC_num_env]
    jge .done
    xor eax, eax
    cmp r12d, [rbp+SC_e_a]
    je .ea1
    cmp r12d, [rbp+SC_e_a+4]
    jne .ea0
.ea1:
    mov eax, 1
.ea0:
    mov [rsp+HA_EA], eax
    movzx r13d, byte [rbp+SC_t_env+r12]
    add r13d, r13d                  ; i
    movzx eax, byte [rbp+SC_t_env+r12+1]
    add eax, eax
    mov [rsp+HA_END], eax
    imul eax, r12d, 384
    lea r14, [r15+A_s_m+rax]        ; sm
.i: cmp r13d, [rsp+HA_END]
    jge .en
    ; g, q
    cmp dword [rsp+HA_HSL], 0
    je .ng
    cmp dword [rsp+HA_EA], 0
    jne .ng
    xor ecx, ecx                    ; m
.sm:
    cmp ecx, [rsp+HA_MMAX]
    jge .smd
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
    xor edx, edx                    ; j
.sj:
    mov eax, r13d
    add eax, [rsp+HA_HSL]
    sub eax, edx
    imul eax, eax, 48
    add eax, ecx
    lea r8, [s_hsmooth]
    movsd xmm2, [rbp+SC_g_temp+rax*8]
    mulsd xmm2, [r8+rdx*8]
    addsd xmm0, xmm2
    movsd xmm2, [rbp+SC_q_temp+rax*8]
    mulsd xmm2, [r8+rdx*8]
    addsd xmm1, xmm2
    inc edx
    cmp edx, [rsp+HA_HSL]
    jle .sj
    movsd [rsp+HA_GF+rcx*8], xmm0
    movsd [rsp+HA_QF+rcx*8], xmm1
    inc ecx
    jmp .sm
.smd:
    lea r10, [rsp+HA_GF]
    lea r11, [rsp+HA_QF]
    jmp .gq
.ng:
    mov eax, r13d
    add eax, [rsp+HA_HSL]
    imul eax, eax, 384
    lea r10, [rbp+SC_g_temp+rax]
    imul eax, r13d, 384
    lea r11, [rbp+SC_q_temp+rax]
.gq:
    ; Y1[i][m+kx] = X_high[m+kx][i+2] * g[m]
    mov rdi, [rsp+HA_Y1]
    mov eax, r13d
    shl eax, 10
    add rdi, rax                    ; Y1[i]
    mov eax, [rsp+HA_KX]
    shl eax, 4
    add rdi, rax                    ; &Y1[i][kx]
    mov eax, [rsp+HA_KX]
    imul eax, eax, 640
    lea rsi, [r15+A_X_high+rax]
    mov eax, r13d
    shl eax, 4
    lea rsi, [rsi+rax+32]           ; &X_high[kx][i+2]
    xor ecx, ecx
.y: cmp ecx, [rsp+HA_MMAX]
    jge .yd
    movsd xmm0, [r10+rcx*8]
    unpcklpd xmm0, xmm0
    movupd xmm1, [rsi]
    mulpd xmm1, xmm0
    mov eax, ecx
    shl eax, 4
    movupd [rdi+rax], xmm1
    add rsi, 640
    inc ecx
    jmp .y
.yd:
    cmp dword [rsp+HA_EA], 0
    jne .sin
    ; rumore o sinusoide
    mov eax, [rsp+HA_KX]
    and eax, 1
    add eax, eax
    mov edx, 1
    sub edx, eax                    ; 1 - 2 (kx & 1)
    mov eax, [rsp+HA_IS]
    xorpd xmm6, xmm6                ; p0
    xorpd xmm7, xmm7                ; p1
    cmp eax, 0
    jne .p1
    movsd xmm6, [s_one]
    jmp .pd
.p1:
    cmp eax, 1
    jne .p2
    cvtsi2sd xmm7, edx
    jmp .pd
.p2:
    cmp eax, 2
    jne .p3
    movsd xmm6, [s_one]
    xorpd xmm6, [s_sign]
    jmp .pd
.p3:
    neg edx
    cvtsi2sd xmm7, edx
.pd:
    mov r8d, [rsp+HA_IN]            ; nz
    lea r9, [sbr_noise]
    xor ecx, ecx
.nm:
    cmp ecx, [rsp+HA_MMAX]
    jge .nmd
    mov eax, ecx
    shl eax, 4
    movsd xmm0, [rdi+rax]
    movsd xmm1, [rdi+rax+8]
    inc r8d
    and r8d, 0x1ff
    movsd xmm2, [r14+rcx*8]
    ucomisd xmm2, [s_zero]
    jne .ns
    jp .ns
    movsd xmm3, [r11+rcx*8]
    mov edx, r8d
    shl edx, 4
    movsd xmm4, xmm3
    mulsd xmm4, [r9+rdx]
    addsd xmm0, xmm4
    mulsd xmm3, [r9+rdx+8]
    addsd xmm1, xmm3
    jmp .nst
.ns:
    movsd xmm4, xmm2
    mulsd xmm4, xmm6
    addsd xmm0, xmm4
    mulsd xmm2, xmm7
    addsd xmm1, xmm2
.nst:
    movsd [rdi+rax], xmm0
    movsd [rdi+rax+8], xmm1
    xorpd xmm7, [s_sign]
    inc ecx
    jmp .nm
.nmd:
    jmp .inext
.sin:
    mov eax, [rsp+HA_IS]
    and eax, 1                      ; idx
    mov edx, [rsp+HA_KX]
    and edx, 1
    add edx, [rsp+HA_IS]
    and edx, 2
    mov r8d, 1
    sub r8d, edx                    ; A
    mov r9d, eax
    neg r9d
    xor r9d, r8d
    add r9d, eax                    ; B
    cvtsi2sd xmm6, r8d
    cvtsi2sd xmm7, r9d
    shl eax, 3
    add rdi, rax                    ; componente idx
    xor ecx, ecx
.sl:
    cmp ecx, [rsp+HA_MMAX]
    jge .inext
    movsd xmm0, [r14+rcx*8]
    test ecx, 1
    jnz .sb
    mulsd xmm0, xmm6
    jmp .sa
.sb:
    mulsd xmm0, xmm7
.sa:
    mov eax, ecx
    shl eax, 4
    addsd xmm0, [rdi+rax]
    movsd [rdi+rax], xmm0
    inc ecx
    jmp .sl
.inext:
    mov eax, [rsp+HA_IN]
    add eax, [rsp+HA_MMAX]
    and eax, 0x1ff
    mov [rsp+HA_IN], eax
    mov eax, [rsp+HA_IS]
    inc eax
    and eax, 3
    mov [rsp+HA_IS], eax
    inc r13d
    jmp .i
.en:
    inc dword [rsp+HA_E]
    jmp .e
.done:
    mov eax, [rsp+HA_IN]
    mov [rbp+SC_f_noise], eax
    mov eax, [rsp+HA_IS]
    mov [rbp+SC_f_sine], eax
    add rsp, HA_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; x_gen(rdi = h, rsi = d, rdx = X, rcx = Y0, r8 = Y1)
x_gen:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    movzx ebp, byte [rsi+SC_t_env_old]
    add ebp, ebp
    sub ebp, 32
    jge .a
    xor ebp, ebp                    ; it
.a: mov rdi, r12
    xor eax, eax
    mov ecx, 38*64*2
    rep stosq
    xor ecx, ecx                    ; k
.k1:
    cmp ecx, [rbx+SH_kx]
    jge .k2
    imul r8d, ecx, 640
    lea rsi, [r15+A_X_low+r8+32]
    mov eax, ecx
    shl eax, 4
    lea rdi, [r12+rax]
    xor edx, edx
.k1i:
    cmp edx, ebp
    jge .k1n
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 16
    add rdi, 1024
    inc edx
    jmp .k1i
.k1n:
    inc ecx
    jmp .k1
.k2:
    mov r9d, [rbx+SH_kx]
    add r9d, [rbx+SH_m]
.k2l:
    cmp ecx, r9d
    jge .k3
    mov eax, ecx
    shl eax, 4
    lea rdi, [r12+rax]
    lea rsi, [r13+rax+32*1024]
    xor edx, edx
.k2i:
    cmp edx, ebp
    jge .k2n
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 1024
    add rdi, 1024
    inc edx
    jmp .k2i
.k2n:
    inc ecx
    jmp .k2l
.k3:
    xor ecx, ecx
.k3l:
    cmp ecx, [rbx+SH_kx+4]
    jge .k4
    imul r8d, ecx, 640
    mov eax, ebp
    shl eax, 4
    lea rsi, [r15+A_X_low+r8+32]
    add rsi, rax
    mov eax, ecx
    shl eax, 4
    lea rdi, [r12+rax]
    mov eax, ebp
    shl eax, 10
    add rdi, rax
    mov edx, ebp
.k3i:
    cmp edx, 38
    jge .k3n
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 16
    add rdi, 1024
    inc edx
    jmp .k3i
.k3n:
    inc ecx
    jmp .k3l
.k4:
    mov r9d, [rbx+SH_kx+4]
    add r9d, [rbx+SH_m+4]
.k4l:
    cmp ecx, r9d
    jge .ret
    mov eax, ebp
    shl eax, 10
    mov edx, ecx
    shl edx, 4
    add eax, edx
    lea rdi, [r12+rax]
    lea rsi, [r14+rax]
    mov edx, ebp
.k4i:
    cmp edx, 32
    jge .k4n
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 1024
    add rdi, 1024
    inc edx
    jmp .k4i
.k4n:
    inc ecx
    jmp .k4l
.ret:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sbr_apply(rdi = stato, rsi = elemento)
SA_NCH  equ 0
SA_C    equ 4
SA_EL   equ 8
SA_SIZE equ 24
sbr_apply:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, SA_SIZE
    mov r15, rdi
    mov [rsp+SA_EL], rsi
    mov rax, rsi
    lea rcx, [r15+A_el]
    sub rax, rcx
    shr eax, 4
    imul eax, eax, SH_SIZE
    lea rbx, [r15+A_sh+rax]         ; h
    mov eax, [rsi+EL_ch]
    imul rax, rax, SC_SIZE
    lea r12, [r15+A_sc+rax]         ; d0
    lea r13, [r15+A_sc+AAC_MAXCH*SC_SIZE]
    mov ebp, [rsi+EL_type]
    mov dword [rsp+SA_NCH], 1
    cmp ebp, 1
    jne .a
    lea r13, [r12+SC_SIZE]          ; d1
    mov dword [rsp+SA_NCH], 2
.a: cmp ebp, [rbx+SH_id]
    je .b
    call .off
.b: cmp dword [rbx+SH_start], 0
    je .c
    cmp dword [rbx+SH_ready], 0
    jne .c
    call .off
.c: cmp dword [rbx+SH_pushed], 0
    jne .p
    mov eax, [rbx+SH_kx+4]
    mov [rbx+SH_kx], eax
    mov eax, [rbx+SH_m+4]
    mov [rbx+SH_m], eax
    jmp .d
.p: mov dword [rbx+SH_pushed], 0
.d: cmp dword [rbx+SH_start], 0
    je .ch
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov ecx, ebp
    call dequant
    mov dword [rbx+SH_ready], 0
.ch:
    mov dword [rsp+SA_C], 0
.cl:
    mov eax, [rsp+SA_C]
    cmp eax, [rsp+SA_NCH]
    jge .ps
    mov r14, r12
    test eax, eax
    jz .c1
    mov r14, r13                    ; d
.c1:
    ; analisi
    mov rsi, [rsp+SA_EL]
    mov ecx, [rsi+EL_ch]
    add ecx, eax
    imul rcx, rcx, CH_SIZE
    lea rsi, [r15+A_ch+CH_out+rcx]
    mov eax, [r14+SC_ypos]
    imul eax, eax, 16384
    lea rdx, [r14+SC_W+rax]
    mov rdi, r14
    call qmf_analysis
    ; banda bassa
    lea rdi, [r15+A_X_low]
    xor eax, eax
    mov ecx, 32*40*2
    rep stosq
    mov eax, [r14+SC_ypos]
    imul eax, eax, 16384
    lea r8, [r14+SC_W+rax]          ; W[ypos]
    mov eax, [r14+SC_ypos]
    xor eax, 1
    imul eax, eax, 16384
    lea r9, [r14+SC_W+rax]          ; W[1-ypos]
    xor ecx, ecx
.x1:
    cmp ecx, [rbx+SH_kx+4]
    jge .x2
    imul eax, ecx, 640
    lea rdi, [r15+A_X_low+rax+8*16]
    mov eax, ecx
    shl eax, 4
    lea rsi, [r8+rax]
    mov edx, 32
.x1i:
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 512
    add rdi, 16
    dec edx
    jnz .x1i
    inc ecx
    jmp .x1
.x2:
    xor ecx, ecx
.x2l:
    cmp ecx, [rbx+SH_kx]
    jge .x3
    imul eax, ecx, 640
    lea rdi, [r15+A_X_low+rax]
    mov eax, ecx
    shl eax, 4
    lea rsi, [r9+rax+24*512]
    mov edx, 8
.x2i:
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 512
    add rdi, 16
    dec edx
    jnz .x2i
    inc ecx
    jmp .x2l
.x3:
    xor dword [r14+SC_ypos], 1
    cmp dword [rbx+SH_start], 0
    je .xg
    mov esi, [rbx+SH_k]
    call inverse_filter
    mov rdi, rbx
    mov rsi, r14
    call chirp
    mov rdi, rbx
    mov rsi, r14
    call hf_gen
    mov rdi, rbx
    mov rsi, r14
    call mapping
    test eax, eax
    jnz .moff
    mov rdi, rbx
    mov rsi, r14
    call env_estimate
    mov rdi, rbx
    mov rsi, r14
    call gain_calc
    mov eax, [r14+SC_ypos]
    imul eax, eax, 38912
    lea rdx, [r14+SC_Y+rax]
    mov rdi, rbx
    mov rsi, r14
    call hf_assemble
    jmp .xg
.moff:
    call .off
.xg:
    mov eax, [rsp+SA_C]
    imul eax, eax, 38912
    lea rdx, [r15+A_X+rax]
    mov eax, [r14+SC_ypos]
    imul eax, eax, 38912
    lea r8, [r14+SC_Y+rax]          ; Y[ypos]
    xor eax, 38912
    mov eax, [r14+SC_ypos]
    xor eax, 1
    imul eax, eax, 38912
    lea rcx, [r14+SC_Y+rax]         ; Y[1-ypos]
    mov rdi, rbx
    mov rsi, r14
    call x_gen
    inc dword [rsp+SA_C]
    jmp .cl
.ps:
    cmp dword [r15+A_ps], 1
    jne .syn
    test ebp, ebp
    jnz .syn
    cmp dword [r15+A_pst+PS_start], 0
    je .pc
    mov rdi, r15
    mov esi, [rbx+SH_kx+4]
    add esi, [rbx+SH_m+4]
    call ps_apply
    jmp .p2
.pc:
    lea rsi, [r15+A_X]
    lea rdi, [r15+A_X+38912]
    mov ecx, 38912/8
    rep movsq
.p2:
    mov dword [rsp+SA_NCH], 2
.syn:
    mov rsi, [rsp+SA_EL]
    mov eax, [rsi+EL_ch]
    imul rax, rax, CH_SIZE
    lea rdx, [r15+A_ch+CH_out+rax]
    mov rdi, r12
    lea rsi, [r15+A_X]
    call qmf_synthesis
    cmp dword [rsp+SA_NCH], 2
    jne .ret
    mov rsi, [rsp+SA_EL]
    mov eax, [rsi+EL_ch]
    inc eax
    imul rax, rax, CH_SIZE
    lea rdx, [r15+A_ch+CH_out+rax]
    mov rdi, r13
    lea rsi, [r15+A_X+38912]
    call qmf_synthesis
.ret:
    add rsp, SA_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.off:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    jmp turnoff
