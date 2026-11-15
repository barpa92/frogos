; =============================================================================
;  Girino - silk_new.asm: decodificatore SILK di Opus (RFC 6716 sezione 4.2), in costruzione
;  Tradotto dal codice di riferimento (punto fisso), con la stessa interfaccia del C: si verifica
;  sostituendolo funzione per funzione nel riferimento (deve restare identico bit per bit).
; =============================================================================
bits 64
default rel
%include "silktab.inc"

section .text

; strutture (abbreviazioni degli offset generati in silktab.inc)
CB_ORDER    equ silk_NLSF_CB_struct_order
CB_QSTEP    equ silk_NLSF_CB_struct_quantStepSize_Q16
CB_CB1      equ silk_NLSF_CB_struct_CB1_NLSF_Q8
CB_PRED     equ silk_NLSF_CB_struct_pred_Q8
CB_ECSEL    equ silk_NLSF_CB_struct_ec_sel
CB_DMIN     equ silk_NLSF_CB_struct_deltaMin_Q15

; RSHIFT_ROUND16: %1 (32 bit) = arrotondamento di %1 >> 16
%macro RROUND16 1
    sar %1, 15
    inc %1
    sar %1, 1
%endmacro

; =============================================================================
;  Utilita' (SigProc_FIX.h, Inlines.h)
; =============================================================================
; clz32: edi -> eax (32 se zero)
clz32:
    mov eax, 32
    test edi, edi
    jz .r
    bsr eax, edi
    xor eax, 31
.r:
    ret

; clz_frac: edi = x -> eax = zeri iniziali, edx = frazione Q7
clz_frac:
    call clz32
    mov ecx, 24
    sub ecx, eax
    mov edx, edi
    ror edx, cl
    and edx, 0x7f
    ret

; sqrt_approx: edi = x -> eax
sqrt_approx:
    xor eax, eax
    test edi, edi
    jle .r
    call clz_frac
    mov ecx, eax
    mov eax, 32768
    test ecx, 1
    jnz .o
    mov eax, 46214
.o:
    sar ecx, 1
    sar eax, cl
    imul edx, edx, 213          ; SMULBB(213, frac)
    movsx rdx, dx
    movsxd rcx, eax
    imul rdx, rcx
    sar rdx, 16
    add eax, edx                ; SMLAWB(y, y, ...)
.r:
    ret

global silk_bwexpander, silk_bwexpander_32, silk_lin2log, silk_log2lin, silk_sum_sqr_shift
global silk_insertion_sort_increasing_all_values_int16, silk_NLSF_unpack, silk_decode_pitch
global silk_NLSF_stabilize, silk_NLSF_VQ_weights_laroia, silk_NLSF_decode

; silk_bwexpander(int16 *ar, d, chirp_Q16)
silk_bwexpander:
    lea r8d, [rdx - 65536]      ; chirp - 1
    xor ecx, ecx
.l:
    lea eax, [rsi - 1]
    cmp ecx, eax
    jge .last
    movsx eax, word [rdi + rcx * 2]
    imul eax, edx
    RROUND16 eax
    mov [rdi + rcx * 2], ax
    mov eax, edx
    imul eax, r8d
    RROUND16 eax
    add edx, eax
    inc ecx
    jmp .l
.last:
    movsx eax, word [rdi + rcx * 2]
    imul eax, edx
    RROUND16 eax
    mov [rdi + rcx * 2], ax
    ret

; smulww: eax = a, ecx = b -> eax = SMULWW(a, b) (cambia r9, r10)
smulww:
    movsx r9, cx
    movsxd r10, eax
    imul r9, r10
    sar r9, 16                  ; SMULWB
    mov r10d, ecx
    RROUND16 r10d
    imul r10d, eax
    lea eax, [r9 + r10]
    ret

; silk_bwexpander_32(int32 *ar, d, chirp_Q16)
silk_bwexpander_32:
    lea r8d, [rdx - 65536]
    mov r11d, esi
    xor esi, esi
.l:
    lea eax, [r11 - 1]
    cmp esi, eax
    jge .last
    mov eax, edx
    mov ecx, [rdi + rsi * 4]
    call smulww
    mov [rdi + rsi * 4], eax
    mov eax, edx
    imul eax, r8d
    RROUND16 eax
    add edx, eax
    inc esi
    jmp .l
