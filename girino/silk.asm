; =============================================================================
;  Girino - silk.asm: decodificatore SILK di Opus (RFC 6716 sezione 4.2), il codec del parlato
;  (pacchetti SILK e ibridi). Tradotto dal codice di riferimento dell'RFC (punto fisso) con la
;  stessa interfaccia del C: sostituendo le sue 73 funzioni nel riferimento, l'uscita resta
;  identica bit per bit sui 12 vettori ufficiali, anche con il 10% e il 30% di pacchetti persi.
;  Non tradotti: i ricampionatori verso il basso (servono solo con un'uscita sotto la frequenza
;  interna; girino suona sempre a 48 kHz).
;  Assemblato con -DIBRIDO (prove sul riferimento) usa il down_FIR e la celt_decode_lost del C;
;  senza, qui c'e' una celt_decode_lost semplificata: il fotogramma CELT perso diventa silenzio.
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

extern ec_dec_icdf
global silk_LPC_inverse_pred_gain, silk_NLSF2A, silk_LPC_analysis_filter, silk_gains_dequant
global silk_decode_signs, silk_shell_decoder, silk_decode_pulses, silk_decode_indices

; rround64: rax (64 bit) arrotondato >> cl (cl > 1)
%macro RROUND64 0
    dec cl
    sar rax, cl
    inc rax
    sar rax, 1
%endmacro

; inverse32_varQ: edi = b32, esi = Qres -> eax
inverse32_varQ:
    push rbx
    mov eax, edi
    cdq
    xor eax, edx
    sub eax, edx                        ; |b32|
    push rdi
    mov edi, eax
    call clz32
    pop rdi
    lea ecx, [rax - 1]                  ; b_headrm
    mov r8d, ecx
    mov r9d, edi
    shl r9d, cl                         ; b32_nrm
    mov eax, 0x1FFFFFFF
    mov ecx, r9d
    sar ecx, 16
    cdq
    idiv ecx                            ; b32_inv
    mov r10d, eax
    mov r11d, eax
    shl r11d, 16                        ; result
    movsx rax, r10w
    movsxd rcx, r9d
    imul rax, rcx
    sar rax, 16                         ; SMULWB(b32_nrm, b32_inv)
    mov ecx, 1 << 29
    sub ecx, eax
    shl ecx, 3                          ; err_Q32
    movsx rax, r10w
    movsxd rbx, ecx
    imul rax, rbx
    sar rax, 16
    add r11d, eax                       ; + SMULWB(err, inv)
    mov eax, r10d
    RROUND16 eax
    imul eax, ecx
    add r11d, eax                       ; + err * RSHIFT_ROUND(inv, 16)
    mov ecx, 61
    sub ecx, r8d
    sub ecx, esi                        ; lshift
    test ecx, ecx
    jg .rs
    neg ecx                             ; LSHIFT_SAT32(result, -lshift)
    mov eax, 0x80000000
    sar eax, cl                         ; minimo
    mov edx, 0x7FFFFFFF
    sar edx, cl                         ; massimo
    mov ebx, r11d
    cmp eax, edx
    jle .s1
    cmp ebx, eax
    jle .s0
    mov ebx, eax
    jmp .s2
.s0:
    cmp ebx, edx
    jge .s2
    mov ebx, edx
    jmp .s2
.s1:
    cmp ebx, edx
    jle .s1a
    mov ebx, edx
    jmp .s2
.s1a:
    cmp ebx, eax
    jge .s2
    mov ebx, eax
.s2:
    shl ebx, cl
    mov eax, ebx
    pop rbx
    ret
.rs:
    xor eax, eax
    cmp ecx, 32
    jge .r
    mov eax, r11d
    sar eax, cl
.r:
    pop rbx
    ret

; LPC_inverse_pred_gain_QA: rdi = A_QA[2][16], esi = order -> eax
inv_pred_gain_QA:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12, rdi
    mov r13d, esi
    mov eax, r13d
    and eax, 1
    shl eax, 6
    lea r14, [r12 + rax]                ; Anew
    mov dword [rsp], 1 << 30            ; invGain_Q30
    lea r15d, [r13 - 1]                 ; k
.k:
    test r15d, r15d
    jle .last
    mov eax, [r14 + r15 * 4]
    cmp eax, 16773022
    jg .zero
    cmp eax, -16773022
    jl .zero
    shl eax, 7
    neg eax                             ; rc_Q31
    mov [rsp + 4], eax
    movsxd rcx, eax
    imul rcx, rcx
    sar rcx, 32                         ; SMMUL(rc, rc)
    mov ebx, 1 << 30
    sub ebx, ecx                        ; rc_mult1_Q30
    mov edi, ebx
    mov eax, edi
    cdq
    xor eax, edx
    sub eax, edx
    mov edi, eax
    call clz32
    mov ebp, 32
    sub ebp, eax                        ; mult2Q
    mov edi, ebx
    lea esi, [rbp + 30]
    call inverse32_varQ
    mov [rsp + 8], eax                  ; rc_mult2
    movsxd rax, dword [rsp]
    movsxd rcx, ebx
    imul rax, rcx
    sar rax, 32
    shl eax, 2
    mov [rsp], eax                      ; invGain
    mov r9, r14                         ; Aold
    mov eax, r15d
    and eax, 1
    shl eax, 6
    lea r14, [r12 + rax]                ; Anew
    xor r10d, r10d                      ; n
.n:
    cmp r10d, r15d
    jge .nd
    mov eax, r15d
    sub eax, r10d
    dec eax
    movsxd rax, dword [r9 + rax * 4]
    movsxd rcx, dword [rsp + 4]
    imul rax, rcx
    mov cl, 31
    RROUND64                            ; MUL32_FRAC_Q(Aold[k-n-1], rc, 31)
    mov ecx, [r9 + r10 * 4]
    sub ecx, eax                        ; tmp_QA
    movsxd rax, ecx
    movsxd rcx, dword [rsp + 8]
    imul rax, rcx
    mov ecx, ebp
    cmp cl, 1
    jne .n2
    mov rcx, rax
    sar rax, 1
    and rcx, 1
    add rax, rcx
    jmp .n3
.n2:
    RROUND64
.n3:
    mov [r14 + r10 * 4], eax
    inc r10d
    jmp .n
.nd:
    dec r15d
    jmp .k
.last:
    mov eax, [r14]
    cmp eax, 16773022
    jg .zero
    cmp eax, -16773022
    jl .zero
    shl eax, 7
    neg eax
    movsxd rcx, eax
    imul rcx, rcx
    sar rcx, 32
    mov ebx, 1 << 30
    sub ebx, ecx
    movsxd rax, dword [rsp]
    movsxd rcx, ebx
    imul rax, rcx
    sar rax, 32
    shl eax, 2
    jmp .r
.zero:
    xor eax, eax
.r:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; silk_LPC_inverse_pred_gain(const int16 *A_Q12, order) -> eax
silk_LPC_inverse_pred_gain:
    sub rsp, 136                        ; Atmp_QA[2][16]
    mov eax, esi
    and eax, 1
    shl eax, 6
    lea r8, [rsp + rax]
    xor ecx, ecx
    xor edx, edx                        ; DC_resp
.l:
    cmp ecx, esi
    jge .d
    movsx eax, word [rdi + rcx * 2]
    add edx, eax
    shl eax, 12
    mov [r8 + rcx * 4], eax
    inc ecx
    jmp .l
.d:
    xor eax, eax
    cmp edx, 4096
    jge .r
    mov rdi, rsp
    call inv_pred_gain_QA
.r:
    add rsp, 136
    ret

; NLSF2A_find_poly: rdi = out, rsi = cLSF, edx = dd
find_poly:
    push rbx
    mov dword [rdi], 1 << 16
    mov eax, [rsi]
    neg eax
    mov [rdi + 4], eax
    mov r8d, 1                          ; k
.k:
    cmp r8d, edx
    jge .r
    mov r9d, [rsi + r8 * 8]             ; ftmp = cLSF[2k]
    movsxd r10, r9d
    movsxd rax, dword [rdi + r8 * 4]
    imul rax, r10
    mov cl, 16
    RROUND64
    mov ecx, [rdi + r8 * 4 - 4]
    shl ecx, 1
    sub ecx, eax
    mov [rdi + r8 * 4 + 4], ecx
    mov r11d, r8d                       ; n
.n:
    cmp r11d, 1
    jle .nd
    movsxd rax, dword [rdi + r11 * 4 - 4]
    imul rax, r10
    mov cl, 16
    RROUND64
    mov ecx, [rdi + r11 * 4 - 8]
    sub ecx, eax
    add [rdi + r11 * 4], ecx
    dec r11d
    jmp .n
.nd:
    sub [rdi + 4], r9d
    inc r8d
    jmp .k
.r:
    pop rbx
    ret

section .rodata
ordering16: db 0, 15, 8, 7, 4, 11, 12, 3, 2, 13, 10, 5, 6, 9, 14, 1
ordering10: db 0, 9, 6, 3, 4, 5, 8, 1, 2, 7
section .text

; RR5: %1 = RSHIFT_ROUND(%1, 5)
%macro RR5 1
    sar %1, 4
    inc %1
    sar %1, 1
%endmacro

; silk_NLSF2A(int16 *a_Q12, const int16 *NLSF, d)
silk_NLSF2A:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 216                        ; cos_LSF @0 (64), P @64 (36), Q @104 (36), a32 @144 (64)
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    lea r15, [ordering10]
    cmp edx, 16
    jne .o
    lea r15, [ordering16]
.o:
    xor ecx, ecx
.c:
    cmp ecx, r14d
    jge .cd
    movsx eax, word [r13 + rcx * 2]
    mov edx, eax
    sar edx, 8                          ; f_int
    mov r8d, edx
    shl r8d, 8
    sub eax, r8d                        ; f_frac
    lea r8, [silk_LSFCosTab_FIX_Q12]
    movsx r9d, word [r8 + rdx * 2]      ; cos_val
    movsx r10d, word [r8 + rdx * 2 + 2]
    sub r10d, r9d                       ; delta
    imul r10d, eax
    shl r9d, 8
    add r9d, r10d
    sar r9d, 3
    inc r9d
    sar r9d, 1
    movzx eax, byte [r15 + rcx]
    mov [rsp + rax * 4], r9d
    inc ecx
    jmp .c
.cd:
    mov ebx, r14d
    sar ebx, 1                          ; dd
    lea rdi, [rsp + 64]
    lea rsi, [rsp]
    mov edx, ebx
    call find_poly
    lea rdi, [rsp + 104]
    lea rsi, [rsp + 4]
    mov edx, ebx
    call find_poly
    xor ecx, ecx
.pq:
    cmp ecx, ebx
    jge .pqd
    mov eax, [rsp + 64 + rcx * 4 + 4]
    add eax, [rsp + 64 + rcx * 4]       ; Ptmp
    mov edx, [rsp + 104 + rcx * 4 + 4]
    sub edx, [rsp + 104 + rcx * 4]      ; Qtmp
    mov r8d, edx
    neg r8d
    sub r8d, eax
    mov [rsp + 144 + rcx * 4], r8d
    mov r9d, r14d
    sub r9d, ecx
    dec r9d
    sub edx, eax
    mov [rsp + 144 + r9 * 4], edx
    inc ecx
    jmp .pq
.pqd:
    xor ebp, ebp                        ; i
.it:
    cmp ebp, 10
    jge .it10
    xor eax, eax                        ; maxabs
    xor r8d, r8d                        ; idx
    xor ecx, ecx
.mx:
    cmp ecx, r14d
    jge .mxd
    mov edx, [rsp + 144 + rcx * 4]
    test edx, edx
    jg .mx1
    neg edx
.mx1:
    cmp edx, eax
    jle .mx2
    mov eax, edx
    mov r8d, ecx
.mx2:
    inc ecx
    jmp .mx
.mxd:
    RR5 eax
    cmp eax, 32767
    jle .itd
    cmp eax, 163838
    jle .mx3
    mov eax, 163838
.mx3:
    lea ecx, [rax - 32767]
    shl ecx, 14
    lea r9d, [r8 + 1]
    imul r9d, eax
    sar r9d, 2
    mov eax, ecx
    cdq
    idiv r9d
    mov edx, 65470
    sub edx, eax
    lea rdi, [rsp + 144]
    mov esi, r14d
    call silk_bwexpander_32
    inc ebp
    jmp .it
.it10:
    xor ecx, ecx
.s:
    cmp ecx, r14d
    jge .stab
    mov eax, [rsp + 144 + rcx * 4]
    RR5 eax
    cmp eax, 32767
    jle .s1
    mov eax, 32767
.s1:
    cmp eax, -32768
    jge .s2
    mov eax, -32768
.s2:
    mov [r12 + rcx * 2], ax
    movsx eax, ax
    shl eax, 5
    mov [rsp + 144 + rcx * 4], eax
    inc ecx
    jmp .s
.itd:
    xor ecx, ecx
.t:
    cmp ecx, r14d
    jge .stab
    mov eax, [rsp + 144 + rcx * 4]
    RR5 eax
    mov [r12 + rcx * 2], ax
    inc ecx
    jmp .t
.stab:
    xor ebp, ebp
.st:
    cmp ebp, 16
    jge .r
    mov rdi, r12
    mov esi, r14d
    call silk_LPC_inverse_pred_gain
    cmp eax, 107374
    jge .r
    lea rdi, [rsp + 144]
    mov esi, r14d
    mov ecx, ebp
    mov edx, 2
    shl edx, cl
    neg edx
    add edx, 65536
    call silk_bwexpander_32
    xor ecx, ecx
.st1:
    cmp ecx, r14d
    jge .st2
    mov eax, [rsp + 144 + rcx * 4]
    RR5 eax
    mov [r12 + rcx * 2], ax
    inc ecx
    jmp .st1
.st2:
    inc ebp
    jmp .st
.r:
    add rsp, 216
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; silk_LPC_analysis_filter(int16 *out, const int16 *in, const int16 *B, len, d)
silk_LPC_analysis_filter:
    push rbx
    push r12
    mov r9d, r8d                        ; ix = d
.ix:
    cmp r9d, ecx
    jge .z
    lea r10, [rsi + r9 * 2 - 2]         ; in_ptr
    xor eax, eax
    xor r11d, r11d                      ; j
.j:
    cmp r11d, r8d
    jge .jd
    mov r12, r10
    mov rbx, r11
    shl rbx, 1
    sub r12, rbx
    movsx ebx, word [r12]
    movsx r12d, word [rdx + r11 * 2]
    imul ebx, r12d
    add eax, ebx
    inc r11d
    jmp .j
.jd:
    movsx ebx, word [r10 + 2]
    shl ebx, 12
    sub ebx, eax
    sar ebx, 11
    inc ebx
    sar ebx, 1
    cmp ebx, 32767
    jle .s1
    mov ebx, 32767
.s1:
    cmp ebx, -32768
    jge .s2
    mov ebx, -32768
.s2:
    mov [rdi + r9 * 2], bx
    inc r9d
    jmp .ix
.z:
    xor eax, eax
.zl:
    cmp eax, r8d
    jge .r
    mov word [rdi + rax * 2], 0
    inc eax
    jmp .zl
.r:
    pop r12
    pop rbx
    ret

; silk_gains_dequant(int32 gain_Q16[], const int8 ind[], int8 *prev_ind, conditional, nb_subfr)
silk_gains_dequant:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    mov ebx, r8d
    xor ecx, ecx                        ; k
.k:
    cmp ecx, ebx
    jge .r
    movsx eax, byte [r13 + rcx]
    movsx edx, byte [r14]
    test ecx, ecx
    jnz .d
    test r15d, r15d
    jnz .d
    sub edx, 16
    cmp eax, edx
    jge .a
    mov eax, edx
