; =============================================================================
;  Girino - aacps.asm: stereo parametrico dell'AAC (HE-AACv2, ISO/IEC 14496-3 8.6.4)
;
;  Traduzione di tools/aac/psc.c (come FFmpeg): lettura dei parametri, banco
;  ibrido, decorrelazione con i filtri passa-tutto, miscela con le matrici H.
;  Stesse operazioni in doppia precisione nello stesso ordine del modello.
;  Usato solo da aacsbr.asm, con le convenzioni del C:
;    ps_read(rdi = stato, esi = bit disponibili) -> eax = bit usati
;    ps_apply(rdi = stato, esi = kx + m): A_X[0] (mono) -> A_X[0], A_X[1]
;  Le parti srotolate (hyb_cx, mapval*) e le tabelle m*_* sono generate da
;  tools/aac/psgen.py (tra ;@GENERATO e ;@FINE-GENERATO).
; =============================================================================
bits 64
default rel

%include "aacst.inc"

extern aac_gb, aac_huff
extern hps0, hps1, hps2, hps3, hps4, hps5, hps6, hps7, hps8, hps9
extern k_to_i_20, k_to_i_34, ps_pd_re, ps_pd_im, ps_ha, ps_hb
extern ps_f20_0_8, ps_f34_0_12, ps_f34_1_8, ps_f34_2_4, ps_qfract, ps_phifract
global ps_read, ps_apply
%ifdef DBG
global hyb_analysis, decorrelation, stereo, hyb_synthesis
%endif

%macro GB 1
    mov ecx, %1
    call aac_gb
%endmacro

section .rodata
align 16
p_sign:     dq 0x8000000000000000, 0
p_sign2:    dq 0x8000000000000000, 0x8000000000000000
p_half2:    dq 0.5, 0.5
p_g1:       dq 0.01899487526049, 0.01899487526049
p_g3:       dq -0.07293139167538, -0.07293139167538
p_g5:       dq 0.30596630545168, 0.30596630545168
p_half:     dq 0.5
p_quarter:  dq 0.25
p_two:      dq 2.0
p_one:      dq 1.0
p_zero:     dq 0.0
p_peak:     dq 0.76592833836465
p_1_5:      dq 1.5
p_0_05:     dq 0.05
p_ap:       dq 0.65143905753106, 0.56471812200776, 0.48954165955695
nr_par:     db 10, 20, 34, 10, 20, 34
nr_pd:      db 5, 11, 17, 5, 11, 17
nenv_tab:   db 0, 1, 2, 4, 1, 2, 3, 4
lg_tab:     db 0, 0, 1, 1, 2

section .text

; ---------------------------------------------------------------- lettura
; read_par(rdi = par[5][34], rsi = albero, edx = e, ecx = dt, r8d = tipo 0 iid, 1 icc, 2 ipd/opd)
; -> eax = 0, -1; r14 = PsSt, r15 = stato
read_par:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, 24
    mov [rsp], rsi
    mov [rsp+8], ecx
    mov [rsp+12], r8d
    mov eax, [r14+PS_nr_iid]
    test r8d, r8d
    jz .n
    mov eax, [r14+PS_nr_icc]
    cmp r8d, 1
    je .n
    mov eax, [r14+PS_nr_ipdopd]
.n: mov [rsp+16], eax
    lea eax, [rdx-1]
    test edx, edx
    jnz .ep
    mov eax, [r14+PS_num_env_old]
    dec eax
.ep:
    test eax, eax
    jns .ep2
    xor eax, eax
.ep2:
    imul edx, edx, 34
    lea rbx, [rdi+rdx]              ; par[e]
    imul eax, eax, 34
    lea rbp, [rdi+rax]              ; par[ep]
    xor r12d, r12d                  ; val
    xor r13d, r13d                  ; b
.l: cmp r13d, [rsp+16]
    jge .ok
    mov rsi, [rsp]
    call aac_huff
    sub eax, 128
    cmp dword [rsp+8], 0
    je .df
    movsx ecx, byte [rbp+r13]
    add eax, ecx
    mov r12d, eax
    jmp .t
.df:
    add r12d, eax
.t: cmp dword [rsp+12], 2
    jne .s
    and r12d, 7
.s: mov [rbx+r13], r12b
    cmp dword [rsp+12], 1
    je .c1
    ja .nx
    movsx eax, byte [rbx+r13]
    mov ecx, [r14+PS_iid_quant]
    lea ecx, [rcx*8+7]
    cmp eax, ecx
    jg .err
    neg ecx
    cmp eax, ecx
    jl .err
    jmp .nx
.c1:
    movzx eax, byte [rbx+r13]
    cmp eax, 7
    ja .err
.nx:
    inc r13d
    jmp .l
.ok:
    xor eax, eax
    jmp .r
.err:
    mov eax, -1
.r: add rsp, 24
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ps_read(rdi = stato, esi = bit disponibili) -> eax = bit usati
PR_P0   equ 0
PR_LEFT equ 8
PR_HDR  equ 12
ps_read:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r15, rdi
    lea r14, [r15+A_pst]
    mov rax, [r15+A_pos]
    mov [rsp+PR_P0], rax
    mov [rsp+PR_LEFT], esi
    GB 1
    mov [rsp+PR_HDR], eax
    test eax, eax
    jz .nh
    GB 1
    mov [r14+PS_enable_iid], eax
    test eax, eax
    jz .h2
    GB 3
    cmp eax, 5
    ja .err
    lea rcx, [nr_par]
    movsx edx, byte [rcx+rax]
    mov [r14+PS_nr_iid], edx
    xor edx, edx
    cmp eax, 2
    seta dl
    mov [r14+PS_iid_quant], edx
    lea rcx, [nr_pd]
    movsx edx, byte [rcx+rax]
    mov [r14+PS_nr_ipdopd], edx
.h2:
    GB 1
    mov [r14+PS_enable_icc], eax
    test eax, eax
    jz .h3
    GB 3
    mov [r14+PS_icc_mode], eax
    cmp eax, 5
    ja .err
    lea rcx, [nr_par]
    movsx edx, byte [rcx+rax]
    mov [r14+PS_nr_icc], edx
.h3:
    GB 1
    mov [r14+PS_enable_ext], eax
.nh:
    GB 1
    mov [r14+PS_frame_class], eax
    mov ebx, eax
    mov eax, [r14+PS_num_env]
    mov [r14+PS_num_env_old], eax
    GB 2
    lea eax, [rax+rbx*4]
    lea rcx, [nenv_tab]
    movsx eax, byte [rcx+rax]
    mov [r14+PS_num_env], eax
    mov dword [r14+PS_border], -1
    mov ebp, 1
    test ebx, ebx
    jz .fix
.v: cmp ebp, [r14+PS_num_env]
    jg .bd
    GB 5
    mov [r14+PS_border+rbp*4], eax
    cmp eax, [r14+PS_border+rbp*4-4]
    jl .err
    inc ebp
    jmp .v
.fix:
    cmp ebp, [r14+PS_num_env]
    jg .bd
    mov eax, [r14+PS_num_env]
    lea rcx, [lg_tab]
    movzx ecx, byte [rcx+rax]
    mov eax, ebp
    shl eax, 5
    sar eax, cl
    dec eax
    mov [r14+PS_border+rbp*4], eax
    inc ebp
    jmp .fix
.bd:                                ; iid
    cmp dword [r14+PS_enable_iid], 0
    je .ziid
    xor ebp, ebp
.i1:
    cmp ebp, [r14+PS_num_env]
    jge .icc
    GB 1
    mov r12d, eax
    lea eax, [rax*2]
    add eax, [r14+PS_iid_quant]
    lea rsi, [hps2]
    test eax, eax
    jz .i2
    lea rsi, [hps0]
    cmp eax, 1
    je .i2
    lea rsi, [hps3]
    cmp eax, 2
    je .i2
    lea rsi, [hps1]