.last:
    mov eax, edx
    mov ecx, [rdi + rsi * 4]
    call smulww
    mov [rdi + rsi * 4], eax
    ret

; silk_lin2log(x) -> eax
silk_lin2log:
    call clz_frac
    mov ecx, 31
    sub ecx, eax
    shl ecx, 7
    mov eax, 128
    sub eax, edx
    imul eax, edx               ; frac * (128 - frac)
    movsxd rax, eax
    imul rax, rax, 179
    sar rax, 16
    add eax, edx
    add eax, ecx
    ret

; silk_log2lin(x) -> eax
silk_log2lin:
    xor eax, eax
    test edi, edi
    js .r
    mov ecx, edi
    sar ecx, 7
    mov r8d, 1
    shl r8d, cl                 ; out
    mov edx, edi
    and edx, 0x7f               ; frac
    mov eax, 128
    sub eax, edx
    imul eax, edx               ; SMULBB(frac, 128 - frac)
    movsx rax, ax
    imul rax, rax, -174
    sar rax, 16
    add eax, edx                ; t = SMLAWB(frac, ..., -174)
    cmp edi, 2048
    jge .big
    imul eax, r8d
    sar eax, 7
    add eax, r8d
    ret
.big:
    mov ecx, r8d
    sar ecx, 7
    imul eax, ecx
    add eax, r8d
.r:
    ret

; silk_sum_sqr_shift(int32 *energy, int *shift, int16 *x, len)
silk_sum_sqr_shift:
    push rbx
    xor r8d, r8d                ; nrg
    xor r9d, r9d                ; shft
    dec ecx                     ; len--
    xor r10d, r10d              ; i
.l1:
    cmp r10d, ecx
    jge .l2
    movsx eax, word [rdx + r10 * 2]
    imul eax, eax
    add r8d, eax
    movsx eax, word [rdx + r10 * 2 + 2]
    imul eax, eax
    add r8d, eax
    add r10d, 2
    test r8d, r8d
    jns .l1
    shr r8d, 2
    mov r9d, 2
.l2:
    cmp r10d, ecx
    jge .l3
    movsx eax, word [rdx + r10 * 2]
    imul eax, eax
    movsx ebx, word [rdx + r10 * 2 + 2]
    imul ebx, ebx
    add eax, ebx
    push rcx
    mov ecx, r9d
    shr eax, cl
    pop rcx
    add r8d, eax
    add r10d, 2
    test r8d, r8d
    jns .l2
    shr r8d, 2
    add r9d, 2
    jmp .l2
.l3:
    cmp r10d, ecx
    jne .l4
    movsx eax, word [rdx + r10 * 2]
    imul eax, eax
    push rcx
    mov ecx, r9d
    shr eax, cl
    pop rcx
    add r8d, eax
.l4:
    test r8d, 0xC0000000
    jz .l5
    shr r8d, 2
    add r9d, 2
.l5:
    mov [rsi], r9d
    mov [rdi], r8d
    pop rbx
    ret

; silk_insertion_sort_increasing_all_values_int16(int16 *a, L)
silk_insertion_sort_increasing_all_values_int16:
    mov ecx, 1
.i:
    cmp ecx, esi
    jge .r
    movsx eax, word [rdi + rcx * 2]     ; value
    lea edx, [rcx - 1]                  ; j
.j:
    test edx, edx
    js .jd
    movsx r8d, word [rdi + rdx * 2]
    cmp eax, r8d
    jge .jd
    mov [rdi + rdx * 2 + 2], r8w
    dec edx
    jmp .j
.jd:
    mov [rdi + rdx * 2 + 2], ax
    inc ecx
    jmp .i
.r:
    ret

; silk_NLSF_unpack(int16 ec_ix[], uint8 pred_Q8[], cb, CB1_index)
silk_NLSF_unpack:
    push rbx
    push r12
    movsx r8d, word [rdx + CB_ORDER]    ; order
    mov eax, ecx
    imul eax, r8d
    shr eax, 1                          ; CB1_index * order / 2 (non negativo)
    mov r9, [rdx + CB_ECSEL]
    add r9, rax                         ; ec_sel_ptr
    mov r10, [rdx + CB_PRED]
    lea r11d, [r8 - 1]                  ; order - 1
    xor ecx, ecx