.a:
    mov [r14], al
    jmp .lim
.d:
    sub eax, 4                          ; ind_tmp
    lea r8d, [rdx + 8]                  ; soglia
    cmp eax, r8d
    jle .d1
    add eax, eax
    sub eax, r8d
.d1:
    add edx, eax
    mov [r14], dl
.lim:
    movsx eax, byte [r14]
    test eax, eax
    jns .l1
    xor eax, eax
.l1:
    cmp eax, 63
    jle .l2
    mov eax, 63
.l2:
    mov [r14], al
    movsx rax, al
    imul rax, rax, 1907825
    sar rax, 16
    add eax, 2090
    cmp eax, 3967
    jle .l3
    mov eax, 3967
.l3:
    push rcx
    mov edi, eax
    call silk_log2lin
    pop rcx
    mov [r12 + rcx * 4], eax
    inc ecx
    jmp .k
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; silk_decode_signs(dec, int pulses[], length, signalType, quantOffsetType, const int sum_pulses[])
silk_decode_signs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                         ; icdf[2] in [rsp]
    mov r12, rdi
    mov r13, rsi
    mov r14, r9
    mov byte [rsp + 1], 0
    lea eax, [r8 + rcx * 2]
    imul eax, eax, 7
    lea r15, [silk_sign_iCDF]
    add r15, rax                        ; icdf_ptr
    lea ebx, [rdx + 8]
    sar ebx, 4                          ; blocchi
    xor ebp, ebp
.i:
    cmp ebp, ebx
    jge .r
    mov eax, [r14 + rbp * 4]
    test eax, eax
    jle .n
    and eax, 0x1f
    cmp eax, 6
    jle .i1
    mov eax, 6
.i1:
    movzx eax, byte [r15 + rax]
    mov [rsp], al
    xor ecx, ecx
.j:
    cmp ecx, 16
    jge .n
    cmp dword [r13 + rcx * 4], 0
    jle .jn
    mov [rsp + 8], ecx
    mov rdi, r12
    lea rsi, [rsp]
    mov edx, 8
    call ec_dec_icdf
    mov ecx, [rsp + 8]
    lea eax, [rax * 2 - 1]
    imul eax, [r13 + rcx * 4]
    mov [r13 + rcx * 4], eax
.jn:
    inc ecx
    jmp .j
.n:
    add r13, 64
    inc ebp
    jmp .i
.r:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; split: (decode_split) rdi = dec, esi = p, rdx = tabella, rcx = &figlio1, r8 = &figlio2
dsplit:
    test esi, esi
    jg .p
    mov dword [rcx], 0
    mov dword [r8], 0
    ret
.p:
    push rbx
    push r12
    push r13
    mov ebx, esi
    mov r12, rcx
    mov r13, r8
    lea rax, [silk_shell_code_table_offsets]
    movzx eax, byte [rax + rsi]
    lea rsi, [rdx + rax]
    mov edx, 8
    call ec_dec_icdf
    mov [r12], eax
    sub ebx, eax
    mov [r13], ebx
    pop r13
    pop r12
    pop rbx
    ret

; silk_shell_decoder(int *pulses0, dec, pulses4)
silk_shell_decoder:
    push rbx
    push r12
    push r13
    sub rsp, 64                         ; pulses3[2] @0, pulses2[4] @8, pulses1[8] @24
    mov r12, rdi
    mov r13, rsi
%macro SPLIT 4                          ; figlio1, figlio2, p (memoria), tabella
    mov rdi, r13
    mov esi, %3
    lea rdx, [%4]
    lea rcx, %1
    lea r8, %2
    call dsplit
%endmacro
    mov rdi, r13
    mov esi, edx
    lea rdx, [silk_shell_code_table3]
    lea rcx, [rsp]
    lea r8, [rsp + 4]
    call dsplit
    SPLIT [rsp + 8], [rsp + 12], [rsp], silk_shell_code_table2
    SPLIT [rsp + 24], [rsp + 28], [rsp + 8], silk_shell_code_table1
    SPLIT [r12], [r12 + 4], [rsp + 24], silk_shell_code_table0
    SPLIT [r12 + 8], [r12 + 12], [rsp + 28], silk_shell_code_table0
    SPLIT [rsp + 32], [rsp + 36], [rsp + 12], silk_shell_code_table1
    SPLIT [r12 + 16], [r12 + 20], [rsp + 32], silk_shell_code_table0
    SPLIT [r12 + 24], [r12 + 28], [rsp + 36], silk_shell_code_table0
    SPLIT [rsp + 16], [rsp + 20], [rsp + 4], silk_shell_code_table2
    SPLIT [rsp + 40], [rsp + 44], [rsp + 16], silk_shell_code_table1
    SPLIT [r12 + 32], [r12 + 36], [rsp + 40], silk_shell_code_table0
    SPLIT [r12 + 40], [r12 + 44], [rsp + 44], silk_shell_code_table0
    SPLIT [rsp + 48], [rsp + 52], [rsp + 20], silk_shell_code_table1
    SPLIT [r12 + 48], [r12 + 52], [rsp + 48], silk_shell_code_table0
    SPLIT [r12 + 56], [r12 + 60], [rsp + 52], silk_shell_code_table0
    add rsp, 64
    pop r13
    pop r12
    pop rbx
    ret

; silk_decode_pulses(dec, int pulses[], signalType, quantOffsetType, frame_length)
silk_decode_pulses:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 168                        ; sum_pulses[20] @0, nLshifts[20] @80, locali @160
    mov r12, rdi
    mov r13, rsi
    mov [rsp + 160], edx                ; signalType
    mov [rsp + 164], ecx                ; quantOffsetType
    mov r15d, r8d                       ; frame_length
    mov eax, edx
    sar eax, 1
    imul eax, eax, 9
    lea rsi, [silk_rate_levels_iCDF]
    add rsi, rax
    mov rdi, r12
    mov edx, 8
    call ec_dec_icdf
    imul eax, eax, 18
    lea r14, [silk_pulses_per_block_iCDF]
    add r14, rax                        ; cdf_ptr
    mov ebx, r15d
    sar ebx, 4                          ; iter
    mov eax, ebx
    shl eax, 4
    cmp eax, r15d
    jge .i0
    inc ebx
.i0:
    xor ebp, ebp
.a:
    cmp ebp, ebx
    jge .ad
    mov dword [rsp + 80 + rbp * 4], 0
    mov rdi, r12
    mov rsi, r14
    mov edx, 8
    call ec_dec_icdf
.a1:
    mov [rsp + rbp * 4], eax
    cmp eax, 17
    jne .a2
    inc dword [rsp + 80 + rbp * 4]
    lea rsi, [silk_pulses_per_block_iCDF + 9 * 18]
    cmp dword [rsp + 80 + rbp * 4], 10
    jne .a3
    inc rsi
.a3:
    mov rdi, r12
    mov edx, 8
    call ec_dec_icdf
    jmp .a1
.a2:
    inc ebp
    jmp .a
.ad:
    xor ebp, ebp
.b:
    cmp ebp, ebx
    jge .bd
    mov eax, ebp
    shl eax, 6
    lea rdi, [r13 + rax]
    mov edx, [rsp + rbp * 4]
    test edx, edx
    jle .b0
    mov rsi, r12
    call silk_shell_decoder
    jmp .b1
.b0:
    xor eax, eax
    mov ecx, 16
    rep stosd
.b1:
    inc ebp
    jmp .b
.bd:
    xor ebp, ebp
.c:
    cmp ebp, ebx
    jge .cd
    mov eax, [rsp + 80 + rbp * 4]
    test eax, eax
    jle .cn
    mov eax, ebp
    shl eax, 6
    lea r14, [r13 + rax]                ; pulses_ptr
    xor r15d, r15d                      ; k
.ck:
    cmp r15d, 16
    jge .ckd
    mov eax, [r14 + r15 * 4]
    xor ecx, ecx
.cj:
    cmp ecx, [rsp + 80 + rbp * 4]
    jge .cjd
    push rcx
    push rcx
    mov rdi, r12
    lea rsi, [silk_lsb_iCDF]
    mov edx, 8
    call ec_dec_icdf
    pop rcx
    pop rcx
    mov edx, [r14 + r15 * 4]
    add edx, edx
    add edx, eax
    mov [r14 + r15 * 4], edx
    inc ecx
    jmp .cj
.cjd:
    inc r15d
    jmp .ck
.ckd:
    mov eax, [rsp + 80 + rbp * 4]
    shl eax, 5
    or [rsp + rbp * 4], eax
.cn:
    inc ebp
    jmp .c
.cd:
    mov rdi, r12
    mov rsi, r13
    mov edx, ebx
    shl edx, 4                          ; la lunghezza serve solo per contare i blocchi
    mov ecx, [rsp + 160]
    mov r8d, [rsp + 164]
    lea r9, [rsp]
    call silk_decode_signs
    add rsp, 168
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; abbreviazioni per silk_decoder_state
DS_VAD      equ silk_decoder_state_VAD_flags
DS_IND      equ silk_decoder_state_indices
DS_CB       equ silk_decoder_state_psNLSF_CB
DS_NBSUBFR  equ silk_decoder_state_nb_subfr
DS_FSKHZ    equ silk_decoder_state_fs_kHz
DS_PREVTYPE equ silk_decoder_state_ec_prevSignalType
DS_PREVLAG  equ silk_decoder_state_ec_prevLagIndex
DS_LAGLOW   equ silk_decoder_state_pitch_lag_low_bits_iCDF
DS_CONTOUR  equ silk_decoder_state_pitch_contour_iCDF
I_GAINS     equ DS_IND + SideInfoIndices_GainsIndices
I_LTP       equ DS_IND + SideInfoIndices_LTPIndex
I_NLSF      equ DS_IND + SideInfoIndices_NLSFIndices
I_LAG       equ DS_IND + SideInfoIndices_lagIndex
I_CONTOUR   equ DS_IND + SideInfoIndices_contourIndex
I_TYPE      equ DS_IND + SideInfoIndices_signalType
I_QOFF      equ DS_IND + SideInfoIndices_quantOffsetType
I_INTERP    equ DS_IND + SideInfoIndices_NLSFInterpCoef_Q2
I_PER       equ DS_IND + SideInfoIndices_PERIndex
I_LTPSCALE  equ DS_IND + SideInfoIndices_LTP_scaleIndex
I_SEED      equ DS_IND + SideInfoIndices_Seed
CB_NVEC     equ silk_NLSF_CB_struct_nVectors
CB_ICDF1    equ silk_NLSF_CB_struct_CB1_iCDF
CB_ECICDF   equ silk_NLSF_CB_struct_ec_iCDF

; ICDF tabella: eax = simbolo (rdi = r13 = decodificatore)
%macro ICDF 1
    mov rdi, r13
    lea rsi, [%1]
    mov edx, 8
    call ec_dec_icdf
%endmacro

; silk_decode_indices(psDec, dec, FrameIndex, decode_LBRR, condCoding)
silk_decode_indices:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56                         ; ec_ix[16] @0, pred_Q8[16] @32
    mov r12, rdi
    mov r13, rsi
    mov r15d, r8d                       ; condCoding
    test ecx, ecx
    jnz .vad
    cmp dword [r12 + DS_VAD + rdx * 4], 0
    jz .novad
.vad:
    ICDF silk_type_offset_VAD_iCDF
    add eax, 2
    jmp .t
.novad:
    ICDF silk_type_offset_no_VAD_iCDF
.t:
    mov ecx, eax
    sar ecx, 1
    mov [r12 + I_TYPE], cl
    and eax, 1
    mov [r12 + I_QOFF], al
    cmp r15d, 2
    jne .g0
    ICDF silk_delta_gain_iCDF
    mov [r12 + I_GAINS], al
    jmp .g1
.g0:
    movsx eax, byte [r12 + I_TYPE]
    lea rsi, [silk_gain_iCDF]
    lea rsi, [rsi + rax * 8]
    mov rdi, r13
    mov edx, 8
    call ec_dec_icdf
    shl eax, 3
    mov [r12 + I_GAINS], al
    ICDF silk_uniform8_iCDF
    add [r12 + I_GAINS], al
.g1:
    mov ebx, 1
.g2:
    cmp ebx, [r12 + DS_NBSUBFR]
    jge .g3
    ICDF silk_delta_gain_iCDF
    mov [r12 + I_GAINS + rbx], al
    inc ebx
    jmp .g2
.g3:
    mov r14, [r12 + DS_CB]
    movsx eax, byte [r12 + I_TYPE]
    sar eax, 1
    movsx ecx, word [r14 + CB_NVEC]
    imul eax, ecx
    mov rsi, [r14 + CB_ICDF1]
    add rsi, rax
    mov rdi, r13
    mov edx, 8
    call ec_dec_icdf
    mov [r12 + I_NLSF], al
    lea rdi, [rsp]
    lea rsi, [rsp + 32]
    mov rdx, r14
    movsx ecx, byte [r12 + I_NLSF]
    call silk_NLSF_unpack
    xor ebx, ebx
.n:
    movsx eax, word [r14 + CB_ORDER]
    cmp ebx, eax
    jge .nd
    movsx eax, word [rsp + rbx * 2]
    mov rsi, [r14 + CB_ECICDF]
    add rsi, rax
    mov rdi, r13
    mov edx, 8
    call ec_dec_icdf
    mov ebp, eax
    test ebp, ebp
    jnz .n1
    ICDF silk_NLSF_EXT_iCDF
    sub ebp, eax
    jmp .n2
.n1:
    cmp ebp, 8
    jne .n2
    ICDF silk_NLSF_EXT_iCDF
    add ebp, eax
.n2:
    sub ebp, 4
    mov [r12 + I_NLSF + rbx + 1], bpl
    inc ebx
    jmp .n
.nd:
    mov eax, 4
    cmp dword [r12 + DS_NBSUBFR], 4
    jne .ip
    ICDF silk_NLSF_interpolation_factor_iCDF
.ip:
    mov [r12 + I_INTERP], al
    cmp byte [r12 + I_TYPE], 2
    jne .end
    mov ebx, 1                          ; decode_absolute_lagIndex
    cmp r15d, 2
    jne .lg
    cmp dword [r12 + DS_PREVTYPE], 2
    jne .lg
    ICDF silk_pitch_delta_iCDF
    movsx eax, ax
    test eax, eax
    jle .lg
    sub eax, 9
    movsx ecx, word [r12 + DS_PREVLAG]
    add eax, ecx
    mov [r12 + I_LAG], ax
    xor ebx, ebx
.lg:
    test ebx, ebx
    jz .lg1
    ICDF silk_pitch_lag_iCDF
    movsx eax, ax
    mov ecx, [r12 + DS_FSKHZ]
    sar ecx, 1
    imul eax, ecx
    mov [r12 + I_LAG], ax
    mov rdi, r13
    mov rsi, [r12 + DS_LAGLOW]
    mov edx, 8
    call ec_dec_icdf
    add [r12 + I_LAG], ax
.lg1:
    mov ax, [r12 + I_LAG]
    mov [r12 + DS_PREVLAG], ax
    mov rdi, r13
    mov rsi, [r12 + DS_CONTOUR]
    mov edx, 8
    call ec_dec_icdf
    mov [r12 + I_CONTOUR], al
    ICDF silk_LTP_per_index_iCDF
    mov [r12 + I_PER], al
    xor ebx, ebx
.lt:
    cmp ebx, [r12 + DS_NBSUBFR]
    jge .lt1
    movsx eax, byte [r12 + I_PER]
    lea rsi, [silk_LTP_gain_iCDF_ptrs]
    mov rsi, [rsi + rax * 8]
    mov rdi, r13
    mov edx, 8
    call ec_dec_icdf
    mov [r12 + I_LTP + rbx], al
    inc ebx
    jmp .lt