.i2:
    lea rdi, [r14+PS_iid]
    mov edx, ebp
    mov ecx, r12d
    xor r8d, r8d
    call read_par
    test eax, eax
    jnz .err
    inc ebp
    jmp .i1
.ziid:
    lea rdi, [r14+PS_iid]
    xor eax, eax
    mov ecx, 170
    rep stosb
.icc:
    cmp dword [r14+PS_enable_icc], 0
    je .zicc
    xor ebp, ebp
.c1:
    cmp ebp, [r14+PS_num_env]
    jge .ext
    GB 1
    lea rsi, [hps4]
    test eax, eax
    jz .c2
    lea rsi, [hps5]
.c2:
    lea rdi, [r14+PS_icc]
    mov edx, ebp
    mov ecx, eax
    mov r8d, 1
    call read_par
    test eax, eax
    jnz .err
    inc ebp
    jmp .c1
.zicc:
    lea rdi, [r14+PS_icc]
    xor eax, eax
    mov ecx, 170
    rep stosb
.ext:
    cmp dword [r14+PS_enable_ext], 0
    je .dmy
    GB 4
    mov r12d, eax
    cmp eax, 15
    jne .x0
    GB 8
    add r12d, eax
.x0:
    shl r12d, 3                     ; cnt
.x:
    cmp r12d, 7
    jle .xd
    GB 2
    mov ebx, eax                    ; id
    mov r13, [r15+A_pos]            ; c0
    test ebx, ebx
    jnz .xn
    GB 1
    mov [r14+PS_enable_ipdopd], eax
    test eax, eax
    jz .x1
    xor ebp, ebp
.x2:
    cmp ebp, [r14+PS_num_env]
    jge .x1
    GB 1
    lea rsi, [hps6]
    test eax, eax
    jz .x3
    lea rsi, [hps7]
.x3:
    lea rdi, [r14+PS_ipd]
    mov edx, ebp
    mov ecx, eax
    mov r8d, 2
    call read_par
    GB 1
    lea rsi, [hps8]
    test eax, eax
    jz .x4
    lea rsi, [hps9]
.x4:
    lea rdi, [r14+PS_opd]
    mov edx, ebp
    mov ecx, eax
    mov r8d, 2
    call read_par
    inc ebp
    jmp .x2
.x1:
    GB 1
.xn:
    mov rax, [r15+A_pos]
    sub rax, r13
    add eax, 2
    sub r12d, eax
    jmp .x
.xd:
    test r12d, r12d
    js .err
    movsxd rax, r12d
    add [r15+A_pos], rax
.dmy:                               ; inviluppo finto fino alla fine
    mov ebx, [r14+PS_num_env]
    test ebx, ebx
    jz .d0
    cmp dword [r14+PS_border+rbx*4], 31
    jge .is
.d0:
    lea ebp, [rbx-1]
    test ebx, ebx
    jnz .d1
    mov ebp, [r14+PS_num_env_old]
    dec ebp
.d1:
    test ebp, ebp
    js .d5
    cmp ebp, ebx
    je .d5
    imul eax, ebx, 34
    imul ecx, ebp, 34
    cmp dword [r14+PS_enable_iid], 0
    je .d2
    lea rdi, [r14+PS_iid+rax]
    lea rsi, [r14+PS_iid+rcx]
    call .cp34
.d2:
    cmp dword [r14+PS_enable_icc], 0
    je .d3
    lea rdi, [r14+PS_icc+rax]
    lea rsi, [r14+PS_icc+rcx]
    call .cp34
.d3:
    cmp dword [r14+PS_enable_ipdopd], 0
    je .d5
    lea rdi, [r14+PS_ipd+rax]
    lea rsi, [r14+PS_ipd+rcx]
    call .cp34
    lea rdi, [r14+PS_opd+rax]
    lea rsi, [r14+PS_opd+rcx]
    call .cp34
.d5:
    imul eax, ebx, 34
    cmp dword [r14+PS_enable_iid], 0
    je .d7
    mov edx, [r14+PS_iid_quant]
    lea edx, [rdx*8+7]
    xor ecx, ecx
.d6:
    cmp ecx, [r14+PS_nr_iid]
    jge .d7
    lea r8d, [rax+rcx]
    movsx r9d, byte [r14+PS_iid+r8]
    cmp r9d, edx
    jg .err
    neg r9d
    cmp r9d, edx
    jg .err
    inc ecx
    jmp .d6
.d7:
    cmp dword [r14+PS_enable_icc], 0
    je .d9
    xor ecx, ecx
.d8:
    cmp ecx, [r14+PS_nr_iid]
    jge .d9
    lea r8d, [rax+rcx]
    cmp byte [r14+PS_icc+r8], 7
    ja .err
    inc ecx
    jmp .d8
.d9:
    inc ebx
    mov [r14+PS_num_env], ebx
    mov dword [r14+PS_border+rbx*4], 31
.is:
    mov eax, [r14+PS_is34]
    mov [r14+PS_is34_old], eax
    mov eax, [r14+PS_enable_iid]
    or eax, [r14+PS_enable_icc]
    jz .s1
    xor eax, eax
    cmp dword [r14+PS_enable_iid], 0
    je .s2
    cmp dword [r14+PS_nr_iid], 34
    je .s34
.s2:
    cmp dword [r14+PS_enable_icc], 0
    je .s3
    cmp dword [r14+PS_nr_icc], 34
    jne .s3
.s34:
    mov eax, 1
.s3:
    mov [r14+PS_is34], eax
.s1:
    cmp dword [r14+PS_enable_ipdopd], 0
    jne .s4
    lea rdi, [r14+PS_ipd]
    xor eax, eax
    mov ecx, 340
    rep stosb
.s4:
    cmp dword [rsp+PR_HDR], 0
    je .s5
    mov dword [r14+PS_start], 1
.s5:
    mov rax, [r15+A_pos]
    sub rax, [rsp+PR_P0]
    movsxd rcx, dword [rsp+PR_LEFT]
    cmp rax, rcx
    jle .ret
.err:
    mov dword [r14+PS_start], 0
    movsxd rax, dword [rsp+PR_LEFT]
    add rax, [rsp+PR_P0]
    mov [r15+A_pos], rax
    lea rdi, [r14+PS_iid]
    xor eax, eax
    mov ecx, 680
    rep stosb
    mov eax, [rsp+PR_LEFT]
.ret:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.cp34:                              ; rdi <- rsi, 34 byte
    push rcx
    mov ecx, 34
    rep movsb
    pop rcx
    ret

;@GENERATO
; ---------------------------------------------------------------- generato
section .rodata
m34_20f: db 20
    db 0, 0, 1, 255, 3
    db 1, 2, 2, 255, 3
    db 3, 3, 4, 255, 3
    db 4, 5, 5, 255, 3
    db 6, 7, 255, 255, 2
    db 8, 9, 255, 255, 2
    db 10, 255, 255, 255, 1
    db 11, 255, 255, 255, 1
    db 12, 13, 255, 255, 2
    db 14, 15, 255, 255, 2
    db 16, 255, 255, 255, 1
    db 17, 255, 255, 255, 1
    db 18, 255, 255, 255, 1
    db 19, 255, 255, 255, 1
    db 20, 21, 255, 255, 2
    db 22, 23, 255, 255, 2
    db 24, 25, 255, 255, 2
    db 26, 27, 255, 255, 2
    db 28, 29, 30, 31, 4
    db 32, 33, 255, 255, 2