.l:
    cmp ecx, r8d
    jge .r
    movzx eax, byte [r9]                ; entry
    inc r9
    mov ebx, eax
    shr ebx, 1
    and ebx, 7
    imul ebx, ebx, 9
    mov [rdi + rcx * 2], bx
    mov ebx, eax
    and ebx, 1
    imul ebx, r11d
    add ebx, ecx
    movzx ebx, byte [r10 + rbx]
    mov [rsi + rcx], bl
    mov ebx, eax
    shr ebx, 5
    and ebx, 7
    imul ebx, ebx, 9
    mov [rdi + rcx * 2 + 2], bx
    mov ebx, eax
    shr ebx, 4
    and ebx, 1
    imul ebx, r11d
    lea ebx, [rbx + rcx + 1]
    movzx ebx, byte [r10 + rbx]
    mov [rsi + rcx + 1], bl
    add ecx, 2
    jmp .l
.r:
    pop r12
    pop rbx
    ret

; silk_decode_pitch(int16 lagIndex, int8 contourIndex, int pitch_lags[], Fs_kHz, nb_subfr)
silk_decode_pitch:
    push rbx
    movsx edi, di
    movsx esi, sil
    cmp ecx, 8
    jne .w
    cmp r8d, 4
    jne .n10
    lea r9, [silk_CB_lags_stage2]
    mov r10d, 11
    jmp .go
.n10:
    lea r9, [silk_CB_lags_stage2_10_ms]
    mov r10d, 3
    jmp .go
.w:
    cmp r8d, 4
    jne .w10
    lea r9, [silk_CB_lags_stage3]
    mov r10d, 34
    jmp .go
.w10:
    lea r9, [silk_CB_lags_stage3_10_ms]
    mov r10d, 12
.go:
    lea r11d, [rcx * 2]                 ; min_lag
    imul ecx, ecx, 18                   ; max_lag
    add edi, r11d                       ; lag
    xor ebx, ebx
.k:
    cmp ebx, r8d
    jge .r
    mov eax, ebx
    imul eax, r10d
    add eax, esi
    movsx eax, byte [r9 + rax]
    add eax, edi
    cmp eax, ecx
    jle .k1
    mov eax, ecx
.k1:
    cmp eax, r11d
    jge .k2
    mov eax, r11d
.k2:
    mov [rdx + rbx * 4], eax
    inc ebx
    jmp .k
.r:
    pop rbx
    ret

; silk_NLSF_stabilize(int16 *NLSF, const int16 *NDeltaMin, L)
silk_NLSF_stabilize:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx                       ; L
    xor r15d, r15d                      ; loops
.lp:
    cmp r15d, 20
    jge .fallback
    movsx eax, word [r12]
    movsx ecx, word [r13]
    sub eax, ecx                        ; min_diff
    xor ebx, ebx                        ; I
    mov ecx, 1
.f:
    cmp ecx, r14d
    jge .fe
    movsx edx, word [r12 + rcx * 2]
    movsx r8d, word [r12 + rcx * 2 - 2]
    movsx r9d, word [r13 + rcx * 2]
    add r8d, r9d
    sub edx, r8d
    cmp edx, eax
    jge .fn
    mov eax, edx
    mov ebx, ecx
.fn:
    inc ecx
    jmp .f
.fe:
    movsx r8d, word [r12 + r14 * 2 - 2]
    movsx r9d, word [r13 + r14 * 2]
    add r8d, r9d
    mov edx, 32768
    sub edx, r8d
    cmp edx, eax
    jge .fe1
    mov eax, edx
    mov ebx, r14d
.fe1:
    test eax, eax
    jns .done
    test ebx, ebx
    jnz .i1
    mov ax, [r13]
    mov [r12], ax
    jmp .nx
.i1:
    cmp ebx, r14d
    jne .i2
    movsx eax, word [r13 + r14 * 2]
    mov edx, 32768
    sub edx, eax
    mov [r12 + r14 * 2 - 2], dx
    jmp .nx