.lt1:
    xor eax, eax
    test r15d, r15d
    jnz .lt2
    ICDF silk_LTPscale_iCDF
.lt2:
    mov [r12 + I_LTPSCALE], al
.end:
    movsx eax, byte [r12 + I_TYPE]
    mov [r12 + DS_PREVTYPE], eax
    ICDF silk_uniform4_iCDF
    mov [r12 + I_SEED], al
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

DS_GAIN     equ silk_decoder_state_prev_gain_Q16
DS_EXC      equ silk_decoder_state_exc_Q14
DS_SLPC     equ silk_decoder_state_sLPC_Q14_buf
DS_OUTBUF   equ silk_decoder_state_outBuf
DS_LAGPREV  equ silk_decoder_state_lagPrev
DS_LASTGI   equ silk_decoder_state_LastGainIndex
DS_FLEN     equ silk_decoder_state_frame_length
DS_SUBFR    equ silk_decoder_state_subfr_length
DS_LTPMEM   equ silk_decoder_state_ltp_mem_length
DS_ORDER    equ silk_decoder_state_LPC_order
DS_PREVNLSF equ silk_decoder_state_prevNLSF_Q15
DS_FIRST    equ silk_decoder_state_first_frame_after_reset
DS_LOSS     equ silk_decoder_state_lossCnt
DS_PREVSIG  equ silk_decoder_state_prevSignalType
DC_PITCHL   equ silk_decoder_control_pitchL
DC_GAINS    equ silk_decoder_control_Gains_Q16
DC_PRED     equ silk_decoder_control_PredCoef_Q12
DC_LTP      equ silk_decoder_control_LTPCoef_Q14
DC_LTPSCALE equ silk_decoder_control_LTP_scale_Q14

global silk_decode_parameters, silk_decode_core, silk_stereo_decode_pred, silk_stereo_decode_mid_only
global silk_stereo_MS_to_LR

%macro SAT16R 1
    cmp %1, 32767
    jle %%a
    mov %1, 32767
%%a:
    cmp %1, -32768
    jge %%b
    mov %1, -32768
%%b:
%endmacro

; lshift_sat32: eax = a, ecx = s -> eax = LSHIFT_SAT32(a, s) (cambia edx, r8d)
lshift_sat32:
    mov edx, 0x80000000
    sar edx, cl                         ; limite basso
    mov r8d, 0x7FFFFFFF
    sar r8d, cl                         ; limite alto
    cmp eax, r8d
    jle .a
    mov eax, r8d
.a:
    cmp eax, edx
    jge .b
    mov eax, edx
.b:
    shl eax, cl
    ret

; div32_varQ: edi = a32, esi = b32, edx = Qres -> eax
div32_varQ:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edx                       ; Qres
    mov eax, edi
    cdq
    xor eax, edx
    sub eax, edx
    push rdi
    mov edi, eax
    call clz32
    pop rdi
    lea r13d, [rax - 1]                 ; a_headrm
    mov ecx, r13d
    mov ebx, edi
    shl ebx, cl                         ; a32_nrm
    mov eax, esi
    cdq
    xor eax, edx
    sub eax, edx
    push rdi
    mov edi, eax
    call clz32
    pop rdi
    lea r14d, [rax - 1]                 ; b_headrm
    mov ecx, r14d
    mov r9d, esi
    shl r9d, cl                         ; b32_nrm
    mov ecx, r9d
    sar ecx, 16
    mov eax, 0x1FFFFFFF
    cdq
    idiv ecx
    movsx r10, ax                       ; (int16) b32_inv
    movsxd rax, ebx
    imul rax, r10
    sar rax, 16
    mov r11d, eax                       ; result
    movsxd rax, r9d
    movsxd rcx, r11d
    imul rax, rcx
    sar rax, 32                         ; SMMUL(b32_nrm, result)
    shl eax, 3
    sub ebx, eax                        ; a32_nrm
    movsxd rax, ebx
    imul rax, r10
    sar rax, 16
    add r11d, eax                       ; result
    mov ecx, 29
    add ecx, r13d
    sub ecx, r14d
    sub ecx, r12d                       ; lshift
    test ecx, ecx
    jns .rs
    neg ecx
    mov eax, r11d
    call lshift_sat32
    jmp .r
.rs:
    xor eax, eax
    cmp ecx, 32
    jge .r
    mov eax, r11d
    sar eax, cl
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; silk_decode_parameters(psDec, psDecCtrl, condCoding)
silk_decode_parameters:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72                         ; pNLSF[16] @0, pNLSF0[16] @32
    mov r12, rdi
    mov r13, rsi
    xor ecx, ecx
    cmp edx, 2
    sete cl                             ; condizionale
    lea rdi, [r13 + DC_GAINS]
    lea rsi, [r12 + I_GAINS]
    lea rdx, [r12 + DS_LASTGI]
    mov r8d, [r12 + DS_NBSUBFR]
    call silk_gains_dequant
    lea rdi, [rsp]
    lea rsi, [r12 + I_NLSF]
    mov rdx, [r12 + DS_CB]
    call silk_NLSF_decode
    lea rdi, [r13 + DC_PRED + 32]
    lea rsi, [rsp]
    mov edx, [r12 + DS_ORDER]
    call silk_NLSF2A
    cmp dword [r12 + DS_FIRST], 1
    jne .f
    mov byte [r12 + I_INTERP], 4
.f:
    mov r14d, [r12 + DS_ORDER]
    movsx eax, byte [r12 + I_INTERP]
    cmp eax, 4
    jge .cp
    xor ecx, ecx
.ip:
    cmp ecx, r14d
    jge .ipd
    movsx edx, word [rsp + rcx * 2]
    movsx r8d, word [r12 + DS_PREVNLSF + rcx * 2]
    sub edx, r8d
    imul edx, eax
    sar edx, 2
    add edx, r8d
    mov [rsp + 32 + rcx * 2], dx
    inc ecx
    jmp .ip
.ipd:
    lea rdi, [r13 + DC_PRED]
    lea rsi, [rsp + 32]
    mov edx, r14d
    call silk_NLSF2A
    jmp .pv
.cp:
    xor ecx, ecx
.cp1:
    cmp ecx, r14d
    jge .pv
    mov ax, [r13 + DC_PRED + 32 + rcx * 2]
    mov [r13 + DC_PRED + rcx * 2], ax
    inc ecx
    jmp .cp1
.pv:
    xor ecx, ecx
.pv1:
    cmp ecx, r14d
    jge .pv2
    mov ax, [rsp + rcx * 2]
    mov [r12 + DS_PREVNLSF + rcx * 2], ax
    inc ecx
    jmp .pv1
.pv2:
    cmp dword [r12 + DS_LOSS], 0
    je .v
    lea rdi, [r13 + DC_PRED]
    mov esi, r14d
    mov edx, 63570
    call silk_bwexpander
    lea rdi, [r13 + DC_PRED + 32]
    mov esi, r14d
    mov edx, 63570
    call silk_bwexpander
.v:
    cmp byte [r12 + I_TYPE], 2
    jne .uv
    movsx edi, word [r12 + I_LAG]
    movsx esi, byte [r12 + I_CONTOUR]
    lea rdx, [r13 + DC_PITCHL]
    mov ecx, [r12 + DS_FSKHZ]
    mov r8d, [r12 + DS_NBSUBFR]
    call silk_decode_pitch
    movsx eax, byte [r12 + I_PER]
    lea rcx, [silk_LTP_vq_ptrs_Q7]
    mov r8, [rcx + rax * 8]             ; cbk
    xor ebx, ebx                        ; k
.k:
    cmp ebx, [r12 + DS_NBSUBFR]
    jge .kd
    movsx eax, byte [r12 + I_LTP + rbx]
    imul eax, eax, 5
    imul edx, ebx, 5
    xor ecx, ecx
.ki:
    lea r9d, [rax + rcx]
    movsx r9d, byte [r8 + r9]
    shl r9d, 7
    lea r10d, [rdx + rcx]
    mov [r13 + DC_LTP + r10 * 2], r9w
    inc ecx
    cmp ecx, 5
    jl .ki
    inc ebx
    jmp .k
.kd:
    movsx eax, byte [r12 + I_LTPSCALE]
    lea rcx, [silk_LTPScales_table_Q14]
    movsx eax, word [rcx + rax * 2]
    mov [r13 + DC_LTPSCALE], eax
    jmp .r
.uv:
    mov ecx, [r12 + DS_NBSUBFR]
    xor eax, eax
.uv1:
    cmp eax, ecx
    jge .uv2
    mov dword [r13 + DC_PITCHL + rax * 4], 0
    inc eax
    jmp .uv1
.uv2:
    imul ecx, ecx, 5
    xor eax, eax
.uv3:
    cmp eax, ecx
    jge .uv4
    mov word [r13 + DC_LTP + rax * 2], 0
    inc eax
    jmp .uv3
.uv4:
    mov byte [r12 + I_PER], 0
    mov dword [r13 + DC_LTPSCALE], 0
.r:
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; SMLAWB in registri: %1 += (%2 * (int16)%3) >> 16  (%2 = registro 32 bit, %3 = registro 32 bit; usa rax, rdx)
%macro SMLAWB 3
    movsxd rax, %2
    movsx rdx, %3
    imul rax, rdx
    sar rax, 16
    add %1, eax
%endmacro

; silk_decode_core(psDec, psDecCtrl, int16 xq[], const int pulses[])
%define K_DEC       [rbp - 48]
%define K_CTRL      [rbp - 56]
%define K_XQ        [rbp - 64]
%define K_PULSES    [rbp - 72]
%define K_PEXC      [rbp - 80]
%define K_PXQ       [rbp - 88]
%define K_PRES      [rbp - 96]
%define K_B         [rbp - 104]
%define K_OFFSET    [rbp - 108]
%define K_INTERP    [rbp - 112]
%define K_BUFIDX    [rbp - 116]
%define K_K         [rbp - 120]
%define K_SIG       [rbp - 124]
%define K_GAIN10    [rbp - 128]
%define K_INVG      [rbp - 132]
%define K_GADJ      [rbp - 136]
%define K_LAG       [rbp - 140]
%define K_START     [rbp - 144]
KC_ATMP     equ 192                     ; A_Q12_tmp[16]
KC_SLTP     equ 832                     ; sLTP[320] (int16)
KC_SLTPQ    equ 3392                    ; sLTP_Q15[640]
KC_RES      equ 3712                    ; res_Q14[80]
KC_SLPC     equ 4096                    ; sLPC_Q14[96]
silk_decode_core:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 4056
    mov K_DEC, rdi
    mov K_CTRL, rsi
    mov K_XQ, rdx
    mov K_PULSES, rcx
    mov r12, rdi
    mov r13, rsi
    movsx eax, byte [r12 + I_TYPE]
    sar eax, 1
    add eax, eax
    movsx ecx, byte [r12 + I_QOFF]
    add eax, ecx
    lea rcx, [silk_Quantization_Offsets_Q10]
    movsx eax, word [rcx + rax * 2]
    mov K_OFFSET, eax
    xor eax, eax
    cmp byte [r12 + I_INTERP], 4
    setl al
    mov K_INTERP, eax
    ; eccitazione
    movsx r8d, byte [r12 + I_SEED]      ; rand_seed
    mov r9, K_PULSES
    mov r10d, K_OFFSET
    shl r10d, 4
    xor ecx, ecx
.e:
    cmp ecx, [r12 + DS_FLEN]
    jge .ed
    imul r8d, r8d, 196314165
    add r8d, 907633515
    mov eax, [r9 + rcx * 4]
    shl eax, 14
    test eax, eax
    jle .e1
    sub eax, 1280
    jmp .e2
.e1:
    jz .e2
    add eax, 1280
.e2:
    add eax, r10d
    test r8d, r8d
    jns .e3
    neg eax
.e3:
    mov [r12 + DS_EXC + rcx * 4], eax
    add r8d, [r9 + rcx * 4]
    inc ecx
    jmp .e
.ed:
    xor ecx, ecx
.s0:
    mov eax, [r12 + DS_SLPC + rcx * 4]
    mov [rbp - KC_SLPC + rcx * 4], eax
    inc ecx
    cmp ecx, 16
    jl .s0
    lea rax, [r12 + DS_EXC]
    mov K_PEXC, rax
    mov rax, K_XQ
    mov K_PXQ, rax
    mov eax, [r12 + DS_LTPMEM]
    mov K_BUFIDX, eax
    mov dword K_K, 0
.k:
    mov ebx, K_K
    cmp ebx, [r12 + DS_NBSUBFR]
    jge .kd
    lea rax, [rbp - KC_RES]
    mov K_PRES, rax
    mov eax, ebx
    sar eax, 1
    shl eax, 5
    lea r14, [r13 + DC_PRED + rax]      ; A_Q12
    xor ecx, ecx
.a0:
    cmp ecx, [r12 + DS_ORDER]
    jge .a1
    mov ax, [r14 + rcx * 2]
    mov [rbp - KC_ATMP + rcx * 2], ax
    inc ecx
    jmp .a0
.a1:
    imul eax, ebx, 10
    lea rax, [r13 + DC_LTP + rax]
    mov K_B, rax
    movsx eax, byte [r12 + I_TYPE]
    mov K_SIG, eax
    mov eax, [r13 + DC_GAINS + rbx * 4]
    sar eax, 6
    mov K_GAIN10, eax
    mov edi, [r13 + DC_GAINS + rbx * 4]
    mov esi, 47
    call inverse32_varQ
    mov K_INVG, eax
    mov dword K_GADJ, 65536
    mov esi, [r13 + DC_GAINS + rbx * 4]
    cmp esi, [r12 + DS_GAIN]
    je .g1
    mov edi, [r12 + DS_GAIN]
    mov edx, 16
    call div32_varQ
    mov K_GADJ, eax
    xor r15d, r15d
.g0:
    mov eax, K_GADJ
    mov ecx, [rbp - KC_SLPC + r15 * 4]
    call smulww
    mov [rbp - KC_SLPC + r15 * 4], eax
    inc r15d
    cmp r15d, 16
    jl .g0
.g1:
    mov eax, [r13 + DC_GAINS + rbx * 4]
    mov [r12 + DS_GAIN], eax
    cmp dword [r12 + DS_LOSS], 0
    je .v0
    cmp dword [r12 + DS_PREVSIG], 2
    jne .v0
    cmp byte [r12 + I_TYPE], 2
    je .v0
    cmp ebx, 2
    jge .v0
    mov rax, K_B
    mov dword [rax], 0
    mov dword [rax + 4], 0
    mov word [rax + 8], 0
    mov word [rax + 4], 4096
    mov dword K_SIG, 2
    mov eax, [r12 + DS_LAGPREV]
    mov [r13 + DC_PITCHL + rbx * 4], eax
.v0:
    cmp dword K_SIG, 2
    jne .lpc
    mov eax, [r13 + DC_PITCHL + rbx * 4]
    mov K_LAG, eax
    test ebx, ebx
    jz .v1
    cmp ebx, 2
    jne .v5
    cmp dword K_INTERP, 0
    je .v5
.v1:
    mov eax, [r12 + DS_LTPMEM]
    sub eax, K_LAG
    sub eax, [r12 + DS_ORDER]
    sub eax, 2
    mov K_START, eax
    cmp ebx, 2
    jne .v2
    mov eax, [r12 + DS_LTPMEM]          ; outBuf[ltp_mem] = xq (2 sottotrame)
    lea rdi, [r12 + DS_OUTBUF + rax * 2]
    mov rsi, K_XQ
    mov ecx, [r12 + DS_SUBFR]
    add ecx, ecx
    rep movsw