m34_20n: db 11
    db 0, 0, 1, 255, 3
    db 1, 2, 2, 255, 3
    db 3, 3, 4, 255, 3
    db 4, 5, 5, 255, 3
    db 6, 7, 255, 255, 2
    db 8, 9, 255, 255, 2
    db 10, 255, 255, 255, 1
    db 11, 255, 255, 255, 1
    db 12, 13, 255, 255, 2
    db 14, 15, 255, 255, 2
    db 16, 255, 255, 255, 1
m10_20f: db 20
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
m10_20n: db 11
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 255, 255, 255, 255, 1
m20_34f: db 34
    db 0, 255, 255, 255, 1
    db 0, 1, 255, 255, 2
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 3, 255, 255, 2
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 10, 255, 255, 255, 1
    db 11, 255, 255, 255, 1
    db 12, 255, 255, 255, 1
    db 13, 255, 255, 255, 1
    db 14, 255, 255, 255, 1
    db 14, 255, 255, 255, 1
    db 15, 255, 255, 255, 1
    db 15, 255, 255, 255, 1
    db 16, 255, 255, 255, 1
    db 16, 255, 255, 255, 1
    db 17, 255, 255, 255, 1
    db 17, 255, 255, 255, 1
    db 18, 255, 255, 255, 1
    db 18, 255, 255, 255, 1
    db 18, 255, 255, 255, 1
    db 18, 255, 255, 255, 1
    db 19, 255, 255, 255, 1
    db 19, 255, 255, 255, 1
m20_34n: db 17
    db 0, 255, 255, 255, 1
    db 0, 1, 255, 255, 2
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 3, 255, 255, 2
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 10, 255, 255, 255, 1
m10_34f: db 34
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 5, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 6, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 7, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 8, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
    db 9, 255, 255, 255, 1
m10_34n: db 17
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 0, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 1, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 2, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 3, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 4, 255, 255, 255, 1
    db 255, 255, 255, 255, 1
align 8
p_third:    dq 0.3333333432674408
section .text

mapval34_20:                         ; rdi = 34 double
    movsd xmm0, [rdi+0]
    mulsd xmm0, [p_two]
    addsd xmm0, [rdi+8]
    mulsd xmm0, [p_third]
    movsd [rdi+0], xmm0
    movsd xmm1, [rdi+16]
    mulsd xmm1, [p_two]
    movsd xmm0, [rdi+8]
    addsd xmm0, xmm1
    mulsd xmm0, [p_third]
    movsd [rdi+8], xmm0
    movsd xmm0, [rdi+24]
    mulsd xmm0, [p_two]
    addsd xmm0, [rdi+32]
    mulsd xmm0, [p_third]
    movsd [rdi+16], xmm0
    movsd xmm1, [rdi+40]
    mulsd xmm1, [p_two]
    movsd xmm0, [rdi+32]
    addsd xmm0, xmm1
    mulsd xmm0, [p_third]
    movsd [rdi+24], xmm0
    movsd xmm0, [rdi+48]
    addsd xmm0, [rdi+56]
    mulsd xmm0, [p_half]
    movsd [rdi+32], xmm0
    movsd xmm0, [rdi+64]
    addsd xmm0, [rdi+72]
    mulsd xmm0, [p_half]
    movsd [rdi+40], xmm0
    movsd xmm0, [rdi+80]
    movsd [rdi+48], xmm0
    movsd xmm0, [rdi+88]
    movsd [rdi+56], xmm0
    movsd xmm0, [rdi+96]
    addsd xmm0, [rdi+104]
    mulsd xmm0, [p_half]
    movsd [rdi+64], xmm0
    movsd xmm0, [rdi+112]
    addsd xmm0, [rdi+120]
    mulsd xmm0, [p_half]
    movsd [rdi+72], xmm0
    movsd xmm0, [rdi+128]
    movsd [rdi+80], xmm0
    movsd xmm0, [rdi+136]
    movsd [rdi+88], xmm0
    movsd xmm0, [rdi+144]
    movsd [rdi+96], xmm0
    movsd xmm0, [rdi+152]
    movsd [rdi+104], xmm0
    movsd xmm0, [rdi+160]
    addsd xmm0, [rdi+168]
    mulsd xmm0, [p_half]
    movsd [rdi+112], xmm0
    movsd xmm0, [rdi+176]
    addsd xmm0, [rdi+184]
    mulsd xmm0, [p_half]
    movsd [rdi+120], xmm0
    movsd xmm0, [rdi+192]
    addsd xmm0, [rdi+200]
    mulsd xmm0, [p_half]
    movsd [rdi+128], xmm0
    movsd xmm0, [rdi+208]
    addsd xmm0, [rdi+216]
    mulsd xmm0, [p_half]
    movsd [rdi+136], xmm0
    movsd xmm0, [rdi+224]
    addsd xmm0, [rdi+232]
    addsd xmm0, [rdi+240]
    addsd xmm0, [rdi+248]
    mulsd xmm0, [p_quarter]
    movsd [rdi+144], xmm0
    movsd xmm0, [rdi+256]
    addsd xmm0, [rdi+264]
    mulsd xmm0, [p_half]
    movsd [rdi+152], xmm0
    ret

mapval20_34:                         ; rdi = 34 double
    movsd xmm0, [rdi+152]
    movsd [rdi+256], xmm0
    movsd xmm0, [rdi+152]
    movsd [rdi+264], xmm0
    movsd xmm0, [rdi+144]
    movsd [rdi+224], xmm0
    movsd xmm0, [rdi+144]
    movsd [rdi+232], xmm0
    movsd xmm0, [rdi+144]
    movsd [rdi+240], xmm0
    movsd xmm0, [rdi+144]
    movsd [rdi+248], xmm0
    movsd xmm0, [rdi+136]
    movsd [rdi+208], xmm0
    movsd xmm0, [rdi+136]
    movsd [rdi+216], xmm0
    movsd xmm0, [rdi+128]
    movsd [rdi+192], xmm0
    movsd xmm0, [rdi+128]
    movsd [rdi+200], xmm0
    movsd xmm0, [rdi+120]
    movsd [rdi+176], xmm0
    movsd xmm0, [rdi+120]
    movsd [rdi+184], xmm0
    movsd xmm0, [rdi+112]
    movsd [rdi+160], xmm0
    movsd xmm0, [rdi+112]
    movsd [rdi+168], xmm0
    movsd xmm0, [rdi+104]
    movsd [rdi+152], xmm0
    movsd xmm0, [rdi+96]
    movsd [rdi+144], xmm0
    movsd xmm0, [rdi+88]
    movsd [rdi+136], xmm0
    movsd xmm0, [rdi+80]
    movsd [rdi+128], xmm0
    movsd xmm0, [rdi+72]
    movsd [rdi+112], xmm0
    movsd xmm0, [rdi+72]
    movsd [rdi+120], xmm0
    movsd xmm0, [rdi+64]
    movsd [rdi+96], xmm0
    movsd xmm0, [rdi+64]
    movsd [rdi+104], xmm0
    movsd xmm0, [rdi+56]
    movsd [rdi+88], xmm0
    movsd xmm0, [rdi+48]
    movsd [rdi+80], xmm0
    movsd xmm0, [rdi+40]
    movsd [rdi+64], xmm0
    movsd xmm0, [rdi+40]
    movsd [rdi+72], xmm0
    movsd xmm0, [rdi+32]
    movsd [rdi+48], xmm0
    movsd xmm0, [rdi+32]
    movsd [rdi+56], xmm0
    movsd xmm0, [rdi+24]
    movsd [rdi+40], xmm0
    movsd xmm0, [rdi+16]
    addsd xmm0, [rdi+24]
    mulsd xmm0, [p_half]
    movsd [rdi+32], xmm0
    movsd xmm0, [rdi+16]
    movsd [rdi+24], xmm0
    movsd xmm0, [rdi+8]
    movsd [rdi+16], xmm0
    movsd xmm0, [rdi+0]
    addsd xmm0, [rdi+8]
    mulsd xmm0, [p_half]
    movsd [rdi+8], xmm0
    ret