.i2:
    xor r8d, r8d                        ; min_center
    xor ecx, ecx
.mc:
    cmp ecx, ebx
    jge .mc1
    movsx eax, word [r13 + rcx * 2]
    add r8d, eax
    inc ecx
    jmp .mc
.mc1:
    movsx ebp, word [r13 + rbx * 2]
    sar ebp, 1                          ; NDeltaMin[I] >> 1
    add r8d, ebp
    mov r9d, 32768                      ; max_center
    mov ecx, r14d
.xc:
    cmp ecx, ebx
    jle .xc1
    movsx eax, word [r13 + rcx * 2]
    sub r9d, eax
    dec ecx
    jmp .xc
.xc1:
    sub r9d, ebp
    movsx eax, word [r12 + rbx * 2 - 2]
    movsx edx, word [r12 + rbx * 2]
    add eax, edx
    mov edx, eax                        ; RSHIFT_ROUND(.., 1)
    sar eax, 1
    and edx, 1
    add eax, edx
    ; LIMIT(x, min, max): (min > max) ? ... : ...
    cmp r8d, r9d
    jle .lm
    cmp eax, r8d
    jle .lm1
    mov eax, r8d
    jmp .lmd
.lm1:
    cmp eax, r9d
    jge .lmd
    mov eax, r9d
    jmp .lmd
.lm:
    cmp eax, r9d
    jle .lm2
    mov eax, r9d
    jmp .lmd
.lm2:
    cmp eax, r8d
    jge .lmd
    mov eax, r8d
.lmd:
    movsx eax, ax                       ; center_freq (int16)
    sub eax, ebp
    mov [r12 + rbx * 2 - 2], ax
    movsx eax, ax
    movsx edx, word [r13 + rbx * 2]
    add eax, edx
    mov [r12 + rbx * 2], ax
.nx:
    inc r15d
    jmp .lp
.fallback:
    mov rdi, r12
    mov esi, r14d
    call silk_insertion_sort_increasing_all_values_int16
    movsx eax, word [r12]
    movsx edx, word [r13]
    cmp eax, edx
    jge .fb1
    mov eax, edx
.fb1:
    mov [r12], ax
    mov ecx, 1
.fb2:
    cmp ecx, r14d
    jge .fb3
    movsx eax, word [r12 + rcx * 2]
    movsx edx, word [r12 + rcx * 2 - 2]
    movsx r8d, word [r13 + rcx * 2]
    add edx, r8d
    cmp eax, edx
    jge .fb2a
    mov eax, edx
.fb2a:
    mov [r12 + rcx * 2], ax
    inc ecx
    jmp .fb2
.fb3:
    movsx eax, word [r12 + r14 * 2 - 2]
    movsx edx, word [r13 + r14 * 2]
    mov r8d, 32768
    sub r8d, edx
    cmp eax, r8d
    jle .fb4
    mov eax, r8d
.fb4:
    mov [r12 + r14 * 2 - 2], ax
    lea ecx, [r14 - 2]
.fb5:
    test ecx, ecx
    js .done
    movsx eax, word [r12 + rcx * 2]
    movsx edx, word [r12 + rcx * 2 + 2]
    movsx r8d, word [r13 + rcx * 2 + 2]
    sub edx, r8d
    cmp eax, edx
    jle .fb5a
    mov eax, edx
.fb5a:
    mov [r12 + rcx * 2], ax
    dec ecx
    jmp .fb5
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; laroia: ecx = differenza -> eax = (1 << 17) / max(diff, 1)
%macro LAROIA 0
    cmp ecx, 1
    jge %%a
    mov ecx, 1
%%a:
    mov eax, 1 << 17
    cdq
    idiv ecx
%endmacro
%macro MIN16MAX 1                       ; %1 = min(%1, 32767)
    cmp %1, 32767
    jle %%a
    mov %1, 32767
%%a:
%endmacro

