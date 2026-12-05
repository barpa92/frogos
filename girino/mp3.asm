; =============================================================================
;  Girino - mp3.asm: decodificatore MP3 (MPEG-1, 2 e 2.5 Layer III)
;
;  Traduzione di minimp3 (CC0, github.com/lieff/minimp3, copia in tools/mp3/),
;  percorso senza SIMD: stesse operazioni in virgola mobile nello stesso ordine,
;  quindi gli stessi campioni del riferimento in C (prova: tools/mp3test.py).
;  Tabelle in mp3tab.inc (generate da tools/mp3/mp3gen.py).
;  Le funzioni L3_* e mp3d_* hanno la stessa interfaccia di quelle C (stesse
;  strutture), cosi' si possono sostituire una per una nel riferimento.
;
;  mp3_scan(rdi = file, rsi = byte, rdx = tabella o 0) -> eax = fotogrammi Layer III
;      salta i tag ID3v2, si risincronizza dopo i byte sporchi, toglie il
;      fotogramma Xing/Info e ne legge ritardo e riempimento (tag LAME).
;      Tabella: 16 byte per fotogramma (puntatore, byte). Dopo: mp3_hz, mp3_ch,
;      mp3_spf (campioni per fotogramma), mp3_skip (campioni da scartare
;      all'inizio), mp3_total (campioni per canale da suonare).
;  mp3_reset: il decodificatore riparte da capo (prima di un salto)
;  mp3_frame(rdi = fotogramma, esi = byte, rdx = pcm s16 intrecciato)
;      -> eax = campioni per canale (0 = fotogramma non decodificabile), ecx = canali
; =============================================================================
bits 64
default rel

%include "mp3tab.inc"

; mp3dec_t
DEC_OVL     equ 0               ; float mdct_overlap[2][288]
DEC_QMF     equ 2304            ; float qmf_state[960]
DEC_RESERV  equ 6144
DEC_FFB     equ 6148
DEC_HDR     equ 6152
DEC_RBUF    equ 6156            ; byte reserv_buf[511]
DEC_SIZE    equ 6672
; L3_gr_info_t
GR_SFBTAB   equ 0
GR_P23      equ 8
GR_BIGV     equ 10
GR_SFC      equ 12
GR_GAIN     equ 14
GR_BT       equ 15
GR_MIXED    equ 16
GR_NL       equ 17
GR_NS       equ 18
GR_TS       equ 19
GR_RC       equ 22
GR_SBG      equ 25
GR_PRE      equ 28
GR_SFSCALE  equ 29
GR_C1       equ 30
GR_SCFSI    equ 31
GR_SIZE     equ 32
; mp3dec_scratch_t
SC_BS       equ 0
SC_MAIN     equ 16
SC_GR       equ 2832
SC_GRBUF    equ 2960            ; float grbuf[2][576]
SC_SCF      equ 7568            ; float scf[40]
SC_SYN      equ 7728            ; float syn[33][64]
SC_IST      equ 16176           ; byte ist_pos[2][39]
SC_SIZE     equ 16256
; bs_t
BS_BUF      equ 0
BS_POS      equ 8
BS_LIM      equ 12

section .rodata
align 16
c_neg:      dd 0x80000000, 0x80000000, 0x80000000, 0x80000000
c_half:     dd 0x3F000000   ; 0.5f
c_one:      dd 0x3F800000   ; 1.f
c_4_3:      dd 0x3FAAAAAB   ; (4.f/3)
c_2_9:      dd 0x3E638E39   ; (2.f/9)
c_sqrt2:    dd 0x3FB504F3   ; 1.41421356f
c_9397:     dd 0x3F708FB2   ; 0.93969262f
c_7660:     dd 0x3F441B7D   ; 0.76604444f
c_1736:     dd 0x3E31D0D4   ; 0.17364818f
c_8660:     dd 0x3F5DB3D7   ; 0.86602540f
c_9848:     dd 0x3F7C1C5C   ; 0.98480775f
c_3420:     dd 0x3EAF1D44   ; 0.34202014f
c_6427:     dd 0x3F248DBB   ; 0.64278761f
c_7071:     dd 0x3F3504F3   ; 0.70710677f
c_1989:     dd 0x3E4BAFAF   ; 0.198912367f
c_3826:     dd 0x3EC3EF15   ; 0.382683432f
c_5097:     dd 0x3F0281F7   ; 0.50979561f
c_5411:     dd 0x3F0A8BD4   ; 0.54119611f
c_6013:     dd 0x3F19F1BD   ; 0.60134488f
c_8999:     dd 0x3F6664D7   ; 0.89997619f
c_1306:     dd 0x3FA73D75   ; 1.30656302f
c_2562:     dd 0x402406CF   ; 2.56291556f
c_2048:     dd 0x45000000   ; 2048.f
c_32766h:   dd 0x46FFFD00   ; 32766.5f
c_m32767h:  dd 0xC6FFFF00   ; -32767.5f
; mp3d_synth_pair: coefficienti interi (diventano float come in C)
sp_c1:      dd 29.0, 213.0, 459.0, 2037.0, 5153.0, 6574.0, 37489.0, 75038.0
sp_c2:      dd 104.0, 1567.0, 9727.0, 64019.0, -9975.0, -45.0, 146.0, -5.0

section .bss
alignb 16
mp3_dec:    resb DEC_SIZE
mp3_scr:    resb SC_SIZE
global mp3_hz, mp3_ch, mp3_spf, mp3_skip, mp3_total
mp3_hz:     resd 1
mp3_ch:     resd 1
mp3_spf:    resd 1
mp3_skip:   resd 1
mp3_total:  resq 1
mp3_bsf:    resb 16             ; bs_t del fotogramma

section .text
global mp3_scan, mp3_reset, mp3_frame
global get_bits, hdr_valid, hdr_compare, hdr_bitrate_kbps, hdr_sample_rate_hz, hdr_frame_samples
global hdr_frame_bytes, hdr_padding
global L3_read_side_info, L3_read_scalefactors, L3_ldexp_q2, L3_decode_scalefactors, L3_pow_43
global L3_huffman, L3_midside_stereo, L3_intensity_stereo_band, L3_stereo_top_band, L3_stereo_process
global L3_intensity_stereo, L3_reorder, L3_antialias, L3_dct3_9, L3_imdct36, L3_idct3, L3_imdct12
global L3_imdct_short, L3_change_sign, L3_imdct_gr, L3_save_reservoir, L3_restore_reservoir, L3_decode
global mp3d_DCT_II, mp3d_scale_pcm, mp3d_synth_pair, mp3d_synth, mp3d_synth_granule

; -----------------------------------------------------------------------------
; get_bits(rdi = bs, esi = n) -> eax
get_bits:
    mov eax, [rdi + BS_POS]
    mov ecx, eax
    and ecx, 7                  ; s
    lea r8d, [rsi + rcx]        ; shl
    mov r9, [rdi + BS_BUF]
    mov edx, eax
    shr edx, 3
    add r9, rdx                 ; p
    add eax, esi
    mov [rdi + BS_POS], eax
    cmp eax, [rdi + BS_LIM]
    jg .zero
    movzx eax, byte [r9]
    inc r9
    mov edx, 255
    shr edx, cl
    and eax, edx                ; next
    xor edx, edx                ; cache
.l:
    sub r8d, 8
    jle .e
    mov r10d, eax
    mov ecx, r8d
    shl r10d, cl
    or edx, r10d
    movzx eax, byte [r9]
    inc r9
    jmp .l
.e:
    mov ecx, r8d
    neg ecx
    shr eax, cl
    or eax, edx
    ret
.zero:
    xor eax, eax
    ret

; -----------------------------------------------------------------------------
;  intestazione (rdi = 4 byte)
hdr_valid:
    xor eax, eax
    cmp byte [rdi], 0xFF
    jne .r
    movzx ecx, byte [rdi + 1]
    mov edx, ecx
    and edx, 0xF0
    cmp edx, 0xF0
    je .v1
    mov edx, ecx
    and edx, 0xFE
    cmp edx, 0xE2
    jne .r
.v1:
    test ecx, 6
    jz .r
    movzx ecx, byte [rdi + 2]
    mov edx, ecx
    shr edx, 4
    cmp edx, 15
    je .r
    and ecx, 0x0C
    cmp ecx, 0x0C
    je .r
    inc eax
.r:
    ret

; hdr_compare(rdi = h1, rsi = h2) -> eax
hdr_compare:
    push rdi
    mov rdi, rsi
    call hdr_valid
    pop rdi
    test eax, eax
    jz .r
    xor eax, eax
    movzx ecx, byte [rdi + 1]
    xor cl, [rsi + 1]
    test ecx, 0xFE
    jnz .r
    movzx ecx, byte [rdi + 2]
    xor cl, [rsi + 2]
    test ecx, 0x0C
    jnz .r
    test byte [rdi + 2], 0xF0
    setz cl
    test byte [rsi + 2], 0xF0
    setz dl
    cmp cl, dl
    jne .r
    inc eax
.r:
    ret

hdr_bitrate_kbps:
    movzx ecx, byte [rdi + 1]
    mov eax, ecx
    shr eax, 3
    and eax, 1
    imul eax, 45
    shr ecx, 1
    and ecx, 3
    dec ecx
    imul ecx, 15
    add eax, ecx
    movzx ecx, byte [rdi + 2]
    shr ecx, 4
    add eax, ecx
    lea rcx, [mp3_halfrate]
    movzx eax, byte [rcx + rax]
    add eax, eax
    ret

hdr_sample_rate_hz:
    movzx eax, byte [rdi + 2]
    shr eax, 2
    and eax, 3
    lea rcx, [mp3_g_hz]
    mov eax, [rcx + rax * 4]
    movzx ecx, byte [rdi + 1]
    test ecx, 8
    jnz .a
    shr eax, 1
.a:
    test ecx, 0x10
    jnz .b
    shr eax, 1
.b:
    ret

hdr_frame_samples:
    movzx ecx, byte [rdi + 1]
    mov eax, ecx
    and eax, 6
    cmp eax, 6
    je .l1
    mov eax, 1152
    and ecx, 14
    cmp ecx, 2
    jne .r
    mov eax, 576
.r:
    ret
.l1:
    mov eax, 384
    ret

; hdr_frame_bytes(rdi) -> eax (0 = formato libero)
hdr_frame_bytes:
    push rbx
    call hdr_frame_samples
    mov ebx, eax
    call hdr_bitrate_kbps
    imul ebx, eax
    imul ebx, 125
    call hdr_sample_rate_hz
    mov ecx, eax
    mov eax, ebx
    xor edx, edx
    div ecx
    movzx ecx, byte [rdi + 1]
    and ecx, 6
    cmp ecx, 6
    jne .r
    and eax, ~3
.r:
    pop rbx
    ret

hdr_padding:
    xor eax, eax
    test byte [rdi + 2], 2
    jz .r
    mov eax, 1
    movzx ecx, byte [rdi + 1]
    and ecx, 6
    cmp ecx, 6
    jne .r
    mov eax, 4
.r:
    ret

; -----------------------------------------------------------------------------
; L3_read_side_info(rdi = bs, rsi = gr, rdx = hdr) -> eax = main_data_begin, -1 se sbagliato
L3_read_side_info:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; [rsp] sr_idx, [rsp+4] main_data_begin, [rsp+8] tables
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov ebx, 2
    movzx eax, byte [r14 + 3]
    and eax, 0xC0
    cmp eax, 0xC0
    jne .st
    mov ebx, 1
.st:
    movzx eax, byte [r14 + 2]
    shr eax, 2
    and eax, 3
    movzx ecx, byte [r14 + 1]
    mov edx, ecx
    shr ecx, 3
    and ecx, 1
    shr edx, 4
    and edx, 1
    add ecx, edx
    imul ecx, 3
    add eax, ecx
    jz .s0
    dec eax
.s0:
    mov [rsp], eax
    xor r15d, r15d              ; scfsi
    xor ebp, ebp                ; part_23_sum
    test byte [r14 + 1], 8
    jz .mpeg2
    add ebx, ebx
    mov rdi, r12
    mov esi, 9
    call get_bits
    mov [rsp + 4], eax
    lea esi, [rbx + 7]
    mov rdi, r12
    call get_bits
    mov r15d, eax
    jmp .gr
.mpeg2:
    lea esi, [rbx + 8]
    mov rdi, r12
    call get_bits
    mov ecx, ebx
    shr eax, cl
    mov [rsp + 4], eax
.gr:
    movzx eax, byte [r14 + 3]
    and eax, 0xC0
    cmp eax, 0xC0
    jne .g1
    shl r15d, 4
.g1:
    mov rdi, r12
    mov esi, 12
    call get_bits
    mov [r13 + GR_P23], ax
    add ebp, eax
    mov rdi, r12
    mov esi, 9
    call get_bits
    mov [r13 + GR_BIGV], ax
    cmp eax, 288
    ja .bad
    mov rdi, r12
    mov esi, 8
    call get_bits
    mov [r13 + GR_GAIN], al
    mov esi, 9
    test byte [r14 + 1], 8
    jz .g2
    mov esi, 4
.g2:
    mov rdi, r12
    call get_bits
    mov [r13 + GR_SFC], ax
    mov eax, [rsp]
    imul eax, 23
    lea rcx, [mp3_scf_long]
    add rax, rcx
    mov [r13 + GR_SFBTAB], rax
    mov byte [r13 + GR_NL], 22
    mov byte [r13 + GR_NS], 0
    mov rdi, r12
    mov esi, 1
    call get_bits
    test eax, eax
    jz .nows
    mov rdi, r12
    mov esi, 2
    call get_bits
    mov [r13 + GR_BT], al
    test eax, eax
    jz .bad
    mov rdi, r12
    mov esi, 1
    call get_bits
    mov [r13 + GR_MIXED], al
    mov byte [r13 + GR_RC], 7
    mov byte [r13 + GR_RC + 1], 255
    cmp byte [r13 + GR_BT], 2
    jne .nshort
    and r15d, 0x0F0F
    cmp byte [r13 + GR_MIXED], 0
    jne .mixed
    mov byte [r13 + GR_RC], 8
    mov eax, [rsp]
    imul eax, 40
    lea rcx, [mp3_scf_short]
    add rax, rcx
    mov [r13 + GR_SFBTAB], rax
    mov byte [r13 + GR_NL], 0
    mov byte [r13 + GR_NS], 39
    jmp .nshort
.mixed:
    mov eax, [rsp]
    imul eax, 40
    lea rcx, [mp3_scf_mixed]
    add rax, rcx
    mov [r13 + GR_SFBTAB], rax
    mov byte [r13 + GR_NL], 6
    test byte [r14 + 1], 8
    jz .mx
    mov byte [r13 + GR_NL], 8
.mx:
    mov byte [r13 + GR_NS], 30
.nshort:
    mov rdi, r12
    mov esi, 10
    call get_bits
    shl eax, 5
    mov [rsp + 8], eax
    mov rdi, r12
    mov esi, 3
    call get_bits
    mov [r13 + GR_SBG], al
    mov rdi, r12
    mov esi, 3
    call get_bits
    mov [r13 + GR_SBG + 1], al
    mov rdi, r12
    mov esi, 3
    call get_bits
    mov [r13 + GR_SBG + 2], al
    jmp .tabs
.nows:
    mov byte [r13 + GR_BT], 0
    mov byte [r13 + GR_MIXED], 0
    mov rdi, r12
    mov esi, 15
    call get_bits
    mov [rsp + 8], eax
    mov rdi, r12
    mov esi, 4
    call get_bits
    mov [r13 + GR_RC], al
    mov rdi, r12
    mov esi, 3
    call get_bits
    mov [r13 + GR_RC + 1], al
    mov byte [r13 + GR_RC + 2], 255
.tabs:
    mov eax, [rsp + 8]
    mov ecx, eax
    shr ecx, 10
    mov [r13 + GR_TS], cl
    mov ecx, eax
    shr ecx, 5
    and ecx, 31
    mov [r13 + GR_TS + 1], cl
    and eax, 31
    mov [r13 + GR_TS + 2], al
    test byte [r14 + 1], 8
    jz .pf2
    mov rdi, r12
    mov esi, 1
    call get_bits
    mov [r13 + GR_PRE], al
    jmp .pf
.pf2:
    xor eax, eax
    cmp word [r13 + GR_SFC], 500
    setae al
    mov [r13 + GR_PRE], al
.pf:
    mov rdi, r12
    mov esi, 1
    call get_bits
    mov [r13 + GR_SFSCALE], al
    mov rdi, r12
    mov esi, 1
    call get_bits
    mov [r13 + GR_C1], al
    mov eax, r15d
    shr eax, 12
    and eax, 15
    mov [r13 + GR_SCFSI], al
    shl r15d, 4
    add r13, GR_SIZE
    dec ebx
    jnz .gr
    mov eax, ebp
    add eax, [r12 + BS_POS]
    mov ecx, [rsp + 4]
    shl ecx, 3
    add ecx, [r12 + BS_LIM]
    cmp eax, ecx
    jg .bad
    mov eax, [rsp + 4]
    jmp .out
.bad:
    mov eax, -1
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; -----------------------------------------------------------------------------
; L3_read_scalefactors(rdi = scf, rsi = ist_pos, rdx = scf_size, rcx = scf_count, r8 = bs, r9d = scfsi)
L3_read_scalefactors:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; [rsp] i, [rsp+4] cnt, [rsp+8] bits, [rsp+12] max_scf, [rsp+16] k
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov rbp, r8
    mov ebx, r9d
    mov dword [rsp], 0
.l:
    mov eax, [rsp]
    cmp eax, 4
    jae .e
    movzx ecx, byte [r15 + rax]
    test ecx, ecx
    jz .e
    mov [rsp + 4], ecx
    test ebx, 8
    jz .read
    xor edx, edx                ; memcpy(scf, ist_pos, cnt)
.cp:
    mov al, [r13 + rdx]
    mov [r12 + rdx], al
    inc edx
    cmp edx, ecx
    jb .cp
    jmp .next
.read:
    movzx edx, byte [r14 + rax]
    test edx, edx
    jnz .rb
    xor edx, edx
.z:
    mov byte [r12 + rdx], 0
    mov byte [r13 + rdx], 0
    inc edx
    cmp edx, ecx
    jb .z
    jmp .next
.rb:
    mov [rsp + 8], edx
    mov eax, -1
    test ebx, ebx
    jns .mx
    mov eax, 1
    mov ecx, edx
    shl eax, cl
    dec eax
.mx:
    mov [rsp + 12], eax
    mov dword [rsp + 16], 0
.k:
    mov rdi, rbp
    mov esi, [rsp + 8]
    call get_bits
    mov ecx, [rsp + 16]
    mov [r12 + rcx], al
    cmp eax, [rsp + 12]
    jne .ki
    mov al, 0xFF
.ki:
    mov [r13 + rcx], al
    inc ecx
    mov [rsp + 16], ecx
    cmp ecx, [rsp + 4]
    jb .k
.next:
    mov eax, [rsp + 4]
    add r12, rax
    add r13, rax
    inc dword [rsp]
    add ebx, ebx
    jmp .l
.e:
    mov byte [r12], 0
    mov byte [r12 + 1], 0
    mov byte [r12 + 2], 0
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; L3_ldexp_q2(xmm0 = y, edi = exp_q2) -> xmm0   (tocca rax, rcx, rdx, edi, xmm1, xmm2)
L3_ldexp_q2:
.l:
    mov eax, edi
    cmp eax, 120
    jle .m
    mov eax, 120
.m:
    mov ecx, eax
    and ecx, 3
    lea rdx, [mp3_expfrac]
    movss xmm1, [rdx + rcx * 4]
    mov ecx, eax
    sar ecx, 2
    mov edx, 1 << 30
    sar edx, cl
    cvtsi2ss xmm2, edx
    mulss xmm1, xmm2
    mulss xmm0, xmm1
    sub edi, eax
    jg .l
    ret

; L3_decode_scalefactors(rdi = hdr, rsi = ist_pos, rdx = bs, rcx = gr, r8 = scf (float), r9d = ch)
L3_decode_scalefactors:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 88                 ; [rsp] scf_size[4], [rsp+8] iscf[40], [rsp+48] partizioni,
                                ; [rsp+56] scfsi, [rsp+60] scf_shift, [rsp+64] gain
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov rbp, r8
    mov ebx, r9d
    xor eax, eax
    cmp byte [r15 + GR_NS], 0
    setne al
    xor ecx, ecx
    cmp byte [r15 + GR_NL], 0
    sete cl
    add eax, ecx
    imul eax, 28
    lea rcx, [mp3_scf_partitions]
    add rax, rcx
    mov [rsp + 48], rax
    movzx eax, byte [r15 + GR_SFSCALE]
    inc eax
    mov [rsp + 60], eax
    movzx eax, byte [r15 + GR_SCFSI]
    mov [rsp + 56], eax
    test byte [r12 + 1], 8
    jz .m2
    movzx eax, word [r15 + GR_SFC]
    and eax, 15
    lea rcx, [mp3_scfc_decode]
    movzx eax, byte [rcx + rax]
    mov ecx, eax
    shr ecx, 2
    mov [rsp], cl
    mov [rsp + 1], cl
    and eax, 3
    mov [rsp + 2], al
    mov [rsp + 3], al
    jmp .rd
.m2:
    xor r8d, r8d                ; ist
    test byte [r12 + 3], 0x10
    jz .i0
    test ebx, ebx
    jz .i0
    mov r8d, 1
.i0:
    movzx r9d, word [r15 + GR_SFC]
    mov ecx, r8d
    shr r9d, cl                 ; sfc
    imul r8d, 12                ; k
    lea r10, [mp3_mod]
.kl:
    test r9d, r9d
    js .kd
    mov r11d, 1                 ; modprod
    mov esi, 3
.il:
    mov eax, r9d
    xor edx, edx
    div r11d
    lea ecx, [r8 + rsi]
    movzx ecx, byte [r10 + rcx]
    xor edx, edx
    div ecx
    mov [rsp + rsi], dl
    imul r11d, ecx
    dec esi
    jns .il
    sub r9d, r11d
    add r8d, 4
    jmp .kl
.kd:
    add [rsp + 48], r8
    mov dword [rsp + 56], -16
.rd:
    lea rdi, [rsp + 8]
    mov rsi, r13
    lea rdx, [rsp]
    mov rcx, [rsp + 48]
    mov r8, r14
    mov r9d, [rsp + 56]
    call L3_read_scalefactors
    movzx r9d, byte [r15 + GR_NS]
    test r9d, r9d
    jz .pre
    mov ecx, 3
    sub ecx, [rsp + 60]         ; sh
    movzx r8d, byte [r15 + GR_NL]
    lea r8, [rsp + 8 + r8]
    movzx eax, byte [r15 + GR_SBG]
    shl eax, cl
    movzx edx, byte [r15 + GR_SBG + 1]
    shl edx, cl
    movzx r10d, byte [r15 + GR_SBG + 2]
    shl r10d, cl
    xor esi, esi
.sb:
    add [r8 + rsi], al
    add [r8 + rsi + 1], dl
    add [r8 + rsi + 2], r10b
    add esi, 3
    cmp esi, r9d
    jb .sb
    jmp .gain
.pre:
    cmp byte [r15 + GR_PRE], 0
    je .gain
    lea rcx, [mp3_preamp]
    xor esi, esi
.pa:
    mov al, [rcx + rsi]
    add [rsp + 8 + 11 + rsi], al
    inc esi
    cmp esi, 10
    jb .pa
.gain:
    movzx eax, byte [r15 + GR_GAIN]
    sub eax, 214
    movzx ecx, byte [r12 + 3]
    and ecx, 0xE0
    cmp ecx, 0x60
    jne .g
    sub eax, 2
.g:
    mov edi, 44
    sub edi, eax
    movss xmm0, [c_2048]
    call L3_ldexp_q2
    movss [rsp + 64], xmm0
    movzx ebx, byte [r15 + GR_NL]
    movzx eax, byte [r15 + GR_NS]
    add ebx, eax
    xor r13d, r13d
.sl:
    cmp r13d, ebx
    jge .done
    movzx edi, byte [rsp + 8 + r13]
    mov ecx, [rsp + 60]
    shl edi, cl
    movss xmm0, [rsp + 64]
    call L3_ldexp_q2
    movss [rbp + r13 * 4], xmm0
    inc r13d
    jmp .sl
.done:
    add rsp, 88
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; L3_pow_43(edi = x) -> xmm0   (tocca rax, rcx, rdi, r8, xmm1, xmm2)
L3_pow_43:
    cmp edi, 129
    jge .big
    lea rax, [mp3_pow43]
    movss xmm0, [rax + 64 + rdi * 4]
    ret
.big:
    mov r8d, 256
    cmp edi, 1024
    jge .m
    mov r8d, 16
    shl edi, 3
.m:
    lea eax, [rdi + rdi]
    and eax, 64                 ; sign
    mov ecx, edi
    and ecx, 63
    sub ecx, eax
    cvtsi2ss xmm1, ecx
    mov ecx, edi
    and ecx, ~63
    add ecx, eax
    cvtsi2ss xmm2, ecx
    divss xmm1, xmm2            ; frac
    movss xmm2, [c_2_9]
    mulss xmm2, xmm1
    addss xmm2, [c_4_3]
    mulss xmm2, xmm1
    addss xmm2, [c_one]
    add edi, eax
    sar edi, 6
    lea rax, [mp3_pow43]
    movss xmm0, [rax + 64 + rdi * 4]
    mulss xmm0, xmm2
    cvtsi2ss xmm1, r8d
    mulss xmm0, xmm1
    ret

; -----------------------------------------------------------------------------
; L3_huffman(rdi = dst, rsi = bs, rdx = gr, rcx = scf, r8d = layer3gr_limit)
;   ebx = cache, ebp = sh, r13 = prossimo byte, r12 = dst, r15 = scf, r11 = sfb, r9 = codebook
%macro CHECK_BITS 0
%%l:
    test ebp, ebp
    js %%d
    movzx eax, byte [r13]
    inc r13
    mov ecx, ebp
    shl eax, cl
    or ebx, eax
    sub ebp, 8
    jmp %%l
%%d:
%endmacro

L3_huffman:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56                 ; [rsp] limit, +4 big_val_cnt, +8 ireg, +12 sfb_cnt, +16 linbits,
                                ; +20 pairs, +24 np, +32 bs, +40 j
    mov r12, rdi
    mov [rsp + 32], rsi
    mov r14, rdx
    mov r15, rcx
    mov [rsp], r8d
    xorps xmm3, xmm3            ; one
    mov dword [rsp + 8], 0
    movzx eax, word [r14 + GR_BIGV]
    mov [rsp + 4], eax
    mov r11, [r14 + GR_SFBTAB]
    mov eax, [rsi + BS_POS]
    mov ecx, eax
    shr eax, 3
    mov r13, [rsi + BS_BUF]
    add r13, rax
    mov ebx, [r13]
    bswap ebx
    and ecx, 7
    shl ebx, cl
    lea ebp, [rcx - 8]
    add r13, 4
.bv:
    cmp dword [rsp + 4], 0
    jle .c1
    mov eax, [rsp + 8]
    inc dword [rsp + 8]
    movzx ecx, byte [r14 + GR_TS + rax]
    movzx edx, byte [r14 + GR_RC + rax]
    mov [rsp + 12], edx
    lea rdx, [mp3_tabindex]
    movsx rdx, word [rdx + rcx * 2]
    lea r9, [mp3_tabs]
    lea r9, [r9 + rdx * 2]
    lea rdx, [mp3_linbits]
    movzx edx, byte [rdx + rcx]
    mov [rsp + 16], edx
.sfbl:
    movzx eax, byte [r11]
    inc r11
    shr eax, 1
    mov [rsp + 24], eax         ; np
    mov ecx, [rsp + 4]
    cmp ecx, eax
    jle .pm
    mov ecx, eax
.pm:
    mov [rsp + 20], ecx         ; pairs_to_decode
    movss xmm3, [r15]
    add r15, 4
.pair:
    mov eax, ebx
    shr eax, 27
    movsx eax, word [r9 + rax * 2]  ; leaf
    mov ecx, 5                  ; w
.lw:
    test eax, eax
    jns .lf
    shl ebx, cl
    add ebp, ecx
    mov ecx, eax
    and ecx, 7
    mov edx, ebx
    mov r8d, ecx
    neg cl
    add cl, 32
    shr edx, cl
    mov ecx, r8d
    sar eax, 3
    sub edx, eax
    movsx eax, word [r9 + rdx * 2]
    jmp .lw
.lf:
    mov ecx, eax
    shr ecx, 8
    shl ebx, cl
    add ebp, ecx
    mov r10d, eax
    mov dword [rsp + 40], 2
.j:
    mov eax, r10d
    and eax, 15                 ; lsb
    cmp dword [rsp + 16], 0
    je .nolin
    cmp eax, 15
    jne .nolin
    mov ecx, [rsp + 16]
    mov edx, ebx
    neg cl
    add cl, 32
    shr edx, cl
    add eax, edx
    mov ecx, [rsp + 16]
    shl ebx, cl
    add ebp, ecx
    mov edi, eax
    CHECK_BITS
    call L3_pow_43
    movss xmm1, xmm3
    mulss xmm1, xmm0
    test ebx, ebx
    jns .pos
    xorps xmm1, [c_neg]
.pos:
    movss [r12], xmm1
    mov eax, 1
    jmp .fl
.nolin:
    mov edx, ebx
    shr edx, 31
    shl edx, 4
    lea ecx, [rax + 16]
    sub ecx, edx
    lea rdx, [mp3_pow43]
    movss xmm1, [rdx + rcx * 4]
    mulss xmm1, xmm3
    movss [r12], xmm1
.fl:
    test eax, eax
    jz .nf
    shl ebx, 1
    inc ebp
.nf:
    add r12, 4
    shr r10d, 4
    dec dword [rsp + 40]
    jnz .j
    CHECK_BITS
    dec dword [rsp + 20]
    jnz .pair
    mov eax, [rsp + 24]
    sub [rsp + 4], eax
    cmp dword [rsp + 4], 0
    jle .bv
    dec dword [rsp + 12]
    js .bv
    jmp .sfbl

.c1:
    mov eax, 1
    sub eax, [rsp + 4]
    mov [rsp + 24], eax         ; np
    lea r9, [mp3_tab32]
    cmp byte [r14 + GR_C1], 0
    je .c1l
    lea r9, [mp3_tab33]
.c1l:
    mov eax, ebx
    shr eax, 28
    movzx eax, byte [r9 + rax]
    test eax, 8
    jnz .c1f
    mov edx, ebx
    shl edx, 4
    mov ecx, eax
    and ecx, 3
    neg cl
    add cl, 32
    shr edx, cl
    mov ecx, eax
    shr ecx, 3
    add ecx, edx
    movzx eax, byte [r9 + rcx]
.c1f:
    mov ecx, eax
    and ecx, 7
    shl ebx, cl
    add ebp, ecx
    mov rsi, [rsp + 32]
    mov rdx, r13
    sub rdx, [rsi + BS_BUF]
    shl edx, 3
    sub edx, 24
    add edx, ebp
    cmp edx, [rsp]
    jg .end
    dec dword [rsp + 24]
    jnz .r1
    movzx edx, byte [r11]
    inc r11
    shr edx, 1
    mov [rsp + 24], edx
    test edx, edx
    jz .end
    movss xmm3, [r15]
    add r15, 4
.r1:
%macro DEQ 2                    ; bit della foglia, posizione
    test eax, %1
    jz %%n
    movss xmm0, xmm3
    test ebx, ebx
    jns %%p
    xorps xmm0, [c_neg]
%%p:
    movss [r12 + %2], xmm0
    shl ebx, 1
    inc ebp
%%n:
%endmacro
    DEQ 128, 0
    DEQ 64, 4
    dec dword [rsp + 24]
    jnz .r2
    movzx edx, byte [r11]
    inc r11
    shr edx, 1
    mov [rsp + 24], edx
    test edx, edx
    jz .end
    movss xmm3, [r15]
    add r15, 4
.r2:
    DEQ 32, 8
    DEQ 16, 12
    CHECK_BITS
    add r12, 16
    jmp .c1l
.end:
    mov rsi, [rsp + 32]
    mov eax, [rsp]
    mov [rsi + BS_POS], eax
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; -----------------------------------------------------------------------------
;  stereo
; L3_midside_stereo(rdi = left, esi = n)
L3_midside_stereo:
    xor ecx, ecx
.l:
    cmp ecx, esi
    jge .r
    movss xmm0, [rdi + rcx * 4]
    movss xmm1, [rdi + rcx * 4 + 2304]
    movss xmm2, xmm0
    addss xmm2, xmm1
    subss xmm0, xmm1
    movss [rdi + rcx * 4], xmm2
    movss [rdi + rcx * 4 + 2304], xmm0
    inc ecx
    jmp .l
.r:
    ret

; L3_intensity_stereo_band(rdi = left, esi = n, xmm0 = kl, xmm1 = kr)
L3_intensity_stereo_band:
    xor ecx, ecx
.l:
    cmp ecx, esi
    jge .r
    movss xmm2, [rdi + rcx * 4]
    movss xmm3, xmm2
    mulss xmm3, xmm1
    movss [rdi + rcx * 4 + 2304], xmm3
    mulss xmm2, xmm0
    movss [rdi + rcx * 4], xmm2
    inc ecx
    jmp .l
.r:
    ret

; L3_stereo_top_band(rdi = right, rsi = sfb, edx = nbands, rcx = max_band[3])
L3_stereo_top_band:
    mov dword [rcx], -1
    mov dword [rcx + 4], -1
    mov dword [rcx + 8], -1
    xor r8d, r8d                ; i
    xorps xmm1, xmm1
.i:
    cmp r8d, edx
    jge .r
    movzx r9d, byte [rsi + r8]
    xor r10d, r10d              ; k
.k:
    cmp r10d, r9d
    jge .nx
    ucomiss xmm1, [rdi + r10 * 4]
    jne .found
    jp .found
    ucomiss xmm1, [rdi + r10 * 4 + 4]
    jne .found
    jp .found
    add r10d, 2
    jmp .k
.found:
    mov eax, r8d
    push rdx
    xor edx, edx
    mov r10d, 3
    div r10d
    mov [rcx + rdx * 4], r8d
    pop rdx
.nx:
    lea rdi, [rdi + r9 * 4]
    inc r8d
    jmp .i
.r:
    ret

; L3_stereo_process(rdi = left, rsi = ist_pos, rdx = sfb, rcx = hdr, r8 = max_band, r9d = mpeg2_sh)
L3_stereo_process:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; [rsp] max_pos, [rsp+4] mpeg2_sh, [rsp+8] kl, [rsp+12] kr
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov rbp, r8
    mov [rsp + 4], r9d
    mov dword [rsp], 64
    test byte [r15 + 1], 8
    jz .mp
    mov dword [rsp], 7
.mp:
    xor ebx, ebx                ; i
.l:
    movzx eax, byte [r14 + rbx]
    test eax, eax
    jz .done
    mov eax, ebx
    xor edx, edx
    mov ecx, 3
    div ecx
    cmp ebx, [rbp + rdx * 4]
    jle .ms
    movzx eax, byte [r13 + rbx] ; ipos
    cmp eax, [rsp]
    jae .ms
    test byte [r15 + 1], 8
    jz .m2
    lea rcx, [mp3_pan]
    movss xmm0, [rcx + rax * 8]
    movss xmm1, [rcx + rax * 8 + 4]
    jmp .ks
.m2:
    mov [rsp + 16], eax
    lea edi, [rax + 1]
    shr edi, 1
    mov ecx, [rsp + 4]
    shl edi, cl
    movss xmm0, [c_one]
    call L3_ldexp_q2            ; kr
    movaps xmm1, xmm0
    movss xmm0, [c_one]         ; kl
    test dword [rsp + 16], 1
    jz .ks
    movaps xmm0, xmm1
    movss xmm1, [c_one]
.ks:
    test byte [r15 + 3], 0x20
    jz .s1
    mulss xmm0, [c_sqrt2]
    mulss xmm1, [c_sqrt2]
.s1:
    mov rdi, r12
    movzx esi, byte [r14 + rbx]
    call L3_intensity_stereo_band
    jmp .nx
.ms:
    test byte [r15 + 3], 0x20
    jz .nx
    mov rdi, r12
    movzx esi, byte [r14 + rbx]
    call L3_midside_stereo
.nx:
    movzx eax, byte [r14 + rbx]
    lea r12, [r12 + rax * 4]
    inc ebx
    jmp .l
.done:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; L3_intensity_stereo(rdi = left, rsi = ist_pos, rdx = gr, rcx = hdr)
L3_intensity_stereo:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16                 ; max_band[3]
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    movzx ebx, byte [r14 + GR_NL]
    movzx eax, byte [r14 + GR_NS]
    add ebx, eax                ; n_sfb
    lea rdi, [r12 + 2304]
    mov rsi, [r14 + GR_SFBTAB]
    mov edx, ebx
    mov rcx, rsp
    call L3_stereo_top_band
    cmp byte [r14 + GR_NL], 0
    je .nl
    mov eax, [rsp]
    cmp eax, [rsp + 4]
    jge .a
    mov eax, [rsp + 4]
.a:
    cmp eax, [rsp + 8]
    jge .b
    mov eax, [rsp + 8]
.b:
    mov [rsp], eax
    mov [rsp + 4], eax
    mov [rsp + 8], eax
.nl:
    mov r8d, 1                  ; max_blocks
    cmp byte [r14 + GR_NS], 0
    je .mb
    mov r8d, 3
.mb:
    xor r9d, r9d                ; default_pos
    test byte [r15 + 1], 8
    jz .dp
    mov r9d, 3
.dp:
    xor ecx, ecx                ; i
.il:
    cmp ecx, r8d
    jge .ip
    mov eax, ebx
    sub eax, r8d
    add eax, ecx                ; itop
    mov edx, eax
    sub edx, r8d                ; prev
    cmp [rsp + rcx * 4], edx
    jl .pv
    mov [r13 + rax], r9b
    jmp .in
.pv:
    movzx r10d, byte [r13 + rdx]
    mov [r13 + rax], r10b
.in:
    inc ecx
    jmp .il
.ip:
    mov rdi, r12
    mov rsi, r13
    mov rdx, [r14 + GR_SFBTAB]
    mov rcx, r15
    mov r8, rsp
    movzx r9d, word [r14 + GR_SIZE + GR_SFC]
    and r9d, 1
    call L3_stereo_process
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; L3_reorder(rdi = grbuf, rsi = scratch, rdx = sfb)
L3_reorder:
    mov r8, rdi                 ; src
    mov r9, rsi                 ; dst
.l:
    movzx ecx, byte [rdx]
    test ecx, ecx
    jz .cp
    xor eax, eax
.i:
    movss xmm0, [r8]
    movss [r9], xmm0
    movss xmm0, [r8 + rcx * 4]
    movss [r9 + 4], xmm0
    movss xmm0, [r8 + rcx * 8]
    movss [r9 + 8], xmm0
    add r9, 12
    add r8, 4
    inc eax
    cmp eax, ecx
    jb .i
    lea r8, [r8 + rcx * 8]
    add rdx, 3
    jmp .l
.cp:
    sub r9, rsi
    mov rcx, r9
    shr rcx, 2
    rep movsd                   ; memcpy(grbuf, scratch, ...)
    ret

; L3_antialias(rdi = grbuf, esi = nbands)
L3_antialias:
    lea rdx, [mp3_aa]
.b:
    test esi, esi
    jle .r
    xor ecx, ecx
.i:
    movss xmm0, [rdi + 72 + rcx * 4]    ; u = grbuf[18 + i]
    mov eax, 17
    sub eax, ecx
    movss xmm1, [rdi + rax * 4]         ; d = grbuf[17 - i]
    movss xmm2, xmm0
    mulss xmm2, [rdx + rcx * 4]
    movss xmm3, xmm1
    mulss xmm3, [rdx + 32 + rcx * 4]
    subss xmm2, xmm3
    movss [rdi + 72 + rcx * 4], xmm2
    mulss xmm0, [rdx + 32 + rcx * 4]
    mulss xmm1, [rdx + rcx * 4]
    addss xmm0, xmm1
    movss [rdi + rax * 4], xmm0
    inc ecx
    cmp ecx, 8
    jb .i
    add rdi, 72
    dec esi
    jmp .b
.r:
    ret

; L3_dct3_9(rdi = y)   (xmm0..xmm12)
L3_dct3_9:
    movss xmm0, [rdi]
    movss xmm2, [rdi + 8]
    movss xmm4, [rdi + 16]
    movss xmm6, [rdi + 24]
    movss xmm8, [rdi + 32]
    movss xmm9, xmm6
    mulss xmm9, [c_half]
    addss xmm9, xmm0            ; t0 = s0 + s6*0.5
    subss xmm0, xmm6            ; s0 -= s6
    movss xmm11, xmm4
    addss xmm11, xmm2
    mulss xmm11, [c_9397]       ; t4
    movss xmm10, xmm8
    addss xmm10, xmm2
    mulss xmm10, [c_7660]       ; t2
    movss xmm6, xmm4
    subss xmm6, xmm8
    mulss xmm6, [c_1736]        ; s6
    movss xmm12, xmm8
    subss xmm12, xmm2
    addss xmm4, xmm12           ; s4 += s8 - s2
    movss xmm2, xmm4
    mulss xmm2, [c_half]
    movss xmm12, xmm0
    subss xmm12, xmm2
    movss xmm2, xmm12           ; s2 = s0 - s4*0.5
    movss xmm12, xmm4
    addss xmm12, xmm0
    movss [rdi + 16], xmm12     ; y[4] = s4 + s0
    movss xmm8, xmm9
    subss xmm8, xmm10
    addss xmm8, xmm6            ; s8 = t0 - t2 + s6
    movss xmm0, xmm9
    subss xmm0, xmm11
    addss xmm0, xmm10           ; s0 = t0 - t4 + t2
    movss xmm4, xmm9
    addss xmm4, xmm11
    subss xmm4, xmm6            ; s4 = t0 + t4 - s6
    movss xmm1, [rdi + 4]
    movss xmm3, [rdi + 12]
    movss xmm5, [rdi + 20]
    movss xmm7, [rdi + 28]
    mulss xmm3, [c_8660]
    movss xmm9, xmm5
    addss xmm9, xmm1
    mulss xmm9, [c_9848]        ; t0
    movss xmm11, xmm5
    subss xmm11, xmm7
    mulss xmm11, [c_3420]       ; t4
    movss xmm10, xmm1
    addss xmm10, xmm7
    mulss xmm10, [c_6427]       ; t2
    subss xmm1, xmm5
    subss xmm1, xmm7
    mulss xmm1, [c_8660]        ; s1
    movss xmm5, xmm9
    subss xmm5, xmm3
    subss xmm5, xmm10           ; s5 = t0 - s3 - t2
    movss xmm7, xmm11
    subss xmm7, xmm3
    subss xmm7, xmm9            ; s7 = t4 - s3 - t0
    addss xmm3, xmm11
    subss xmm3, xmm10           ; s3 = t4 + s3 - t2
    movss xmm12, xmm4
    subss xmm12, xmm7
    movss [rdi], xmm12          ; y0 = s4 - s7
    movss xmm12, xmm2
    addss xmm12, xmm1
    movss [rdi + 4], xmm12      ; y1 = s2 + s1
    movss xmm12, xmm0
    subss xmm12, xmm3
    movss [rdi + 8], xmm12      ; y2 = s0 - s3
    movss xmm12, xmm8
    addss xmm12, xmm5
    movss [rdi + 12], xmm12     ; y3 = s8 + s5
    subss xmm8, xmm5
    movss [rdi + 20], xmm8      ; y5 = s8 - s5
    addss xmm0, xmm3
    movss [rdi + 24], xmm0      ; y6 = s0 + s3
    subss xmm2, xmm1
    movss [rdi + 28], xmm2      ; y7 = s2 - s1
    addss xmm4, xmm7
    movss [rdi + 32], xmm4      ; y8 = s4 + s7
    ret

; L3_imdct36(rdi = grbuf, rsi = overlap, rdx = window, ecx = nbands)
L3_imdct36:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 80                 ; co[9] a [rsp], si[9] a [rsp+40]
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    lea rbx, [mp3_twid9]
.j:
    test r15d, r15d
    jle .r
    movss xmm0, [r12]
    xorps xmm0, [c_neg]
    movss [rsp], xmm0           ; co[0] = -grbuf[0]
    movss xmm0, [r12 + 68]
    movss [rsp + 40], xmm0      ; si[0] = grbuf[17]
    xor ecx, ecx
.i:
    lea eax, [rcx * 4]          ; 4*i
    movss xmm0, [r12 + rax * 4 + 4]     ; g[4i+1]
    movss xmm1, [r12 + rax * 4 + 8]     ; g[4i+2]
    movss xmm2, [r12 + rax * 4 + 12]    ; g[4i+3]
    movss xmm3, [r12 + rax * 4 + 16]    ; g[4i+4]
    mov edx, 8
    sub edx, ecx
    sub edx, ecx                ; 8 - 2i
    movss xmm4, xmm0
    subss xmm4, xmm1
    movss [rsp + 40 + rdx * 4], xmm4    ; si[8-2i] = g1 - g2
    addss xmm0, xmm1
    lea eax, [rcx * 2 + 1]
    movss [rsp + rax * 4], xmm0         ; co[1+2i] = g1 + g2
    movss xmm4, xmm3
    subss xmm4, xmm2
    movss [rsp + 40 + rdx * 4 - 4], xmm4    ; si[7-2i] = g4 - g3
    addss xmm2, xmm3
    xorps xmm2, [c_neg]
    movss [rsp + rax * 4 + 4], xmm2     ; co[2+2i] = -(g3 + g4)
    inc ecx
    cmp ecx, 4
    jb .i
    mov rdi, rsp
    call L3_dct3_9
    lea rdi, [rsp + 40]
    call L3_dct3_9
    movss xmm0, [c_neg]
    movss xmm1, [rsp + 44]
    xorps xmm1, xmm0
    movss [rsp + 44], xmm1
    movss xmm1, [rsp + 52]
    xorps xmm1, xmm0
    movss [rsp + 52], xmm1
    movss xmm1, [rsp + 60]
    xorps xmm1, xmm0
    movss [rsp + 60], xmm1
    movss xmm1, [rsp + 68]
    xorps xmm1, xmm0
    movss [rsp + 68], xmm1
    xor ecx, ecx
.k:
    movss xmm0, [r13 + rcx * 4]         ; ovl
    movss xmm1, [rsp + rcx * 4]         ; co[i]
    movss xmm2, [rsp + 40 + rcx * 4]    ; si[i]
    movss xmm3, xmm1
    mulss xmm3, [rbx + 36 + rcx * 4]
    movss xmm4, xmm2
    mulss xmm4, [rbx + rcx * 4]
    addss xmm3, xmm4                    ; sum
    mulss xmm1, [rbx + rcx * 4]
    mulss xmm2, [rbx + 36 + rcx * 4]
    subss xmm1, xmm2
    movss [r13 + rcx * 4], xmm1         ; overlap[i]
    movss xmm4, xmm0
    mulss xmm4, [r14 + rcx * 4]
    movss xmm5, xmm3
    mulss xmm5, [r14 + 36 + rcx * 4]
    subss xmm4, xmm5
    movss [r12 + rcx * 4], xmm4         ; grbuf[i]
    mulss xmm0, [r14 + 36 + rcx * 4]
    mulss xmm3, [r14 + rcx * 4]
    addss xmm0, xmm3
    mov eax, 17
    sub eax, ecx
    movss [r12 + rax * 4], xmm0         ; grbuf[17-i]
    inc ecx
    cmp ecx, 9
    jb .k
    add r12, 72
    add r13, 36
    dec r15d
    jmp .j
.r:
    add rsp, 80
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; L3_idct3(xmm0 = x0, xmm1 = x1, xmm2 = x2, rdi = dst)
L3_idct3:
    mulss xmm1, [c_8660]        ; m1
    movss xmm3, xmm2
    mulss xmm3, [c_half]
    movss xmm4, xmm0
    subss xmm4, xmm3            ; a1
    addss xmm0, xmm2
    movss [rdi + 4], xmm0
    movss xmm0, xmm4
    addss xmm0, xmm1
    movss [rdi], xmm0
    subss xmm4, xmm1
    movss [rdi + 8], xmm4
    ret

; L3_imdct12(rdi = x, rsi = dst, rdx = overlap)
L3_imdct12:
    push rbx
    push r12
    push r13
    sub rsp, 32                 ; co[3] a [rsp], si[3] a [rsp+16]
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    movss xmm0, [rbx]
    xorps xmm0, [c_neg]
    movss xmm1, [rbx + 24]
    addss xmm1, [rbx + 12]      ; x[6] + x[3]
    movss xmm2, [rbx + 48]
    addss xmm2, [rbx + 36]      ; x[12] + x[9]
    mov rdi, rsp
    call L3_idct3
    movss xmm0, [rbx + 60]      ; x[15]
    movss xmm1, [rbx + 48]
    subss xmm1, [rbx + 36]      ; x[12] - x[9]
    movss xmm2, [rbx + 24]
    subss xmm2, [rbx + 12]      ; x[6] - x[3]
    lea rdi, [rsp + 16]
    call L3_idct3
    movss xmm0, [rsp + 20]
    xorps xmm0, [c_neg]
    movss [rsp + 20], xmm0
    lea rax, [mp3_twid3]
    xor ecx, ecx
.i:
    movss xmm0, [r13 + rcx * 4]         ; ovl
    movss xmm1, [rsp + rcx * 4]         ; co
    movss xmm2, [rsp + 16 + rcx * 4]    ; si
    movss xmm3, xmm1
    mulss xmm3, [rax + 12 + rcx * 4]
    movss xmm4, xmm2
    mulss xmm4, [rax + rcx * 4]
    addss xmm3, xmm4                    ; sum
    mulss xmm1, [rax + rcx * 4]
    mulss xmm2, [rax + 12 + rcx * 4]
    subss xmm1, xmm2
    movss [r13 + rcx * 4], xmm1
    mov edx, 2
    sub edx, ecx                ; 2 - i
    movss xmm4, xmm0
    mulss xmm4, [rax + rdx * 4]
    movss xmm5, xmm3
    mulss xmm5, [rax + 12 + rdx * 4]    ; twid3[5 - i]
    subss xmm4, xmm5
    movss [r12 + rcx * 4], xmm4         ; dst[i]
    mulss xmm0, [rax + 12 + rdx * 4]
    mulss xmm3, [rax + rdx * 4]
    addss xmm0, xmm3
    mov edx, 5
    sub edx, ecx
    movss [r12 + rdx * 4], xmm0         ; dst[5 - i]
    inc ecx
    cmp ecx, 3
    jb .i
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

; L3_imdct_short(rdi = grbuf, rsi = overlap, edx = nbands)
L3_imdct_short:
    push rbx
    push r12
    push r13
    sub rsp, 80                 ; tmp[18]
    mov r12, rdi
    mov r13, rsi
    mov ebx, edx
.l:
    test ebx, ebx
    jle .r
    mov rsi, r12
    mov rdi, rsp
    mov ecx, 18
    rep movsd
    mov rsi, r13
    mov rdi, r12
    mov ecx, 6
    rep movsd
    mov rdi, rsp
    lea rsi, [r12 + 24]
    lea rdx, [r13 + 24]
    call L3_imdct12
    lea rdi, [rsp + 4]
    lea rsi, [r12 + 48]
    lea rdx, [r13 + 24]
    call L3_imdct12
    lea rdi, [rsp + 8]
    mov rsi, r13
    lea rdx, [r13 + 24]
    call L3_imdct12
    add r13, 36
    add r12, 72
    dec ebx
    jmp .l
.r:
    add rsp, 80
    pop r13
    pop r12
    pop rbx
    ret

; L3_change_sign(rdi = grbuf)
L3_change_sign:
    movss xmm1, [c_neg]
    add rdi, 72
    mov edx, 16
.b:
    mov ecx, 1
.i:
    movss xmm0, [rdi + rcx * 4]
    xorps xmm0, xmm1
    movss [rdi + rcx * 4], xmm0
    add ecx, 2
    cmp ecx, 18
    jb .i
    add rdi, 144
    dec edx
    jnz .b
    ret

; L3_imdct_gr(rdi = grbuf, rsi = overlap, edx = block_type, ecx = n_long_bands)
L3_imdct_gr:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov ebx, edx
    mov r14d, ecx
    test ecx, ecx
    jz .s
    lea rdx, [mp3_mdct_window]
    call L3_imdct36
    imul eax, r14d, 72
    add r12, rax
    imul eax, r14d, 36
    add r13, rax
.s:
    mov edx, 32
    sub edx, r14d
    mov rdi, r12
    mov rsi, r13
    cmp ebx, 2
    jne .lg
    call L3_imdct_short
    jmp .r
.lg:
    mov ecx, edx
    lea rdx, [mp3_mdct_window]
    cmp ebx, 3
    jne .w
    add rdx, 72
.w:
    call L3_imdct36
.r:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; L3_save_reservoir(rdi = h, rsi = s)
L3_save_reservoir:
    mov eax, [rsi + SC_BS + BS_POS]
    add eax, 7
    shr eax, 3                  ; pos
    mov ecx, [rsi + SC_BS + BS_LIM]
    shr ecx, 3
    sub ecx, eax                ; remains
    cmp ecx, 511
    jle .a
    lea eax, [rax + rcx - 511]
    mov ecx, 511
.a:
    test ecx, ecx
    jle .z
    mov [rdi + DEC_RESERV], ecx
    push rsi
    push rdi
    lea rsi, [rsi + SC_MAIN + rax]
    lea rdi, [rdi + DEC_RBUF]
    rep movsb                   ; memmove: le due zone non si sovrappongono
    pop rdi
    pop rsi
    ret
.z:
    mov [rdi + DEC_RESERV], ecx
    ret

; L3_restore_reservoir(rdi = h, rsi = bs, rdx = s, ecx = main_data_begin) -> eax
L3_restore_reservoir:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov ebx, ecx
    mov r8d, [r13 + BS_LIM]
    sub r8d, [r13 + BS_POS]
    sar r8d, 3                  ; frame_bytes (int / 8)
    mov eax, [r12 + DEC_RESERV]
    mov r9d, eax
    cmp r9d, ebx
    jle .h
    mov r9d, ebx                ; bytes_have = min(reserv, mdb)
.h:
    sub eax, ebx                ; max(0, reserv - mdb)
    jge .o
    xor eax, eax
.o:
    lea rsi, [r12 + DEC_RBUF + rax]
    lea rdi, [r14 + SC_MAIN]
    mov ecx, r9d
    rep movsb
    mov eax, [r13 + BS_POS]
    shr eax, 3
    mov rsi, [r13 + BS_BUF]
    add rsi, rax
    mov ecx, r8d
    rep movsb
    lea rax, [r14 + SC_MAIN]
    mov [r14 + SC_BS + BS_BUF], rax
    mov dword [r14 + SC_BS + BS_POS], 0
    lea eax, [r9 + r8]
    shl eax, 3
    mov [r14 + SC_BS + BS_LIM], eax
    xor eax, eax
    cmp [r12 + DEC_RESERV], ebx
    setge al
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; L3_decode(rdi = h, rsi = s, rdx = gr_info, ecx = nch)
L3_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    xor ebx, ebx                ; ch
.c1:
    cmp ebx, r15d
    jge .st
    mov rbp, rbx
    shl rbp, 5
    add rbp, r14                ; gr_info + ch
    movzx eax, word [rbp + GR_P23]
    add eax, [r13 + SC_BS + BS_POS]
    mov [rsp], eax              ; layer3gr_limit
    lea rdi, [r12 + DEC_HDR]
    imul esi, ebx, 39
    lea rsi, [r13 + SC_IST + rsi]
    lea rdx, [r13 + SC_BS]
    mov rcx, rbp
    lea r8, [r13 + SC_SCF]
    mov r9d, ebx
    call L3_decode_scalefactors
    imul edi, ebx, 2304
    lea rdi, [r13 + SC_GRBUF + rdi]
    lea rsi, [r13 + SC_BS]
    mov rdx, rbp
    lea rcx, [r13 + SC_SCF]
    mov r8d, [rsp]
    call L3_huffman
    inc ebx
    jmp .c1
.st:
    test byte [r12 + DEC_HDR + 3], 0x10
    jz .nis
    lea rdi, [r13 + SC_GRBUF]
    lea rsi, [r13 + SC_IST + 39]
    mov rdx, r14
    lea rcx, [r12 + DEC_HDR]
    call L3_intensity_stereo
    jmp .c2s
.nis:
    movzx eax, byte [r12 + DEC_HDR + 3]
    and eax, 0xE0
    cmp eax, 0x60
    jne .c2s
    lea rdi, [r13 + SC_GRBUF]
    mov esi, 576
    call L3_midside_stereo
.c2s:
    xor ebx, ebx
.c2:
    cmp ebx, r15d
    jge .done
    mov rbp, rbx
    shl rbp, 5
    add rbp, r14
    imul eax, ebx, 2304
    lea r8, [r13 + SC_GRBUF + rax]
    mov [rsp + 8], r8           ; grbuf[ch]
    mov dword [rsp], 31         ; aa_bands
    xor ecx, ecx                ; n_long_bands
    cmp byte [rbp + GR_MIXED], 0
    je .nlb
    mov ecx, 2
    movzx eax, byte [r12 + DEC_HDR + 2]   ; HDR_GET_MY_SAMPLE_RATE == 2 ?
    shr eax, 2
    and eax, 3
    movzx edx, byte [r12 + DEC_HDR + 1]
    mov esi, edx
    shr edx, 3
    and edx, 1
    shr esi, 4
    and esi, 1
    add edx, esi
    imul edx, 3
    add eax, edx
    cmp eax, 2
    jne .nlb
    mov ecx, 4
.nlb:
    mov [rsp + 4], ecx
    cmp byte [rbp + GR_NS], 0
    je .aa
    lea eax, [rcx - 1]
    mov [rsp], eax
    imul eax, ecx, 72
    add rax, [rsp + 8]
    mov rdi, rax
    lea rsi, [r13 + SC_SYN]
    movzx edx, byte [rbp + GR_NL]
    add rdx, [rbp + GR_SFBTAB]
    call L3_reorder
.aa:
    mov rdi, [rsp + 8]
    mov esi, [rsp]
    call L3_antialias
    mov rdi, [rsp + 8]
    imul esi, ebx, 1152
    lea rsi, [r12 + DEC_OVL + rsi]
    movzx edx, byte [rbp + GR_BT]
    mov ecx, [rsp + 4]
    call L3_imdct_gr
    mov rdi, [rsp + 8]
    call L3_change_sign
    inc ebx
    jmp .c2
.done:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; -----------------------------------------------------------------------------
;  sintesi (banco di filtri polifase)
; mp3d_DCT_II(rdi = grbuf, esi = n)
mp3d_DCT_II:
    push rbx
    push r12
    push r13
    sub rsp, 128                ; t[4][8]
    mov r12, rdi
    mov r13d, esi
    lea rbx, [mp3_sec]
    xor r8d, r8d                ; k
.k:
    cmp r8d, r13d
    jge .r
    lea r9, [r12 + r8 * 4]      ; y
    xor ecx, ecx                ; i
.i:
    imul eax, ecx, 72
    movss xmm0, [r9 + rax]      ; x0 = y[i*18]
    mov edx, 15
    sub edx, ecx
    imul edx, 72
    movss xmm1, [r9 + rdx]      ; x1 = y[(15-i)*18]
    lea edx, [rcx + 16]
    imul edx, 72
    movss xmm2, [r9 + rdx]      ; x2 = y[(16+i)*18]
    mov edx, 31
    sub edx, ecx
    imul edx, 72
    movss xmm3, [r9 + rdx]      ; x3 = y[(31-i)*18]
    lea eax, [rcx + rcx * 2]    ; 3*i
    movss xmm4, xmm0
    addss xmm4, xmm3            ; t0
    movss xmm5, xmm1
    addss xmm5, xmm2            ; t1
    subss xmm1, xmm2
    mulss xmm1, [rbx + rax * 4] ; t2
    subss xmm0, xmm3
    mulss xmm0, [rbx + rax * 4 + 4] ; t3
    movss xmm6, xmm4
    addss xmm6, xmm5
    movss [rsp + rcx * 4], xmm6         ; x[0]
    subss xmm4, xmm5
    mulss xmm4, [rbx + rax * 4 + 8]
    movss [rsp + 32 + rcx * 4], xmm4    ; x[8]
    movss xmm6, xmm0
    addss xmm6, xmm1
    movss [rsp + 64 + rcx * 4], xmm6    ; x[16]
    subss xmm0, xmm1
    mulss xmm0, [rbx + rax * 4 + 8]
    movss [rsp + 96 + rcx * 4], xmm0    ; x[24]
    inc ecx
    cmp ecx, 8
    jb .i
    xor ecx, ecx
.r4:
    mov rax, rcx
    shl rax, 5
    lea rdx, [rsp + rax]        ; x = t[i]
    movss xmm0, [rdx]
    movss xmm1, [rdx + 4]
    movss xmm2, [rdx + 8]
    movss xmm3, [rdx + 12]
    movss xmm4, [rdx + 16]
    movss xmm5, [rdx + 20]
    movss xmm6, [rdx + 24]
    movss xmm7, [rdx + 28]
    movss xmm8, xmm0
    subss xmm8, xmm7            ; xt = x0 - x7
    addss xmm0, xmm7            ; x0 += x7
    movss xmm7, xmm1
    subss xmm7, xmm6            ; x7 = x1 - x6
    addss xmm1, xmm6            ; x1 += x6
    movss xmm6, xmm2
    subss xmm6, xmm5            ; x6 = x2 - x5
    addss xmm2, xmm5            ; x2 += x5
    movss xmm5, xmm3
    subss xmm5, xmm4            ; x5 = x3 - x4
    addss xmm3, xmm4            ; x3 += x4
    movss xmm4, xmm0
    subss xmm4, xmm3            ; x4 = x0 - x3
    addss xmm0, xmm3            ; x0 += x3
    movss xmm3, xmm1
    subss xmm3, xmm2            ; x3 = x1 - x2
    addss xmm1, xmm2            ; x1 += x2
    movss xmm9, xmm0
    addss xmm9, xmm1
    movss [rdx], xmm9           ; x[0] = x0 + x1
    subss xmm0, xmm1
    mulss xmm0, [c_7071]
    movss [rdx + 16], xmm0      ; x[4]
    addss xmm5, xmm6            ; x5 = x5 + x6
    addss xmm6, xmm7
    mulss xmm6, [c_7071]        ; x6 = (x6 + x7)*c
    addss xmm7, xmm8            ; x7 = x7 + xt
    addss xmm3, xmm4
    mulss xmm3, [c_7071]        ; x3 = (x3 + x4)*c
    movss xmm9, xmm7
    mulss xmm9, [c_1989]
    subss xmm5, xmm9            ; x5 -= x7*c
    movss xmm9, xmm5
    mulss xmm9, [c_3826]
    addss xmm7, xmm9            ; x7 += x5*c
    movss xmm9, xmm7
    mulss xmm9, [c_1989]
    subss xmm5, xmm9            ; x5 -= x7*c
    movss xmm0, xmm8
    subss xmm0, xmm6            ; x0 = xt - x6
    addss xmm8, xmm6            ; xt += x6
    movss xmm9, xmm8
    addss xmm9, xmm7
    mulss xmm9, [c_5097]
    movss [rdx + 4], xmm9       ; x[1]
    movss xmm9, xmm4
    addss xmm9, xmm3
    mulss xmm9, [c_5411]
    movss [rdx + 8], xmm9       ; x[2]
    movss xmm9, xmm0
    subss xmm9, xmm5
    mulss xmm9, [c_6013]
    movss [rdx + 12], xmm9      ; x[3]
    addss xmm0, xmm5
    mulss xmm0, [c_8999]
    movss [rdx + 20], xmm0      ; x[5]
    subss xmm4, xmm3
    mulss xmm4, [c_1306]
    movss [rdx + 24], xmm4      ; x[6]
    subss xmm8, xmm7
    mulss xmm8, [c_2562]
    movss [rdx + 28], xmm8      ; x[7]
    inc ecx
    cmp ecx, 4
    jb .r4
    xor ecx, ecx
.o:
    movss xmm0, [rsp + rcx * 4]
    movss [r9], xmm0                    ; y[0] = t0[i]
    movss xmm0, [rsp + 64 + rcx * 4]
    addss xmm0, [rsp + 96 + rcx * 4]
    addss xmm0, [rsp + 100 + rcx * 4]
    movss [r9 + 72], xmm0               ; y[18] = t2[i] + t3[i] + t3[i+1]
    movss xmm0, [rsp + 32 + rcx * 4]
    addss xmm0, [rsp + 36 + rcx * 4]
    movss [r9 + 144], xmm0              ; y[36] = t1[i] + t1[i+1]
    movss xmm0, [rsp + 68 + rcx * 4]
    addss xmm0, [rsp + 96 + rcx * 4]
    addss xmm0, [rsp + 100 + rcx * 4]
    movss [r9 + 216], xmm0              ; y[54] = t2[i+1] + t3[i] + t3[i+1]
    add r9, 288
    inc ecx
    cmp ecx, 7
    jb .o
    movss xmm0, [rsp + 28]
    movss [r9], xmm0
    movss xmm0, [rsp + 92]
    addss xmm0, [rsp + 124]
    movss [r9 + 72], xmm0
    movss xmm0, [rsp + 60]
    movss [r9 + 144], xmm0
    movss xmm0, [rsp + 124]
    movss [r9 + 216], xmm0
    inc r8d
    jmp .k
.r:
    add rsp, 128
    pop r13
    pop r12
    pop rbx
    ret

; mp3d_scale_pcm(xmm0) -> eax (int16)
mp3d_scale_pcm:
    ucomiss xmm0, [c_32766h]
    jae .max
    movss xmm1, [c_m32767h]
    ucomiss xmm1, xmm0
    jae .min
    addss xmm0, [c_half]
    cvttss2si eax, xmm0
    movsx eax, ax
    test eax, eax
    jns .r
    dec eax
.r:
    ret
.max:
    mov eax, 32767
    ret
.min:
    mov eax, -32768
    ret

; mp3d_synth_pair(rdi = pcm, esi = nch, rdx = z)
mp3d_synth_pair:
    lea rax, [sp_c1]
    movss xmm0, [rdx + 14*256]
    subss xmm0, [rdx]
    mulss xmm0, [rax]
    movss xmm1, [rdx + 1*256]
    addss xmm1, [rdx + 13*256]
    mulss xmm1, [rax + 4]
    addss xmm0, xmm1
    movss xmm1, [rdx + 12*256]
    subss xmm1, [rdx + 2*256]
    mulss xmm1, [rax + 8]
    addss xmm0, xmm1
    movss xmm1, [rdx + 3*256]
    addss xmm1, [rdx + 11*256]
    mulss xmm1, [rax + 12]
    addss xmm0, xmm1
    movss xmm1, [rdx + 10*256]
    subss xmm1, [rdx + 4*256]
    mulss xmm1, [rax + 16]
    addss xmm0, xmm1
    movss xmm1, [rdx + 5*256]
    addss xmm1, [rdx + 9*256]
    mulss xmm1, [rax + 20]
    addss xmm0, xmm1
    movss xmm1, [rdx + 8*256]
    subss xmm1, [rdx + 6*256]
    mulss xmm1, [rax + 24]
    addss xmm0, xmm1
    movss xmm1, [rdx + 7*256]
    mulss xmm1, [rax + 28]
    addss xmm0, xmm1
    call mp3d_scale_pcm
    mov [rdi], ax
    add rdx, 8
    lea rax, [sp_c2]
    movss xmm0, [rdx + 14*256]
    mulss xmm0, [rax]
    movss xmm1, [rdx + 12*256]
    mulss xmm1, [rax + 4]
    addss xmm0, xmm1
    movss xmm1, [rdx + 10*256]
    mulss xmm1, [rax + 8]
    addss xmm0, xmm1
    movss xmm1, [rdx + 8*256]
    mulss xmm1, [rax + 12]
    addss xmm0, xmm1
    movss xmm1, [rdx + 6*256]
    mulss xmm1, [rax + 16]
    addss xmm0, xmm1
    movss xmm1, [rdx + 4*256]
    mulss xmm1, [rax + 20]
    addss xmm0, xmm1
    movss xmm1, [rdx + 2*256]
    mulss xmm1, [rax + 24]
    addss xmm0, xmm1
    movss xmm1, [rdx]
    mulss xmm1, [rax + 28]
    addss xmm0, xmm1
    call mp3d_scale_pcm
    mov ecx, esi
    shl ecx, 5                  ; 16*nch campioni = 32*nch byte
    mov [rdi + rcx], ax
    ret

; mp3d_synth(rdi = xl, rsi = dstl, edx = nch, rcx = lins)
;   r12 = xl, r13 = xr, r14 = dstl, r15 = dstr, rbx = zlin, ebp = nch
%macro SYN 2                    ; %1 = k, %2 = 0 (S0), 1 (S1), 2 (S2)
    movss xmm8, [r9]
    shufps xmm8, xmm8, 0        ; w0
    movss xmm9, [r9 + 4]
    shufps xmm9, xmm9, 0        ; w1
    add r9, 8
    movups xmm10, [r10 - %1*256]        ; vz = zlin[4i - k*64]
    movups xmm11, [r10 - (15-%1)*256]   ; vy = zlin[4i - (15-k)*64]
    movaps xmm12, xmm10
    mulps xmm12, xmm9
    movaps xmm13, xmm11
    mulps xmm13, xmm8
    addps xmm12, xmm13          ; vz*w1 + vy*w0
%if %2 == 0
    movaps xmm6, xmm12          ; b
%else
    addps xmm6, xmm12
%endif
%if %2 == 2
    movaps xmm12, xmm11
    mulps xmm12, xmm9
    movaps xmm13, xmm10
    mulps xmm13, xmm8
    subps xmm12, xmm13          ; vy*w1 - vz*w0
%else
    movaps xmm12, xmm10
    mulps xmm12, xmm8
    movaps xmm13, xmm11
    mulps xmm13, xmm9
    subps xmm12, xmm13          ; vz*w0 - vy*w1
%endif
%if %2 == 0
    movaps xmm7, xmm12          ; a
%else
    addps xmm7, xmm12
%endif
%endmacro

%macro PUT 3                    ; %1 = registro base dst, %2 = indice campione (registro), %3 = offset nel salvataggio
    mov r8, %2
    movss xmm0, [rsp + %3]
    call mp3d_scale_pcm
    mov [%1 + r8 * 2], ax
%endmacro

mp3d_synth:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56                 ; [rsp] a[4], [rsp+16] b[4], [rsp+32] i
    mov r12, rdi
    mov ebp, edx
    lea eax, [rdx - 1]
    imul eax, 2304
    lea r13, [rdi + rax]        ; xr
    mov r14, rsi
    lea eax, [rdx - 1]
    lea r15, [rsi + rax * 2]    ; dstr
    lea rbx, [rcx + 15*256]     ; zlin
    movss xmm0, [r12 + 16*72]
    movss [rbx + 60*4], xmm0
    movss xmm0, [r13 + 16*72]
    movss [rbx + 61*4], xmm0
    movss xmm0, [r12]
    movss [rbx + 62*4], xmm0
    movss xmm0, [r13]
    movss [rbx + 63*4], xmm0
    movss xmm0, [r12 + 16*72 + 4]
    movss [rbx + 124*4], xmm0
    movss xmm0, [r13 + 16*72 + 4]
    movss [rbx + 125*4], xmm0
    movss xmm0, [r12 + 4]
    movss [rbx + 126*4], xmm0
    movss xmm0, [r13 + 4]
    movss [rbx + 127*4], xmm0
    lea rcx, [rbx - 15*256]     ; lins
    mov [rsp + 40], rcx
    mov rdi, r15
    mov esi, ebp
    lea rdx, [rcx + 61*4]
    call mp3d_synth_pair
    mov eax, ebp
    shl eax, 6                  ; 32*nch campioni
    lea rdi, [r15 + rax]
    mov esi, ebp
    mov rdx, [rsp + 40]
    lea rdx, [rdx + 125*4]
    call mp3d_synth_pair
    mov rdi, r14
    mov esi, ebp
    mov rdx, [rsp + 40]
    lea rdx, [rdx + 60*4]
    call mp3d_synth_pair
    mov eax, ebp
    shl eax, 6
    lea rdi, [r14 + rax]
    mov esi, ebp
    mov rdx, [rsp + 40]
    lea rdx, [rdx + 124*4]
    call mp3d_synth_pair
    lea r9, [mp3_win]           ; w
    mov dword [rsp + 32], 14
.i:
    mov ecx, [rsp + 32]
    mov r10, rcx
    shl r10, 4
    add r10, rbx                ; &zlin[4*i]
    mov eax, 31
    sub eax, ecx
    imul eax, 72                ; 18*(31-i)
    movss xmm0, [r12 + rax]
    movss [r10], xmm0
    movss xmm0, [r13 + rax]
    movss [r10 + 4], xmm0
    movss xmm0, [r12 + rax + 4]
    movss [r10 + 8], xmm0
    movss xmm0, [r13 + rax + 4]
    movss [r10 + 12], xmm0
    lea eax, [rcx + 1]
    imul eax, 72                ; 18*(1+i)
    movss xmm0, [r12 + rax + 4]
    movss [r10 + 256], xmm0     ; zlin[4*(i+16)]
    movss xmm0, [r13 + rax + 4]
    movss [r10 + 260], xmm0
    movss xmm0, [r12 + rax]
    movss [r10 - 256 + 8], xmm0 ; zlin[4*(i-16)+2]
    movss xmm0, [r13 + rax]
    movss [r10 - 256 + 12], xmm0
    SYN 0, 0
    SYN 1, 2
    SYN 2, 1
    SYN 3, 2
    SYN 4, 1
    SYN 5, 2
    SYN 6, 1
    SYN 7, 2
    movups [rsp], xmm7          ; a
    movups [rsp + 16], xmm6     ; b
    push r9
    sub rsp, 8
%define SV 16                   ; spostamento della pila dopo push r9 / sub rsp, 8
    mov ecx, [rsp + SV + 32]
    mov eax, 15
    sub eax, ecx
    imul eax, ebp
    PUT r15, rax, SV + 4        ; dstr[(15-i)*nch] = a[1]
    mov ecx, [rsp + SV + 32]
    lea eax, [rcx + 17]
    imul eax, ebp
    PUT r15, rax, SV + 20       ; dstr[(17+i)*nch] = b[1]
    mov ecx, [rsp + SV + 32]
    mov eax, 15
    sub eax, ecx
    imul eax, ebp
    PUT r14, rax, SV + 0        ; dstl[(15-i)*nch] = a[0]
    mov ecx, [rsp + SV + 32]
    lea eax, [rcx + 17]
    imul eax, ebp
    PUT r14, rax, SV + 16       ; dstl[(17+i)*nch] = b[0]
    mov ecx, [rsp + SV + 32]
    mov eax, 47
    sub eax, ecx
    imul eax, ebp
    PUT r15, rax, SV + 12       ; dstr[(47-i)*nch] = a[3]
    mov ecx, [rsp + SV + 32]
    lea eax, [rcx + 49]
    imul eax, ebp
    PUT r15, rax, SV + 28       ; dstr[(49+i)*nch] = b[3]
    mov ecx, [rsp + SV + 32]
    mov eax, 47
    sub eax, ecx
    imul eax, ebp
    PUT r14, rax, SV + 8        ; dstl[(47-i)*nch] = a[2]
    mov ecx, [rsp + SV + 32]
    lea eax, [rcx + 49]
    imul eax, ebp
    PUT r14, rax, SV + 24       ; dstl[(49+i)*nch] = b[2]
    add rsp, 8
    pop r9
    dec dword [rsp + 32]
    jns .i
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mp3d_synth_granule(rdi = qmf_state, rsi = grbuf, edx = nbands, ecx = nch, r8 = pcm, r9 = lins)
mp3d_synth_granule:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov ebp, edx
    mov ebx, ecx
    mov r14, r8
    mov r15, r9
    mov rdi, r13
    mov esi, ebp
    call mp3d_DCT_II
    cmp ebx, 2
    jne .d1
    lea rdi, [r13 + 2304]
    mov esi, ebp
    call mp3d_DCT_II
.d1:
    mov rsi, r12                ; memcpy(lins, qmf_state, 15*64 float)
    mov rdi, r15
    mov ecx, 960
    rep movsd
    mov ecx, ebp                ; memset(lins + 960, 0, 64*nbands float)
    shl ecx, 6
    xor eax, eax
    rep stosd
    xor ecx, ecx
.s:
    cmp ecx, ebp
    jge .q
    mov [rsp], ecx
    lea rdi, [r13 + rcx * 4]    ; grbuf + i
    mov eax, ecx
    shl eax, 5
    imul eax, ebx               ; 32*nch*i
    lea rsi, [r14 + rax * 2]
    mov edx, ebx
    mov eax, ecx
    shl eax, 8                  ; i*64 float
    lea rcx, [r15 + rax]
    call mp3d_synth
    mov ecx, [rsp]
    add ecx, 2
    jmp .s
.q:
    mov eax, ebp
    shl eax, 8
    lea rsi, [r15 + rax]        ; lins + nbands*64
    cmp ebx, 1
    jne .st
    xor ecx, ecx
.m:
    movss xmm0, [rsi + rcx * 4]
    movss [r12 + rcx * 4], xmm0
    add ecx, 2
    cmp ecx, 960
    jb .m
    jmp .r
.st:
    mov rdi, r12
    mov ecx, 960
    rep movsd
.r:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  livello del fotogramma
; mp3_reset: decodificatore da capo
mp3_reset:
    lea rdi, [mp3_dec]
    mov ecx, DEC_SIZE
    xor eax, eax
    rep stosb
    ret

; mp3_frame(rdi = fotogramma, esi = byte, rdx = pcm) -> eax = campioni per canale, ecx = canali
mp3_frame:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    lea rbx, [mp3_dec]
    lea rbp, [mp3_scr]
    cmp r13d, 4
    jbe .fail
    ; stato del fotogramma precedente valido solo se l'intestazione e' compatibile
    cmp byte [rbx + DEC_HDR], 0xFF
    jne .fresh
    lea rdi, [rbx + DEC_HDR]
    mov rsi, r12
    call hdr_compare
    test eax, eax
    jnz .keep
.fresh:
    call mp3_reset
.keep:
    mov eax, [r12]
    mov [rbx + DEC_HDR], eax
    lea rdi, [rbp + SC_IST]     ; ist_pos a zero
    mov ecx, 78
    xor eax, eax
    rep stosb
    mov r15d, 2                 ; canali
    movzx eax, byte [r12 + 3]
    and eax, 0xC0
    cmp eax, 0xC0
    jne .ch
    mov r15d, 1
.ch:
    movzx eax, byte [r12 + 1]   ; solo Layer III
    and eax, 6
    cmp eax, 2
    jne .fail
    lea rax, [r12 + 4]
    mov [mp3_bsf + BS_BUF], rax
    mov dword [mp3_bsf + BS_POS], 0
    lea eax, [r13 - 4]
    shl eax, 3
    mov [mp3_bsf + BS_LIM], eax
    test byte [r12 + 1], 1
    jnz .nocrc
    lea rdi, [mp3_bsf]
    mov esi, 16
    call get_bits
.nocrc:
    lea rdi, [mp3_bsf]
    lea rsi, [rbp + SC_GR]
    mov rdx, r12
    call L3_read_side_info
    test eax, eax
    js .bad
    mov ecx, [mp3_bsf + BS_POS]
    cmp ecx, [mp3_bsf + BS_LIM]
    jg .bad
    mov ecx, eax
    mov rdi, rbx
    lea rsi, [mp3_bsf]
    mov rdx, rbp
    call L3_restore_reservoir
    mov [rsp], eax              ; success
    test eax, eax
    jz .save
    mov ecx, 1                  ; granuli
    test byte [r12 + 1], 8
    jz .g
    mov ecx, 2
.g:
    mov [rsp + 4], ecx
    mov dword [rsp + 8], 0      ; igr
.gl:
    mov eax, [rsp + 8]
    cmp eax, [rsp + 4]
    jae .save
    lea rdi, [rbp + SC_GRBUF]   ; grbuf a zero
    mov ecx, 1152
    xor eax, eax
    rep stosd
    mov rdi, rbx
    mov rsi, rbp
    mov eax, [rsp + 8]
    imul eax, r15d
    shl eax, 5
    lea rdx, [rbp + SC_GR + rax]
    mov ecx, r15d
    call L3_decode
    lea rdi, [rbx + DEC_QMF]
    lea rsi, [rbp + SC_GRBUF]
    mov edx, 18
    mov ecx, r15d
    mov r8, r14
    lea r9, [rbp + SC_SYN]
    call mp3d_synth_granule
    imul eax, r15d, 1152        ; 576 campioni * canali * 2 byte
    add r14, rax
    inc dword [rsp + 8]
    jmp .gl
.save:
    mov rdi, rbx
    mov rsi, rbp
    call L3_save_reservoir
    xor eax, eax
    cmp dword [rsp], 0
    je .out
    mov rdi, r12
    call hdr_frame_samples
    jmp .out
.bad:
    mov byte [rbx + DEC_HDR], 0
.fail:
    xor eax, eax
.out:
    mov ecx, r15d
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  indice dei fotogrammi di un file
; mp3_scan(rdi = file, rsi = byte, rdx = tabella o 0) -> eax = fotogrammi
mp3_scan:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; [rsp] primo header, [rsp+4] resync, [rsp+8] fb, [rsp+16] ritardo, [rsp+20] riemp., [rsp+24] lame
    mov r12, rdi                ; p
    lea r13, [rdi + rsi]        ; fine
    mov r14, rdx                ; tabella
    xor r15d, r15d              ; fotogrammi
    mov dword [rsp], 0
    mov dword [rsp + 4], 1
    mov dword [rsp + 16], 0
    mov dword [rsp + 20], 0
    mov dword [rsp + 24], 0
    mov dword [mp3_hz], 0
.id3:                           ; tag ID3v2: "ID3", versione, flag, dimensione "syncsafe"
    lea rax, [r12 + 10]
    cmp rax, r13
    ja .loop
    mov eax, [r12]
    and eax, 0xFFFFFF
    cmp eax, 'ID3'
    jne .loop
    xor eax, eax
    mov ecx, 6
.sz:
    shl eax, 7
    movzx edx, byte [r12 + rcx]
    and edx, 0x7F
    or eax, edx
    inc ecx
    cmp ecx, 10
    jb .sz
    add eax, 10
    test byte [r12 + 5], 0x10   ; con pie' di pagina
    jz .id
    add eax, 10
.id:
    add r12, rax
    jmp .id3
.loop:
    lea rax, [r12 + 4]
    cmp rax, r13
    ja .done
    mov rdi, r12
    call hdr_valid
    test eax, eax
    jz .skip
    movzx eax, byte [r12 + 1]   ; solo Layer III
    and eax, 6
    cmp eax, 2
    jne .skip
    cmp dword [rsp], 0          ; dopo il primo: stessa versione e frequenza
    je .c0
    lea rdi, [rsp]
    mov rsi, r12
    call hdr_compare
    test eax, eax
    jz .skip
.c0:
    mov rdi, r12
    call hdr_frame_bytes
    test eax, eax
    jz .skip                    ; formato libero: non gestito
    mov ebx, eax
    call hdr_padding
    add ebx, eax                ; byte del fotogramma
    lea rax, [r12 + rbx]
    cmp rax, r13
    ja .done                    ; troncato in fondo
    cmp dword [rsp + 4], 0
    je .ok
    lea rax, [r12 + rbx + 4]    ; dopo byte sporchi: il seguente deve combaciare
    cmp rax, r13
    ja .ok
    mov rdi, r12
    lea rsi, [r12 + rbx]
    call hdr_compare
    test eax, eax
    jz .skip
.ok:
    mov dword [rsp + 4], 0
    cmp dword [rsp], 0
    jne .add
    mov eax, [r12]              ; il primo: formato del file
    mov [rsp], eax
    mov rdi, r12
    call hdr_sample_rate_hz
    mov [mp3_hz], eax
    call hdr_frame_samples
    mov [mp3_spf], eax
    mov dword [mp3_ch], 2
    movzx eax, byte [r12 + 3]
    and eax, 0xC0
    cmp eax, 0xC0
    jne .xg
    mov dword [mp3_ch], 1
.xg:                            ; Xing/Info dopo le informazioni laterali?
    mov ecx, 32                 ; MPEG-1 stereo
    test byte [r12 + 1], 8
    jnz .x1
    mov ecx, 17                 ; MPEG-2 stereo
    cmp dword [mp3_ch], 1
    jne .x2
    mov ecx, 9
    jmp .x2
.x1:
    cmp dword [mp3_ch], 1
    jne .x2
    mov ecx, 17
.x2:
    add ecx, 4
    test byte [r12 + 1], 1
    jnz .x3
    add ecx, 2
.x3:
    lea rbp, [r12 + rcx]        ; "Xing"
    lea rax, [rbp + 8]
    cmp rax, r13
    ja .add
    cmp dword [rbp], 'Xing'
    je .xing
    cmp dword [rbp], 'Info'
    jne .add
.xing:
    mov eax, [rbp + 4]
    bswap eax                   ; flag
    lea rdx, [rbp + 8]
    test eax, 1
    jz .f2
    add rdx, 4
.f2:
    test eax, 2
    jz .f4
    add rdx, 4
.f4:
    test eax, 4
    jz .f8
    add rdx, 100
.f8:
    test eax, 8
    jz .fl
    add rdx, 4
.fl:
    lea rax, [rdx + 24]         ; tag LAME: ritardo e riempimento a +21 (12 + 12 bit)
    cmp rax, r13
    ja .xskip
    mov eax, [rdx]
    cmp eax, 'LAME'
    je .lame
    cmp eax, 'Lavf'
    je .lame
    cmp eax, 'Lavc'
    jne .xskip
.lame:
    movzx eax, byte [rdx + 21]
    shl eax, 16
    movzx ecx, byte [rdx + 22]
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [rdx + 23]
    or eax, ecx
    mov ecx, eax
    and ecx, 0xFFF
    mov [rsp + 20], ecx
    shr eax, 12
    mov [rsp + 16], eax
    mov dword [rsp + 24], 1
.xskip:
    add r12, rbx                ; il fotogramma Xing non e' audio
    jmp .loop
.add:
    test r14, r14
    jz .na
    mov rax, r15
    shl rax, 4
    mov [r14 + rax], r12
    mov [r14 + rax + 8], ebx
.na:
    inc r15d
    add r12, rbx
    jmp .loop
.skip:
    mov dword [rsp + 4], 1
    inc r12
    jmp .loop
.done:
    ; campioni: ritardo del codificatore + 529 del decodificatore, come ffmpeg
    mov eax, r15d
    imul eax, [mp3_spf]
    mov [mp3_total], rax
    mov dword [mp3_skip], 0
    cmp dword [rsp + 24], 0
    je .r
    mov ecx, [rsp + 16]
    add ecx, 529
    mov [mp3_skip], ecx
    mov edx, eax                ; fine = min(n*spf, n*spf - riempimento + 529)
    sub edx, [rsp + 20]
    add edx, 529
    cmp edx, eax
    jle .e1
    mov edx, eax
.e1:
    sub edx, ecx
    jge .e2
    xor edx, edx
.e2:
    mov [mp3_total], rdx
.r:
    mov eax, r15d
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
