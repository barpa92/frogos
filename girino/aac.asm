; =============================================================================
;  Girino - aac.asm: decodificatore AAC (ISO/IEC 14496-3): AAC-LC, HE-AAC (SBR),
;  HE-AACv2 (PS), fino a 8 canali, 8-96 kHz, ADTS o pacchetti grezzi (MP4).
;
;  Traduzione del modello in C tools/aac/aacc.c (+ sbrc.c, psc.c in aacsbr.asm):
;  stesse operazioni in doppia precisione nello stesso ordine, quindi gli
;  stessi campioni del modello; il modello e' provato contro FFmpeg
;  (tools/aactest.py). Tabelle in aactab.inc (tools/aac/aacgen.py), spostamenti
;  delle strutture in aacst.inc (tools/aac/aacoff.c).
;
;  Interfaccia (convenzione System V: rbx, rbp, r12-r15 conservati):
;
;  aac_state_size (dq): byte dello stato di un decodificatore (circa 2,3 MB).
;      Lo stato lo alloca chi chiama (bss o mmap), allineato a 16; aac_init lo
;      azzera tutto. Piu' decodificatori possono convivere (stati distinti).
;
;  aac_init(rdi = stato, rsi = AudioSpecificConfig o 0, edx = byte)
;      -> eax = 0 pronto; con rsi = 0 la configurazione arriva dall'ADTS.
;      Errori: -1 configurazione rotta, -2 tipo diverso da AAC-LC/HE-AAC/
;      HE-AACv2 (Main, LTP, ER... non ci sono), -3 fotogrammi di 960
;      campioni, -4 disposizione dei canali non valida.
;  aac_decode(rdi = stato, rsi = pacchetto, edx = byte, rcx = uscita)
;      Un pacchetto: un access unit grezzo (MP4) o un fotogramma ADTS intero
;      (intestazione compresa, riconosciuta da sola). L'uscita e' PCM s16
;      intrecciato: servono 2048 * 8 campioni (32 KB).
;      -> eax = campioni per canale (1024, 2048 con l'SBR; 0 = niente audio
;         in questo pacchetto), ecx = canali, edx = frequenza in uscita;
;         eax = -1 pacchetto non decodificabile (si puo' andare avanti col
;         successivo: l'uscita va considerata silenzio).
;      Canali nell'ordine di FFmpeg (FL FR FC LFE BL BR ...). L'HE-AAC mono
;      esce sempre stereo (come FFmpeg), con o senza PS.
;  aac_adts_len(rdi = dati, rsi = byte disponibili)
;      -> eax = lunghezza del fotogramma ADTS che comincia li', 0 se non e'
;         un'intestazione ADTS valida; ecx = frequenza, edx = canali (0 = PCE).
;
;  Manca: CCE (coupling channel), AAC Main/LTP/SSR, ER/LD/ELD, USAC.
; =============================================================================
bits 64
default rel

%include "aacst.inc"
%include "aactab.inc"

AAC_MAXCH   equ 8
AAC_MAXEL   equ 8

extern sbr_init, sbr_extension, sbr_apply

%macro GB 1
    mov ecx, %1
    call aac_gb
%endmacro

section .rodata
align 16
global aac_state_size
aac_state_size: dq A_SIZE
aac_rates:  dd 96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050
            dd 16000, 12000, 11025, 8000, 7350, 0, 0, 0
c_one:      dq 1.0
c_three:    dq 3.0
align 16
c_sign:     dq 0x8000000000000000, 0
c_hi16:     dq 40000.0
c_lo16:     dq -40000.0
aac_lay:    db 0,0,0,0,0,0,0,0, 1,0,0,0,0,0,0,0, 1,1,0,0,0,0,0,0, 2,0,1,0,0,0,0,0
            db 3,0,1,0,0,0,0,0, 3,0,1,1,0,0,0,0, 4,0,1,1,3,0,0,0, 5,0,1,1,1,3,0,0
aac_order:  db 0,0,0,0,0,0, 0,0,0,0,0,0, 0,0,0,0,0,0, 1,2,0,0,0,0
            db 1,2,0,3,0,0, 1,2,0,3,4,0, 1,2,0,5,3,4
pce_map:    db 2, 6, 7, 0, 1, -1,  -2, 9, 10, -1, -1, -1
            db -2, 9, 10, 4, 5, 8,  3, 35, -1, -1, -1, -1
align 8
aac_trees:  dq hcb1, hcb2, hcb3, hcb4, hcb5, hcb6, hcb7, hcb8, hcb9, hcb10, hcb11
aac_vals:   dq cbv1, cbv2, cbv3, cbv4, cbv5, cbv6, cbv7, cbv8, cbv9, cbv10, cbv11

section .bss
alignb 16
global aac_pow43
aac_pow43:  resq 8208               ; |q|^(4/3)
aac_pow43_ok: resd 1

section .text

; ---------------------------------------------------------------- lettore di bit
; aac_gb: ecx = n (0..32) -> eax = n bit; r15 = stato. Usa rcx, rdx, r8, r9.
global aac_gb
aac_gb:
    mov rdx, [r15+A_pos]
    mov r8, rdx
    shr r8, 3
    add r8, [r15+A_bp]
    mov r8, [r8]
    bswap r8
    mov r9d, ecx
    lea rax, [rdx+r9]
    mov [r15+A_pos], rax
    cmp rax, [r15+A_end]
    jle .ok
    mov dword [r15+A_err], 1
.ok:
    mov ecx, edx
    and ecx, 7
    shl r8, cl
    shr r8, 1
    mov ecx, 63
    sub ecx, r9d
    shr r8, cl
    mov eax, r8d
    ret

; aac_huff: rsi = albero (coppie int16: >= 0 nodo, < 0 foglia ~simbolo) -> eax.
; Usa rcx, rdx, r8, r9, r10.
global aac_huff
aac_huff:
    xor r10d, r10d
.l: GB 1
    lea rcx, [r10*2+rax]
    movsx r10, word [rsi+rcx*2]
    test r10, r10
    jns .l
    not r10d
    mov eax, r10d
    ret

; ---------------------------------------------------------------- elementi
; get_el(edi = tipo, esi = tag) -> eax = indice, -1 se non c'e'
get_el:
    mov ecx, [r15+A_nel]
    xor eax, eax
    lea rdx, [r15+A_el]
.l: cmp eax, ecx
    jge .new
    cmp [rdx+EL_type], edi
    jne .n
    cmp [rdx+EL_tag], esi
    je .ret
.n: inc eax
    add rdx, EL_SIZE
    jmp .l
.new:
    jmp new_el
.ret:
    ret

; get_el_occ(edi = tipo, esi = k): il k-esimo elemento di quel tipo
get_el_occ:
    mov ecx, [r15+A_nel]
    xor eax, eax
    lea rdx, [r15+A_el]
.l: cmp eax, ecx
    jge .new
    cmp [rdx+EL_type], edi
    jne .n
    test esi, esi
    jz .ret
    dec esi
.n: inc eax
    add rdx, EL_SIZE
    jmp .l
.new:
    xor esi, esi
    jmp new_el
.ret:
    ret

; new_el: eax = ecx = nel, rdx = &el[nel], edi = tipo, esi = tag
new_el:
    cmp dword [r15+A_locked], 0
    jne .no
    cmp ecx, AAC_MAXEL
    jge .no
    xor r8d, r8d
    cmp edi, 1
    sete r8b
    inc r8d
    mov r9d, [r15+A_nch]
    lea r10d, [r9+r8]
    cmp r10d, AAC_MAXCH
    jg .no
    mov [rdx+EL_type], edi
    mov [rdx+EL_tag], esi
    mov [rdx+EL_ch], r9d
    mov dword [rdx+EL_present], 0
    mov [r15+A_nch], r10d
    inc dword [r15+A_nel]
    ret
.no:
    mov eax, -1
    ret

; ---------------------------------------------------------------- ics_info
; ics_info(rdi = canale) -> eax = 0, -1 errore
ics_info:
    push rbx
    push r12
    mov rbx, rdi
    GB 1
    mov eax, [rbx+CH_ws]
    mov [rbx+CH_ws_prev], eax
    GB 2
    mov [rbx+CH_ws], eax
    mov eax, [rbx+CH_shape]
    mov [rbx+CH_shape_prev], eax
    GB 1
    mov [rbx+CH_shape], eax
    mov dword [rbx+CH_ngroups], 1
    mov dword [rbx+CH_glen], 1
    cmp dword [rbx+CH_ws], 2
    jne .long
    GB 4
    mov [rbx+CH_max_sfb], eax
    mov r12d, 7
.g: GB 1
    mov edx, [rbx+CH_ngroups]
    test eax, eax
    jz .new
    inc dword [rbx+CH_glen+rdx*4-4]
    jmp .n
.new:
    mov dword [rbx+CH_glen+rdx*4], 1
    inc dword [rbx+CH_ngroups]
.n: dec r12d
    jnz .g
    mov dword [rbx+CH_nwin], 8
    mov eax, [r15+A_sri]
    shl eax, 5
    lea rdx, [swb_128]
    add rdx, rax
    mov [rbx+CH_swb], rdx
    mov eax, [r15+A_sri]
    lea rdx, [num_swb_128]
    movzx ecx, byte [rdx+rax]
    mov [rbx+CH_num_swb], ecx
    lea rdx, [tns_max_128]
    movzx ecx, byte [rdx+rax]
    mov [rbx+CH_tns_max], ecx
    jmp .chk
.long:
    GB 6
    mov [rbx+CH_max_sfb], eax
    mov dword [rbx+CH_nwin], 1
    mov eax, [r15+A_sri]
    imul eax, eax, 104
    lea rdx, [swb_1024]
    add rdx, rax
    mov [rbx+CH_swb], rdx
    mov eax, [r15+A_sri]
    lea rdx, [num_swb_1024]
    movzx ecx, byte [rdx+rax]
    mov [rbx+CH_num_swb], ecx
    lea rdx, [tns_max_1024]
    movzx ecx, byte [rdx+rax]
    mov [rbx+CH_tns_max], ecx
    GB 1
    test eax, eax
    jnz .err
.chk:
    mov eax, [rbx+CH_max_sfb]
    cmp eax, [rbx+CH_num_swb]
    jg .err
    xor eax, eax
    pop r12
    pop rbx
    ret
.err:
    mov dword [rbx+CH_max_sfb], 0
    mov eax, -1
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- section_data
section_data:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12d, 5
    cmp dword [rbx+CH_ws], 2
    jne .b
    mov r12d, 3
.b: mov r13d, 1
    mov ecx, r12d
    shl r13d, cl
    dec r13d                        ; esc
    xor r14d, r14d                  ; g
.g: cmp r14d, [rbx+CH_ngroups]
    jge .ok
    xor ebp, ebp                    ; k
.k: cmp ebp, [rbx+CH_max_sfb]
    jge .gn
    GB 4
    mov edi, eax                    ; t
    cmp edi, 12
    je .err
    mov r11d, ebp                   ; end
.inc:
    mov ecx, r12d
    call aac_gb
    add r11d, eax
    cmp dword [r15+A_err], 0
    jne .err
    cmp r11d, [rbx+CH_max_sfb]
    jg .err
    cmp eax, r13d
    je .inc
    mov eax, r14d
    imul eax, [rbx+CH_max_sfb]
.f: cmp ebp, r11d
    jge .k
    lea ecx, [rax+rbp]
    mov [rbx+CH_cb+rcx], dil
    inc ebp
    jmp .f
.gn:
    inc r14d
    jmp .g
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

; ---------------------------------------------------------------- scalefactor_data
; scalefactors(rdi = canale, esi = global_gain)
scalefactors:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12d, esi                   ; off0
    lea r13d, [rsi-90]              ; off1
    xor r14d, r14d                  ; off2
    mov ebp, 1                      ; primo PNS
    mov edi, [rbx+CH_ngroups]
    imul edi, [rbx+CH_max_sfb]
    xor r11d, r11d                  ; i
.l: cmp r11d, edi
    jge .ok
    movzx eax, byte [rbx+CH_cb+r11]
    test eax, eax
    jz .zero
    cmp eax, 14
    jae .is
    cmp eax, 13
    je .pns
    lea rsi, [hcb_sf]
    call aac_huff
    lea r12d, [r12+rax-60]
    cmp r12d, 255
    ja .err
    lea eax, [r12+256-100]
    jmp .load
.zero:
    xorpd xmm0, xmm0
    jmp .st
.is:
    lea rsi, [hcb_sf]
    call aac_huff
    lea r14d, [r14+rax-60]
    mov eax, r14d
    cmp eax, -155
    jge .is1
    mov eax, -155
.is1:
    cmp eax, 100
    jle .is2
    mov eax, 100
.is2:
    neg eax
    add eax, 256
    jmp .load
.pns:
    test ebp, ebp
    jz .pns2
    GB 9
    lea r13d, [r13+rax-256]
    xor ebp, ebp
    jmp .pns3
.pns2:
    lea rsi, [hcb_sf]
    call aac_huff
    lea r13d, [r13+rax-60]
.pns3:
    mov eax, r13d
    cmp eax, -100
    jge .pn1
    mov eax, -100
.pn1:
    cmp eax, 155
    jle .pn2
    mov eax, 155
.pn2:
    add eax, 256
.load:
    lea rdx, [pow2q]
    movsd xmm0, [rdx+rax*8]
.st:
    movsd [rbx+CH_sf+r11*8], xmm0
    inc r11d
    jmp .l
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

; ---------------------------------------------------------------- impulsi
pulse_data:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    GB 2
    inc eax
    mov [rbx+CH_npulse], eax
    GB 6
    cmp eax, [rbx+CH_num_swb]
    jge .err
    mov rdx, [rbx+CH_swb]
    movzx r12d, word [rdx+rax*2]
    xor r13d, r13d
.l: cmp r13d, [rbx+CH_npulse]
    jge .ok
    GB 5
    add r12d, eax
    cmp r12d, 1024
    jge .err
    mov [rbx+CH_ppos+r13*4], r12d
    GB 4
    mov [rbx+CH_pamp+r13*4], eax
    inc r13d
    jmp .l
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- TNS
tns_data:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 16                     ; [rsp] ord, [rsp+4] comp, [rsp+8] i
    mov rbx, rdi
    xor r12d, r12d
    cmp dword [rbx+CH_ws], 2
    sete r12b                       ; s
    xor r13d, r13d                  ; w
.w: cmp r13d, [rbx+CH_nwin]
    jge .ok
    mov ecx, 2
    sub ecx, r12d
    call aac_gb
    mov [rbx+CH_nfilt+r13*4], eax
    test eax, eax
    jz .wn
    GB 1
    mov ebp, eax                    ; res
    xor r14d, r14d                  ; f
.f: cmp r14d, [rbx+CH_nfilt+r13*4]
    jge .wn
    lea r11d, [r13*4+r14]           ; w*4+f
    mov ecx, 6
    sub ecx, r12d
    sub ecx, r12d
    call aac_gb
    lea r11d, [r13*4+r14]
    mov [rbx+CH_tlen+r11*4], eax
    mov ecx, 5
    sub ecx, r12d
    sub ecx, r12d
    call aac_gb
    lea r11d, [r13*4+r14]
    mov ecx, 12
    test r12d, r12d
    jz .o
    mov ecx, 7
.o: cmp eax, ecx
    jg .bad
    mov [rbx+CH_tord+r11*4], eax
    mov [rsp], eax
    test eax, eax
    jz .fn
    GB 1
    lea r11d, [r13*4+r14]
    mov [rbx+CH_tdir+r11*4], eax
    GB 1
    mov [rsp+4], eax                ; comp
    lea eax, [rbp*2+rax]
    shl eax, 7                      ; 16 double
    lea rdi, [tns_coef]
    add rdi, rax
    mov dword [rsp+8], 0
.i: mov eax, [rsp+8]
    cmp eax, [rsp]
    jge .fn
    lea ecx, [rbp+3]
    sub ecx, [rsp+4]
    call aac_gb
    movsd xmm0, [rdi+rax*8]
    lea r11d, [r13*4+r14]
    shl r11d, 5
    add r11d, [rsp+8]
    movsd [rbx+CH_tcoef+r11*8], xmm0
    inc dword [rsp+8]
    jmp .i
.fn:
    inc r14d
    jmp .f
.wn:
    inc r13d
    jmp .w
.bad:
    mov dword [rbx+CH_tord+r11*4], 0
    mov eax, -1
    jmp .ret
.ok:
    xor eax, eax
.ret:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; tns_apply(rdi = canale)
tns_apply:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 256+32                 ; lpc[32], [rsp+256] mmm, [rsp+260] w, [rsp+264] f
    mov rbx, rdi
    mov eax, [rbx+CH_tns_max]
    cmp eax, [rbx+CH_max_sfb]
    jle .m
    mov eax, [rbx+CH_max_sfb]
.m: test eax, eax
    jz .ret
    mov [rsp+256], eax
    mov dword [rsp+260], 0
.w: mov eax, [rsp+260]
    cmp eax, [rbx+CH_nwin]
    jge .ret
    mov r12d, [rbx+CH_num_swb]      ; bottom
    mov dword [rsp+264], 0
.f: mov eax, [rsp+264]
    mov ecx, [rsp+260]
    cmp eax, [rbx+CH_nfilt+rcx*4]
    jge .wn
    lea r11d, [rcx*4+rax]           ; w*4+f
    mov r13d, r12d                  ; top
    sub r12d, [rbx+CH_tlen+r11*4]
    jge .b0
    xor r12d, r12d
.b0:
    mov r14d, [rbx+CH_tord+r11*4]   ; ord
    test r14d, r14d
    jz .fn
    ; lpc dai coefficienti di riflessione
    shl r11d, 5
    lea rsi, [rbx+CH_tcoef+r11*8]
    xor ecx, ecx                    ; i
.li:
    movsd xmm0, [rsi+rcx*8]         ; r
    movsd [rsp+rcx*8], xmm0
    lea r8d, [rcx+1]
    shr r8d, 1
    xor edx, edx                    ; j
.lj:
    cmp edx, r8d
    jge .lin
    mov r9d, ecx
    sub r9d, 1
    sub r9d, edx                    ; i-1-j
    movsd xmm1, [rsp+rdx*8]         ; fj
    movsd xmm2, [rsp+r9*8]          ; b
    movapd xmm3, xmm0
    mulsd xmm3, xmm2
    addsd xmm3, xmm1                ; fj + r*b
    movapd xmm4, xmm0
    mulsd xmm4, xmm1
    addsd xmm4, xmm2                ; b + r*fj
    movsd [rsp+rdx*8], xmm3
    movsd [rsp+r9*8], xmm4
    inc edx
    jmp .lj
.lin:
    inc ecx
    cmp ecx, r14d
    jl .li
    ; intervallo
    mov rsi, [rbx+CH_swb]
    mov eax, r12d
    cmp eax, [rsp+256]
    jle .s1
    mov eax, [rsp+256]
.s1:
    movzx r8d, word [rsi+rax*2]     ; start
    mov eax, r13d
    cmp eax, [rsp+256]
    jle .s2
    mov eax, [rsp+256]
.s2:
    movzx r9d, word [rsi+rax*2]     ; end
    mov r10d, r9d
    sub r10d, r8d                   ; size
    jle .fn
    mov r15, 1                      ; inc
    mov eax, [rsp+264]
    mov ecx, [rsp+260]
    lea eax, [rcx*4+rax]
    cmp dword [rbx+CH_tdir+rax*4], 0
    je .d
    mov r15, -1
    lea r8d, [r9-1]
.d: mov eax, [rsp+260]
    shl eax, 10                     ; w * 128 double
    lea rdi, [rbx+CH_spec+rax]
    movsxd r8, r8d                  ; start
    xor ecx, ecx                    ; m
.mm:
    mov edx, ecx                    ; n = min(m, ord)
    cmp edx, r14d
    jle .n0
    mov edx, r14d
.n0:
    movsd xmm0, [rdi+r8*8]
    mov rax, r8
    xor r9d, r9d                    ; i-1
.ii:
    cmp r9d, edx
    jge .iid
    sub rax, r15                    ; start - i*inc
    movsd xmm1, [rdi+rax*8]
    mulsd xmm1, [rsp+r9*8]
    subsd xmm0, xmm1
    inc r9d
    jmp .ii
.iid:
    movsd [rdi+r8*8], xmm0
    add r8, r15
    inc ecx
    cmp ecx, r10d
    jl .mm
.fn:
    inc dword [rsp+264]
    jmp .f
.wn:
    inc dword [rsp+260]
    jmp .w
.ret:
    add rsp, 256+32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- spettro
; spectral_data(rdi = canale)
SD_T    equ 0
SD_K1   equ 4
SD_SF   equ 8
SD_X    equ 16
SD_Q    equ 24
SD_V    equ 32                      ; int v[4]
SD_TREE equ 48
SD_VALS equ 56
SD_QUAD equ 64
SD_UNS  equ 68
SD_J    equ 72
SD_I    equ 76
SD_SIZE equ 80
spectral_data:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, SD_SIZE
    mov rbx, rdi
    ; azzera sopra max_sfb
    xor ecx, ecx                    ; w
.z: cmp ecx, [rbx+CH_nwin]
    jge .zd
    mov eax, [rbx+CH_max_sfb]
    mov rdx, [rbx+CH_swb]
    movzx eax, word [rdx+rax*2]
    mov edx, ecx
    shl edx, 7
    add eax, edx                    ; from
    lea edx, [rdx+128]              ; to
    cmp dword [rbx+CH_nwin], 1
    jne .z1
    mov edx, 1024
.z1:
    cmp eax, edx
    jge .z2
    mov qword [rbx+CH_spec+rax*8], 0
    mov dword [rbx+CH_q+rax*4], 0
    inc eax
    jmp .z1
.z2:
    inc ecx
    jmp .z
.zd:
    xor ebp, ebp                    ; base
    xor r12d, r12d                  ; g
.g: cmp r12d, [rbx+CH_ngroups]
    jge .gd
    xor r13d, r13d                  ; b
.b: cmp r13d, [rbx+CH_max_sfb]
    jge .bd
    mov eax, r12d
    imul eax, [rbx+CH_max_sfb]
    add eax, r13d                   ; i
    movzx ecx, byte [rbx+CH_cb+rax]
    mov [rsp+SD_T], ecx
    movsd xmm0, [rbx+CH_sf+rax*8]
    movsd [rsp+SD_SF], xmm0
    mov rdx, [rbx+CH_swb]
    movzx eax, word [rdx+r13*2+2]
    mov [rsp+SD_K1], eax
    cmp ecx, 13
    jae .nopre
    test ecx, ecx
    jz .nopre
    lea rax, [aac_trees]
    mov rax, [rax+rcx*8-8]
    mov [rsp+SD_TREE], rax
    lea rax, [aac_vals]
    mov rax, [rax+rcx*8-8]
    mov [rsp+SD_VALS], rax
    xor eax, eax
    cmp ecx, 4
    setbe al
    mov [rsp+SD_QUAD], eax
    mov eax, 1
    cmp ecx, 1
    je .u0
    cmp ecx, 2
    je .u0
    cmp ecx, 5
    je .u0
    cmp ecx, 6
    jne .u1
.u0:
    xor eax, eax
.u1:
    mov [rsp+SD_UNS], eax
.nopre:
    xor r14d, r14d                  ; w
.w: mov eax, r12d
    cmp r14d, [rbx+CH_glen+rax*4]
    jge .wd
    mov eax, r14d
    shl eax, 7
    add eax, ebp
    lea rdx, [rbx+CH_spec+rax*8]
    mov [rsp+SD_X], rdx
    lea rdx, [rbx+CH_q+rax*4]
    mov [rsp+SD_Q], rdx
    mov rdx, [rbx+CH_swb]
    movzx r11d, word [rdx+r13*2]    ; k = k0
    mov ecx, [rsp+SD_T]
    test ecx, ecx
    jz .zero
    cmp ecx, 14
    jae .zero
    cmp ecx, 13
    je .pns
    jmp .cw
.zero:
    mov rdi, [rsp+SD_X]
    mov rsi, [rsp+SD_Q]
.zl:
    cmp r11d, [rsp+SD_K1]
    jge .wn
    mov qword [rdi+r11*8], 0
    mov dword [rsi+r11*4], 0
    inc r11d
    jmp .zl
.pns:
    mov rdi, [rsp+SD_X]
    mov rsi, [rsp+SD_Q]
    xorpd xmm1, xmm1                ; e
    mov eax, r11d
.pl:
    cmp eax, [rsp+SD_K1]
    jge .pl2
    imul edx, [r15+A_rnd], 1664525
    add edx, 1013904223
    mov [r15+A_rnd], edx
    cvtsi2sd xmm0, edx
    movsd [rdi+rax*8], xmm0
    mov dword [rsi+rax*4], 0
    mulsd xmm0, xmm0
    addsd xmm1, xmm0
    inc eax
    jmp .pl
.pl2:
    sqrtsd xmm1, xmm1
    movsd xmm0, [rsp+SD_SF]
    divsd xmm0, xmm1                ; s
.pl3:
    cmp r11d, [rsp+SD_K1]
    jge .wn
    movsd xmm1, [rdi+r11*8]
    mulsd xmm1, xmm0
    movsd [rdi+r11*8], xmm1
    inc r11d
    jmp .pl3
.cw:                                ; parole di codice
    cmp r11d, [rsp+SD_K1]
    jge .wn
    mov rsi, [rsp+SD_TREE]
    call aac_huff
    mov rdx, [rsp+SD_VALS]
    mov eax, [rdx+rax*4]
    movsx ecx, al
    mov [rsp+SD_V], ecx
    movsx ecx, ah
    mov [rsp+SD_V+4], ecx
    shr eax, 16
    movsx ecx, al
    mov [rsp+SD_V+8], ecx
    movsx ecx, ah
    mov [rsp+SD_V+12], ecx
    mov edi, 2
    cmp dword [rsp+SD_QUAD], 0
    je .n2
    mov edi, 4                      ; n
.n2:
    cmp dword [rsp+SD_UNS], 0
    je .sg
    xor esi, esi
.sl:
    cmp esi, edi
    jge .sg
    cmp dword [rsp+SD_V+rsi*4], 0
    je .sn
    GB 1
    test eax, eax
    jz .sn
    neg dword [rsp+SD_V+rsi*4]
.sn:
    inc esi
    jmp .sl
.sg:
    cmp dword [rsp+SD_T], 11
    jne .put
    xor esi, esi
.el:
    cmp esi, 2
    jge .put
    mov eax, [rsp+SD_V+rsi*4]
    cmp eax, 16
    je .esc
    cmp eax, -16
    jne .en
.esc:
    mov dword [rsp+SD_J], 0         ; nb
.eb:
    GB 1
    test eax, eax
    jz .eb2
    inc dword [rsp+SD_J]
    cmp dword [rsp+SD_J], 8
    jg .err
    jmp .eb
.eb2:
    mov ecx, [rsp+SD_J]
    add ecx, 4
    mov eax, 1
    shl eax, cl
    mov [rsp+SD_I], eax
    call aac_gb                     ; ecx = nb + 4
    add eax, [rsp+SD_I]
    cmp dword [rsp+SD_V+rsi*4], 0
    jg .ep
    neg eax
.ep:
    mov [rsp+SD_V+rsi*4], eax
.en:
    inc esi
    jmp .el
.put:
    mov r8, [rsp+SD_X]
    mov r9, [rsp+SD_Q]
    lea r10, [aac_pow43]
    movsd xmm1, [rsp+SD_SF]
    xor esi, esi
.pt:
    cmp esi, edi
    jge .ptd
    mov eax, [rsp+SD_V+rsi*4]
    lea edx, [r11+rsi]
    mov [r9+rdx*4], eax
    mov ecx, eax
    neg ecx
    cmovl ecx, eax                  ; |v|
    movsd xmm0, [r10+rcx*8]
    mulsd xmm0, xmm1
    test eax, eax
    jns .pp
    xorpd xmm0, [c_sign]
.pp:
    movsd [r8+rdx*8], xmm0
    inc esi
    jmp .pt
.ptd:
    add r11d, edi
    jmp .cw
.wn:
    inc r14d
    jmp .w
.wd:
    inc r13d
    jmp .b
.bd:
    mov eax, r12d
    mov eax, [rbx+CH_glen+rax*4]
    shl eax, 7
    add ebp, eax
    inc r12d
    jmp .g
.gd:
    cmp dword [r15+A_err], 0
    jne .err
    ; impulsi
    xor r12d, r12d
.pu:
    cmp r12d, [rbx+CH_npulse]
    jge .ok
    mov r8d, [rbx+CH_ppos+r12*4]    ; pos
    mov rsi, [rbx+CH_swb]
    xor ecx, ecx                    ; b
.pb:
    movzx eax, word [rsi+rcx*2+2]
    cmp eax, r8d
    jg .pb2
    inc ecx
    jmp .pb
.pb2:
    movzx eax, byte [rbx+CH_cb+rcx]
    test eax, eax
    jz .pun
    cmp eax, 13
    jae .pun
    mov eax, [rbx+CH_q+r8*4]
    mov edx, [rbx+CH_pamp+r12*4]
    test eax, eax
    jg .pa
    neg edx
.pa:
    add eax, edx
    mov [rbx+CH_q+r8*4], eax
    mov edx, eax
    neg edx
    cmovl edx, eax
    lea r10, [aac_pow43]
    movsd xmm0, [r10+rdx*8]
    mulsd xmm0, [rbx+CH_sf+rcx*8]
    test eax, eax
    jns .pa2
    xorpd xmm0, [c_sign]
.pa2:
    movsd [rbx+CH_spec+r8*8], xmm0
.pun:
    inc r12d
    jmp .pu
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, SD_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- ICS e CPE
; ics(rdi = canale, esi = common_window)
ics:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r13d, esi
    GB 8
    mov r12d, eax                   ; global_gain
    test r13d, r13d
    jnz .c
    mov rdi, rbx
    call ics_info
    test eax, eax
    jnz .err
.c: mov rdi, rbx
    call section_data
    test eax, eax
    jnz .err
    mov rdi, rbx
    mov esi, r12d
    call scalefactors
    test eax, eax
    jnz .err
    mov dword [rbx+CH_npulse], 0
    GB 1
    test eax, eax
    jz .np
    cmp dword [rbx+CH_ws], 2
    je .err
    mov rdi, rbx
    call pulse_data
    test eax, eax
    jnz .err
.np:
    GB 1
    mov [rbx+CH_tns_on], eax
    test eax, eax
    jz .nt
    mov rdi, rbx
    call tns_data
    test eax, eax
    jz .nt
    mov dword [rbx+CH_tns_on], 0
    jmp .err
.nt:
    GB 1
    test eax, eax
    jnz .err
    mov rdi, rbx
    call spectral_data
    jmp .ret
.err:
    mov eax, -1
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; cpe(rdi = c0, rsi = c1)
cpe:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    GB 1
    mov r13d, eax                   ; common
    xor r14d, r14d                  ; msp
    test r13d, r13d
    jz .ics
    mov rdi, rbx
    call ics_info
    test eax, eax
    jnz .err
    mov eax, [r12+CH_shape]         ; la forma precedente resta quella del canale
    mov [r12+CH_shape_prev], eax
    mov eax, [rbx+CH_ws]
    mov [r12+CH_ws], eax
    mov eax, [rbx+CH_ws_prev]
    mov [r12+CH_ws_prev], eax
    mov eax, [rbx+CH_shape]
    mov [r12+CH_shape], eax
    mov eax, [rbx+CH_max_sfb]
    mov [r12+CH_max_sfb], eax
    mov eax, [rbx+CH_nwin]
    mov [r12+CH_nwin], eax
    mov eax, [rbx+CH_ngroups]
    mov [r12+CH_ngroups], eax
    mov eax, [rbx+CH_num_swb]
    mov [r12+CH_num_swb], eax
    mov eax, [rbx+CH_tns_max]
    mov [r12+CH_tns_max], eax
    mov rax, [rbx+CH_swb]
    mov [r12+CH_swb], rax
    xor ecx, ecx
.gl:
    mov eax, [rbx+CH_glen+rcx*4]
    mov [r12+CH_glen+rcx*4], eax
    inc ecx
    cmp ecx, 8
    jl .gl
    GB 2
    mov r14d, eax
    cmp eax, 3
    je .err
    mov ebp, [rbx+CH_ngroups]
    imul ebp, [rbx+CH_max_sfb]
    xor r11d, r11d
.ml:
    cmp r11d, ebp
    jge .ics
    mov eax, 1
    cmp r14d, 2
    je .ms
    xor eax, eax
    cmp r14d, 1
    jne .ms
    GB 1
.ms:
    mov [r15+A_ms+r11*4], eax
    inc r11d
    jmp .ml
.ics:
    mov rdi, rbx
    mov esi, r13d
    call ics
    test eax, eax
    jnz .err
    mov rdi, r12
    mov esi, r13d
    call ics
    test eax, eax
    jnz .err
    test r13d, r13d
    jz .is
    test r14d, r14d
    jz .is
    ; M/S
    xor ebp, ebp                    ; base
    xor r8d, r8d                    ; g
.mg:
    cmp r8d, [rbx+CH_ngroups]
    jge .is
    xor r9d, r9d                    ; b
.mb:
    cmp r9d, [rbx+CH_max_sfb]
    jge .mgn
    mov eax, r8d
    imul eax, [rbx+CH_max_sfb]
    add eax, r9d
    cmp dword [r15+A_ms+rax*4], 0
    je .mbn
    cmp byte [rbx+CH_cb+rax], 13
    jae .mbn
    cmp byte [r12+CH_cb+rax], 13
    jae .mbn
    mov rsi, [rbx+CH_swb]
    xor r10d, r10d                  ; w
.mw:
    cmp r10d, [rbx+CH_glen+r8*4]
    jge .mbn
    movzx ecx, word [rsi+r9*2]
    movzx edx, word [rsi+r9*2+2]
    mov eax, r10d
    shl eax, 7
    add eax, ebp
    add ecx, eax
    add edx, eax
.mk:
    cmp ecx, edx
    jge .mwn
    movsd xmm0, [rbx+CH_spec+rcx*8]
    movsd xmm1, [r12+CH_spec+rcx*8]
    movapd xmm2, xmm0
    addsd xmm0, xmm1
    subsd xmm2, xmm1
    movsd [rbx+CH_spec+rcx*8], xmm0
    movsd [r12+CH_spec+rcx*8], xmm2
    inc ecx
    jmp .mk
.mwn:
    inc r10d
    jmp .mw
.mbn:
    inc r9d
    jmp .mb
.mgn:
    mov eax, [rbx+CH_glen+r8*4]
    shl eax, 7
    add ebp, eax
    inc r8d
    jmp .mg
.is:                                ; intensita'
    xor ebp, ebp
    xor r8d, r8d
.ig:
    cmp r8d, [r12+CH_ngroups]
    jge .ok
    xor r9d, r9d
.ib:
    cmp r9d, [r12+CH_max_sfb]
    jge .ign
    mov eax, r8d
    imul eax, [r12+CH_max_sfb]
    add eax, r9d
    movzx ecx, byte [r12+CH_cb+rax]
    cmp ecx, 14
    jb .ibn
    movsd xmm2, [r12+CH_sf+rax*8]
    cmp ecx, 15
    je .i1
    xorpd xmm2, [c_sign]
.i1:
    test r14d, r14d
    jz .i2
    cmp dword [r15+A_ms+rax*4], 0
    je .i2
    xorpd xmm2, [c_sign]
.i2:
    mov rsi, [r12+CH_swb]
    xor r10d, r10d
.iw:
    cmp r10d, [r12+CH_glen+r8*4]
    jge .ibn
    movzx ecx, word [rsi+r9*2]
    movzx edx, word [rsi+r9*2+2]
    mov eax, r10d
    shl eax, 7
    add eax, ebp
    add ecx, eax
    add edx, eax
.ik:
    cmp ecx, edx
    jge .iwn
    movsd xmm0, [rbx+CH_spec+rcx*8]
    mulsd xmm0, xmm2
    movsd [r12+CH_spec+rcx*8], xmm0
    inc ecx
    jmp .ik
.iwn:
    inc r10d
    jmp .iw
.ibn:
    inc r9d
    jmp .ib
.ign:
    mov eax, [r12+CH_glen+r8*4]
    shl eax, 7
    add ebp, eax
    inc r8d
    jmp .ig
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

; ---------------------------------------------------------------- IMDCT
; fft(rdi = x (re, im), esi = n: 512 o 64): FFT complessa sul posto
global aac_fft
aac_fft:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    ; permutazione a bit invertiti
    mov ecx, 1                      ; i
    xor edx, edx                    ; j
.br:
    cmp ecx, esi
    jge .brd
    mov eax, esi
    shr eax, 1                      ; bit
.bt:
    test edx, eax
    jz .bt2
    xor edx, eax
    shr eax, 1
    jmp .bt
.bt2:
    or edx, eax
    cmp ecx, edx
    jge .brn
    mov eax, ecx
    shl eax, 4
    mov r8d, edx
    shl r8d, 4
    movupd xmm0, [rdi+rax]
    movupd xmm1, [rdi+r8]
    movupd [rdi+rax], xmm1
    movupd [rdi+r8], xmm0
.brn:
    inc ecx
    jmp .br
.brd:
    mov eax, 512
    xor edx, edx
    div esi
    mov r12d, eax                   ; stride
    movapd xmm7, [c_sign]           ; [-0, +0]: cambia il segno della parte reale
    mov ebx, 2                      ; len
.ln:
    cmp ebx, esi
    jg .done
    mov ebp, ebx
    shr ebp, 1                      ; half
    mov eax, esi
    xor edx, edx
    div ebx
    imul eax, r12d                  ; ts
    shl eax, 4                      ; byte tra due fattori
    mov r13d, eax
    mov r9d, ebp
    shl r9d, 4                      ; half in byte
    xor r10d, r10d                  ; i
.li:
    cmp r10d, esi
    jge .lnn
    mov eax, r10d
    shl eax, 4
    lea r8, [rdi+rax]               ; p
    lea r11, [fft_tw]               ; w
    mov r14d, ebp
.lk:
    movupd xmm0, [r8+r9]            ; q = (q0, q1)
    movapd xmm1, xmm0
    unpcklpd xmm1, xmm1             ; (q0, q0)
    unpckhpd xmm0, xmm0             ; (q1, q1)
    movupd xmm2, [r11]              ; (wr, wi)
    mulpd xmm1, xmm2                ; (q0 wr, q0 wi)
    shufpd xmm2, xmm2, 1            ; (wi, wr)
    mulpd xmm0, xmm2                ; (q1 wi, q1 wr)
    xorpd xmm0, xmm7                ; (-q1 wi, q1 wr)
    addpd xmm1, xmm0                ; (tr, ti)
    movupd xmm3, [r8]               ; p
    movapd xmm4, xmm3
    subpd xmm3, xmm1
    addpd xmm4, xmm1
    movupd [r8+r9], xmm3
    movupd [r8], xmm4
    add r8, 16
    add r11, r13
    dec r14d
    jnz .lk
    add r10d, ebx
    jmp .li
.lnn:
    shl ebx, 1
    jmp .ln
.done:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; imdct(rdi = coefficienti, rsi = uscita, edx = m: 1024 o 128) -> 2m campioni, scala 1/m
imdct:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov rbp, rsi
    mov r12d, edx
    lea r13, [tw1024_pre]
    lea r14, [tw1024_post]
    cmp edx, 1024
    je .t
    lea r13, [tw128_pre]
    lea r14, [tw128_post]
.t: lea rdi, [r15+A_tmp]            ; z
    mov ecx, r12d
    shr ecx, 1                      ; h
    xor eax, eax                    ; n
.pre:
    lea r10, [rax+rax]
    movsd xmm0, [rbx+r10*8]        ; re = in[2n]
    mov edx, r12d
    dec edx
    sub edx, eax
    sub edx, eax
    movsd xmm1, [rbx+rdx*8]         ; im = in[m-1-2n]
    movsd xmm2, [r13+r10*8]        ; pre[2n]
    movsd xmm3, [r13+r10*8+8]      ; pre[2n+1]
    movapd xmm4, xmm0
    mulsd xmm4, xmm2
    movapd xmm5, xmm1
    mulsd xmm5, xmm3
    subsd xmm4, xmm5
    movsd [rdi+r10*8], xmm4
    mulsd xmm0, xmm3
    mulsd xmm1, xmm2
    addsd xmm0, xmm1
    movsd [rdi+r10*8+8], xmm0
    inc eax
    cmp eax, ecx
    jl .pre
    mov esi, ecx
    call aac_fft
    lea rdi, [r15+A_tmp]
    lea rsi, [r15+A_tmp+8192]       ; u
    cvtsi2sd xmm6, r12d
    movsd xmm7, [c_one]
    divsd xmm7, xmm6                ; s = 1/m
    mov ecx, r12d
    shr ecx, 1
    xor eax, eax                    ; k
.post:
    lea r10, [rax+rax]
    movsd xmm0, [rdi+r10*8]
    movsd xmm1, [rdi+r10*8+8]
    movsd xmm2, [r14+r10*8]
    movsd xmm3, [r14+r10*8+8]
    movapd xmm4, xmm0
    mulsd xmm4, xmm2
    movapd xmm5, xmm1
    mulsd xmm5, xmm3
    subsd xmm4, xmm5                ; re
    mulsd xmm0, xmm3
    mulsd xmm1, xmm2
    addsd xmm0, xmm1                ; im
    mulsd xmm4, xmm7
    movsd [rsi+r10*8], xmm4
    xorpd xmm0, [c_sign]
    mulsd xmm0, xmm7
    mov edx, r12d
    dec edx
    sub edx, eax
    sub edx, eax
    movsd [rsi+rdx*8], xmm0
    inc eax
    cmp eax, ecx
    jl .post
    ; estensione simmetrica: out[n] = f(n + m/2)
    xor eax, eax                    ; n
    mov r8d, r12d
    shr r8d, 1
    lea r9d, [r12*2]                ; 2m
    movapd xmm7, [c_sign]
.ext:
    lea edx, [rax+r8]               ; j
    cmp edx, r12d
    jge .e1
    movsd xmm0, [rsi+rdx*8]
    jmp .e3
.e1:
    cmp edx, r9d
    jge .e2
    mov ecx, r9d
    dec ecx
    sub ecx, edx
    movsd xmm0, [rsi+rcx*8]
    xorpd xmm0, xmm7
    jmp .e3
.e2:
    sub edx, r9d
    movsd xmm0, [rsi+rdx*8]
    xorpd xmm0, xmm7
.e3:
    movsd [rbp+rax*8], xmm0
    inc eax
    cmp eax, r9d
    jl .ext
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; imdct_window(rdi = canale): IMDCT, finestra e sovrapposizione -> out[0..1023]
imdct_window:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 2048+48                ; t[256]; [rsp+2048] lp, lw, sp, sw
    mov rbx, rdi
    lea rax, [win_sine1024]
    lea rdx, [win_kbd1024]
    cmp dword [rbx+CH_shape_prev], 0
    cmovne rax, rdx
    mov [rsp+2048], rax             ; lp
    lea rax, [win_sine1024]
    cmp dword [rbx+CH_shape], 0
    cmovne rax, rdx
    mov [rsp+2056], rax             ; lw
    lea rax, [win_sine128]
    lea rdx, [win_kbd128]
    cmp dword [rbx+CH_shape_prev], 0
    cmovne rax, rdx
    mov [rsp+2064], rax             ; sp
    lea rax, [win_sine128]
    cmp dword [rbx+CH_shape], 0
    cmovne rax, rdx
    mov [rsp+2072], rax             ; sw
    lea rbp, [r15+A_buf]            ; b
    cmp dword [rbx+CH_ws], 2
    jne .long
    xor eax, eax
    mov rdi, rbp
    mov ecx, 2048
    rep stosq
    xor r12d, r12d                  ; w
.sw:
    mov eax, r12d
    shl eax, 10
    lea rdi, [rbx+CH_spec+rax]
    mov rsi, rsp
    mov edx, 128
    call imdct
    mov r13, [rsp+2072]             ; sw
    mov r14, [rsp+2064]             ; sp
    test r12d, r12d
    cmovnz r14, r13                 ; l
    mov eax, r12d
    shl eax, 7
    add eax, 448
    lea rdi, [rbp+rax*8]            ; o
    xor ecx, ecx
.sn:
    movsd xmm0, [rsp+rcx*8]
    mulsd xmm0, [r14+rcx*8]
    addsd xmm0, [rdi+rcx*8]
    movsd [rdi+rcx*8], xmm0
    mov edx, 127
    sub edx, ecx
    movsd xmm1, [rsp+rcx*8+1024]
    mulsd xmm1, [r13+rdx*8]
    addsd xmm1, [rdi+rcx*8+1024]
    movsd [rdi+rcx*8+1024], xmm1
    inc ecx
    cmp ecx, 128
    jl .sn
    inc r12d
    cmp r12d, 8
    jl .sw
    jmp .ola
.long:
    lea rdi, [rbx+CH_spec]
    mov rsi, rbp
    mov edx, 1024
    call imdct
    cmp dword [rbx+CH_ws], 3
    jne .l0
    xor eax, eax
    mov rdi, rbp
    mov ecx, 448
    rep stosq
    mov rsi, [rsp+2064]
    xor ecx, ecx
.l3:
    movsd xmm0, [rbp+rcx*8+448*8]
    mulsd xmm0, [rsi+rcx*8]
    movsd [rbp+rcx*8+448*8], xmm0
    inc ecx
    cmp ecx, 128
    jl .l3
    jmp .l4
.l0:
    mov rsi, [rsp+2048]
    xor ecx, ecx
.l1:
    movsd xmm0, [rbp+rcx*8]
    mulsd xmm0, [rsi+rcx*8]
    movsd [rbp+rcx*8], xmm0
    inc ecx
    cmp ecx, 1024
    jl .l1
.l4:
    cmp dword [rbx+CH_ws], 1
    jne .l5
    mov rsi, [rsp+2072]
    xor ecx, ecx
.l6:
    mov edx, 127
    sub edx, ecx
    movsd xmm0, [rbp+rcx*8+1472*8]
    mulsd xmm0, [rsi+rdx*8]
    movsd [rbp+rcx*8+1472*8], xmm0
    inc ecx
    cmp ecx, 128
    jl .l6
    xor eax, eax
    lea rdi, [rbp+1600*8]
    mov ecx, 448
    rep stosq
    jmp .ola
.l5:
    mov rsi, [rsp+2056]
    xor ecx, ecx
.l7:
    mov edx, 1023
    sub edx, ecx
    movsd xmm0, [rbp+rcx*8+1024*8]
    mulsd xmm0, [rsi+rdx*8]
    movsd [rbp+rcx*8+1024*8], xmm0
    inc ecx
    cmp ecx, 1024
    jl .l7
.ola:
    xor ecx, ecx
.o: movsd xmm0, [rbp+rcx*8]
    addsd xmm0, [rbx+CH_ovl+rcx*8]
    movsd [rbx+CH_out+rcx*8], xmm0
    movsd xmm1, [rbp+rcx*8+8192]
    movsd [rbx+CH_ovl+rcx*8], xmm1
    inc ecx
    cmp ecx, 1024
    jl .o
    add rsp, 2048+48
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- configurazione
set_rate:
    mov eax, [r15+A_sri]
    lea rdx, [aac_rates]
    mov eax, [rdx+rax*4]
    mov [r15+A_rate], eax
    ret

; aac_init(rdi = stato, rsi = ASC o 0, edx = byte) -> eax
global aac_init
aac_init:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r15, rdi
    mov r12, rsi
    mov r13d, edx
    mov rdi, r15
    xor eax, eax
    mov rcx, A_SIZE / 8
    rep stosq
    mov dword [r15+A_rnd], 0x1f2e3d4c
    mov dword [r15+A_sbr], -1
    mov dword [r15+A_ps], -1
    mov rdi, r15
    call sbr_init
    cmp dword [aac_pow43_ok], 0
    jne .p43
    ; |q|^(4/3) = q * cbrt(q), cbrt con Newton dal valore precedente
    movsd xmm1, [c_one]             ; y
    movsd xmm6, [c_three]
    lea rdi, [aac_pow43]
    mov ecx, 1
.pq:
    cvtsi2sd xmm0, ecx              ; x
    mov edx, 6
.nw:
    movapd xmm2, xmm1
    mulsd xmm2, xmm1
    mulsd xmm2, xmm1
    subsd xmm2, xmm0                ; y*y*y - x
    movapd xmm3, xmm6
    mulsd xmm3, xmm1
    mulsd xmm3, xmm1                ; 3*y*y
    divsd xmm2, xmm3
    subsd xmm1, xmm2
    dec edx
    jnz .nw
    movapd xmm2, xmm0
    mulsd xmm2, xmm1
    movsd [rdi+rcx*8], xmm2
    inc ecx
    cmp ecx, 8208
    jl .pq
    mov dword [aac_pow43_ok], 1
.p43:
    xor eax, eax
    test r13d, r13d
    jle .ret                        ; la configurazione arrivera' con l'ADTS
    cmp r13d, 64
    jle .l
    mov r13d, 64
.l: lea rdi, [r15+A_pkt]
    mov rsi, r12
    mov ecx, r13d
    rep movsb
    xor eax, eax
    mov ecx, 16
    rep stosb
    lea rax, [r15+A_pkt]
    mov [r15+A_bp], rax
    mov qword [r15+A_pos], 0
    mov eax, r13d
    shl rax, 3
    mov [r15+A_end], rax
    call read_aot
    mov ebx, eax                    ; aot
    GB 4
    mov [r15+A_sri], eax
    cmp eax, 12
    ja .e1
    GB 4
    mov [r15+A_chancfg], eax
    cmp ebx, 5
    je .sbr
    cmp ebx, 29
    jne .nsbr
    mov dword [r15+A_ps], 1
.sbr:
    mov dword [r15+A_sbr], 1
    GB 4
    cmp eax, 15
    jne .s1
    GB 24
.s1:
    call read_aot
    mov ebx, eax
.nsbr:
    cmp ebx, 2
    jne .e2
    GB 1
    test eax, eax
    jnz .e3
    GB 1
    test eax, eax
    jz .dc
    GB 14
.dc:
    GB 1
    mov r14d, eax                   ; ext
    mov eax, [r15+A_chancfg]
    mov [r15+A_lay], eax
    mov ebp, eax                    ; canali
    cmp eax, 7
    jne .c7
    mov ebp, 8
.c7:
    test eax, eax
    jnz .c8
    GB 4
    call pce
    mov ebp, eax
    test eax, eax
    jle .e4
    jmp .c9
.c8:
    cmp eax, 7
    ja .e4
.c9:
    test r14d, r14d
    jz .c10
    GB 1
.c10:
    cmp dword [r15+A_sbr], -1
    jne .ps
    ; estensione compatibile all'indietro (0x2b7)
.sy:
    mov rax, [r15+A_end]
    sub rax, [r15+A_pos]
    cmp rax, 15
    jle .ps
    mov r14, [r15+A_pos]
    GB 11
    cmp eax, 0x2b7
    jne .syn
    GB 5
    cmp eax, 5
    jne .sy2
    GB 1
    mov [r15+A_sbr], eax
    cmp eax, 1
    jne .sy2
    GB 4
    cmp eax, 15
    jne .sy3
    GB 24
    jmp .sy2
.sy3:
    cmp eax, [r15+A_sri]
    jne .sy2
    mov dword [r15+A_sbr], -1
.sy2:
    mov rax, [r15+A_end]
    sub rax, [r15+A_pos]
    cmp rax, 11
    jle .ps
    GB 11
    cmp eax, 0x548
    jne .ps
    GB 1
    mov [r15+A_ps], eax
    jmp .ps
.syn:
    lea rax, [r14+1]
    mov [r15+A_pos], rax
    jmp .sy
.ps:
    cmp dword [r15+A_sbr], 0
    jne .ps1
    mov dword [r15+A_ps], 0
.ps1:
    cmp ebp, 1
    jle .ps2
    mov dword [r15+A_ps], 0
    jmp .ps3
.ps2:
    cmp dword [r15+A_sbr], 1
    jne .ps3
    cmp dword [r15+A_ps], -1
    jne .ps3
    mov dword [r15+A_ps], 1
.ps3:
    call set_rate
    mov dword [r15+A_aot], 2
    xor eax, eax
    jmp .ret
.e1:
    mov eax, -1
    jmp .ret
.e2:
    mov eax, -2
    jmp .ret
.e3:
    mov eax, -3
    jmp .ret
.e4:
    mov eax, -4
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

read_aot:
    GB 5
    cmp eax, 31
    jne .r
    GB 6
    add eax, 32
.r: ret

; ---------------------------------------------------------------- ADTS, DSE, PCE
; adts() -> eax = 0, -1 errore
adts:
    GB 12
    cmp eax, 0xFFF
    jne .err
    GB 3
    GB 1
    push rbx
    push r12
    mov ebx, eax                    ; protection_absent
    GB 2
    lea r12d, [rax+1]               ; aot
    GB 4
    mov r8d, eax
    push r8                         ; sri
    GB 1
    GB 3
    push rax                        ; cfg
    GB 4
    GB 13
    GB 11
    GB 2
    pop r10                         ; cfg
    pop r11                         ; sri
    cmp r12d, 2
    jne .err2
    cmp r11d, 12
    ja .err2
    test eax, eax
    jnz .err2
    test ebx, ebx
    jnz .np
    push r10
    push r11
    GB 16
    pop r11
    pop r10
.np:
    cmp dword [r15+A_locked], 0
    je .set
    cmp [r15+A_sri], r11d
    jne .err2
    cmp [r15+A_chancfg], r10d
    jne .err2
    jmp .ok
.set:
    mov [r15+A_sri], r11d
    mov [r15+A_chancfg], r10d
    mov dword [r15+A_aot], 2
    call set_rate
    mov dword [r15+A_sbr], -1
    mov dword [r15+A_ps], -1
    mov [r15+A_lay], r10d
.ok:
    xor eax, eax
    pop r12
    pop rbx
    ret
.err2:
    pop r12
    pop rbx
.err:
    mov eax, -1
    ret

skip_dse:
    push rbx
    GB 1
    mov ebx, eax
    GB 8
    cmp eax, 255
    jne .n
    push rax
    GB 8
    pop rdx
    add eax, edx
.n: mov rdx, [r15+A_pos]
    test ebx, ebx
    jz .a
    add rdx, 7
    and rdx, -8
.a: shl rax, 3
    add rdx, rax
    mov [r15+A_pos], rdx
    pop rbx
    ret

; pce() -> eax = canali (0 se gia' fissati), -1 errore
; disposizione nell'ordine di FFmpeg (FL FR FC LFE BL BR FLC FRC BC SL SR)
PC_TY   equ 0
PC_TG   equ 64
PC_PS   equ 128
PC_AV   equ 192
PC_CNT  equ 704
PC_PAR  equ 720
PC_CPE1 equ 724
PC_BAD  equ 728
PC_NCH  equ 732
PC_J    equ 736
PC_SIZE equ 768
pce:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, PC_SIZE
    GB 2
    GB 4
    GB 4
    mov [rsp+PC_CNT], eax
    GB 4
    mov [rsp+PC_CNT+4], eax
    GB 4
    mov [rsp+PC_CNT+8], eax
    GB 2
    mov [rsp+PC_CNT+12], eax
    GB 3
    mov r12d, eax                   ; na
    GB 4
    mov r13d, eax                   ; ncc
    GB 1
    test eax, eax
    jz .m1
    GB 4
.m1:
    GB 1
    test eax, eax
    jz .m2
    GB 4
.m2:
    GB 1
    test eax, eax
    jz .m3
    GB 3
.m3:
    xor ebx, ebx                    ; n
    xor ebp, ebp                    ; p
.p: cmp ebp, 4
    jge .pd
    xor r14d, r14d
.i: cmp r14d, [rsp+PC_CNT+rbp*4]
    jge .pn
    mov eax, 3
    cmp ebp, 3
    je .t
    GB 1
.t: mov [rsp+PC_TY+rbx], al
    GB 4
    mov [rsp+PC_TG+rbx], al
    mov [rsp+PC_PS+rbx], bpl
    inc ebx
    inc r14d
    jmp .i
.pn:
    inc ebp
    jmp .p
.pd:
    lea eax, [r12*4]
    lea ecx, [r13+r13*4]
    add eax, ecx
    add [r15+A_pos], rax
    mov rax, [r15+A_pos]
    add rax, 7
    and rax, -8
    mov [r15+A_pos], rax
    GB 8
    shl rax, 3
    add [r15+A_pos], rax
    cmp dword [r15+A_err], 0
    jne .err
    xor eax, eax
    cmp dword [r15+A_locked], 0
    jne .ret
    ; posizioni (primo strato di assign_channels di FFmpeg)
    xor r12d, r12d                  ; i
    xor ebp, ebp                    ; p
.q: cmp ebp, 4
    jge .sort
    mov r13d, r12d                  ; s
    xor eax, eax
    mov [rsp+PC_NCH], eax
    mov [rsp+PC_PAR], eax
    mov [rsp+PC_CPE1], eax
    mov [rsp+PC_BAD], eax
.qc:
    cmp r12d, ebx
    jge .qcd
    cmp [rsp+PC_PS+r12], bpl
    jne .qcd
    cmp byte [rsp+PC_TY+r12], 1
    jne .qsce
    cmp dword [rsp+PC_PAR], 0
    je .qc1
    test ebp, ebp
    jnz .qbad
    cmp dword [rsp+PC_CPE1], 0
    jne .qbad
    mov dword [rsp+PC_PAR], 0
    jmp .qc1
.qbad:
    mov dword [rsp+PC_BAD], 1
.qc1:
    add dword [rsp+PC_NCH], 2
    mov dword [rsp+PC_CPE1], 1
    jmp .qcn
.qsce:
    inc dword [rsp+PC_NCH]
    cmp ebp, 3
    je .qcn
    xor dword [rsp+PC_PAR], 1
.qcn:
    inc r12d
    jmp .qc
.qcd:
    cmp dword [rsp+PC_PAR], 0
    je .q1
    test ebp, ebp
    jnz .q1
    cmp dword [rsp+PC_CPE1], 0
    je .q1
    mov dword [rsp+PC_BAD], 1
.q1:
    cmp dword [rsp+PC_NCH], 5
    jle .q2
    mov dword [rsp+PC_BAD], 1
.q2:
    mov r14d, r13d                  ; k
    lea r8, [pce_map]
    imul eax, ebp, 6
    add r8, rax                     ; map[p]
    cmp dword [rsp+PC_BAD], 0
    jne .qrest
    cmp ebp, 3
    jne .qnl
    xor r9d, r9d                    ; j
.ql:
    cmp r14d, r12d
    jge .qnext
    cmp r9d, 2
    jge .qlbig
    movsx ecx, byte [r8+r9]
    mov eax, 1
    shl rax, cl
    jmp .qlst
.qlbig:
    call pce_big
.qlst:
    mov [rsp+PC_AV+r14*8], rax
    inc r14d
    inc r9d
    jmp .ql
.qnl:
    ; canali dispari: il centro
.qodd:
    test dword [rsp+PC_NCH], 1
    jz .qpair
    movsx ecx, byte [r8]
    test ecx, ecx
    js .qpair
    mov eax, 1
    shl rax, cl
    mov [rsp+PC_AV+r14*8], rax
    inc r14d
    dec dword [rsp+PC_NCH]
    jmp .qodd
.qpair:
    mov r9d, 1                      ; j
    cmp ebp, 1
    je .qp0
    cmp dword [rsp+PC_NCH], 3
    jg .qp0
    mov r9d, 3
.qp0:
    cmp dword [rsp+PC_NCH], 2
    jl .qlast
    cmp r14d, r12d
    jge .qlast
    movsx ecx, byte [r8+r9]         ; l
    test ecx, ecx
    js .qp1
    mov eax, 1
    shl rax, cl
    mov r10, rax
    jmp .qp2
.qp1:
    call pce_big
    mov r10, rax
.qp2:
    movsx ecx, byte [r8+r9+1]       ; r
    test ecx, ecx
    js .qp3
    mov eax, 1
    shl rax, cl
    mov r11, rax
    jmp .qp4
.qp3:
    call pce_big
    lea r11, [rax+1]
.qp4:
    cmp byte [rsp+PC_TY+r14], 1
    jne .qp5
    or r10, r11
    mov [rsp+PC_AV+r14*8], r10
    inc r14d
    jmp .qp6
.qp5:
    mov [rsp+PC_AV+r14*8], r10
    inc r14d
    cmp r14d, r12d
    jge .qp6
    mov [rsp+PC_AV+r14*8], r11
    inc r14d
.qp6:
    sub dword [rsp+PC_NCH], 2
    add r9d, 2
    jmp .qp0
.qlast:
    cmp r14d, r12d
    jge .qnext
    movsx ecx, byte [r8+5]
    test ecx, ecx
    js .qla1
    mov eax, 1
    shl rax, cl
    jmp .qla2
.qla1:
    call pce_big
.qla2:
    mov [rsp+PC_AV+r14*8], rax
    inc r14d
    jmp .qlast
.qrest:
    cmp r14d, r12d
    jge .qnext
    call pce_big
    mov [rsp+PC_AV+r14*8], rax
    inc r14d
    jmp .qrest
.qnext:
    inc ebp
    jmp .q
.sort:                              ; ordinamento stabile per posizione
    mov ecx, 1
.s1:
    cmp ecx, ebx
    jge .alloc
    mov edx, ecx
.s2:
    test edx, edx
    jz .s3
    mov rax, [rsp+PC_AV+rdx*8-8]
    mov r8, [rsp+PC_AV+rdx*8]
    cmp rax, r8
    jle .s3
    mov [rsp+PC_AV+rdx*8], rax
    mov [rsp+PC_AV+rdx*8-8], r8
    mov al, [rsp+PC_TY+rdx-1]
    mov r8b, [rsp+PC_TY+rdx]
    mov [rsp+PC_TY+rdx], al
    mov [rsp+PC_TY+rdx-1], r8b
    mov al, [rsp+PC_TG+rdx-1]
    mov r8b, [rsp+PC_TG+rdx]
    mov [rsp+PC_TG+rdx], al
    mov [rsp+PC_TG+rdx-1], r8b
    dec edx
    jmp .s2
.s3:
    inc ecx
    jmp .s1
.alloc:
    mov dword [r15+A_nel], 0
    mov dword [r15+A_nch], 0
    xor r12d, r12d
.al:
    cmp r12d, ebx
    jge .ald
    movsx edi, byte [rsp+PC_TY+r12]
    movsx esi, byte [rsp+PC_TG+r12]
    call get_el
    inc r12d
    jmp .al
.ald:
    mov dword [r15+A_lay], 0
    mov dword [r15+A_pce], 1
    mov eax, [r15+A_nch]
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, PC_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pce_big: rax = (1 << 62) + 2 k (r14d = k): posizione sconosciuta, in fondo
pce_big:
    mov rax, 1 << 62
    lea rax, [rax+r14*2]
    ret

; ---------------------------------------------------------------- ADTS per chi chiama
; aac_adts_len(rdi = dati, rsi = byte) -> eax = lunghezza, 0 se non e' ADTS valido;
; ecx = frequenza, edx = canali (0: dal PCE)
global aac_adts_len
aac_adts_len:
    xor eax, eax
    cmp rsi, 7
    jb .no
    cmp byte [rdi], 0xFF
    jne .no
    mov cl, [rdi+1]
    and cl, 0xF6                    ; sincronismo e layer 0
    cmp cl, 0xF0
    jne .no
    movzx ecx, byte [rdi+2]
    mov edx, ecx
    shr edx, 6
    cmp edx, 1                      ; profilo 1 = AAC-LC
    jne .no
    shr ecx, 2
    and ecx, 15
    cmp ecx, 12
    ja .no
    movzx edx, byte [rdi+2]
    and edx, 1
    shl edx, 2
    movzx eax, byte [rdi+3]
    shr eax, 6
    or edx, eax                     ; canali
    movzx eax, byte [rdi+3]
    and eax, 3
    shl eax, 11
    movzx r8d, byte [rdi+4]
    shl r8d, 3
    or eax, r8d
    movzx r8d, byte [rdi+5]
    shr r8d, 5
    or eax, r8d
    cmp eax, 7
    jb .no
    lea r8, [aac_rates]
    mov ecx, [r8+rcx*4]
    ret
.no:
    xor eax, eax
    ret

; ---------------------------------------------------------------- fotogramma
; aac_decode(rdi = stato, rsi = pacchetto, edx = byte, rcx = uscita s16)
;   -> eax = campioni per canale, ecx = canali, edx = frequenza; -1 errore
AD_OUT  equ 0
AD_LAST equ 8
AD_SAMP equ 12
AD_OCC  equ 16                      ; int occ[4]
AD_ENDP equ 32
AD_N    equ 40
AD_T    equ 44
AD_B    equ 48                      ; 16 byte
AD_SIZE equ 72                      ; rsp allineato a 16 nelle chiamate
global aac_decode
aac_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, AD_SIZE
    mov r15, rdi
    mov [rsp+AD_OUT], rcx
    test edx, edx
    jle .err
    cmp edx, 8192
    jg .err
    mov r12, rsi
    mov r13d, edx
    lea rdi, [r15+A_pkt]
    mov ecx, edx
    rep movsb
    xor eax, eax
    mov ecx, 16
    rep stosb
    lea rax, [r15+A_pkt]
    mov [r15+A_bp], rax
    mov qword [r15+A_pos], 0
    mov eax, r13d
    shl rax, 3
    mov [r15+A_end], rax
    mov dword [r15+A_err], 0
    cmp r13d, 7
    jl .noadts
    cmp byte [r12], 0xFF
    jne .noadts
    mov al, [r12+1]
    and al, 0xF0
    cmp al, 0xF0
    jne .noadts
    call adts
    test eax, eax
    jnz .err
.noadts:
    cmp dword [r15+A_aot], 0
    je .err
    cmp dword [r15+A_locked], 0
    jne .lay
    mov eax, [r15+A_lay]
    test eax, eax
    jz .lay
    cmp eax, 7
    ja .err
    cmp dword [r15+A_nel], 0
    jne .lay
    ; elementi della configurazione, in ordine
    mov dword [rsp+AD_OCC], 0
    mov dword [rsp+AD_OCC+4], 0
    mov dword [rsp+AD_OCC+8], 0
    mov dword [rsp+AD_OCC+12], 0
    lea rbx, [aac_lay]
    shl eax, 3
    add rbx, rax
    movzx ebp, byte [rbx]           ; quanti
    mov r14d, 1
.ly:
    cmp r14d, ebp
    jg .lay
    movzx edi, byte [rbx+r14]
    mov esi, [rsp+AD_OCC+rdi*4]
    inc dword [rsp+AD_OCC+rdi*4]
    call get_el
    inc r14d
    jmp .ly
.lay:
    mov dword [rsp+AD_LAST], -1
    mov dword [rsp+AD_SAMP], 0
    mov dword [rsp+AD_OCC], 0
    mov dword [rsp+AD_OCC+4], 0
    mov dword [rsp+AD_OCC+8], 0
    mov dword [rsp+AD_OCC+12], 0
.el:
    GB 3
    cmp dword [r15+A_err], 0
    jne .err
    cmp eax, 7
    je .eld
    mov ebx, eax                    ; tipo
    GB 4
    mov ebp, eax                    ; tag
    cmp ebx, 3
    ja .other
    cmp ebx, 2
    je .err                         ; CCE: non c'e'
    ; SCE, CPE, LFE
    cmp dword [r15+A_locked], 0
    jne .e1
    cmp dword [r15+A_pce], 0
    jne .e1
    mov eax, [r15+A_lay]
    cmp eax, 2
    jne .e0
    test ebx, ebx
    jz .e0r
    jmp .e1
.e0:
    cmp eax, 1
    jne .e1
    cmp ebx, 1
    jne .e1
    mov dword [r15+A_ps], 0
.e0r:                               ; stereo fatto di due SCE, o mono di un CPE
    mov dword [r15+A_lay], 0
    mov dword [r15+A_nel], 0
    mov dword [r15+A_nch], 0
.e1:
    mov edi, ebx
    cmp dword [r15+A_pce], 0
    je .e2
    mov esi, ebp
    call get_el
    jmp .e3
.e2:
    mov esi, [rsp+AD_OCC+rbx*4]
    inc dword [rsp+AD_OCC+rbx*4]
    call get_el_occ
.e3:
    test eax, eax
    js .err
    mov [rsp+AD_LAST], eax
    shl eax, 4
    lea r14, [r15+A_el+rax]
    mov dword [r14+EL_present], 1
    mov dword [rsp+AD_SAMP], 1024
    mov eax, [r14+EL_ch]
    imul rax, rax, CH_SIZE
    lea rdi, [r15+A_ch+rax]
    cmp ebx, 1
    jne .e4
    lea rsi, [rdi+CH_SIZE]
    call cpe
    jmp .e5
.e4:
    xor esi, esi
    call ics
.e5:
    test eax, eax
    jnz .err
    jmp .elnext
.other:
    cmp ebx, 4
    jne .o5
    call skip_dse
    jmp .elnext
.o5:
    cmp ebx, 5
    jne .fil
    call pce
    cmp dword [r15+A_err], 0
    jne .err
    jmp .elnext
.fil:
    mov eax, ebp                    ; n
    cmp eax, 15
    jne .f1
    GB 8
    add eax, 14
.f1:
    mov [rsp+AD_N], eax
    mov rdx, [r15+A_pos]
    lea rdx, [rdx+rax*8]
    mov [rsp+AD_ENDP], rdx
    cmp rdx, [r15+A_end]
    jg .err
    test eax, eax
    jz .fend
    GB 4
    mov [rsp+AD_T], eax
    test eax, eax
    jnz .f2
    cmp dword [rsp+AD_N], 10
    jl .f2
    cmp dword [r15+A_locked], 0
    jne .f2
    ; EXT_FILL: "libfaac x.y" -> 1024 campioni di ritardo
    GB 13
    xor ebx, ebx
.fb:
    GB 8
    mov [rsp+AD_B+rbx], al
    inc ebx
    cmp ebx, 8
    jl .fb
    mov rax, 'libfaac '
    cmp [rsp+AD_B], rax
    jne .f2
    GB 8
    cmp eax, '0'
    jb .f2
    cmp eax, '9'
    ja .f2
    mov dword [r15+A_skip], 1024
.f2:
    mov eax, [rsp+AD_T]
    cmp eax, 13
    je .f3
    cmp eax, 14
    jne .fend
.f3:
    cmp dword [rsp+AD_LAST], 0
    jl .fend
    mov eax, [r15+A_sbr]
    test eax, eax
    jz .fend
    cmp eax, -1
    jne .f5
    cmp dword [r15+A_locked], 0
    jne .fend                       ; SBR implicito dopo il primo fotogramma: si ignora
    mov dword [r15+A_sbr], 1
    cmp dword [r15+A_ps], -1
    jne .f5
    cmp dword [r15+A_nch], 1
    jne .f5
    mov dword [r15+A_ps], 1
.f5:
    mov rdi, r15
    mov esi, [rsp+AD_LAST]
    shl esi, 4
    lea rsi, [r15+A_el+rsi]
    xor edx, edx
    cmp dword [rsp+AD_T], 14
    sete dl
    mov ecx, [rsp+AD_N]
    call sbr_extension
    test eax, eax
    jnz .err
.fend:
    mov rax, [rsp+AD_ENDP]
    mov [r15+A_pos], rax
.elnext:
    mov rax, [r15+A_end]
    sub rax, [r15+A_pos]
    cmp rax, 3
    jl .err
    jmp .el
.eld:
    xor eax, eax
    cmp dword [rsp+AD_SAMP], 0
    je .out0
    mov dword [r15+A_locked], 1
    xor ebx, ebx                    ; e
.fe:
    cmp ebx, [r15+A_nel]
    jge .fed
    mov eax, ebx
    shl eax, 4
    lea r14, [r15+A_el+rax]
    mov eax, [r14+EL_ch]
    imul rax, rax, CH_SIZE
    lea r12, [r15+A_ch+rax]         ; primo canale
    mov ebp, 1
    cmp dword [r14+EL_type], 1
    jne .fe1
    mov ebp, 2
.fe1:
    cmp dword [r14+EL_present], 0
    jne .fe3
    ; elemento assente: silenzio
    mov rdi, r12
.fe2:
    push rdi
    add rdi, CH_out
    xor eax, eax
    mov ecx, 2048
    rep stosq
    pop rdi
    add rdi, CH_SIZE
    dec ebp
    jnz .fe2
    jmp .fen
.fe3:
    mov r13, r12
.fe4:
    cmp dword [r13+CH_tns_on], 0
    je .fe5
    mov rdi, r13
    call tns_apply
.fe5:
    mov rdi, r13
    call imdct_window
    add r13, CH_SIZE
    dec ebp
    jnz .fe4
    cmp dword [r15+A_sbr], 1
    jne .fe6
    mov rdi, r15
    mov rsi, r14
    call sbr_apply
.fe6:
    mov dword [r14+EL_present], 0
.fen:
    inc ebx
    jmp .fe
.fed:
    mov r12d, 1024                  ; len2
    cmp dword [r15+A_sbr], 1
    jne .g1
    mov r12d, 2048
.g1:
    mov r13d, [r15+A_nch]           ; nch
    cmp dword [r15+A_ps], 1
    jne .g2
    cmp r13d, 1
    jne .g2
    mov r13d, 2
.g2:
    mov [r15+A_out_ch], r13d
    mov eax, [r15+A_rate]
    cmp dword [r15+A_sbr], 1
    jne .g3
    add eax, eax
.g3:
    mov [r15+A_out_rate], eax
    mov [r15+A_out_len], r12d
    mov r14d, [r15+A_skip]          ; sk
    cmp r14d, r12d
    jle .g4
    mov r14d, r12d
.g4:
    sub [r15+A_skip], r14d
    sub r12d, r14d
    mov rdi, [rsp+AD_OUT]
    xor ebx, ebx                    ; c
    movsd xmm6, [c_hi16]
    movsd xmm7, [c_lo16]
.oc:
    cmp ebx, r13d
    jge .ocd
    mov eax, ebx                    ; canale sorgente
    mov ecx, [r15+A_lay]
    cmp ecx, 3
    jb .oc1
    cmp ecx, 6
    ja .oc1
    cmp r13d, ecx
    jne .oc1
    lea rdx, [aac_order]
    imul ecx, ecx, 6
    add rdx, rcx
    movzx eax, byte [rdx+rbx]
.oc1:
    imul rax, rax, CH_SIZE
    lea rsi, [r15+A_ch+CH_out+rax]
    lea rsi, [rsi+r14*8]
    lea rdx, [rdi+rbx*2]
    mov ecx, r12d
    test ecx, ecx
    jz .ocn
.on:
    movsd xmm0, [rsi]
    minsd xmm0, xmm6
    maxsd xmm0, xmm7
    cvtsd2si eax, xmm0
    cmp eax, 32767
    jle .on1
    mov eax, 32767
.on1:
    cmp eax, -32768
    jge .on2
    mov eax, -32768
.on2:
    mov [rdx], ax
    add rsi, 8
    lea rdx, [rdx+r13*2]
    dec ecx
    jnz .on
.ocn:
    inc ebx
    jmp .oc
.ocd:
    mov eax, r12d
    mov ecx, r13d
    mov edx, [r15+A_out_rate]
    jmp .ret
.out0:
    mov ecx, [r15+A_out_ch]
    mov edx, [r15+A_out_rate]
    jmp .ret
.err:
    mov eax, -1
    xor ecx, ecx
    xor edx, edx
.ret:
    add rsp, AD_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