; silk_NLSF_VQ_weights_laroia(int16 *out, const int16 *NLSF, D)
silk_NLSF_VQ_weights_laroia:
    push rbx
    push r12
    mov r8, rdx                         ; (idiv usa edx)
    movsx ecx, word [rsi]
    LAROIA
    mov r9d, eax                        ; tmp1
    movsx ecx, word [rsi + 2]
    movsx eax, word [rsi]
    sub ecx, eax
    LAROIA
    mov r10d, eax                       ; tmp2
    lea eax, [r9 + r10]
    MIN16MAX eax
    mov [rdi], ax
    mov r11d, 1                         ; k
.l:
    lea eax, [r8 - 1]
    cmp r11d, eax
    jge .e
    movsx ecx, word [rsi + r11 * 2 + 2]
    movsx eax, word [rsi + r11 * 2]
    sub ecx, eax
    LAROIA
    mov r9d, eax
    lea eax, [r9 + r10]
    MIN16MAX eax
    mov [rdi + r11 * 2], ax
    movsx ecx, word [rsi + r11 * 2 + 4]
    movsx eax, word [rsi + r11 * 2 + 2]
    sub ecx, eax
    LAROIA
    mov r10d, eax
    lea eax, [r9 + r10]
    MIN16MAX eax
    mov [rdi + r11 * 2 + 2], ax
    add r11d, 2
    jmp .l
.e:
    movsx eax, word [rsi + r8 * 2 - 2]
    mov ecx, 32768
    sub ecx, eax
    LAROIA
    add eax, r10d
    MIN16MAX eax
    mov [rdi + r8 * 2 - 2], ax
    pop r12
    pop rbx
    ret

; silk_NLSF_decode(int16 *pNLSF_Q15, int8 *NLSFIndices, cb)
silk_NLSF_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 120                        ; pred_Q8[16] @0, ec_ix[16] @16, res_Q10[16] @48, W[16] @80
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    movsx r15d, word [r14 + CB_ORDER]
    movsx eax, byte [r13]
    imul eax, r15d
    mov rcx, [r14 + CB_CB1]
    add rcx, rax
    xor eax, eax
.c1:
    cmp eax, r15d
    jge .c1d
    movzx edx, byte [rcx + rax]
    shl edx, 7
    mov [r12 + rax * 2], dx
    inc eax
    jmp .c1
.c1d:
    lea rdi, [rsp + 16]
    lea rsi, [rsp]
    mov rdx, r14
    movsx ecx, byte [r13]
    call silk_NLSF_unpack
    ; residuo: dal fondo
    movsx r9d, word [r14 + CB_QSTEP]    ; passo (int16)
    xor r8d, r8d                        ; out_Q10
    lea ecx, [r15 - 1]
.rd:
    test ecx, ecx
    js .rdd
    movsx eax, r8w
    movzx edx, byte [rsp + rcx]
    imul eax, edx
    sar eax, 8                          ; pred_Q10
    movsx r8d, byte [r13 + rcx + 1]
    shl r8d, 10
    test r8d, r8d
    jle .rd1
    sub r8d, 102
    jmp .rd2
.rd1:
    jz .rd2
    add r8d, 102
.rd2:
    movsxd r10, r8d
    movsxd r11, r9d
    imul r10, r11
    sar r10, 16
    lea r8d, [rax + r10]                ; SMLAWB(pred, out, qstep)
    mov [rsp + 48 + rcx * 2], r8w
    dec ecx
    jmp .rd
.rdd:
    lea rdi, [rsp + 80]
    mov rsi, r12
    mov edx, r15d
    call silk_NLSF_VQ_weights_laroia
    xor ebx, ebx
.w:
    cmp ebx, r15d
    jge .wd
    movsx edi, word [rsp + 80 + rbx * 2]
    shl edi, 16
    call sqrt_approx
    mov ecx, eax                        ; W_tmp_Q9
    movsx eax, word [rsp + 48 + rbx * 2]
    shl eax, 14
    cdq
    idiv ecx
    movsx edx, word [r12 + rbx * 2]
    add eax, edx
    test eax, eax
    jns .w1
    xor eax, eax
.w1:
    cmp eax, 32767
    jle .w2
    mov eax, 32767
.w2:
    mov [r12 + rbx * 2], ax
    inc ebx
    jmp .w
.wd:
    mov rdi, r12
    mov rsi, [r14 + CB_DMIN]
    mov edx, r15d
    call silk_NLSF_stabilize
    add rsp, 120
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