.v2:
    mov eax, K_START
    lea rdi, [rbp - KC_SLTP]
    lea rdi, [rdi + rax * 2]
    mov ecx, ebx
    imul ecx, [r12 + DS_SUBFR]
    add ecx, eax
    lea rsi, [r12 + DS_OUTBUF + rcx * 2]
    mov rdx, r14
    mov ecx, [r12 + DS_LTPMEM]
    sub ecx, eax
    mov r8d, [r12 + DS_ORDER]
    call silk_LPC_analysis_filter
    test ebx, ebx
    jnz .v3
    movsxd rax, dword K_INVG
    movsx rcx, word [r13 + DC_LTPSCALE]
    imul rax, rcx
    sar rax, 16
    shl eax, 2
    mov K_INVG, eax
.v3:
    xor ecx, ecx
    mov r8d, K_LAG
    add r8d, 2
    movsxd r9, dword K_INVG
.v4:
    cmp ecx, r8d
    jge .lpc
    mov eax, [r12 + DS_LTPMEM]
    sub eax, ecx
    dec eax
    movsx rax, word [rbp - KC_SLTP + rax * 2]
    imul rax, r9
    sar rax, 16
    mov edx, K_BUFIDX
    sub edx, ecx
    dec edx
    mov [rbp - KC_SLTPQ + rdx * 4], eax
    inc ecx
    jmp .v4
.v5:
    cmp dword K_GADJ, 65536
    je .lpc
    xor r15d, r15d
.v6:
    mov eax, K_LAG
    add eax, 2
    cmp r15d, eax
    jge .lpc
    mov edx, K_BUFIDX
    sub edx, r15d
    dec edx
    mov ecx, [rbp - KC_SLTPQ + rdx * 4]
    mov eax, K_GADJ
    push rdx
    push rdx
    call smulww
    pop rdx
    pop rdx
    mov [rbp - KC_SLTPQ + rdx * 4], eax
    inc r15d
    jmp .v6
.lpc:
    ; predizione a lungo termine
    cmp dword K_SIG, 2
    jne .nv
    mov eax, K_BUFIDX
    sub eax, K_LAG
    add eax, 2
    lea r14, [rbp - KC_SLTPQ]
    lea r14, [r14 + rax * 4]            ; pred_lag_ptr
    mov r15, K_B
    mov r8, K_PEXC
    mov r9, K_PRES
    xor ecx, ecx
.lt:
    cmp ecx, [r12 + DS_SUBFR]
    jge .lpc2
    mov r10d, 2
%assign t 0
%rep 5
    movsxd rax, dword [r14 - 4 * t]
    movsx rdx, word [r15 + 2 * t]
    imul rax, rdx
    sar rax, 16
    add r10d, eax
%assign t t + 1
%endrep
    add r14, 4
    add r10d, r10d
    add r10d, [r8 + rcx * 4]
    mov [r9 + rcx * 4], r10d
    add r10d, r10d
    mov eax, K_BUFIDX
    mov [rbp - KC_SLTPQ + rax * 4], r10d
    inc dword K_BUFIDX
    inc ecx
    jmp .lt
.nv:
    mov rax, K_PEXC
    mov K_PRES, rax
.lpc2:
    ; predizione a breve termine
    mov r9, K_PRES
    mov r11, K_PXQ
    xor ecx, ecx
.sp:
    cmp ecx, [r12 + DS_SUBFR]
    jge .spd
    mov r10d, [r12 + DS_ORDER]
    sar r10d, 1
    lea r8, [rbp - KC_SLPC + 60]
    lea r8, [r8 + rcx * 4]              ; &sLPC[16 + i - 1]
    xor r14d, r14d
.sj:
    cmp r14d, [r12 + DS_ORDER]
    jge .sjd
    mov rax, r14
    shl rax, 2
    mov r15, r8
    sub r15, rax
    movsxd rax, dword [r15]
    movsx rdx, word [rbp - KC_ATMP + r14 * 2]
    imul rax, rdx
    sar rax, 16
    add r10d, eax
    inc r14d
    jmp .sj
.sjd:
    shl r10d, 4
    add r10d, [r9 + rcx * 4]
    mov [rbp - KC_SLPC + 64 + rcx * 4], r10d
    push rcx
    push r9
    mov eax, r10d
    mov ecx, K_GAIN10
    call smulww
    pop r9
    pop rcx
    sar eax, 7
    inc eax
    sar eax, 1
    cmp eax, 32767
    jle .sat1
    mov eax, 32767
.sat1:
    cmp eax, -32768
    jge .sat2
    mov eax, -32768
.sat2:
    mov [r11 + rcx * 2], ax
    inc ecx
    jmp .sp
.spd:
    mov ecx, [r12 + DS_SUBFR]
    xor eax, eax
.cpy:
    lea edx, [rax + rcx]
    mov edx, [rbp - KC_SLPC + rdx * 4]
    mov [rbp - KC_SLPC + rax * 4], edx
    inc eax
    cmp eax, 16
    jl .cpy
    mov eax, [r12 + DS_SUBFR]
    shl rax, 2
    add K_PEXC, rax
    shr rax, 1
    add K_PXQ, rax
    inc dword K_K
    jmp .k
.kd:
    xor ecx, ecx
.s1:
    mov eax, [rbp - KC_SLPC + rcx * 4]
    mov [r12 + DS_SLPC + rcx * 4], eax
    inc ecx
    cmp ecx, 16
    jl .s1
    add rsp, 4056
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; silk_stereo_decode_pred(dec, int32 pred_Q13[2])
silk_stereo_decode_pred:
    push rbx
    push r12
    push r13
    sub rsp, 32                         ; ix[2][3]
    mov r13, rdi
    mov r12, rsi
    ICDF silk_stereo_pred_joint_iCDF
    mov ecx, 5
    xor edx, edx
    div ecx
    mov [rsp + 8], eax                  ; ix[0][2]
    mov [rsp + 20], edx                 ; ix[1][2]
    xor ebx, ebx
.a:
    ICDF silk_uniform3_iCDF
    imul ecx, ebx, 12
    mov [rsp + rcx], eax
    ICDF silk_uniform5_iCDF
    imul ecx, ebx, 12
    mov [rsp + rcx + 4], eax
    inc ebx
    cmp ebx, 2
    jl .a
    xor ebx, ebx
.b:
    imul ecx, ebx, 12
    mov eax, [rsp + rcx + 8]
    lea eax, [rax * 2 + rax]
    add eax, [rsp + rcx]                ; ix[n][0]
    lea rdx, [silk_stereo_pred_quant_Q13]
    movsx r8d, word [rdx + rax * 2]     ; low
    movsx r9d, word [rdx + rax * 2 + 2]
    sub r9d, r8d
    movsxd rax, r9d
    imul rax, rax, 6554
    sar rax, 16                         ; step
    mov edx, [rsp + rcx + 4]
    lea edx, [rdx * 2 + 1]
    movsx eax, ax
    movsx edx, dx
    imul eax, edx
    add eax, r8d
    mov [r12 + rbx * 4], eax
    inc ebx
    cmp ebx, 2
    jl .b
    mov eax, [r12 + 4]
    sub [r12], eax
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

; silk_stereo_decode_mid_only(dec, int *decode_only_mid)
silk_stereo_decode_mid_only:
    push rbx
    mov rbx, rsi
    lea rsi, [silk_stereo_only_code_mid_iCDF]
    mov edx, 8
    call ec_dec_icdf
    mov [rbx], eax
    pop rbx
    ret

; silk_stereo_MS_to_LR(state, int16 x1[], int16 x2[], const int32 pred_Q13[], fs_kHz, frame_length)
silk_stereo_MS_to_LR:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov eax, [rdi + stereo_dec_state_sMid]
    mov [rsi], eax
    mov eax, [rdi + stereo_dec_state_sSide]
    mov [rdx], eax
    mov eax, [rsi + r9 * 2]
    mov [rdi + stereo_dec_state_sMid], eax
    mov eax, [rdx + r9 * 2]
    mov [rdi + stereo_dec_state_sSide], eax
    mov r12, rdi
    mov r13, rsi                        ; x1
    mov r14, rdx                        ; x2
    mov r15, rcx                        ; pred
    mov ebx, r9d                        ; frame_length
    movsx r10d, word [r12 + stereo_dec_state_pred_prev_Q13]       ; pred0
    movsx r11d, word [r12 + stereo_dec_state_pred_prev_Q13 + 2]   ; pred1
    lea ebp, [r8 * 8]                   ; 8 * fs_kHz
    mov eax, 65536
    xor edx, edx
    div ebp                             ; denom
    mov ecx, eax
    mov eax, [r15]
    sub eax, r10d
    movsx eax, ax
    movsx edx, cx
    imul eax, edx
    RROUND16 eax
    mov r8d, eax                        ; delta0
    mov eax, [r15 + 4]
    sub eax, r11d
    movsx eax, ax
    imul eax, edx
    RROUND16 eax
    mov r9d, eax                        ; delta1
    xor ecx, ecx
.i:
    cmp ecx, ebp
    jge .id
    add r10d, r8d
    add r11d, r9d
    call .one
    inc ecx
    jmp .i
.id:
    mov r10d, [r15]
    mov r11d, [r15 + 4]
.j:
    cmp ecx, ebx
    jge .jd
    call .one
    inc ecx
    jmp .j
.jd:
    mov eax, [r15]
    mov [r12 + stereo_dec_state_pred_prev_Q13], ax
    mov eax, [r15 + 4]
    mov [r12 + stereo_dec_state_pred_prev_Q13 + 2], ax
    xor ecx, ecx
.s:
    cmp ecx, ebx
    jge .r
    movsx eax, word [r13 + rcx * 2 + 2]
    movsx edx, word [r14 + rcx * 2 + 2]
    lea r8d, [rax + rdx]
    sub eax, edx
    SAT16R r8d
    SAT16R eax
    mov [r13 + rcx * 2 + 2], r8w
    mov [r14 + rcx * 2 + 2], ax
    inc ecx
    jmp .s
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .one: un campione n = ecx con pred0 = r10d, pred1 = r11d
.one:
    push r8
    push r9
    movsx eax, word [r13 + rcx * 2]
    movsx edx, word [r13 + rcx * 2 + 4]
    add eax, edx
    movsx edx, word [r13 + rcx * 2 + 2]
    lea eax, [rax + rdx * 2]
    shl eax, 9                          ; sum
    movsx r8d, word [r14 + rcx * 2 + 2]
    shl r8d, 8
    movsxd rax, eax
    movsx rdx, r10w
    imul rax, rdx
    sar rax, 16
    add r8d, eax                        ; SMLAWB(x2 << 8, sum, pred0)
    movsx eax, word [r13 + rcx * 2 + 2]
    shl eax, 11
    movsxd rax, eax
    movsx rdx, r11w
    imul rax, rdx
    sar rax, 16
    add r8d, eax
    sar r8d, 7
    inc r8d
    sar r8d, 1
    SAT16R r8d
    mov [r14 + rcx * 2 + 2], r8w
    pop r9
    pop r8
    ret

; =============================================================================
;  Ricampionamento (resampler*.c): da 8/12/16 kHz verso l'alto
; =============================================================================
RS_SIIR     equ silk_resampler_state_struct_sIIR
RS_SFIR     equ silk_resampler_state_struct_sFIR
RS_DELAY    equ silk_resampler_state_struct_delayBuf
RS_FUNC     equ silk_resampler_state_struct_resampler_function
RS_BATCH    equ silk_resampler_state_struct_batchSize
RS_INVR     equ silk_resampler_state_struct_invRatio_Q16
RS_ORDER    equ silk_resampler_state_struct_FIR_Order
RS_FRACS    equ silk_resampler_state_struct_FIR_Fracs
RS_FSIN     equ silk_resampler_state_struct_Fs_in_kHz
RS_FSOUT    equ silk_resampler_state_struct_Fs_out_kHz
RS_IDELAY   equ silk_resampler_state_struct_inputDelay
RS_COEFS    equ silk_resampler_state_struct_Coefs
RS_SIZE     equ 304

global silk_resampler_init, silk_resampler, silk_resampler_private_up2_HQ
global silk_resampler_private_up2_HQ_wrapper, silk_resampler_private_IIR_FIR
%ifdef IBRIDO
extern silk_resampler_private_down_FIR
%endif

section .rodata
delay_dec:  db 4, 0, 2, 0, 0,  0, 9, 4, 7, 4,  0, 3, 12, 7, 7
section .text

; rateID: eax = frequenza in Hz -> eax
rate_id:
    mov ecx, eax
    sar eax, 12
    cmp ecx, 16000
    jle .a
    dec eax
.a:
    cmp ecx, 24000
    jle .b
    sar eax, 1
.b:
    dec eax
    ret

; silk_resampler_init(S, Fs_in, Fs_out, forEnc) -> 0 / -1 (solo decodifica)
silk_resampler_init:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    push rdi
    mov ecx, RS_SIZE
    xor eax, eax
    rep stosb
    pop rdi
    cmp r12d, 8000
    je .i1
    cmp r12d, 12000
    je .i1
    cmp r12d, 16000
    jne .bad
.i1:
    cmp r13d, 8000
    je .i2
    cmp r13d, 12000
    je .i2
    cmp r13d, 16000
    je .i2
    cmp r13d, 24000
    je .i2
    cmp r13d, 48000
    jne .bad
.i2:
    mov eax, r12d
    call rate_id
    imul ecx, eax, 5
    mov eax, r13d
    push rcx
    call rate_id
    pop rcx
    add ecx, eax
    lea rax, [delay_dec]
    movsx eax, byte [rax + rcx]
    mov [rbx + RS_IDELAY], eax
    mov eax, r12d
    xor edx, edx
    mov ecx, 1000
    div ecx
    mov [rbx + RS_FSIN], eax
    imul eax, eax, 10
    mov [rbx + RS_BATCH], eax
    mov eax, r13d
    xor edx, edx
    div ecx
    mov [rbx + RS_FSOUT], eax
    xor r8d, r8d                        ; up2x
    cmp r13d, r12d
    jle .dn
    lea eax, [r12 + r12]
    cmp r13d, eax
    jne .iir
    mov dword [rbx + RS_FUNC], 1
    jmp .inv
.iir:
    mov dword [rbx + RS_FUNC], 2
    mov r8d, 1
    jmp .inv
.dn:
    je .inv                             ; uguali: copia (funzione 0)
    mov dword [rbx + RS_FUNC], 3        ; verso il basso
    lea rcx, [silk_Resampler_3_4_COEFS]
    mov eax, r13d
    shl eax, 2
    imul edx, r12d, 3
    cmp eax, edx
    jne .d2
    mov dword [rbx + RS_FRACS], 3
    mov dword [rbx + RS_ORDER], 18
    jmp .dset
.d2:
    lea rcx, [silk_Resampler_2_3_COEFS]
    imul eax, r13d, 3
    lea edx, [r12 + r12]
    cmp eax, edx
    jne .d3
    mov dword [rbx + RS_FRACS], 2
    mov dword [rbx + RS_ORDER], 18
    jmp .dset
.d3:
    mov dword [rbx + RS_FRACS], 1
    lea rcx, [silk_Resampler_1_2_COEFS]
    mov dword [rbx + RS_ORDER], 24
    lea eax, [r13 + r13]
    cmp eax, r12d
    je .dset
    mov dword [rbx + RS_ORDER], 36
    lea rcx, [silk_Resampler_1_3_COEFS]
    imul eax, r13d, 3
    cmp eax, r12d
    je .dset
    lea rcx, [silk_Resampler_1_4_COEFS]
    lea eax, [r13 * 4]
    cmp eax, r12d
    je .dset
    lea rcx, [silk_Resampler_1_6_COEFS]
    imul eax, r13d, 6
    cmp eax, r12d
    jne .bad