; hyb_cx(rdi = uscita, rsi = ingresso, rdx = filtro, rcx = passo in byte, r8d = n)
hyb_cx:
    movupd xmm0, [rsi+0]
    movupd xmm1, [rsi+192]
    movapd xmm4, xmm0
    addpd xmm4, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm10, xmm0
    movupd xmm0, [rsi+16]
    movupd xmm1, [rsi+176]
    movapd xmm5, xmm0
    addpd xmm5, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm11, xmm0
    movupd xmm0, [rsi+32]
    movupd xmm1, [rsi+160]
    movapd xmm6, xmm0
    addpd xmm6, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm12, xmm0
    movupd xmm0, [rsi+48]
    movupd xmm1, [rsi+144]
    movapd xmm7, xmm0
    addpd xmm7, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm13, xmm0
    movupd xmm0, [rsi+64]
    movupd xmm1, [rsi+128]
    movapd xmm8, xmm0
    addpd xmm8, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm14, xmm0
    movupd xmm0, [rsi+80]
    movupd xmm1, [rsi+112]
    movapd xmm9, xmm0
    addpd xmm9, xmm1
    subpd xmm0, xmm1
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [p_sign]
    movapd xmm15, xmm0
.l: movsd xmm0, [rdx+96]
    unpcklpd xmm0, xmm0
    movupd xmm1, [rsi+96]
    mulpd xmm0, xmm1
    movsd xmm1, [rdx+0]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm4
    movsd xmm2, [rdx+8]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm10
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movsd xmm1, [rdx+16]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm5
    movsd xmm2, [rdx+24]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm11
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movsd xmm1, [rdx+32]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm6
    movsd xmm2, [rdx+40]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm12
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movsd xmm1, [rdx+48]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm7
    movsd xmm2, [rdx+56]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm13
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movsd xmm1, [rdx+64]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm8
    movsd xmm2, [rdx+72]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm14
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movsd xmm1, [rdx+80]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm9
    movsd xmm2, [rdx+88]
    unpcklpd xmm2, xmm2
    mulpd xmm2, xmm15
    addpd xmm1, xmm2
    addpd xmm0, xmm1
    movupd [rdi], xmm0
    add rdi, rcx
    sub rdx, -128
    dec r8d
    jnz .l
    ret
;@FINE-GENERATO

; ---------------------------------------------------------------- banco ibrido
; hyb2_re(rsi = ingresso, rdi = out[2][32][2], edx = rev)
hyb2_re:
    lea r8, [rdi+512]
    mov r9, rdi
    test edx, edx
    jnz .a
    xchg r8, r9
.a: mov ecx, 32                     ; r8 = out[rev], r9 = out[!rev]
.l: movupd xmm0, [rsi+96]
    mulpd xmm0, [p_half2]           ; ri
    xorpd xmm1, xmm1                ; ro
    movupd xmm2, [rsi+16]
    movupd xmm3, [rsi+176]
    addpd xmm2, xmm3
    mulpd xmm2, [p_g1]
    addpd xmm1, xmm2
    movupd xmm2, [rsi+48]
    movupd xmm3, [rsi+144]
    addpd xmm2, xmm3
    mulpd xmm2, [p_g3]
    addpd xmm1, xmm2
    movupd xmm2, [rsi+80]
    movupd xmm3, [rsi+112]
    addpd xmm2, xmm3
    mulpd xmm2, [p_g5]
    addpd xmm1, xmm2
    movapd xmm2, xmm0
    addpd xmm2, xmm1
    movupd [r8], xmm2
    subpd xmm0, xmm1
    movupd [r9], xmm0
    add rsi, 16
    add r8, 16
    add r9, 16
    dec ecx
    jnz .l
    ret

; hyb_analysis(rdi = out[91][32][2], rsi = X[38][64][2], edx = is34); r14 = PsSt
hyb_analysis:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, 136                    ; t[8][2]
    mov rbx, rdi
    mov rbp, rsi
    mov r12d, edx
    xor ecx, ecx                    ; in_buf[i][j+6] = X[j][i]
.c: imul eax, ecx, 704
    lea rdi, [r14+PS_in_buf+rax+96]
    mov eax, ecx
    shl eax, 4
    lea rsi, [rbp+rax]
    mov edx, 38
.cj:
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 1024
    add rdi, 16
    dec edx
    jnz .cj
    inc ecx
    cmp ecx, 5
    jl .c
    xor r13d, r13d                  ; i
    test r12d, r12d
    jz .a20
.a34:
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax]
    lea rsi, [r14+PS_in_buf+rax]
    lea rdx, [ps_f34_0_12]
    mov ecx, 512
    mov r8d, 12
    call hyb_cx
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax+12*512]
    lea rsi, [r14+PS_in_buf+rax+704]
    lea rdx, [ps_f34_1_8]
    mov ecx, 512
    mov r8d, 8
    call hyb_cx
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax+20*512]
    lea rsi, [r14+PS_in_buf+rax+2*704]
    lea rdx, [ps_f34_2_4]
    mov ecx, 512
    mov r8d, 4
    call hyb_cx
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax+24*512]
    lea rsi, [r14+PS_in_buf+rax+3*704]
    lea rdx, [ps_f34_2_4]
    mov ecx, 512
    mov r8d, 4
    call hyb_cx
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax+28*512]
    lea rsi, [r14+PS_in_buf+rax+4*704]
    lea rdx, [ps_f34_2_4]
    mov ecx, 512
    mov r8d, 4
    call hyb_cx
    inc r13d
    cmp r13d, 32
    jl .a34
    mov ecx, 5                      ; first
    lea r8, [rbx+27*512]            ; out + base
    jmp .hi
.a20:
    mov eax, r13d
    shl eax, 4
    mov rdi, rsp
    lea rsi, [r14+PS_in_buf+rax]
    lea rdx, [ps_f20_0_8]
    mov ecx, 16
    mov r8d, 8
    call hyb_cx
    mov eax, r13d
    shl eax, 4
    lea rdi, [rbx+rax]
    movupd xmm0, [rsp+6*16]
    movupd [rdi], xmm0
    movupd xmm0, [rsp+7*16]
    movupd [rdi+512], xmm0
    movupd xmm0, [rsp]
    movupd [rdi+2*512], xmm0
    movupd xmm0, [rsp+16]
    movupd [rdi+3*512], xmm0
    movupd xmm0, [rsp+2*16]
    movupd xmm1, [rsp+5*16]
    addpd xmm0, xmm1
    movupd [rdi+4*512], xmm0
    movupd xmm0, [rsp+3*16]
    movupd xmm1, [rsp+4*16]
    addpd xmm0, xmm1
    movupd [rdi+5*512], xmm0
    inc r13d
    cmp r13d, 32
    jl .a20
    lea rsi, [r14+PS_in_buf+704]
    lea rdi, [rbx+6*512]
    mov edx, 1
    call hyb2_re
    lea rsi, [r14+PS_in_buf+2*704]
    lea rdi, [rbx+8*512]
    xor edx, edx
    call hyb2_re
    mov ecx, 3
    lea r8, [rbx+7*512]
.hi:                                ; out[base+i][j] = X[j][i], i >= first
    mov eax, ecx
    shl eax, 9
    lea rdi, [r8+rax]
    mov eax, ecx
    shl eax, 4
    lea rsi, [rbp+rax]
    mov edx, 32
.hj:
    movupd xmm0, [rsi]
    movupd [rdi], xmm0
    add rsi, 1024
    add rdi, 16
    dec edx
    jnz .hj
    inc ecx
    cmp ecx, 64
    jl .hi
    xor ecx, ecx                    ; in_buf[i][0..5] = in_buf[i][32..37]