.dset:
    mov [rbx + RS_COEFS], rcx
.inv:
    mov eax, r12d
    lea ecx, [r8 + 14]
    shl eax, cl
    cdq
    idiv r13d
    shl eax, 2
    mov [rbx + RS_INVR], eax
.iv:
    mov eax, [rbx + RS_INVR]
    mov ecx, r13d
    call smulww
    mov edx, r12d
    mov ecx, r8d
    shl edx, cl
    cmp eax, edx
    jge .ok
    inc dword [rbx + RS_INVR]
    jmp .iv
.ok:
    xor eax, eax
    jmp .r
.bad:
    mov eax, -1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; RRSAT: %1 = SAT16(RSHIFT_ROUND(%1, %2))
%macro RRSAT 2
    sar %1, %2 - 1
    inc %1
    sar %1, 1
    SAT16R %1
%endmacro

; silk_resampler_private_up2_HQ(int32 *S, int16 *out, const int16 *in, len)
silk_resampler_private_up2_HQ:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    xor r13d, r13d                      ; k
.k:
    cmp r13d, ecx
    jge .r
    movsx r8d, word [rdx + r13 * 2]
    shl r8d, 10                         ; in32
%macro UPSTAGE 5                        ; ingresso, S[i], coefficiente (memoria), uscita, sma (1 = SMLAWB)
    mov r9d, %1
    sub r9d, [r12 + 4 * %2]             ; Y
    movsxd rax, r9d
    movsx r10, word [%3]
    imul rax, r10
    sar rax, 16
%if %5
    add eax, r9d                        ; SMLAWB(Y, Y, c)
%endif
    mov %4, [r12 + 4 * %2]
    add %4, eax                         ; uscita = S + X
    mov r10d, %1
    add r10d, eax
    mov [r12 + 4 * %2], r10d            ; S = ingresso + X
%endmacro
    UPSTAGE r8d, 0, silk_resampler_up2_hq_0, r11d, 0
    UPSTAGE r11d, 1, silk_resampler_up2_hq_0 + 2, r14d, 0
    UPSTAGE r14d, 2, silk_resampler_up2_hq_0 + 4, r11d, 1
    RRSAT r11d, 10
    mov [rsi + r13 * 4], r11w
    UPSTAGE r8d, 3, silk_resampler_up2_hq_1, r11d, 0
    UPSTAGE r11d, 4, silk_resampler_up2_hq_1 + 2, r14d, 0
    UPSTAGE r14d, 5, silk_resampler_up2_hq_1 + 4, r11d, 1
    RRSAT r11d, 10
    mov [rsi + r13 * 4 + 2], r11w
    inc r13d
    jmp .k
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; silk_resampler_private_up2_HQ_wrapper(S, out, in, len)
silk_resampler_private_up2_HQ_wrapper:
    add rdi, RS_SIIR
    jmp silk_resampler_private_up2_HQ

; silk_resampler_private_IIR_FIR(S, int16 out[], const int16 in[], inLen)
silk_resampler_private_IIR_FIR:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1000                       ; buf[480 + 8] (int16)
    mov r12, rdi
    mov r13, rsi                        ; out
    mov r14, rdx                        ; in
    mov r15d, ecx                       ; inLen
    mov rax, [r12 + RS_SFIR]            ; 32 byte di sFIR in buf
    mov [rsp], rax
    mov rax, [r12 + RS_SFIR + 8]
    mov [rsp + 8], rax
    mov rax, [r12 + RS_SFIR + 16]
    mov [rsp + 16], rax
    mov rax, [r12 + RS_SFIR + 24]
    mov [rsp + 24], rax
.loop:
    mov ebx, r15d
    cmp ebx, [r12 + RS_BATCH]
    jle .n
    mov ebx, [r12 + RS_BATCH]           ; nSamplesIn
.n:
    lea rdi, [r12 + RS_SIIR]
    lea rsi, [rsp + 16]
    mov rdx, r14
    mov ecx, ebx
    call silk_resampler_private_up2_HQ
    mov ebp, ebx
    shl ebp, 17                         ; max_index_Q16
    xor ecx, ecx                        ; index_Q16
.ip:
    cmp ecx, ebp
    jge .ipd
    mov eax, ecx
    and eax, 0xFFFF
    imul eax, eax, 12
    shr eax, 16                         ; table_index
    mov edx, ecx
    sar edx, 16
    lea r8, [rsp + rdx * 2]             ; buf_ptr
    lea r9, [silk_resampler_frac_FIR_12]
    lea r10, [r9 + rax * 8]             ; riga table_index
    mov r11d, 11
    sub r11d, eax
    lea r11, [r9 + r11 * 8]             ; riga 11 - table_index
    xor eax, eax
%assign t 0
%rep 4
    movsx edx, word [r8 + 2 * t]
    movsx r9d, word [r10 + 2 * t]
    imul edx, r9d
    add eax, edx
%assign t t + 1
%endrep
%assign t 0
%rep 4
    movsx edx, word [r8 + 2 * (4 + t)]
    movsx r9d, word [r11 + 2 * (3 - t)]
    imul edx, r9d
    add eax, edx
%assign t t + 1
%endrep
    RRSAT eax, 15
    mov [r13], ax
    add r13, 2
    add ecx, [r12 + RS_INVR]
    jmp .ip
.ipd:
    lea r14, [r14 + rbx * 2]
    sub r15d, ebx
    lea rax, [rsp + rbx * 4]            ; &buf[nSamplesIn << 1]
    mov rdx, [rax]
    mov r8, [rax + 8]
    mov r9, [rax + 16]
    mov r10, [rax + 24]
    test r15d, r15d
    jle .end
    mov [rsp], rdx
    mov [rsp + 8], r8
    mov [rsp + 16], r9
    mov [rsp + 24], r10
    jmp .loop
.end:
    mov [r12 + RS_SFIR], rdx
    mov [r12 + RS_SFIR + 8], r8
    mov [r12 + RS_SFIR + 16], r9
    mov [r12 + RS_SFIR + 24], r10
    add rsp, 1000
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; silk_resampler(S, int16 out[], const int16 in[], inLen) -> 0
silk_resampler:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov r15d, [rbx + RS_FSIN]
    sub r15d, [rbx + RS_IDELAY]         ; nSamples
    mov eax, [rbx + RS_IDELAY]
    lea rdi, [rbx + RS_DELAY + rax * 2]
    mov rsi, r13
    mov ecx, r15d
    rep movsw
    mov eax, [rbx + RS_FUNC]
    cmp eax, 1
    je .up2
    cmp eax, 2
    je .iir
    cmp eax, 3
    je .down
.copy:
    lea rsi, [rbx + RS_DELAY]
    mov rdi, r12
    mov ecx, [rbx + RS_FSIN]
    rep movsw
    mov eax, [rbx + RS_FSOUT]
    lea rdi, [r12 + rax * 2]
    lea rsi, [r13 + r15 * 2]
    mov ecx, r14d
    sub ecx, [rbx + RS_FSIN]
    rep movsw
    jmp .tail
.up2:
    lea rax, [silk_resampler_private_up2_HQ_wrapper]
    jmp .two
.iir:
    lea rax, [silk_resampler_private_IIR_FIR]
    jmp .two
.down:
%ifdef IBRIDO
    lea rax, [silk_resampler_private_down_FIR]
%else
    jmp .copy                           ; girino suona sempre a 48 kHz: verso il basso non serve
%endif
.two:
    push rax
    push rax
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [rbx + RS_DELAY]
    mov ecx, [rbx + RS_FSIN]
    call rax
    mov rax, [rsp]
    mov rdi, rbx
    mov ecx, [rbx + RS_FSOUT]
    lea rsi, [r12 + rcx * 2]
    lea rdx, [r13 + r15 * 2]
    mov ecx, r14d
    sub ecx, [rbx + RS_FSIN]
    call rax
    pop rax
    pop rax
.tail:
    mov eax, r14d
    sub eax, [rbx + RS_IDELAY]
    lea rsi, [r13 + rax * 2]
    lea rdi, [rbx + RS_DELAY]
    mov ecx, [rbx + RS_IDELAY]
    rep movsw
    xor eax, eax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Rumore di comfort (CNG.c) e occultamento delle perdite (PLC.c)
; =============================================================================
CNG         equ silk_decoder_state_sCNG
CNG_EXC     equ CNG + silk_CNG_struct_CNG_exc_buf_Q14
CNG_NLSF    equ CNG + silk_CNG_struct_CNG_smth_NLSF_Q15
CNG_SYNTH   equ CNG + silk_CNG_struct_CNG_synth_state
CNG_GAIN    equ CNG + silk_CNG_struct_CNG_smth_Gain_Q16
CNG_SEED    equ CNG + silk_CNG_struct_rand_seed
CNG_FS      equ CNG + silk_CNG_struct_fs_kHz
PLC         equ silk_decoder_state_sPLC
PLC_PITCH   equ PLC + silk_PLC_struct_pitchL_Q8
PLC_LTP     equ PLC + silk_PLC_struct_LTPCoef_Q14
PLC_LPC     equ PLC + silk_PLC_struct_prevLPC_Q12
PLC_LAST    equ PLC + silk_PLC_struct_last_frame_lost
PLC_SEED    equ PLC + silk_PLC_struct_rand_seed
PLC_RSCALE  equ PLC + silk_PLC_struct_randScale_Q14
PLC_CENERGY equ PLC + silk_PLC_struct_conc_energy
PLC_CSHIFT  equ PLC + silk_PLC_struct_conc_energy_shift
PLC_LTPSC   equ PLC + silk_PLC_struct_prevLTP_scale_Q14
PLC_GAIN    equ PLC + silk_PLC_struct_prevGain_Q16
PLC_FS      equ PLC + silk_PLC_struct_fs_kHz
PLC_NBSUB   equ PLC + silk_PLC_struct_nb_subfr
PLC_SUBLEN  equ PLC + silk_PLC_struct_subfr_length

global silk_CNG_Reset, silk_CNG, silk_PLC_Reset, silk_PLC, silk_PLC_glue_frames

; silk_CNG_Reset(psDec)
silk_CNG_Reset:
    mov ecx, [rdi + DS_ORDER]
    lea r8d, [rcx + 1]
    mov eax, 32767
    cdq
    idiv r8d                            ; passo
    xor edx, edx                        ; accumulo
    xor r8d, r8d
.l:
    cmp r8d, ecx
    jge .d
    add edx, eax
    mov [rdi + CNG_NLSF + r8 * 2], dx
    inc r8d
    jmp .l
.d:
    mov dword [rdi + CNG_GAIN], 0
    mov dword [rdi + CNG_SEED], 3176576
    ret

; silk_CNG(psDec, psDecCtrl, int16 frame[], length)
silk_CNG:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1400                       ; A_Q12[16] @0, CNG_sig_Q10[336] @32
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    mov eax, [r12 + DS_FSKHZ]
    cmp eax, [r12 + CNG_FS]
    je .a
    call silk_CNG_Reset
    mov eax, [r12 + DS_FSKHZ]
    mov [r12 + CNG_FS], eax
.a:
    cmp dword [r12 + DS_LOSS], 0
    jne .loss
    cmp dword [r12 + DS_PREVSIG], 0
    jne .loss
    xor ecx, ecx                        ; NLSF lisciati
.n:
    cmp ecx, [r12 + DS_ORDER]
    jge .nd
    movsx eax, word [r12 + DS_PREVNLSF + rcx * 2]
    movsx edx, word [r12 + CNG_NLSF + rcx * 2]
    sub eax, edx
    movsxd rax, eax
    imul rax, rax, 16348
    sar rax, 16
    add [r12 + CNG_NLSF + rcx * 2], ax
    inc ecx
    jmp .n
.nd:
    xor eax, eax                        ; max_Gain
    xor ebx, ebx                        ; subfr
    xor ecx, ecx
.g:
    cmp ecx, [r12 + DS_NBSUBFR]
    jge .gd
    mov edx, [r13 + DC_GAINS + rcx * 4]
    cmp edx, eax
    jle .g1
    mov eax, edx
    mov ebx, ecx
.g1:
    inc ecx
    jmp .g
.gd:
    mov ecx, [r12 + DS_NBSUBFR]         ; memmove in avanti (dal fondo)
    dec ecx
    imul ecx, [r12 + DS_SUBFR]
    mov edx, [r12 + DS_SUBFR]
.mv:
    test ecx, ecx
    jz .mvd
    dec ecx
    lea r8d, [rcx + rdx]
    mov eax, [r12 + CNG_EXC + rcx * 4]
    mov [r12 + CNG_EXC + r8 * 4], eax
    jmp .mv
.mvd:
    mov eax, ebx
    imul eax, edx
    xor ecx, ecx
.cp:
    cmp ecx, edx
    jge .cpd
    lea r8d, [rax + rcx]
    mov r8d, [r12 + DS_EXC + r8 * 4]
    mov [r12 + CNG_EXC + rcx * 4], r8d
    inc ecx
    jmp .cp
.cpd:
    xor ecx, ecx
.gs:
    cmp ecx, [r12 + DS_NBSUBFR]
    jge .loss
    mov eax, [r13 + DC_GAINS + rcx * 4]
    sub eax, [r12 + CNG_GAIN]
    movsxd rax, eax
    imul rax, rax, 4634
    sar rax, 16
    add [r12 + CNG_GAIN], eax
    inc ecx
    jmp .gs
.loss:
    cmp dword [r12 + DS_LOSS], 0
    je .noloss
    ; eccitazione casuale (CNG_exc)
    mov ecx, 255
.m:
    cmp ecx, r15d
    jle .md
    sar ecx, 1
    jmp .m
.md:
    mov r8d, [r12 + CNG_SEED]
    mov eax, [r12 + CNG_GAIN]
    sar eax, 4
    mov ebp, eax                        ; Gain >> 4
    xor ebx, ebx
.ex:
    cmp ebx, r15d
    jge .exd
    imul r8d, r8d, 196314165
    add r8d, 907633515
    mov eax, r8d
    sar eax, 24
    and eax, ecx
    push rcx
    push r8
    mov eax, [r12 + CNG_EXC + rax * 4]
    mov ecx, ebp
    call smulww
    pop r8
    pop rcx
    SAT16R eax
    movsx eax, ax
    mov [rsp + 32 + 64 + rbx * 4], eax
    inc ebx
    jmp .ex
.exd:
    mov [r12 + CNG_SEED], r8d
    lea rdi, [rsp]
    lea rsi, [r12 + CNG_NLSF]
    mov edx, [r12 + DS_ORDER]
    call silk_NLSF2A
    xor ecx, ecx
.st:
    mov eax, [r12 + CNG_SYNTH + rcx * 4]
    mov [rsp + 32 + rcx * 4], eax
    inc ecx
    cmp ecx, 16
    jl .st
    xor ebx, ebx
.f:
    cmp ebx, r15d
    jge .fd
    mov r9d, [r12 + DS_ORDER]
    mov r10d, r9d
    sar r10d, 1                         ; sum_Q6
    lea r8, [rsp + 32 + 60]
    lea r8, [r8 + rbx * 4]              ; &sig[16 + i - 1]
    xor ecx, ecx
.fj:
    cmp ecx, r9d
    jge .fjd
    mov rax, rcx
    shl rax, 2
    mov r11, r8
    sub r11, rax
    movsxd rax, dword [r11]
    movsx rdx, word [rsp + rcx * 2]
    imul rax, rdx
    sar rax, 16
    add r10d, eax
    inc ecx
    jmp .fj
.fjd:
    mov eax, r10d
    shl eax, 4
    add [rsp + 32 + 64 + rbx * 4], eax
    mov eax, r10d
    sar eax, 5
    inc eax
    sar eax, 1                          ; RSHIFT_ROUND(sum, 6)
    movsx edx, word [r14 + rbx * 2]
    add eax, edx
    SAT16R eax
    mov [r14 + rbx * 2], ax
    inc ebx
    jmp .f
.fd:
    xor ecx, ecx
.sb:
    lea eax, [r15 + rcx]
    mov eax, [rsp + 32 + rax * 4]
    mov [r12 + CNG_SYNTH + rcx * 4], eax
    inc ecx
    cmp ecx, 16
    jl .sb
    jmp .r
.noloss:
    xor ecx, ecx
.z:
    cmp ecx, [r12 + DS_ORDER]
    jge .r
    mov dword [r12 + CNG_SYNTH + rcx * 4], 0
    inc ecx
    jmp .z
.r:
    add rsp, 1400
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; silk_PLC_Reset(psDec)
silk_PLC_Reset:
    mov eax, [rdi + DS_FLEN]
    shl eax, 7
    mov [rdi + PLC_PITCH], eax
    mov dword [rdi + PLC_GAIN], 65536
    mov dword [rdi + PLC_GAIN + 4], 65536
    mov dword [rdi + PLC_SUBLEN], 20
    mov dword [rdi + PLC_NBSUB], 2
    ret

; silk_PLC(psDec, psDecCtrl, int16 frame[], lost)
silk_PLC:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov ebx, ecx
    mov eax, [r12 + DS_FSKHZ]
    cmp eax, [r12 + PLC_FS]
    je .a
    call silk_PLC_Reset
    mov eax, [r12 + DS_FSKHZ]
    mov [r12 + PLC_FS], eax
.a:
    mov rdi, r12
    mov rsi, r13
    test ebx, ebx
    jz .upd
    mov rdx, r14
    call plc_conceal
    inc dword [r12 + DS_LOSS]
    jmp .r
.upd:
    call plc_update
.r:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; plc_update: rdi = psDec, rsi = psDecCtrl
plc_update:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    movsx eax, byte [r12 + I_TYPE]
    mov [r12 + DS_PREVSIG], eax
    xor ebp, ebp                        ; LTP_Gain_Q14
    cmp eax, 2
    jne .uv
    mov r14d, [r12 + DS_NBSUBFR]
    lea eax, [r14 - 1]
    mov r15d, [r13 + DC_PITCHL + rax * 4]   ; pitchL[nb_subfr - 1]
    xor ebx, ebx                        ; j
.j:
    mov eax, ebx
    imul eax, [r12 + DS_SUBFR]
    cmp eax, r15d
    jge .jd
    cmp ebx, r14d
    je .jd
    mov eax, r14d
    dec eax
    sub eax, ebx                        ; nb_subfr - 1 - j
    imul ecx, eax, 5
    xor edx, edx                        ; temp
    xor r8d, r8d
.ji:
    lea r9d, [rcx + r8]
    movsx r9d, word [r13 + DC_LTP + r9 * 2]
    add edx, r9d
    inc r8d
    cmp r8d, 5
    jl .ji
    cmp edx, ebp
    jle .jn
    mov ebp, edx
    xor r8d, r8d
.jc:
    lea r9d, [rcx + r8]
    mov r9w, [r13 + DC_LTP + r9 * 2]
    mov [r12 + PLC_LTP + r8 * 2], r9w
    inc r8d
    cmp r8d, 5
    jl .jc
    mov ecx, [r13 + DC_PITCHL + rax * 4]
    shl ecx, 8
    mov [r12 + PLC_PITCH], ecx
.jn:
    inc ebx
    jmp .j
.jd:
    mov dword [r12 + PLC_LTP], 0
    mov dword [r12 + PLC_LTP + 4], 0
    mov word [r12 + PLC_LTP + 8], 0
    mov [r12 + PLC_LTP + 4], bp
    cmp ebp, 11469
    jge .hi
    mov eax, 11469 << 10
    mov ecx, ebp
    cmp ecx, 1
    jge .lo1
    mov ecx, 1
.lo1:
    cdq
    idiv ecx                            ; scale_Q10
    mov r8d, 10
    jmp .sc
.hi:
    cmp ebp, 15565
    jle .common
    mov eax, 15565 << 14
    cdq
    idiv ebp
    mov r8d, 14
.sc:
    movsx eax, ax                       ; SMULBB: entrambi a 16 bit
    xor edx, edx
.sc1:
    movsx r9d, word [r12 + PLC_LTP + rdx * 2]
    imul r9d, eax
    mov ecx, r8d
    sar r9d, cl
    mov [r12 + PLC_LTP + rdx * 2], r9w
    inc edx
    cmp edx, 5
    jl .sc1
    jmp .common
.uv:
    mov eax, [r12 + DS_FSKHZ]
    imul eax, eax, 18
    shl eax, 8
    mov [r12 + PLC_PITCH], eax
    mov dword [r12 + PLC_LTP], 0
    mov dword [r12 + PLC_LTP + 4], 0
    mov word [r12 + PLC_LTP + 8], 0
.common:
    xor ecx, ecx
.cl:
    cmp ecx, [r12 + DS_ORDER]
    jge .cld
    mov ax, [r13 + DC_PRED + 32 + rcx * 2]
    mov [r12 + PLC_LPC + rcx * 2], ax
    inc ecx
    jmp .cl
.cld:
    mov eax, [r13 + DC_LTPSCALE]
    mov [r12 + PLC_LTPSC], ax
    mov eax, [r12 + DS_NBSUBFR]
    mov rcx, [r13 + DC_GAINS + rax * 4 - 8]
    mov [r12 + PLC_GAIN], rcx
    mov eax, [r12 + DS_SUBFR]
    mov [r12 + PLC_SUBLEN], eax
    mov eax, [r12 + DS_NBSUBFR]
    mov [r12 + PLC_NBSUB], eax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

section .rodata
harm_att:   dw 32440, 31130
rand_att_v: dw 31130, 26214
rand_att_uv: dw 32440, 29491
section .text

; plc_conceal: rdi = psDec, rsi = psDecCtrl, rdx = frame
%define P_DEC       [rbp - 48]
%define P_CTRL      [rbp - 56]
%define P_FRAME     [rbp - 64]
%define P_GAIN0     [rbp - 68]
%define P_GAIN1     [rbp - 72]
%define P_E1        [rbp - 76]
%define P_S1        [rbp - 80]
%define P_E2        [rbp - 84]
%define P_S2        [rbp - 88]
%define P_RAND      [rbp - 96]
%define P_RSCALE    [rbp - 100]
%define P_HARM      [rbp - 104]
%define P_RGAIN     [rbp - 108]
%define P_SEED      [rbp - 112]
%define P_LAG       [rbp - 116]
%define P_BUFIDX    [rbp - 120]
%define P_INVG      [rbp - 124]
%define P_K         [rbp - 128]
PC_EXC      equ 512                     ; exc_buf[160] int16 (320 byte) da rbp-512
PC_A        equ 560                     ; A_Q12[16]
PC_SLTP     equ 1216                    ; sLTP[320] int16
PC_SLTPQ    equ 3776                    ; sLTP_Q14[640]
plc_conceal:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 3736
    mov P_DEC, rdi
    mov P_CTRL, rsi
    mov P_FRAME, rdx
    mov r12, rdi
    mov eax, [r12 + PLC_GAIN]
    sar eax, 6
    mov P_GAIN0, eax
    mov eax, [r12 + PLC_GAIN + 4]
    sar eax, 6
    mov P_GAIN1, eax
    cmp dword [r12 + DS_FIRST], 0
    je .f
    lea rdi, [r12 + PLC_LPC]
    xor eax, eax
    mov ecx, 32
    rep stosb
.f:
    ; eccitazione delle ultime due sottotrame, scalata
    xor r13d, r13d                      ; k
    lea r14, [rbp - PC_EXC]
.e:
    xor ebx, ebx
.e1:
    cmp ebx, [r12 + PLC_SUBLEN]
    jge .e2
    mov eax, [r12 + PLC_NBSUB]
    add eax, r13d
    sub eax, 2
    imul eax, [r12 + PLC_SUBLEN]
    add eax, ebx
    mov eax, [r12 + DS_EXC + rax * 4]
    mov ecx, P_GAIN0
    test r13d, r13d
    jz .e1a
    mov ecx, P_GAIN1
.e1a:
    call smulww
    sar eax, 8
    SAT16R eax
    mov [r14 + rbx * 2], ax
    inc ebx
    jmp .e1
.e2:
    mov eax, [r12 + PLC_SUBLEN]
    lea r14, [r14 + rax * 2]
    inc r13d
    cmp r13d, 2
    jl .e
    lea rdi, P_E1
    lea rsi, P_S1
    lea rdx, [rbp - PC_EXC]
    mov ecx, [r12 + PLC_SUBLEN]
    call silk_sum_sqr_shift
    lea rdi, P_E2
    lea rsi, P_S2
    mov eax, [r12 + PLC_SUBLEN]
    lea rdx, [rbp - PC_EXC]
    lea rdx, [rdx + rax * 2]
    mov ecx, eax
    call silk_sum_sqr_shift
    mov eax, P_E1
    mov ecx, P_S2
    sar eax, cl
    mov edx, P_E2
    mov ecx, P_S1
    sar edx, cl
    mov ecx, [r12 + PLC_NBSUB]
    cmp eax, edx
    jge .r1
    dec ecx
.r1:
    imul ecx, [r12 + PLC_SUBLEN]
    sub ecx, 128
    jns .r2
    xor ecx, ecx
.r2:
    lea rax, [r12 + DS_EXC + rcx * 4]
    mov P_RAND, rax
    movsx eax, word [r12 + PLC_RSCALE]
    mov P_RSCALE, eax
    mov ecx, [r12 + DS_LOSS]
    cmp ecx, 1
    jle .r3
    mov ecx, 1
.r3:
    lea rax, [harm_att]
    movsx eax, word [rax + rcx * 2]
    mov P_HARM, eax
    lea rax, [rand_att_uv]
    cmp dword [r12 + DS_PREVSIG], 2
    jne .r4
    lea rax, [rand_att_v]
.r4:
    movsx eax, word [rax + rcx * 2]
    mov P_RGAIN, eax
    lea rdi, [r12 + PLC_LPC]
    mov esi, [r12 + DS_ORDER]
    mov edx, 64881
    call silk_bwexpander
    xor ecx, ecx
.ca:
    cmp ecx, [r12 + DS_ORDER]
    jge .cad
    mov ax, [r12 + PLC_LPC + rcx * 2]
    mov [rbp - PC_A + rcx * 2], ax
    inc ecx
    jmp .ca
.cad:
    cmp dword [r12 + DS_LOSS], 0
    jne .seed
    mov eax, 1 << 14
    cmp dword [r12 + DS_PREVSIG], 2
    jne .uvs
    xor ecx, ecx
.vs:
    movsx edx, word [r12 + PLC_LTP + rcx * 2]
    sub eax, edx
    movsx eax, ax
    inc ecx
    cmp ecx, 5
    jl .vs
    cmp eax, 3277
    jge .vs1
    mov eax, 3277
.vs1:
    movsx edx, word [r12 + PLC_LTPSC]
    imul eax, edx
    sar eax, 14
    movsx eax, ax
    mov P_RSCALE, eax
    jmp .seed
.uvs:
    mov P_RSCALE, eax
    lea rdi, [r12 + PLC_LPC]
    mov esi, [r12 + DS_ORDER]
    call silk_LPC_inverse_pred_gain
    cmp eax, 1 << 27
    jle .u1
    mov eax, 1 << 27
.u1:
    cmp eax, 1 << 22
    jge .u2
    mov eax, 1 << 22
.u2:
    shl eax, 3
    movsxd rax, eax
    movsx rcx, word P_RGAIN
    imul rax, rcx
    sar rax, 16
    sar eax, 14
    mov P_RGAIN, eax
.seed:
    mov eax, [r12 + PLC_SEED]
    mov P_SEED, eax
    mov eax, [r12 + PLC_PITCH]
    sar eax, 7
    inc eax
    sar eax, 1
    mov P_LAG, eax
    mov ecx, [r12 + DS_LTPMEM]
    mov P_BUFIDX, ecx
    sub ecx, eax
    sub ecx, [r12 + DS_ORDER]
    sub ecx, 2                          ; idx
    mov ebx, ecx
    lea rdi, [rbp - PC_SLTP]
    lea rdi, [rdi + rcx * 2]
    lea rsi, [r12 + DS_OUTBUF + rcx * 2]
    lea rdx, [rbp - PC_A]
    mov ecx, [r12 + DS_LTPMEM]
    sub ecx, ebx
    mov r8d, [r12 + DS_ORDER]
    call silk_LPC_analysis_filter
    mov edi, [r12 + PLC_GAIN + 4]
    mov esi, 46
    call inverse32_varQ
    cmp eax, 0x3FFFFFFF
    jle .ig
    mov eax, 0x3FFFFFFF
.ig:
    mov P_INVG, eax
    movsxd r8, eax
    add ebx, [r12 + DS_ORDER]
.ig1:
    cmp ebx, [r12 + DS_LTPMEM]
    jge .ig2
    movsx rax, word [rbp - PC_SLTP + rbx * 2]
    imul rax, r8
    sar rax, 16
    mov [rbp - PC_SLTPQ + rbx * 4], eax
    inc ebx
    jmp .ig1
.ig2:
    mov dword P_K, 0
.k:
    mov eax, P_K
    cmp eax, [r12 + DS_NBSUBFR]
    jge .kd
    mov eax, P_BUFIDX
    sub eax, P_LAG
    add eax, 2
    lea r14, [rbp - PC_SLTPQ]
    lea r14, [r14 + rax * 4]            ; pred_lag_ptr
    mov r15, P_RAND
    xor ebx, ebx
.ki:
    cmp ebx, [r12 + DS_SUBFR]
    jge .kid
    mov r10d, 2
%assign t 0
%rep 5
    movsxd rax, dword [r14 - 4 * t]
    movsx rdx, word [r12 + PLC_LTP + 2 * t]
    imul rax, rdx
    sar rax, 16
    add r10d, eax
%assign t t + 1
%endrep
    add r14, 4
    mov eax, P_SEED
    imul eax, eax, 196314165
    add eax, 907633515
    mov P_SEED, eax
    sar eax, 25
    and eax, 127
    movsxd rax, dword [r15 + rax * 4]
    movsx rdx, word P_RSCALE
    imul rax, rdx
    sar rax, 16
    add r10d, eax
    shl r10d, 2
    mov eax, P_BUFIDX
    mov [rbp - PC_SLTPQ + rax * 4], r10d
    inc dword P_BUFIDX
    inc ebx
    jmp .ki
.kid:
    movsx edx, word P_HARM
    xor ecx, ecx
.kb:
    movsx eax, word [r12 + PLC_LTP + rcx * 2]
    imul eax, edx
    sar eax, 15
    mov [r12 + PLC_LTP + rcx * 2], ax
    inc ecx
    cmp ecx, 5
    jl .kb
    movsx eax, word P_RSCALE
    movsx edx, word P_RGAIN
    imul eax, edx
    sar eax, 15
    movsx eax, ax
    mov P_RSCALE, eax
    mov eax, [r12 + PLC_PITCH]
    movsxd rcx, eax
    imul rcx, rcx, 655
    sar rcx, 16
    add eax, ecx
    mov ecx, [r12 + DS_FSKHZ]
    imul ecx, ecx, 18
    shl ecx, 8
    cmp eax, ecx
    jle .kp
    mov eax, ecx