.m: imul eax, ecx, 704
    lea rdi, [r14+PS_in_buf+rax]
    lea rsi, [rdi+512]
    push rcx
    mov ecx, 12
    rep movsq
    pop rcx
    inc ecx
    cmp ecx, 5
    jl .m
    add rsp, 136
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; hyb_synthesis(rdi = X[38][64][2], rsi = in[91][32][2], edx = is34)
hyb_synthesis:
    xor ecx, ecx                    ; n
    test edx, edx
    jz .s20
.s34:
    mov eax, ecx
    shl eax, 4
    lea r8, [rsi+rax]               ; &in[0][n]
    mov eax, ecx
    shl eax, 10
    lea r9, [rdi+rax]               ; X[n]
    xorpd xmm0, xmm0
    xor edx, edx
.a: movupd xmm1, [r8+rdx]
    addpd xmm0, xmm1
    add edx, 512
    cmp edx, 12*512
    jl .a
    movupd [r9], xmm0
    xorpd xmm0, xmm0
.b: movupd xmm1, [r8+rdx]
    addpd xmm0, xmm1
    add edx, 512
    cmp edx, 20*512
    jl .b
    movupd [r9+16], xmm0
    xorpd xmm0, xmm0
.c: movupd xmm1, [r8+rdx]
    addpd xmm0, xmm1
    add edx, 512
    cmp edx, 24*512
    jl .c
    movupd [r9+32], xmm0
    xorpd xmm0, xmm0
.d: movupd xmm1, [r8+rdx]
    addpd xmm0, xmm1
    add edx, 512
    cmp edx, 28*512
    jl .d
    movupd [r9+48], xmm0
    xorpd xmm0, xmm0
.e: movupd xmm1, [r8+rdx]
    addpd xmm0, xmm1
    add edx, 512
    cmp edx, 32*512
    jl .e
    movupd [r9+64], xmm0
    mov edx, 5
.f: mov eax, edx                    ; X[n][i] = in[27+i][n]
    add eax, 27
    shl eax, 9
    movupd xmm0, [r8+rax]
    mov eax, edx
    shl eax, 4
    movupd [r9+rax], xmm0
    inc edx
    cmp edx, 64
    jl .f
    inc ecx
    cmp ecx, 32
    jl .s34
    ret
.s20:
    mov eax, ecx
    shl eax, 4
    lea r8, [rsi+rax]
    mov eax, ecx
    shl eax, 10
    lea r9, [rdi+rax]
    movupd xmm0, [r8]
    movupd xmm1, [r8+512]
    addpd xmm0, xmm1
    movupd xmm1, [r8+2*512]
    addpd xmm0, xmm1
    movupd xmm1, [r8+3*512]
    addpd xmm0, xmm1
    movupd xmm1, [r8+4*512]
    addpd xmm0, xmm1
    movupd xmm1, [r8+5*512]
    addpd xmm0, xmm1
    movupd [r9], xmm0
    movupd xmm0, [r8+6*512]
    movupd xmm1, [r8+7*512]
    addpd xmm0, xmm1
    movupd [r9+16], xmm0
    movupd xmm0, [r8+8*512]
    movupd xmm1, [r8+9*512]
    addpd xmm0, xmm1
    movupd [r9+32], xmm0
    mov edx, 3
.g: mov eax, edx
    add eax, 7
    shl eax, 9
    movupd xmm0, [r8+rax]
    mov eax, edx
    shl eax, 4
    movupd [r9+rax], xmm0
    inc edx
    cmp edx, 64
    jl .g
    inc ecx
    cmp ecx, 32
    jl .s20
    ret

; ---------------------------------------------------------------- decorrelazione
; decorrelation(rdi = out[91][32][2], rsi = s[91][32][2], edx = is34); r14 = PsSt
DC_NB   equ 0
DC_NP   equ 4
DC_NA   equ 8
DC_DC   equ 12
DC_SD   equ 16
DC_K    equ 20
DC_IS   equ 24
DC_SIZE equ 40
decorrelation:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, DC_SIZE
    mov rbx, rdi
    mov rbp, rsi
    mov r12d, edx
    mov [rsp+DC_IS], edx
    lea r13, [k_to_i_20]
    mov dword [rsp+DC_NB], 71
    mov dword [rsp+DC_NP], 20
    mov dword [rsp+DC_NA], 30
    mov dword [rsp+DC_DC], 10
    mov dword [rsp+DC_SD], 42
    test edx, edx
    jz .p
    lea r13, [k_to_i_34]
    mov dword [rsp+DC_NB], 91
    mov dword [rsp+DC_NP], 34
    mov dword [rsp+DC_NA], 50
    mov dword [rsp+DC_DC], 32
    mov dword [rsp+DC_SD], 62
.p: lea rdi, [r14+PS_power]
    xor eax, eax
    mov ecx, 34*32
    rep stosq
    cmp r12d, [r14+PS_is34_old]
    je .pw
    lea rdi, [r14+PS_delay]
    mov ecx, (PS_H11-PS_delay)/8
    rep stosq
.pw:                                ; potenza per banda di parametri
    xor ecx, ecx                    ; k
.pk:
    movsx eax, byte [r13+rcx]
    shl eax, 8
    lea rdi, [r14+PS_power+rax]
    mov eax, ecx
    shl eax, 9
    lea rsi, [rbp+rax]
    mov edx, 32
.pn:
    movupd xmm0, [rsi]
    mulpd xmm0, xmm0
    movapd xmm1, xmm0
    unpckhpd xmm1, xmm1
    addsd xmm0, xmm1
    addsd xmm0, [rdi]
    movsd [rdi], xmm0
    add rsi, 16
    add rdi, 8
    dec edx
    jnz .pn
    inc ecx
    cmp ecx, [rsp+DC_NB]
    jl .pk
    xor ecx, ecx                    ; i
.ti:
    movsd xmm2, [r14+PS_peak_nrg+rcx*8]
    movsd xmm3, [r14+PS_power_smooth+rcx*8]
    movsd xmm4, [r14+PS_peak_diff+rcx*8]
    mov eax, ecx
    shl eax, 8
    lea rsi, [r14+PS_power+rax]
    lea rdi, [r14+PS_tg+rax]
    xor edx, edx
.tn:
    movsd xmm1, [rsi+rdx*8]         ; potenza
    movsd xmm0, [p_peak]
    mulsd xmm0, xmm2
    maxsd xmm0, xmm1
    movapd xmm2, xmm0               ; picco
    movapd xmm0, xmm1
    subsd xmm0, xmm3
    mulsd xmm0, [p_quarter]
    addsd xmm3, xmm0                ; liscia
    movapd xmm0, xmm2
    subsd xmm0, xmm1
    subsd xmm0, xmm4
    mulsd xmm0, [p_quarter]
    addsd xmm4, xmm0                ; differenza
    movsd xmm0, [p_1_5]
    mulsd xmm0, xmm4                ; den
    movsd xmm5, [p_one]
    ucomisd xmm0, xmm3
    jbe .t1
    movapd xmm5, xmm3
    divsd xmm5, xmm0
.t1:
    movsd [rdi+rdx*8], xmm5
    inc edx
    cmp edx, 32
    jl .tn
    movsd [r14+PS_peak_nrg+rcx*8], xmm2
    movsd [r14+PS_power_smooth+rcx*8], xmm3
    movsd [r14+PS_peak_diff+rcx*8], xmm4
    inc ecx
    cmp ecx, [rsp+DC_NP]
    jl .ti
    mov dword [rsp+DC_K], 0
.ak:                                ; passa-tutto
    mov ecx, [rsp+DC_K]
    cmp ecx, [rsp+DC_NA]
    jge .rest
    call .shift                     ; rdi = delay[k]
    imul eax, ecx, 1776
    lea r8, [r14+PS_ap_delay+rax]   ; ap_delay[k]
    xor edx, edx