.kp:
    mov [r12 + PLC_PITCH], eax
    sar eax, 7
    inc eax
    sar eax, 1
    mov P_LAG, eax
    inc dword P_K
    jmp .k
.kd:
    ; sintesi LPC
    mov eax, [r12 + DS_LTPMEM]
    sub eax, 16
    lea r14, [rbp - PC_SLTPQ]
    lea r14, [r14 + rax * 4]            ; sLPC_Q14_ptr
    xor ecx, ecx
.lc:
    mov eax, [r12 + DS_SLPC + rcx * 4]
    mov [r14 + rcx * 4], eax
    inc ecx
    cmp ecx, 16
    jl .lc
    mov r13, P_FRAME
    xor ebx, ebx
.li:
    cmp ebx, [r12 + DS_FLEN]
    jge .lid
    mov r10d, [r12 + DS_ORDER]
    sar r10d, 1
    lea r8, [r14 + 60]
    lea r8, [r8 + rbx * 4]
    xor ecx, ecx
.lj:
    cmp ecx, [r12 + DS_ORDER]
    jge .ljd
    mov rax, rcx
    shl rax, 2
    mov r11, r8
    sub r11, rax
    movsxd rax, dword [r11]
    movsx rdx, word [rbp - PC_A + rcx * 2]
    imul rax, rdx
    sar rax, 16
    add r10d, eax
    inc ecx
    jmp .lj
.ljd:
    shl r10d, 4
    add r10d, [r14 + 64 + rbx * 4]
    mov [r14 + 64 + rbx * 4], r10d
    mov eax, r10d
    mov ecx, P_GAIN1
    call smulww
    sar eax, 7
    inc eax
    sar eax, 1
    SAT16R eax
    mov [r13 + rbx * 2], ax
    inc ebx
    jmp .li
.lid:
    mov eax, [r12 + DS_FLEN]
    xor ecx, ecx
.ls:
    lea edx, [rax + rcx]
    mov edx, [r14 + rdx * 4]
    mov [r12 + DS_SLPC + rcx * 4], edx
    inc ecx
    cmp ecx, 16
    jl .ls
    mov eax, P_SEED
    mov [r12 + PLC_SEED], eax
    mov eax, P_RSCALE
    mov [r12 + PLC_RSCALE], ax
    mov rdx, P_CTRL
    mov eax, P_LAG
    mov [rdx + DC_PITCHL], eax
    mov [rdx + DC_PITCHL + 4], eax
    mov [rdx + DC_PITCHL + 8], eax
    mov [rdx + DC_PITCHL + 12], eax
    add rsp, 3736
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; silk_PLC_glue_frames(psDec, int16 frame[], length)
silk_PLC_glue_frames:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 24
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    cmp dword [r12 + DS_LOSS], 0
    je .nl
    lea rdi, [r12 + PLC_CENERGY]
    lea rsi, [r12 + PLC_CSHIFT]
    mov rdx, r13
    mov ecx, r14d
    call silk_sum_sqr_shift
    mov dword [r12 + PLC_LAST], 1
    jmp .r
.nl:
    cmp dword [r12 + PLC_LAST], 0
    je .z
    lea rdi, [rsp]                      ; energy
    lea rsi, [rsp + 4]                  ; energy_shift
    mov rdx, r13
    mov ecx, r14d
    call silk_sum_sqr_shift
    mov eax, [rsp + 4]
    mov edx, [r12 + PLC_CSHIFT]
    cmp eax, edx
    jle .g1
    mov ecx, eax
    sub ecx, edx
    sar dword [r12 + PLC_CENERGY], cl
    jmp .g2
.g1:
    jge .g2
    mov ecx, edx
    sub ecx, eax
    sar dword [rsp], cl
.g2:
    mov eax, [rsp]
    cmp eax, [r12 + PLC_CENERGY]
    jle .z
    mov edi, [r12 + PLC_CENERGY]
    call clz32
    lea ecx, [rax - 1]                  ; LZ
    shl dword [r12 + PLC_CENERGY], cl
    mov edx, 24
    sub edx, ecx
    jns .g3
    xor edx, edx
.g3:
    mov ecx, edx
    mov eax, [rsp]
    sar eax, cl
    cmp eax, 1
    jge .g4
    mov eax, 1
.g4:
    mov ecx, eax
    mov eax, [r12 + PLC_CENERGY]
    cdq
    idiv ecx                            ; frac_Q24
    mov edi, eax
    call sqrt_approx
    shl eax, 4                          ; gain_Q16
    mov ebx, eax
    mov eax, 65536
    sub eax, ebx
    cdq
    idiv r14d
    shl eax, 2                          ; slope_Q16
    xor ecx, ecx
.gl:
    cmp ecx, r14d
    jge .z
    movsx rdx, word [r13 + rcx * 2]
    movsxd r8, ebx
    imul rdx, r8
    sar rdx, 16
    mov [r13 + rcx * 2], dx
    add ebx, eax
    cmp ebx, 65536
    jg .z
    inc ecx
    jmp .gl
.z:
    mov dword [r12 + PLC_LAST], 0
.r:
    add rsp, 24
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Fotogramma, frequenza, inizializzazione e interfaccia (decode_frame.c, decoder_set_fs.c,
;  init_decoder.c, dec_API.c)
; =============================================================================
DS_FSAPI    equ silk_decoder_state_fs_API_hz
DS_NFDEC    equ silk_decoder_state_nFramesDecoded
DS_NFPP     equ silk_decoder_state_nFramesPerPacket
DS_LBRR     equ silk_decoder_state_LBRR_flag
DS_LBRRS    equ silk_decoder_state_LBRR_flags
DS_RESAMP   equ silk_decoder_state_resampler_state
DS_SIZE     equ silk_decoder_state_size
SD_STEREO   equ silk_decoder_sStereo
SD_CHAPI    equ silk_decoder_nChannelsAPI
SD_CHINT    equ silk_decoder_nChannelsInternal
SD_PREVMID  equ silk_decoder_prev_decode_only_middle
SD_SIZE     equ silk_decoder_size
; silk_DecControlStruct
DCS_CHAPI   equ 0
DCS_CHINT   equ 4
DCS_APIFS   equ 8
DCS_INTFS   equ 12
DCS_PAYLOAD equ 16
DCS_PITCH   equ 20

global silk_decode_frame, silk_decoder_set_fs, silk_init_decoder
global silk_Get_Decoder_Size, silk_InitDecoder, silk_Decode
extern ec_dec_bit_logp

; silk_decode_frame(psDec, dec, int16 pOut[], int32 *pN, lostFlag, condCoding) -> 0
silk_decode_frame:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1480                       ; sDecCtrl @0 (140), pulses[320] @144
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov ebx, r8d                        ; lostFlag
    mov ebp, r9d                        ; condCoding
    mov eax, [r12 + DS_FLEN]
    mov [rsp + 1424], eax               ; L
    mov dword [rsp + DC_LTPSCALE], 0
    test ebx, ebx
    jz .norm
    cmp ebx, 2
    jne .lost
    mov eax, [r12 + DS_NFDEC]
    cmp dword [r12 + DS_LBRRS + rax * 4], 1
    jne .lost
.norm:
    mov rdi, r12
    mov rsi, r13
    mov edx, [r12 + DS_NFDEC]
    mov ecx, ebx
    mov r8d, ebp
    call silk_decode_indices
    mov rdi, r13
    lea rsi, [rsp + 144]
    movsx edx, byte [r12 + I_TYPE]
    movsx ecx, byte [r12 + I_QOFF]
    mov r8d, [r12 + DS_FLEN]
    call silk_decode_pulses
    mov rdi, r12
    lea rsi, [rsp]
    mov edx, ebp
    call silk_decode_parameters
    mov eax, [r12 + DS_FLEN]
    mov [rsp + 1424], eax
    mov rdi, r12
    lea rsi, [rsp]
    mov rdx, r14
    lea rcx, [rsp + 144]
    call silk_decode_core
    mov rdi, r12
    lea rsi, [rsp]
    mov rdx, r14
    xor ecx, ecx
    call silk_PLC
    mov dword [r12 + DS_LOSS], 0
    movsx eax, byte [r12 + I_TYPE]
    mov [r12 + DS_PREVSIG], eax
    mov dword [r12 + DS_FIRST], 0
    jmp .post
.lost:
    mov rdi, r12
    lea rsi, [rsp]
    mov rdx, r14
    mov ecx, 1
    call silk_PLC
.post:
    mov ecx, [r12 + DS_LTPMEM]
    sub ecx, [r12 + DS_FLEN]            ; mv_len
    mov eax, [r12 + DS_FLEN]
    lea rsi, [r12 + DS_OUTBUF + rax * 2]
    lea rdi, [r12 + DS_OUTBUF]
    mov edx, ecx
    rep movsw
    lea rdi, [r12 + DS_OUTBUF + rdx * 2]
    mov rsi, r14
    mov ecx, [r12 + DS_FLEN]
    rep movsw
    mov rdi, r12
    mov rsi, r14
    mov edx, [rsp + 1424]
    call silk_PLC_glue_frames
    mov rdi, r12
    lea rsi, [rsp]
    mov rdx, r14
    mov ecx, [rsp + 1424]
    call silk_CNG
    mov eax, [r12 + DS_NBSUBFR]
    mov eax, [rsp + DC_PITCHL + rax * 4 - 4]
    mov [r12 + DS_LAGPREV], eax
    mov eax, [rsp + 1424]
    mov [r15], eax
    xor eax, eax
    add rsp, 1480
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; silk_decoder_set_fs(psDec, fs_kHz, fs_API_Hz) -> errore
silk_decoder_set_fs:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    xor r15d, r15d                      ; ret
    imul eax, r13d, 5
    mov [r12 + DS_SUBFR], eax
    imul eax, [r12 + DS_NBSUBFR]
    mov ebx, eax                        ; frame_length
    cmp r13d, [r12 + DS_FSKHZ]
    jne .rs
    cmp r14d, [r12 + DS_FSAPI]
    je .a
.rs:
    lea rdi, [r12 + DS_RESAMP]
    imul esi, r13d, 1000
    mov edx, r14d
    xor ecx, ecx
    call silk_resampler_init
    add r15d, eax
    mov [r12 + DS_FSAPI], r14d
.a:
    cmp r13d, [r12 + DS_FSKHZ]
    jne .b
    cmp ebx, [r12 + DS_FLEN]
    je .r
.b:
    cmp dword [r12 + DS_NBSUBFR], 4
    je .c4
    lea rax, [silk_pitch_contour_10_ms_iCDF]
    cmp r13d, 8
    jne .cs
    lea rax, [silk_pitch_contour_10_ms_NB_iCDF]
    jmp .cs
.c4:
    lea rax, [silk_pitch_contour_iCDF]
    cmp r13d, 8
    jne .cs
    lea rax, [silk_pitch_contour_NB_iCDF]
.cs:
    mov [r12 + DS_CONTOUR], rax
    cmp r13d, [r12 + DS_FSKHZ]
    je .d
    imul eax, r13d, 20
    mov [r12 + DS_LTPMEM], eax
    mov dword [r12 + DS_ORDER], 10
    lea rax, [silk_NLSF_CB_NB_MB]
    cmp r13d, 16
    jne .o
    mov dword [r12 + DS_ORDER], 16
    lea rax, [silk_NLSF_CB_WB]
.o:
    mov [r12 + DS_CB], rax
    lea rax, [silk_uniform8_iCDF]
    cmp r13d, 16
    je .lb
    lea rax, [silk_uniform6_iCDF]
    cmp r13d, 12
    je .lb
    lea rax, [silk_uniform4_iCDF]
.lb:
    mov [r12 + DS_LAGLOW], rax
    mov dword [r12 + DS_FIRST], 1
    mov dword [r12 + DS_LAGPREV], 100
    mov byte [r12 + DS_LASTGI], 10
    mov dword [r12 + DS_PREVSIG], 0
    lea rdi, [r12 + DS_OUTBUF]
    xor eax, eax
    mov ecx, 960
    rep stosb
    lea rdi, [r12 + DS_SLPC]
    mov ecx, 64
    rep stosb
.d:
    mov [r12 + DS_FSKHZ], r13d
    mov [r12 + DS_FLEN], ebx
.r:
    mov eax, r15d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; silk_init_decoder(psDec) -> 0
silk_init_decoder:
    push rbx
    mov rbx, rdi
    xor eax, eax
    mov ecx, DS_SIZE
    rep stosb
    mov dword [rbx + DS_FIRST], 1
    mov dword [rbx + DS_GAIN], 65536
    mov rdi, rbx
    call silk_CNG_Reset
    mov rdi, rbx
    call silk_PLC_Reset
    xor eax, eax
    pop rbx
    ret

; silk_Get_Decoder_Size(int *size) -> 0
silk_Get_Decoder_Size:
    mov dword [rdi], SD_SIZE
    xor eax, eax
    ret

; silk_InitDecoder(state) -> 0
silk_InitDecoder:
    push rbx
    mov rbx, rdi
    call silk_init_decoder
    lea rdi, [rbx + DS_SIZE]
    call silk_init_decoder
    pop rbx
    ret

; silk_Decode(state, control, lostFlag, newPacketFlag, dec, int16 *samplesOut, int32 *nSamplesOut)
%define X_ST        [rbp - 48]
%define X_CTL       [rbp - 56]
%define X_DEC       [rbp - 64]
%define X_OUT       [rbp - 72]
%define X_NOUT      [rbp - 80]
%define X_LOST      [rbp - 84]
%define X_NEW       [rbp - 88]
%define X_MID       [rbp - 92]
%define X_RET       [rbp - 96]
%define X_S2M       [rbp - 100]
%define X_NDEC      [rbp - 104]
%define X_HASSIDE   [rbp - 108]
%define X_PRED      [rbp - 116]     ; MS_pred_Q13[2] (8 byte)
%define X_N         [rbp - 120]
%define X_I         [rbp - 124]
%define X_COND      [rbp - 128]
XD_OUT1     equ 1500                ; samplesOut1_tmp[2][322] int16
XD_OUT2     equ 3500                ; samplesOut2_tmp[960] int16
XD_PULSES   equ 4800                ; pulses[320] (LBRR)
silk_Decode:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 4776
    mov X_ST, rdi
    mov X_CTL, rsi
    mov X_LOST, edx
    mov X_NEW, ecx
    mov X_DEC, r8
    mov X_OUT, r9
    mov rax, [rbp + 16]
    mov X_NOUT, rax
    mov r12, rdi                        ; psDec (silk_decoder)
    mov r13, rsi                        ; decControl
    mov r14, r8                         ; dec
    mov dword X_MID, 0
    mov dword X_RET, 0
    mov qword X_PRED, 0
    ; nuovo pacchetto: azzera i contatori
    cmp dword X_NEW, 0
    je .a
    xor ecx, ecx
.a0:
    cmp ecx, [r13 + DCS_CHINT]
    jge .a
    imul eax, ecx, DS_SIZE
    mov dword [r12 + rax + DS_NFDEC], 0
    inc ecx
    jmp .a0
.a:
    mov eax, [r13 + DCS_CHINT]
    cmp eax, [r12 + SD_CHINT]
    jle .b
    lea rdi, [r12 + DS_SIZE]
    call silk_init_decoder
    add X_RET, eax
.b:
    xor eax, eax
    cmp dword [r13 + DCS_CHINT], 1
    jne .b1
    cmp dword [r12 + SD_CHINT], 2
    jne .b1
    imul ecx, [r12 + DS_FSKHZ], 1000
    cmp [r13 + DCS_INTFS], ecx
    jne .b1
    mov eax, 1
.b1:
    mov X_S2M, eax
    ; durata del pacchetto e frequenza interna
    cmp dword [r12 + DS_NFDEC], 0
    jne .c
    mov dword X_N, 0