.am:
    imul eax, edx, 592
    lea rdi, [r8+rax]
    lea rsi, [rdi+512]
    mov r9d, ecx
    mov ecx, 10
    rep movsq
    mov ecx, r9d
    inc edx
    cmp edx, 3
    jl .am
    mov eax, ecx                    ; gds
    sub eax, [rsp+DC_DC]
    cvtsi2sd xmm0, eax
    mulsd xmm0, [p_0_05]
    movsd xmm1, [p_one]
    subsd xmm1, xmm0
    ucomisd xmm1, [p_zero]
    jae .g1
    xorpd xmm1, xmm1
.g1:
    ucomisd xmm1, [p_one]
    jbe .g2
    movsd xmm1, [p_one]
.g2:
    movsd xmm12, [p_ap]
    mulsd xmm12, xmm1
    unpcklpd xmm12, xmm12
    movsd xmm13, [p_ap+8]
    mulsd xmm13, xmm1
    unpcklpd xmm13, xmm13
    movsd xmm14, [p_ap+16]
    mulsd xmm14, xmm1
    unpcklpd xmm14, xmm14
    imul eax, [rsp+DC_IS], 100
    lea eax, [rax+rcx*2]
    lea rsi, [ps_phifract]
    lea rsi, [rsi+rax*8]
    movsd xmm4, [rsi]
    unpcklpd xmm4, xmm4             ; (phi0, phi0)
    movsd xmm5, [rsi+8]
    unpcklpd xmm5, xmm5
    xorpd xmm5, [p_sign]            ; (-phi1, phi1)
    imul eax, [rsp+DC_IS], 300
    imul edx, ecx, 6
    add eax, edx
    lea rsi, [ps_qfract]
    lea rsi, [rsi+rax*8]
    movsd xmm6, [rsi]
    unpcklpd xmm6, xmm6
    movsd xmm9, [rsi+8]
    unpcklpd xmm9, xmm9
    xorpd xmm9, [p_sign]
    movsd xmm7, [rsi+16]
    unpcklpd xmm7, xmm7
    movsd xmm10, [rsi+24]
    unpcklpd xmm10, xmm10
    xorpd xmm10, [p_sign]
    movsd xmm8, [rsi+32]
    unpcklpd xmm8, xmm8
    movsd xmm11, [rsi+40]
    unpcklpd xmm11, xmm11
    xorpd xmm11, [p_sign]
    imul eax, ecx, 736
    lea r9, [r14+PS_delay+rax+192]  ; dl = delay[k] + 12
    movsx eax, byte [r13+rcx]
    shl eax, 8
    lea r10, [r14+PS_tg+rax]        ; tg[b]
    mov eax, ecx
    shl eax, 9
    lea r11, [rbx+rax]              ; out[k]
    xor edx, edx                    ; n
.an:
    mov eax, edx
    shl eax, 4
    movupd xmm0, [r9+rax]
    movapd xmm1, xmm0
    mulpd xmm0, xmm4
    shufpd xmm1, xmm1, 1
    mulpd xmm1, xmm5
    addpd xmm0, xmm1                ; (ir, ii)
%macro APS 4                        ; m, ag, QA, QB
    movapd xmm2, %2
    mulpd xmm2, xmm0                ; (ar, ai)
    movupd xmm1, [r8+%1*592+rax+(2-%1)*16]
    movapd xmm3, xmm1
    mulpd xmm1, %3
    shufpd xmm3, xmm3, 1
    mulpd xmm3, %4
    addpd xmm1, xmm3
    subpd xmm1, xmm2
    movapd xmm3, %2
    mulpd xmm3, xmm1
    addpd xmm3, xmm0
    movupd [r8+%1*592+rax+5*16], xmm3
    movapd xmm0, xmm1
%endmacro
    APS 0, xmm12, xmm6, xmm9
    APS 1, xmm13, xmm7, xmm10
    APS 2, xmm14, xmm8, xmm11
    movsd xmm1, [r10+rdx*8]
    unpcklpd xmm1, xmm1
    mulpd xmm1, xmm0
    movupd [r11+rax], xmm1
    inc edx
    cmp edx, 32
    jl .an
    inc dword [rsp+DC_K]
    jmp .ak
.rest:
    cmp ecx, [rsp+DC_NB]
    jge .ret
    call .shift
    mov edx, 14*16
    cmp ecx, [rsp+DC_SD]
    jl .r1
    mov edx, 1*16
.r1:
    neg rdx
    lea rsi, [rdi+rdx+14*16]        ; delay[k] + 14 - d
    movsx eax, byte [r13+rcx]
    shl eax, 8
    lea r10, [r14+PS_tg+rax]
    mov eax, ecx
    shl eax, 9
    lea r11, [rbx+rax]
    xor edx, edx
.rn:
    movsd xmm1, [r10+rdx*8]
    unpcklpd xmm1, xmm1
    movupd xmm0, [rsi]
    mulpd xmm0, xmm1
    movupd [r11], xmm0
    add rsi, 16
    add r11, 16
    inc edx
    cmp edx, 32
    jl .rn
    inc ecx
    mov [rsp+DC_K], ecx
    jmp .rest
.ret:
    add rsp, DC_SIZE
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.shift:                             ; ecx = k: delay[k][0..13] = [32..45], [14..45] = s[k]; rdi = delay[k]
    push rcx
    imul eax, ecx, 736
    lea rdi, [r14+PS_delay+rax]
    push rdi
    lea rsi, [rdi+512]
    mov ecx, 28
    rep movsq
    mov rcx, [rsp+8]
    shl ecx, 9
    lea rsi, [rbp+rcx]
    mov ecx, 64
    rep movsq
    pop rdi
    pop rcx
    ret

; ---------------------------------------------------------------- miscela
; remap(rdi = buf[5][34], rsi = par[5][34], edx = num, ecx = full, r8d = is34) -> rax
remap:
    mov rax, rdi
    cmp dword [r14+PS_num_env], 0
    jle .r
    test r8d, r8d
    jz .t20
    cmp edx, 20
    je .a
    cmp edx, 11
    je .a
    cmp edx, 10
    je .b
    cmp edx, 5
    je .b
    mov rax, rsi
    ret
.a: lea r9, [m20_34f]
    lea r10, [m20_34n]
    jmp .go
.b: lea r9, [m10_34f]
    lea r10, [m10_34n]
    jmp .go
.t20:
    cmp edx, 34
    je .c
    cmp edx, 17
    je .c
    cmp edx, 10
    je .d
    cmp edx, 5
    je .d
    mov rax, rsi
    ret
.c: lea r9, [m34_20f]
    lea r10, [m34_20n]
    jmp .go
.d: lea r9, [m10_20f]
    lea r10, [m10_20n]
.go:
    test ecx, ecx
    cmovz r9, r10
    push rbx
    push r12
    push r13
    xor r12d, r12d                  ; e
.e: mov r10, r9
    movzx r11d, byte [r10]          ; uscite
    inc r10
    xor r13d, r13d                  ; o
.o: xor ebx, ebx                    ; somma
    xor ecx, ecx
.s: movzx eax, byte [r10+rcx]
    cmp eax, 255
    je .s2
    movsx eax, byte [rsi+rax]
    add ebx, eax
.s2:
    inc ecx
    cmp ecx, 4
    jl .s
    movzx ecx, byte [r10+4]
    mov eax, ebx
    cdq
    idiv ecx
    mov [rdi+r13], al
    add r10, 5
    inc r13d
    cmp r13d, r11d
    jl .o
    add rdi, 34
    add rsi, 34
    inc r12d
    cmp r12d, [r14+PS_num_env]
    jl .e
    imul eax, r12d, 34
    sub rdi, rax
    mov rax, rdi
    pop r13
    pop r12
    pop rbx
.r: ret

; stereo(rdi = l[91][32][2], rsi = r[91][32][2], edx = is34); r14 = PsSt
ST_LUT  equ 0
ST_IID  equ 8
ST_ICC  equ 16
ST_IPD  equ 24
ST_OPD  equ 32
ST_L    equ 40
ST_R    equ 48
ST_K2I  equ 56
ST_E    equ 64
ST_NP   equ 68
ST_NI   equ 72
ST_NB   equ 76
ST_IS   equ 80
ST_K    equ 84
ST_CNT  equ 88
ST_SIZE equ 104
stereo:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, ST_SIZE
    mov [rsp+ST_L], rdi
    mov [rsp+ST_R], rsi
    mov [rsp+ST_IS], edx
    lea rax, [k_to_i_20]
    mov dword [rsp+ST_NP], 20
    mov dword [rsp+ST_NI], 11
    mov dword [rsp+ST_NB], 71
    test edx, edx
    jz .a
    lea rax, [k_to_i_34]
    mov dword [rsp+ST_NP], 34
    mov dword [rsp+ST_NI], 17
    mov dword [rsp+ST_NB], 91
.a: mov [rsp+ST_K2I], rax
    lea rax, [ps_ha]
    cmp dword [r14+PS_icc_mode], 3
    jl .b
    lea rax, [ps_hb]
.b: mov [rsp+ST_LUT], rax
    mov eax, [r14+PS_num_env_old]   ; H[j][c][0] = H[j][c][num_env_old]
    test eax, eax
    jz .c
    imul eax, eax, 272
    xor edx, edx
.c1:
    imul ecx, edx, 1632
    lea rdi, [r14+PS_H11+rcx]
    lea rsi, [rdi+rax]
    mov ecx, 34
    rep movsq
    inc edx
    cmp edx, 8
    jl .c1
.c: lea rdi, [r14+PS_ib]
    lea rsi, [r14+PS_iid]
    mov edx, [r14+PS_nr_iid]
    mov ecx, 1
    mov r8d, [rsp+ST_IS]
    call remap
    mov [rsp+ST_IID], rax
    lea rdi, [r14+PS_cb]
    lea rsi, [r14+PS_icc]
    mov edx, [r14+PS_nr_icc]
    mov ecx, 1
    mov r8d, [rsp+ST_IS]
    call remap
    mov [rsp+ST_ICC], rax
    lea rax, [r14+PS_pb]
    mov [rsp+ST_IPD], rax
    lea rax, [r14+PS_ob]
    mov [rsp+ST_OPD], rax
    cmp dword [r14+PS_enable_ipdopd], 0
    je .d
    lea rdi, [r14+PS_pb]
    lea rsi, [r14+PS_ipd]
    mov edx, [r14+PS_nr_ipdopd]
    xor ecx, ecx
    mov r8d, [rsp+ST_IS]
    call remap
    mov [rsp+ST_IPD], rax
    lea rdi, [r14+PS_ob]
    lea rsi, [r14+PS_opd]
    mov edx, [r14+PS_nr_ipdopd]
    xor ecx, ecx
    mov r8d, [rsp+ST_IS]
    call remap
    mov [rsp+ST_OPD], rax
.d: mov eax, [rsp+ST_IS]
    cmp eax, [r14+PS_is34_old]
    je .f
    xor ebx, ebx
.d1:
    imul eax, ebx, 1632
    lea rdi, [r14+PS_H11+rax]
    cmp dword [rsp+ST_IS], 0
    je .d2
    call mapval20_34
    jmp .d3
.d2:
    call mapval34_20
.d3:
    inc ebx
    cmp ebx, 8
    jl .d1
    lea rdi, [r14+PS_ipd_hist]
    xor eax, eax
    mov ecx, 17
    rep stosb
    lea rdi, [r14+PS_opd_hist]
    mov ecx, 17
    rep stosb
.f: mov dword [rsp+ST_E], 0
.e: mov eax, [rsp+ST_E]
    cmp eax, [r14+PS_num_env]
    jge .ret
    ; matrici dell'inviluppo e
    imul ebp, eax, 34               ; riga dei parametri
    imul r12d, eax, 272
    lea r12, [r14+PS_H11+r12+272]   ; &H11[0][e+1][0]
    xor ebx, ebx                    ; b
.pb:
    cmp ebx, [rsp+ST_NP]
    jge .k0
    lea eax, [rbp+rbx]
    mov rcx, [rsp+ST_IID]
    movsx eax, byte [rcx+rax]
    add eax, 7
    imul edx, [r14+PS_iid_quant], 23
    add eax, edx
    shl eax, 5
    lea edx, [rbp+rbx]
    mov rcx, [rsp+ST_ICC]
    movsx edx, byte [rcx+rdx]
    lea eax, [rax+rdx*4]
    movsxd rax, eax
    mov rcx, [rsp+ST_LUT]
    lea rcx, [rcx+rax*8]
    movsd xmm0, [rcx]               ; h11
    movsd xmm1, [rcx+8]             ; h12
    movsd xmm2, [rcx+16]            ; h21
    movsd xmm3, [rcx+24]            ; h22
    cmp dword [r14+PS_enable_ipdopd], 0
    je .ps
    cmp ebx, [rsp+ST_NI]
    jge .ps
    movsx eax, byte [r14+PS_opd_hist+rbx]
    shl eax, 3
    lea edx, [rbp+rbx]
    mov rcx, [rsp+ST_OPD]
    movsx edx, byte [rcx+rdx]
    add eax, edx                    ; oi
    movsx ecx, byte [r14+PS_ipd_hist+rbx]
    shl ecx, 3
    lea edx, [rbp+rbx]
    mov r8, [rsp+ST_IPD]
    movsx edx, byte [r8+rdx]
    add ecx, edx                    ; ii
    movsxd rax, eax
    movsxd rcx, ecx
    lea r8, [ps_pd_re]
    lea r9, [ps_pd_im]
    movsd xmm4, [r8+rax*8]          ; ore
    movsd xmm5, [r9+rax*8]          ; oim
    movsd xmm6, [r8+rcx*8]          ; ire
    movsd xmm7, [r9+rcx*8]          ; iim
    and eax, 0x3f
    mov [r14+PS_opd_hist+rbx], al
    and ecx, 0x3f
    mov [r14+PS_ipd_hist+rbx], cl
    movapd xmm8, xmm4
    mulsd xmm8, xmm6
    movapd xmm9, xmm5
    mulsd xmm9, xmm7
    addsd xmm8, xmm9                ; are
    movapd xmm9, xmm5
    mulsd xmm9, xmm6
    movapd xmm10, xmm4
    mulsd xmm10, xmm7
    subsd xmm9, xmm10               ; aim
    movapd xmm10, xmm0
    mulsd xmm10, xmm5
    movsd [r12+rbx*8+1632], xmm10
    movapd xmm10, xmm1
    mulsd xmm10, xmm9
    movsd [r12+rbx*8+3264+1632], xmm10
    movapd xmm10, xmm2
    mulsd xmm10, xmm5
    movsd [r12+rbx*8+2*3264+1632], xmm10
    movapd xmm10, xmm3
    mulsd xmm10, xmm9
    movsd [r12+rbx*8+3*3264+1632], xmm10
    mulsd xmm0, xmm4
    mulsd xmm1, xmm8
    mulsd xmm2, xmm4
    mulsd xmm3, xmm8
.ps:
    movsd [r12+rbx*8], xmm0
    movsd [r12+rbx*8+3264], xmm1
    movsd [r12+rbx*8+2*3264], xmm2
    movsd [r12+rbx*8+3*3264], xmm3
    inc ebx
    jmp .pb