.c0:
    mov ecx, X_N
    cmp ecx, [r13 + DCS_CHINT]
    jge .c
    imul ebx, ecx, DS_SIZE
    add rbx, r12                        ; channel_state[n]
    mov eax, [r13 + DCS_PAYLOAD]
    mov ecx, 1
    mov edx, 2
    cmp eax, 0
    je .cs
    cmp eax, 10
    je .cs
    mov edx, 4
    cmp eax, 20
    je .cs
    mov ecx, 2
    cmp eax, 40
    je .cs
    mov ecx, 3
    cmp eax, 60
    je .cs
    mov eax, -203                       ; SILK_DEC_INVALID_FRAME_SIZE
    jmp .ret
.cs:
    mov [rbx + DS_NFPP], ecx
    mov [rbx + DS_NBSUBFR], edx
    mov esi, [r13 + DCS_INTFS]
    sar esi, 10
    inc esi
    cmp esi, 8
    je .c1
    cmp esi, 12
    je .c1
    cmp esi, 16
    je .c1
    mov eax, -200                       ; SILK_DEC_INVALID_SAMPLING_FREQUENCY
    jmp .ret
.c1:
    mov rdi, rbx
    mov edx, [r13 + DCS_APIFS]
    call silk_decoder_set_fs
    add X_RET, eax
    inc dword X_N
    jmp .c0
.c:
    cmp dword [r13 + DCS_CHAPI], 2
    jne .d
    cmp dword [r13 + DCS_CHINT], 2
    jne .d
    cmp dword [r12 + SD_CHAPI], 1
    je .d1
    cmp dword [r12 + SD_CHINT], 1
    jne .d
.d1:
    mov dword [r12 + SD_STEREO + stereo_dec_state_pred_prev_Q13], 0
    mov dword [r12 + SD_STEREO + stereo_dec_state_sSide], 0
    lea rsi, [r12 + DS_RESAMP]
    lea rdi, [r12 + DS_SIZE + DS_RESAMP]
    mov ecx, RS_SIZE
    rep movsb
.d:
    mov eax, [r13 + DCS_CHAPI]
    mov [r12 + SD_CHAPI], eax
    mov eax, [r13 + DCS_CHINT]
    mov [r12 + SD_CHINT], eax
    mov eax, [r13 + DCS_APIFS]
    cmp eax, 48000
    jg .badfs
    cmp eax, 8000
    jge .e
.badfs:
    mov eax, -200
    jmp .ret
.e:
    ; bandierine VAD e LBRR all'inizio del pacchetto
    cmp dword X_LOST, 1
    je .st
    cmp dword [r12 + DS_NFDEC], 0
    jne .st
    mov dword X_N, 0
.e0:
    mov ecx, X_N
    cmp ecx, [r13 + DCS_CHINT]
    jge .e3
    imul ebx, ecx, DS_SIZE
    add rbx, r12
    xor r15d, r15d
.e1:
    cmp r15d, [rbx + DS_NFPP]
    jge .e2
    mov rdi, r14
    mov esi, 1
    call ec_dec_bit_logp
    mov [rbx + DS_VAD + r15 * 4], eax
    inc r15d
    jmp .e1
.e2:
    mov rdi, r14
    mov esi, 1
    call ec_dec_bit_logp
    mov [rbx + DS_LBRR], eax
    inc dword X_N
    jmp .e0
.e3:
    mov dword X_N, 0
.e4:
    mov ecx, X_N
    cmp ecx, [r13 + DCS_CHINT]
    jge .e7
    imul ebx, ecx, DS_SIZE
    add rbx, r12
    mov dword [rbx + DS_LBRRS], 0
    mov dword [rbx + DS_LBRRS + 4], 0
    mov dword [rbx + DS_LBRRS + 8], 0
    cmp dword [rbx + DS_LBRR], 0
    je .e6
    cmp dword [rbx + DS_NFPP], 1
    jne .e5
    mov dword [rbx + DS_LBRRS], 1
    jmp .e6
.e5:
    mov eax, [rbx + DS_NFPP]
    lea rcx, [silk_LBRR_flags_iCDF_ptr]
    mov rsi, [rcx + rax * 8 - 16]
    mov rdi, r14
    mov edx, 8
    call ec_dec_icdf
    inc eax                             ; LBRR_symbol
    xor ecx, ecx
.e5a:
    cmp ecx, [rbx + DS_NFPP]
    jge .e6
    mov edx, eax
    shr edx, cl
    and edx, 1
    mov [rbx + DS_LBRRS + rcx * 4], edx
    inc ecx
    jmp .e5a
.e6:
    inc dword X_N
    jmp .e4
.e7:
    cmp dword X_LOST, 0
    jne .st
    ; si saltano i fotogrammi LBRR (decodificati e scartati)
    mov dword X_I, 0
.l0:
    mov eax, X_I
    cmp eax, [r12 + DS_NFPP]
    jge .st
    mov dword X_N, 0
.l1:
    mov ecx, X_N
    cmp ecx, [r13 + DCS_CHINT]
    jge .l9
    imul ebx, ecx, DS_SIZE
    add rbx, r12
    mov eax, X_I
    cmp dword [rbx + DS_LBRRS + rax * 4], 0
    je .l8
    cmp dword [r13 + DCS_CHINT], 2
    jne .l2
    cmp dword X_N, 0
    jne .l2
    mov rdi, r14
    lea rsi, X_PRED
    call silk_stereo_decode_pred
    mov eax, X_I
    cmp dword [r12 + DS_SIZE + DS_LBRRS + rax * 4], 0
    jne .l2
    mov rdi, r14
    lea rsi, X_MID
    call silk_stereo_decode_mid_only
.l2:
    xor r8d, r8d                        ; CODE_INDEPENDENTLY
    mov eax, X_I
    test eax, eax
    jz .l3
    cmp dword [rbx + DS_LBRRS + rax * 4 - 4], 0
    je .l3
    mov r8d, 2
.l3:
    mov rdi, rbx
    mov rsi, r14
    mov edx, X_I
    mov ecx, 1
    call silk_decode_indices
    mov rdi, r14
    lea rsi, [rbp - XD_PULSES]
    movsx edx, byte [rbx + I_TYPE]
    movsx ecx, byte [rbx + I_QOFF]
    mov r8d, [rbx + DS_FLEN]
    call silk_decode_pulses
.l8:
    inc dword X_N
    jmp .l1
.l9:
    inc dword X_I
    jmp .l0
.st:
    ; predizione stereo
    cmp dword [r13 + DCS_CHINT], 2
    jne .sm
    mov eax, [r12 + DS_NFDEC]
    cmp dword X_LOST, 0
    je .s1
    cmp dword X_LOST, 2
    jne .s4
    cmp dword [r12 + DS_LBRRS + rax * 4], 1
    jne .s4
.s1:
    mov rdi, r14
    lea rsi, X_PRED
    call silk_stereo_decode_pred
    mov eax, [r12 + DS_NFDEC]
    cmp dword X_LOST, 0
    jne .s2
    cmp dword [r12 + DS_SIZE + DS_VAD + rax * 4], 0
    je .s3
    jmp .s2b
.s2:
    cmp dword X_LOST, 2
    jne .s2b
    cmp dword [r12 + DS_SIZE + DS_LBRRS + rax * 4], 0
    je .s3
.s2b:
    mov dword X_MID, 0
    jmp .sm
.s3:
    mov rdi, r14
    lea rsi, X_MID
    call silk_stereo_decode_mid_only
    jmp .sm
.s4:
    movsx eax, word [r12 + SD_STEREO + stereo_dec_state_pred_prev_Q13]
    mov X_PRED, eax
    movsx eax, word [r12 + SD_STEREO + stereo_dec_state_pred_prev_Q13 + 2]
    mov [rbp - 112], eax
.sm:
    ; il lato riparte da zero dopo un tratto di solo centro
    cmp dword [r13 + DCS_CHINT], 2
    jne .hs
    cmp dword X_MID, 0
    jne .hs
    cmp dword [r12 + SD_PREVMID], 1
    jne .hs
    lea rdi, [r12 + DS_SIZE + DS_OUTBUF]
    xor eax, eax
    mov ecx, 960
    rep stosb
    lea rdi, [r12 + DS_SIZE + DS_SLPC]
    mov ecx, 64
    rep stosb
    mov dword [r12 + DS_SIZE + DS_LAGPREV], 100
    mov byte [r12 + DS_SIZE + DS_LASTGI], 10
    mov dword [r12 + DS_SIZE + DS_PREVSIG], 0
    mov dword [r12 + DS_SIZE + DS_FIRST], 1
.hs:
    xor eax, eax
    cmp dword X_LOST, 0
    jne .hs1
    cmp dword X_MID, 0
    sete al
    jmp .hs3
.hs1:
    cmp dword [r12 + SD_PREVMID], 0
    sete al
    jne .hs3
    cmp dword [r13 + DCS_CHINT], 2
    jne .hs3
    cmp dword X_LOST, 2
    jne .hs3
    mov ecx, [r12 + DS_SIZE + DS_NFDEC]
    cmp dword [r12 + DS_SIZE + DS_LBRRS + rcx * 4], 1
    sete al
.hs3:
    mov X_HASSIDE, eax
    ; i canali
    mov dword X_N, 0
.f:
    mov ecx, X_N
    cmp ecx, [r13 + DCS_CHINT]
    jge .fd
    imul ebx, ecx, DS_SIZE
    add rbx, r12
    imul eax, ecx, 644
    lea r15, [rbp - XD_OUT1 + 4]
    add r15, rax                        ; &samplesOut1_tmp[n][2]
    test ecx, ecx
    jz .f1
    cmp dword X_HASSIDE, 0
    jne .f1
    mov rdi, r15
    xor eax, eax
    mov ecx, X_NDEC
    rep stosw
    jmp .f9
.f1:
    mov eax, [r12 + DS_NFDEC]
    sub eax, X_N                        ; FrameIndex
    xor r9d, r9d                        ; CODE_INDEPENDENTLY
    test eax, eax
    jle .f5
    cmp dword X_LOST, 2
    jne .f3
    cmp dword [rbx + DS_LBRRS + rax * 4 - 4], 0
    je .f5
    mov r9d, 2
    jmp .f5
.f3:
    mov r9d, 2
    cmp dword X_N, 0
    jle .f5
    cmp dword [r12 + SD_PREVMID], 0
    je .f5
    mov r9d, 1                          ; CODE_INDEPENDENTLY_NO_LTP_SCALING
.f5:
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    lea rcx, X_NDEC
    mov r8d, X_LOST
    call silk_decode_frame
    add X_RET, eax
.f9:
    inc dword [rbx + DS_NFDEC]
    inc dword X_N
    jmp .f
.fd:
    ; da mid/side a sinistro/destro
    cmp dword [r13 + DCS_CHAPI], 2
    jne .m1
    cmp dword [r13 + DCS_CHINT], 2
    jne .m1
    lea rdi, [r12 + SD_STEREO]
    lea rsi, [rbp - XD_OUT1]
    lea rdx, [rbp - XD_OUT1 + 644]
    lea rcx, X_PRED
    mov r8d, [r12 + DS_FSKHZ]
    mov r9d, X_NDEC
    call silk_stereo_MS_to_LR
    jmp .m2
.m1:
    mov eax, [r12 + SD_STEREO + stereo_dec_state_sMid]
    mov [rbp - XD_OUT1], eax
    mov ecx, X_NDEC
    mov eax, [rbp - XD_OUT1 + rcx * 2]
    mov [r12 + SD_STEREO + stereo_dec_state_sMid], eax
.m2:
    mov eax, X_NDEC
    imul eax, [r13 + DCS_APIFS]
    imul ecx, [r12 + DS_FSKHZ], 1000
    cdq
    idiv ecx
    mov rcx, X_NOUT
    mov [rcx], eax
    mov r15, X_OUT                      ; resample_out_ptr
    cmp dword [r13 + DCS_CHAPI], 2
    jne .r0
    lea r15, [rbp - XD_OUT2]
.r0:
    mov dword X_N, 0
.r1:
    mov eax, [r13 + DCS_CHAPI]
    cmp eax, [r13 + DCS_CHINT]
    jle .r2
    mov eax, [r13 + DCS_CHINT]
.r2:
    cmp X_N, eax
    jge .r5
    mov ecx, X_N
    imul ebx, ecx, DS_SIZE
    lea rdi, [r12 + rbx + DS_RESAMP]
    mov rsi, r15
    imul eax, ecx, 644
    lea rdx, [rbp - XD_OUT1 + 2]
    add rdx, rax                        ; &samplesOut1_tmp[n][1]
    mov ecx, X_NDEC
    call silk_resampler
    add X_RET, eax
    cmp dword [r13 + DCS_CHAPI], 2
    jne .r4
    mov rdx, X_OUT
    mov ecx, X_N
    lea rdx, [rdx + rcx * 2]
    mov rcx, X_NOUT
    mov ecx, [rcx]
    xor eax, eax
.r3:
    cmp eax, ecx
    jge .r4
    mov r8w, [r15 + rax * 2]
    mov [rdx + rax * 4], r8w
    inc eax
    jmp .r3
.r4:
    inc dword X_N
    jmp .r1
.r5:
    cmp dword [r13 + DCS_CHAPI], 2
    jne .pp
    cmp dword [r13 + DCS_CHINT], 1
    jne .pp
    mov rdx, X_OUT
    cmp dword X_S2M, 0
    je .r7
    lea rdi, [r12 + DS_SIZE + DS_RESAMP]
    mov rsi, r15
    lea rdx, [rbp - XD_OUT1 + 2]
    mov ecx, X_NDEC
    call silk_resampler
    add X_RET, eax
    mov rdx, X_OUT
    mov rcx, X_NOUT
    mov ecx, [rcx]
    xor eax, eax
.r6:
    cmp eax, ecx
    jge .pp
    mov r8w, [r15 + rax * 2]
    mov [rdx + rax * 4 + 2], r8w
    inc eax
    jmp .r6
.r7:
    mov rcx, X_NOUT
    mov ecx, [rcx]
    xor eax, eax
.r8:
    cmp eax, ecx
    jge .pp
    mov r8w, [rdx + rax * 4]
    mov [rdx + rax * 4 + 2], r8w
    inc eax
    jmp .r8
.pp:
    xor eax, eax
    cmp dword [r12 + DS_PREVSIG], 2
    jne .pp1
    mov ecx, [r12 + DS_FSKHZ]
    sub ecx, 8
    sar ecx, 2
    lea rdx, [mult_tab]
    mov eax, [r12 + DS_LAGPREV]
    imul eax, [rdx + rcx * 4]
.pp1:
    mov [r13 + DCS_PITCH], eax
    cmp dword X_LOST, 1
    jne .pp3
    xor ecx, ecx
.pp2:
    cmp ecx, [r12 + SD_CHINT]
    jge .done
    imul eax, ecx, DS_SIZE
    mov byte [r12 + rax + DS_LASTGI], 10
    inc ecx
    jmp .pp2
.pp3:
    mov eax, X_MID
    mov [r12 + SD_PREVMID], eax
.done:
    mov eax, X_RET
.ret:
    add rsp, 4776
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

section .rodata
mult_tab:   dd 6, 4, 3
section .text

%ifndef IBRIDO
global celt_decode_lost
; celt_decode_lost(st, pcm, N, LM): fotogramma CELT perso -> silenzio (canali in st+12, perdite in st+48)
celt_decode_lost:
    mov eax, [rdi + 12]
    imul edx, eax
    mov ecx, edx
    mov r8, rdi
    mov rdi, rsi
    xor eax, eax
    rep stosd
    inc dword [r8 + 48]
    ret
%endif