.k0:
    mov dword [rsp+ST_K], 0
.k: mov ecx, [rsp+ST_K]
    cmp ecx, [rsp+ST_NB]
    jge .en
    mov eax, [rsp+ST_E]
    mov r8d, [r14+PS_border+rax*4]  ; start
    mov r9d, [r14+PS_border+rax*4+4]
    sub r9d, r8d                    ; stop - start
    mov [rsp+ST_CNT], r9d
    mov edx, r9d
    test edx, edx
    jnz .w
    mov edx, 1
.w: cvtsi2sd xmm1, edx
    movsd xmm7, [p_one]
    divsd xmm7, xmm1
    unpcklpd xmm7, xmm7             ; larghezza
    mov rdx, [rsp+ST_K2I]
    movsx edx, byte [rdx+rcx]       ; b
    imul eax, eax, 272
    lea r10, [r14+PS_H11+rax]
    lea r10, [r10+rdx*8]            ; &H11[0][e][b]
    movsd xmm8, [r10]
    movhpd xmm8, [r10+3264]         ; (h11, h12)
    movsd xmm9, [r10+2*3264]
    movhpd xmm9, [r10+3*3264]       ; (h21, h22)
    movsd xmm12, [r10+272]
    movhpd xmm12, [r10+272+3264]
    subpd xmm12, xmm8
    mulpd xmm12, xmm7
    movsd xmm13, [r10+272+2*3264]
    movhpd xmm13, [r10+272+3*3264]
    subpd xmm13, xmm9
    mulpd xmm13, xmm7
    cmp dword [r14+PS_enable_ipdopd], 0
    je .k2
    movsd xmm10, [r10+1632]
    movhpd xmm10, [r10+1632+3264]
    movsd xmm11, [r10+1632+2*3264]
    movhpd xmm11, [r10+1632+3*3264]
    xor eax, eax
    cmp dword [rsp+ST_IS], 0
    je .sg20
    cmp ecx, 9
    jl .sg
    cmp ecx, 13
    jg .sg
    inc eax
    jmp .sg
.sg20:
    cmp ecx, 1
    jg .sg
    inc eax
.sg:
    test eax, eax
    jz .k1
    xorpd xmm10, [p_sign2]
    xorpd xmm11, [p_sign2]
.k1:
    movsd xmm14, [r10+272+1632]
    movhpd xmm14, [r10+272+1632+3264]
    subpd xmm14, xmm10
    mulpd xmm14, xmm7
    movsd xmm15, [r10+272+1632+2*3264]
    movhpd xmm15, [r10+272+1632+3*3264]
    subpd xmm15, xmm11
    mulpd xmm15, xmm7
.k2:
    mov r9d, [rsp+ST_CNT]
    test r9d, r9d
    jz .kn
    lea eax, [r8+1]
    shl eax, 4
    mov edx, ecx
    shl edx, 9
    add eax, edx
    mov r10, [rsp+ST_L]
    add r10, rax
    mov r11, [rsp+ST_R]
    add r11, rax
    cmp dword [r14+PS_enable_ipdopd], 0
    je .n0
.n1:
    movupd xmm0, [r10]
    movupd xmm1, [r11]
    addpd xmm8, xmm12
    addpd xmm9, xmm13
    addpd xmm10, xmm14
    addpd xmm11, xmm15
    movapd xmm2, xmm0
    unpcklpd xmm2, xmm2             ; lr
    movapd xmm3, xmm0
    unpckhpd xmm3, xmm3             ; li
    movapd xmm4, xmm1
    unpcklpd xmm4, xmm4             ; rr
    movapd xmm5, xmm1
    unpckhpd xmm5, xmm5             ; ri
    movapd xmm6, xmm8
    mulpd xmm6, xmm2
    movapd xmm0, xmm9
    mulpd xmm0, xmm4
    addpd xmm6, xmm0
    movapd xmm0, xmm10
    mulpd xmm0, xmm3
    subpd xmm6, xmm0
    movapd xmm0, xmm11
    mulpd xmm0, xmm5
    subpd xmm6, xmm0                ; (L.r, R.r)
    movapd xmm7, xmm8
    mulpd xmm7, xmm3
    movapd xmm0, xmm9
    mulpd xmm0, xmm5
    addpd xmm7, xmm0
    movapd xmm0, xmm10
    mulpd xmm0, xmm2
    addpd xmm7, xmm0
    movapd xmm0, xmm11
    mulpd xmm0, xmm4
    addpd xmm7, xmm0                ; (L.i, R.i)
    movapd xmm0, xmm6
    unpcklpd xmm0, xmm7
    movupd [r10], xmm0
    unpckhpd xmm6, xmm7
    movupd [r11], xmm6
    add r10, 16
    add r11, 16
    dec r9d
    jnz .n1
    jmp .kn
.n0:
    movupd xmm0, [r10]
    movupd xmm1, [r11]
    addpd xmm8, xmm12
    addpd xmm9, xmm13
    movapd xmm2, xmm0
    unpcklpd xmm2, xmm2
    movapd xmm3, xmm0
    unpckhpd xmm3, xmm3
    movapd xmm4, xmm1
    unpcklpd xmm4, xmm4
    movapd xmm5, xmm1
    unpckhpd xmm5, xmm5
    movapd xmm6, xmm8
    mulpd xmm6, xmm2
    movapd xmm0, xmm9
    mulpd xmm0, xmm4
    addpd xmm6, xmm0
    movapd xmm7, xmm8
    mulpd xmm7, xmm3
    movapd xmm0, xmm9
    mulpd xmm0, xmm5
    addpd xmm7, xmm0
    movapd xmm0, xmm6
    unpcklpd xmm0, xmm7
    movupd [r10], xmm0
    unpckhpd xmm6, xmm7
    movupd [r11], xmm6
    add r10, 16
    add r11, 16
    dec r9d
    jnz .n0
.kn:
    inc dword [rsp+ST_K]
    jmp .k
.en:
    inc dword [rsp+ST_E]
    jmp .e
.ret:
    add rsp, ST_SIZE
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ps_apply(rdi = stato, esi = kx + m)
ps_apply:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r15, rdi
    lea r14, [r15+A_pst]
    mov r12d, [r14+PS_is34]
    mov ebx, 71                     ; bande
    mov ebp, 30                     ; passa-tutto
    test r12d, r12d
    jz .a
    mov ebx, 91
    mov ebp, 50
.a: lea r13d, [rsi+rbx-64]          ; top
    test r13d, r13d
    jns .b
    xor r13d, r13d
.b: cmp r13d, ebx
    jge .c
    imul eax, r13d, 736
    lea rdi, [r14+PS_delay+rax]
    mov ecx, ebx
    sub ecx, r13d
    imul ecx, ecx, 92
    xor eax, eax
    rep stosq
.c: cmp r13d, ebp
    jge .d
    imul eax, r13d, 1776
    lea rdi, [r14+PS_ap_delay+rax]
    mov ecx, ebp
    sub ecx, r13d
    imul ecx, ecx, 222
    xor eax, eax
    rep stosq
.d: lea rdi, [r14+PS_Lbuf]
    lea rsi, [r15+A_X]
    mov edx, r12d
    call hyb_analysis
    lea rdi, [r14+PS_Rbuf]
    lea rsi, [r14+PS_Lbuf]
    mov edx, r12d
    call decorrelation
    lea rdi, [r14+PS_Lbuf]
    lea rsi, [r14+PS_Rbuf]
    mov edx, r12d
    call stereo
    lea rdi, [r15+A_X]
    lea rsi, [r14+PS_Lbuf]
    mov edx, r12d
    call hyb_synthesis
    lea rdi, [r15+A_X+38912]
    lea rsi, [r14+PS_Rbuf]
    mov edx, r12d
    call hyb_synthesis
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
