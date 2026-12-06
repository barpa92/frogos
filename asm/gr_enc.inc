; =============================================================================
;  gr_enc.inc - gracida: codifica delle istruzioni x86-64 (e 32/16 bit).
;  Ogni gestore riempie lo stato "e_*" (prefissi, REX, opcode, ModRM, SIB,
;  spiazzamento, immediato, salto) e chiama e_emit, che scrive i byte e le
;  rilocazioni. Le scelte (forma corta dei salti, imm8 con segno, ...) sono
;  quelle di NASM con -Ox, perche' l'uscita sia identica.
; =============================================================================

H_FIXED     equ 1
H_ALU       equ 2
H_SHIFT     equ 3
H_UNARY     equ 4
H_INCDEC    equ 5
H_MOV       equ 6
H_TEST      equ 7
H_XCHG      equ 8
H_LEA       equ 9
H_MOVX      equ 10
H_MOVSXD    equ 11
H_PUSH      equ 12
H_POP       equ 13
H_JMP       equ 14
H_CALL      equ 15
H_JCC       equ 16
H_LOOP      equ 17
H_IMUL      equ 18
H_BT        equ 19
H_RRM0F     equ 20
H_SETCC     equ 21
H_BSWAP     equ 22
H_SHXD      equ 23
H_IN        equ 24
H_OUT       equ 25
H_RET       equ 26
H_INT       equ 27
H_SSE       equ 28
H_SSEMOV    equ 29
H_SSESHIFT  equ 30
H_CVTI2F    equ 31
H_CVTF2I    equ 32
H_MOVQ      equ 33
H_MOVD      equ 34
H_FPU       equ 35
H_M0F       equ 36
H_XADD      equ 37
H_ENTER     equ 38
H_GPRXMM    equ 39
H_PINSRW    equ 40
H_MOVBE     equ 41
H_CRC32     equ 42
H_MOVNTI    equ 43
H_STRSSE    equ 44
H_MAX       equ 45

; tipi di rilocazione ELF x86-64
R_64        equ 1
R_PC32      equ 2
R_32        equ 10
R_32S       equ 11
R_16        equ 12
R_PC16      equ 13
R_8         equ 14
R_PC8       equ 15

DK_ABS      equ 0               ; spiazzamento assoluto, rilocazione a 32 bit senza segno
DK_ABSS     equ 1               ; ... con segno (indirizzi a 64 bit)
DK_RIP      equ 2               ; relativo a rip

section .bss
alignb 8
bits_:      resq 1              ; 16, 32, 64
def_rel:    resq 1
insn_kw:    resq 1              ; voce della parola chiave dell'istruzione
; prefissi scritti nella riga
pf_lock:    resb 1
pf_rep:     resb 1
pf_seg:     resb 1
pf_osz:     resb 1              ; o16/o32/o64
pf_asz:     resb 1              ; a16/a32/a64
alignb 8
; stato della codifica (azzerato da e_reset)
e_start:
e_osz:      resb 1
e_asz:      resb 1
e_mand:     resb 1
e_rex:      resb 1
e_rexneed:  resb 1
e_rexbad:   resb 1
e_opn:      resb 1
e_op:       resb 3
e_hasmodrm: resb 1
e_modrm:    resb 1
e_hassib:   resb 1
e_sib:      resb 1
e_dispsz:   resb 1
e_dispkind: resb 1
e_immsz:    resb 1
e_immsig:   resb 1
e_imm2sz:   resb 1
e_relsz:    resb 1
e_seg:      resb 1
e_pre:      resb 1              ; un byte prima di tutto (9B di fstcw)
alignb 8
e_disp:     resq 1              ; EV dello spiazzamento
e_imm:      resq 1              ; EV dell'immediato
e_rel:      resq 1              ; EV della destinazione del salto
e_imm2:     resq 1              ; secondo immediato (costante)
e_end:
ebuf:       resb 32
ev_tmp:     resb EV_SIZE
ev_tmp2:    resb EV_SIZE

section .text

e_reset:
    lea rdi, [e_start]
    mov ecx, e_end - e_start
    xor eax, eax
    rep stosb
    ret

; e_opsize(eax = dimensione in byte): 66 o REX.W secondo il modo
e_opsize:
    cmp eax, 1
    je .r
    cmp qword [bits_], 16
    je .b16
    cmp eax, 2
    je .o
    cmp eax, 8
    jne .r
    cmp qword [bits_], 64
    jne .bad64
    or byte [e_rex], 8
.r: ret
.b16:
    cmp eax, 4
    je .o
    cmp eax, 8
    je .bad64
    ret
.o: mov byte [e_osz], 1
    ret
.bad64:
    lea rdi, [e_no64]
    jmp asm_error

; e_regbits(ax = registro, ecx = 0 per reg, 1 per rm): REX.R/B, controlli sugli 8 bit
; -> eax = numero & 7
e_regbits:
    test al, 8
    jz .lo
    cmp qword [bits_], 64
    jne .bad
    test ecx, ecx
    jnz .b
    or byte [e_rex], 4
    jmp .lo
.b: or byte [e_rex], 1
.lo:
    cmp ah, RC_R8
    jne .n8
    test al, RG_HIGH
    jz .n1
    mov byte [e_rexbad], 1
.n1:
    test al, RG_REX
    jz .n8
    mov byte [e_rexneed], 1
.n8:
    cmp ah, RC_R64
    jne .n64
    cmp qword [bits_], 64
    jne .bad
.n64:
    and eax, 7
    ret
.bad:
    push rdi
    lea rdi, [e_no64]
    call asm_error
    pop rdi
    xor eax, eax
    ret

; e_rr(ax = registro nel campo reg, dx = registro nel campo rm): ModRM 11 reg rm
e_rr:
    push rdx
    xor ecx, ecx
    call e_regbits
    mov r8d, eax
    pop rax
    push r8
    mov ecx, 1
    call e_regbits
    pop r8
    shl r8d, 3
    or eax, r8d
    or eax, 0xc0
    mov [e_modrm], al
    mov byte [e_hasmodrm], 1
    ret

; e_dr(eax = cifra /n, dx = registro rm)
e_dr:
    push rax
    mov eax, edx
    mov ecx, 1
    call e_regbits
    pop r8
    and r8d, 7
    shl r8d, 3
    or eax, r8d
    or eax, 0xc0
    mov [e_modrm], al
    mov byte [e_hasmodrm], 1
    ret

; e_regfield(ax = registro): mette il registro nel campo reg del ModRM gia' fatto
e_regfield:
    xor ecx, ecx
    call e_regbits
    shl eax, 3
    or [e_modrm], al
    ret

; e_rm(rdi = OP, eax = registro o cifra nel campo reg, edx = 1 se eax e' un registro)
; ModRM (e SIB, spiazzamento) per un operando registro o memoria
e_rm:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, eax
    cmp byte [rbx + OP_TYPE], OT_REG
    je .reg
    push rdx
    mov rdi, rbx
    call e_mem
    pop rdx
    test edx, edx
    jz .dig
    mov eax, r12d
    call e_regfield
    jmp .out
.dig:
    mov eax, r12d
    and eax, 7
    shl eax, 3
    or [e_modrm], al
    jmp .out
.reg:
    test edx, edx
    jz .rdig
    mov eax, r12d
    mov dx, [rbx + OP_REG]
    call e_rr
    jmp .out
.rdig:
    mov eax, r12d
    mov dx, [rbx + OP_REG]
    call e_dr
.out:
    pop r12
    pop rbx
    ret

; e_mem(rdi = OP memoria): ModRM (campo reg = 0), SIB, spiazzamento
e_mem:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov byte [e_hasmodrm], 1
    mov al, [rbx + OP_SEGOV]
    test al, al
    jz .noseg
    mov [e_seg], al
.noseg:
    lea rax, [rbx + OP_EV]
    mov [e_disp], rax
    mov r12d, -1                ; base (registro)
    mov r13d, -1                ; indice
    mov r14d, 1                 ; scala
    movzx ecx, byte [rbx + OP_EV + EV_NR]
    test ecx, ecx
    jz .regsok
    cmp ecx, 1
    je .one
    ; due registri: in ordine alfabetico del nome (come NASM), il primo con
    ; moltiplicatore 1 e' la base; poi i suggerimenti possono scambiarli
    movzx r12d, word [rbx + OP_EV + EV_R1]
    mov r14d, [rbx + OP_EV + EV_M1]
    movzx r13d, word [rbx + OP_EV + EV_R2]
    mov r8d, [rbx + OP_EV + EV_M2]
    mov eax, r12d
    call reg_rank
    mov r9d, eax
    mov eax, r13d
    call reg_rank
    cmp r9d, eax
    jbe .ord
    xchg r12d, r13d
    xchg r14d, r8d
.ord:                           ; (r12, r14) prima, (r13, r8) dopo
    cmp r14d, 1
    jne .first_idx
    mov r14d, r8d               ; base = r12, indice = r13 * r8
    jmp .hints
.first_idx:
    cmp r8d, 1
    jne .badea
    xchg r12d, r13d             ; base = il secondo, indice = il primo * r14
.hints:
    cmp r14d, 1
    jne .two_c
    movzx eax, word [rbx + OP_HREG]
    movzx ecx, byte [rbx + OP_HTYPE]
    cmp ecx, 2
    jne .h1
    cmp eax, r12d
    je .hswap
.h1: cmp ecx, 1
    jne .two_c
    cmp eax, r13d
    jne .two_c
.hswap:
    xchg r12d, r13d
.two_c:
    ; indice rsp con scala 1: si scambia
    mov eax, r13d
    and eax, 15
    cmp eax, 4
    jne .regsok
    cmp r14d, 1
    jne .badea
    xchg r12d, r13d
    jmp .regsok
.one:
    movzx eax, word [rbx + OP_EV + EV_R1]
    mov ecx, [rbx + OP_EV + EV_M1]
    test word [rbx + OP_FL], OF_NOSPLIT
    jnz .ns
    cmp ecx, 1
    je .base1
    cmp ecx, 2
    je .split
    cmp ecx, 3
    je .split
    cmp ecx, 5
    je .split
    cmp ecx, 9
    je .split
    jmp .idx
.base1:
    mov r12d, eax
    jmp .regsok
.split:                         ; [r*3] -> [r + r*2]
    mov r12d, eax
    mov r13d, eax
    lea r14d, [rcx - 1]
    jmp .regsok
.ns:
    cmp ecx, 1
    jne .idx
    cmp byte [rbx + OP_EV + EV_H1], 0
    je .base1
.idx:
    mov r13d, eax
    mov r14d, ecx
.regsok:
    ; dimensione dell'indirizzo dai registri
    xor r15d, r15d              ; 0 = predefinita
    mov eax, r12d
    cmp eax, -1
    je .ck2
    call .asz
.ck2:
    mov eax, r13d
    cmp eax, -1
    je .ck3
    call .asz
.ck3:
    ; scala valida?
    cmp r13d, -1
    je .scok
    cmp r14d, 1
    je .scok
    cmp r14d, 2
    je .scok
    cmp r14d, 4
    je .scok
    cmp r14d, 8
    jne .badea
.scok:
    ; nessun registro: assoluto o relativo a rip
    cmp r12d, -1
    jne .hasreg
    cmp r13d, -1
    jne .hasreg
    cmp qword [bits_], 64
    jne .abs32
    cmp byte [e_asz], 0
    jne .abs32
    test word [rbx + OP_FL], OF_ABS
    jnz .abs64
    cmp byte [rbx + OP_EV + EV_SEGK], 0
    je .abs64                   ; un numero: mai relativo a rip
    mov al, [rbx + OP_SEGOV]
    cmp al, 0x64
    je .abs64
    cmp al, 0x65
    je .abs64
    test word [rbx + OP_FL], OF_REL
    jnz .rip
    cmp qword [def_rel], 0
    je .abs64
.rip:
    mov byte [e_modrm], 0x05
    mov byte [e_dispsz], 4
    mov byte [e_dispkind], DK_RIP
    jmp .out
.abs64:
    mov byte [e_modrm], 0x04
    mov byte [e_hassib], 1
    mov byte [e_sib], 0x25
    mov byte [e_dispsz], 4
    mov byte [e_dispkind], DK_ABSS
    jmp .out
.abs32:
    mov byte [e_modrm], 0x05
    mov byte [e_dispsz], 4
    mov byte [e_dispkind], DK_ABS
    jmp .out
.hasreg:
    ; tipo di rilocazione dello spiazzamento: con segno se l'indirizzo e' a 64 bit
    mov byte [e_dispkind], DK_ABS
    cmp qword [bits_], 64
    jne .dk
    cmp byte [e_asz], 0
    jne .dk
    mov byte [e_dispkind], DK_ABSS
.dk:
    ; REX.B / REX.X
    cmp r12d, -1
    je .nob
    test r12d, 8
    jz .nob
    or byte [e_rex], 1
.nob:
    cmp r13d, -1
    je .nox
    test r13d, 8
    jz .nox
    or byte [e_rex], 2
.nox:
    cmp r13d, -1
    jne .sib
    mov eax, r12d
    and eax, 7
    cmp eax, 4
    je .sib
    mov [e_modrm], al           ; mod da decidere
    call .mod
    jmp .out
.sib:
    mov byte [e_hassib], 1
    mov byte [e_modrm], 0x04
    ; scala
    xor eax, eax
    cmp r14d, 2
    jne .s4
    mov eax, 0x40
.s4: cmp r14d, 4
    jne .s8
    mov eax, 0x80
.s8: cmp r14d, 8
    jne .sx
    mov eax, 0xc0
.sx:
    mov ecx, 4 << 3             ; nessun indice
    cmp r13d, -1
    je .si
    mov ecx, r13d
    and ecx, 7
    shl ecx, 3
.si: or eax, ecx
    cmp r12d, -1
    je .nobase
    mov ecx, r12d
    and ecx, 7
    or eax, ecx
    mov [e_sib], al
    mov eax, r12d
    and eax, 7
    call .mod
    jmp .out
.nobase:
    or eax, 5
    mov [e_sib], al
    mov byte [e_dispsz], 4
    jmp .out

; .mod (eax = base & 7): mod secondo lo spiazzamento
.mod:
    cmp byte [rbx + OP_EV + EV_SEGK], 0
    jne .m2
    mov rcx, [rbx + OP_EV + EV_VAL]
    test rcx, rcx
    jnz .m1
    cmp eax, 5
    je .m1
    ret                         ; mod 00
.m1:
    movsx rdx, cl
    cmp rdx, rcx
    jne .m2
    or byte [e_modrm], 0x40
    mov byte [e_dispsz], 1
    ret
.m2:
    or byte [e_modrm], 0x80
    mov byte [e_dispsz], 4
    ret

; .asz (eax = registro): controlla la classe, decide 67
.asz:
    mov ecx, eax
    shr ecx, 8
    cmp ecx, RC_R64
    je .a64
    cmp ecx, RC_R32
    jne .badea_pop
    cmp qword [bits_], 64
    jne .a_ok
    mov byte [e_asz], 1
.a_ok:
    ret
.a64:
    cmp qword [bits_], 64
    jne .badea_pop
    ret
.badea_pop:
    add rsp, 8
.badea:
    lea rdi, [e_badea]
    call asm_error
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; reg_rank(eax = registro) -> eax: posizione del nome in ordine alfabetico
reg_rank:
    mov ecx, eax
    shr ecx, 8
    and eax, 15
    cmp ecx, RC_R64
    je .q
    movzx eax, byte [rank32 + rax]
    ret
.q: movzx eax, byte [rank64 + rax]
    ret

; e_out_bytes(rdi = dati, rsi = n): nella sezione corrente
e_out_bytes:
    mov rax, [cur_sect]
    test rax, rax
    jz .abs
    add [rax + SE_OFF], rsi
    cmp dword [rax + SE_TYPE], 8
    je .nobits
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [rax + SE_DATA]
    jmp buf_put
.nobits:
    cmp qword [nobits_warned], 0
    jne .r
    ret
.abs:
    add [abs_off], rsi
.r: ret

; e_out_zeros(rdi = n)
e_out_zeros:
    mov rax, [cur_sect]
    test rax, rax
    jz .abs
    add [rax + SE_OFF], rdi
    cmp dword [rax + SE_TYPE], 8
    je .r
    mov rsi, rdi
    lea rdi, [rax + SE_DATA]
    jmp buf_zeros
.abs:
    add [abs_off], rdi
.r: ret

; e_reloc(rdi = posizione nella sezione, esi = tipo, rdx = EV, rcx = addendo)
e_reloc:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    mov rax, [cur_sect]
    test rax, rax
    jz .abs
    cmp dword [rax + SE_TYPE], 8
    je .out
    lea rdi, [rax + SE_REL]
    mov esi, RL_SIZE
    call buf_need
    mov [rax + RL_OFF], rbx
    mov [rax + RL_TYPE], r12
    mov rcx, [r13 + EV_SEG]
    mov [rax + RL_SYM], rcx
    mov [rax + RL_ADD], r14
    movzx ecx, byte [r13 + EV_SEGK]
    mov [rax + RL_ISSEC], rcx
    mov rdi, [cur_sect]
    add qword [rdi + SE_REL + BUF_LEN], RL_SIZE
    jmp .out
.abs:
    lea rdi, [e_absreloc]
    call asm_error
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; e_put(rdi = posizione in ebuf, rsi = valore, edx = dimensione)
e_put:
    lea rax, [ebuf + rdi]
    cmp edx, 1
    je .b1
    cmp edx, 2
    je .b2
    cmp edx, 4
    je .b4
    mov [rax], rsi
    ret
.b1: mov [rax], sil
    ret
.b2: mov [rax], si
    ret
.b4: mov [rax], esi
    ret

; e_emit: scrive l'istruzione preparata
e_emit:
    push rbx
    push r12
    push r13
    push r14
    push r15
    lea rbx, [ebuf]
    xor r12d, r12d              ; lunghezza
    mov al, [e_pre]
    test al, al
    jz .p0
    mov [rbx + r12], al
    inc r12
.p0:                            ; ordine di NASM: seg 67 lock 66 rep
.p2:
    mov al, [e_seg]
    test al, al
    jnz .p2s
    mov al, [pf_seg]
    test al, al
    jz .p3
.p2s:
    mov [rbx + r12], al
    inc r12
.p3:
    cmp byte [pf_asz], 0
    je .p3b
    mov byte [e_asz], 1
.p3b:
    cmp byte [e_asz], 0
    je .p4
    mov byte [rbx + r12], 0x67
    inc r12
.p4:
    cmp byte [pf_lock], 0
    je .p4l
    mov byte [rbx + r12], 0xf0
    inc r12
.p4l:
    ; o16/o32/o64 scritti a mano
    movzx eax, byte [pf_osz]
    test eax, eax
    jz .p4b
    cmp eax, 64
    jne .p4a
    or byte [e_rex], 8
    jmp .p4b
.p4a:
    cmp rax, [bits_]
    je .p4b
    cmp eax, 32
    jne .p4c
    cmp qword [bits_], 64
    je .p4b
.p4c:
    mov byte [e_osz], 1
.p4b:
    cmp byte [e_osz], 0
    je .p5
    mov byte [rbx + r12], 0x66
    inc r12
.p5:
    mov al, [pf_rep]
    test al, al
    jz .p5r
    mov [rbx + r12], al
    inc r12
.p5r:
    mov al, [e_mand]
    test al, al
    jz .p6
    mov [rbx + r12], al
    inc r12
.p6:
    mov al, [e_rex]
    test al, al
    jnz .rex
    cmp byte [e_rexneed], 0
    je .p7
.rex:
    cmp byte [e_rexbad], 0
    jne .badrex
    cmp qword [bits_], 64
    jne .badrex
    or al, 0x40
    mov [rbx + r12], al
    inc r12
.p7:
    movzx ecx, byte [e_opn]
    xor edx, edx
.op: cmp edx, ecx
    jae .op_e
    mov al, [e_op + rdx]
    mov [rbx + r12], al
    inc r12
    inc edx
    jmp .op
.op_e:
    cmp byte [e_hasmodrm], 0
    je .p8
    mov al, [e_modrm]
    mov [rbx + r12], al
    inc r12
    cmp byte [e_hassib], 0
    je .p8
    mov al, [e_sib]
    mov [rbx + r12], al
    inc r12
.p8:
    mov r13, r12                ; posizione dello spiazzamento
    movzx eax, byte [e_dispsz]
    add r12, rax
    mov r14, r12                ; posizione dell'immediato (o del salto)
    movzx eax, byte [e_immsz]
    add r12, rax
    mov r15, r12                ; secondo immediato
    movzx eax, byte [e_imm2sz]
    add r12, rax
    movzx eax, byte [e_relsz]
    add r12, rax
    ; ora r12 = lunghezza; posizione di partenza nella sezione
    call cur_off
    push rax                    ; [rsp] = offset dell'istruzione
    ; spiazzamento
    movzx edx, byte [e_dispsz]
    test edx, edx
    jz .nodisp
    mov r8, [e_disp]
    mov rsi, [r8 + EV_VAL]
    cmp byte [e_dispkind], DK_RIP
    je .drip
    cmp byte [r8 + EV_SEGK], 0
    je .dput
    ; rilocazione assoluta
    mov rdi, [rsp]
    add rdi, r13
    mov esi, R_32
    cmp byte [e_dispkind], DK_ABSS
    jne .dr1
    mov esi, R_32S
.dr1:
    mov rdx, r8
    mov rcx, [r8 + EV_VAL]
    call e_reloc
    xor esi, esi
    mov edx, 4
    jmp .dput
.drip:
    cmp byte [r8 + EV_SEGK], 1
    jne .driprel
    mov rax, [r8 + EV_SEG]
    cmp rax, [cur_sect]
    jne .driprel
    mov rax, [rsp]              ; stessa sezione: niente rilocazione
    add rax, r12
    sub rsi, rax
    jmp .dput
.driprel:
    mov rdi, [rsp]
    add rdi, r13
    mov esi, R_PC32
    mov rdx, r8
    mov rcx, [r8 + EV_VAL]
    mov rax, r12
    sub rax, r13
    sub rcx, rax
    call e_reloc
    xor esi, esi
    mov edx, 4
.dput:
    mov rdi, r13
    call e_put
.nodisp:
    ; immediato
    movzx edx, byte [e_immsz]
    test edx, edx
    jz .noimm
    mov r8, [e_imm]
    mov rsi, [r8 + EV_VAL]
    cmp byte [r8 + EV_SEGK], 0
    je .iput
    mov rdi, [rsp]
    add rdi, r14
    push rdx
    mov esi, R_8
    cmp edx, 1
    je .ir
    mov esi, R_16
    cmp edx, 2
    je .ir
    mov esi, R_64
    cmp edx, 8
    je .ir
    mov esi, R_32
    cmp byte [e_immsig], 0
    je .ir
    mov esi, R_32S
.ir:
    mov rdx, r8
    mov rcx, [r8 + EV_VAL]
    call e_reloc
    pop rdx
    xor esi, esi
.iput:
    mov rdi, r14
    call e_put
.noimm:
    movzx edx, byte [e_imm2sz]
    test edx, edx
    jz .noimm2
    mov rsi, [e_imm2]
    mov rdi, r15
    call e_put
.noimm2:
    ; salto relativo
    movzx edx, byte [e_relsz]
    test edx, edx
    jz .norel
    mov r8, [e_rel]
    mov rsi, [r8 + EV_VAL]
    cmp byte [r8 + EV_SEGK], 1
    jne .rrel
    mov rax, [r8 + EV_SEG]
    cmp rax, [cur_sect]
    jne .rrel
.rsame:
    mov rax, [rsp]
    add rax, r12
    sub rsi, rax
    cmp edx, 1
    jne .rput
    movsx rax, sil
    cmp rax, rsi
    je .rput
    cmp qword [pass], 1
    je .rput
    push rdx
    push rsi
    lea rdi, [e_shortrange]
    call asm_error
    pop rsi
    pop rdx
    jmp .rput
.rrel:
    cmp byte [r8 + EV_SEGK], 0
    je .rsame                   ; indirizzo assoluto
    push rdx
    mov rdi, [rsp + 8]
    add rdi, r15
    mov esi, R_PC32
    cmp edx, 4
    je .rr2
    mov esi, R_PC8
.rr2:
    mov rcx, [r8 + EV_VAL]
    sub rcx, rdx
    mov rdx, r8
    call e_reloc
    pop rdx
    xor esi, esi
.rput:
    mov rdi, r15
    call e_put
.norel:
    pop rax
    mov rdi, rbx
    mov rsi, r12
    call e_out_bytes
    jmp .out
.badrex:
    lea rdi, [e_rexbad_m]
    call asm_error
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; cur_off -> rax = posizione corrente ($)
cur_off:
    mov rax, [cur_sect]
    test rax, rax
    jz .abs
    mov rax, [rax + SE_OFF]
    ret
.abs:
    mov rax, [abs_off]
    ret

; ---------------------------------------------------------------------------
;  aiuti per i gestori

; op_size(rdi = OP) -> eax = dimensione (registro o esplicita), 0 se ignota
op_size:
    cmp byte [rdi + OP_TYPE], OT_REG
    je .reg
    movzx eax, byte [rdi + OP_SIZE]
    ret
.reg:
    movzx eax, byte [rdi + OP_REG + 1]
    movzx eax, byte [regsize + rax]
    ret

; is_gpr(rdi = OP) -> ZF=1 se e' un registro generale
is_gpr:
    cmp byte [rdi + OP_TYPE], OT_REG
    jne .r
    movzx eax, byte [rdi + OP_REG + 1]
    cmp eax, RC_R8
    jb .no
    cmp eax, RC_R64
    ja .no
    cmp eax, eax
    ret
.no: cmp eax, -1                ; ZF = 0
.r: ret

; is_rm(rdi = OP) -> ZF=1 se registro generale o memoria
is_rm:
    cmp byte [rdi + OP_TYPE], OT_MEM
    je .r
    jmp is_gpr
.r: ret

; is_xmm(rdi = OP) -> ZF=1
is_xmm:
    cmp byte [rdi + OP_TYPE], OT_REG
    jne .r
    cmp byte [rdi + OP_REG + 1], RC_XMM
.r: ret

; is_xm(rdi = OP) -> ZF=1 se xmm o memoria
is_xm:
    cmp byte [rdi + OP_TYPE], OT_MEM
    je .r
    jmp is_xmm
.r: ret

; is_acc(rdi = OP) -> ZF=1 se al/ax/eax/rax
is_acc:
    cmp byte [rdi + OP_TYPE], OT_REG
    jne .r
    movzx eax, byte [rdi + OP_REG + 1]
    cmp eax, RC_R8
    jb .no
    cmp eax, RC_R64
    ja .no
    cmp byte [rdi + OP_REG], 0
.r: ret
.no: cmp eax, -1
    ret

; imm_sbyte(rdi = OP immediato, esi = dimensione dell'operazione) -> CF=1 se sta in imm8 con segno
; (come NASM: valore noto e senza rilocazione, troncato a 16 o 32 bit)
imm_sbyte:
    test word [rdi + OP_FL], OF_STRICT
    jnz .no
    cmp byte [rdi + OP_EV + EV_SEGK], 0
    jne .no
    mov rax, [rdi + OP_EV + EV_VAL]
    add rax, 128
    cmp esi, 2
    je .w
    cmp eax, 255
    ja .no
    stc
    ret
.w: movzx eax, ax
    cmp eax, 255
    ja .no
    stc
    ret
.no: clc
    ret

; e_set_imm(rdi = OP, esi = dimensione, edx = con segno (32S))
e_set_imm:
    lea rax, [rdi + OP_EV]
    mov [e_imm], rax
    mov [e_immsz], sil
    mov [e_immsig], dl
    ret

; e_op1/e_op2/e_op3
e_op1:
    mov [e_op], al
    mov byte [e_opn], 1
    ret
e_op2:                          ; al, ah
    mov [e_op], ax
    mov byte [e_opn], 2
    ret

; e_bad: combinazione di operandi non valida
e_bad:
    lea rdi, [e_badops]
    jmp asm_error

; needsize(eax) -> se 0 errore
e_nosize:
    lea rdi, [e_opsizemiss]
    jmp asm_error

%define OPA ops
%define OPB ops + OP_SIZEOF
%define OPC ops + OP_SIZEOF * 2

; dimensione dell'operazione da due operandi (A, B) -> eax, 0 se ignota
two_size:
    lea rdi, [OPA]
    call op_size
    test eax, eax
    jnz .r
    lea rdi, [OPB]
    call op_size
.r: ret

; ---------------------------------------------------------------------------
;  i gestori: rbx = voce della parola chiave

; tabella dei gestori
section .rodata
alignb 8
handlers:
    dq e_bad, h_fixed, h_alu, h_shift, h_unary, h_incdec, h_mov, h_test, h_xchg, h_lea
    dq h_movx, h_movsxd, h_push, h_pop, h_jmp, h_call, h_jcc, h_loop, h_imul, h_bt
    dq h_rrm0f, h_setcc, h_bswap, h_shxd, h_in, h_out, h_ret, h_int, h_sse, h_ssemov
    dq h_sseshift, h_cvti2f, h_cvtf2i, h_movq, h_movd, h_fpu, h_m0f, h_xadd, h_enter, h_gprxmm
    dq h_pinsrw, e_bad, e_bad, h_movnti, h_strsse
rank64:     db 8, 11, 13, 10, 15, 9, 14, 12, 6, 7, 0, 1, 2, 3, 4, 5
rank32:     db 0, 3, 5, 2, 7, 1, 6, 4, 14, 15, 8, 9, 10, 11, 12, 13
regsize:    db 0, 1, 2, 4, 8, 2, 8, 8, 16, 32, 10, 8
section .text

; encode(rbx = parola chiave): codifica l'istruzione con gli operandi in ops
encode:
    call e_reset
    movzx eax, byte [rbx + KW_P1]
    cmp eax, H_MAX
    jae .bad
    jmp [handlers + rax * 8]
.bad:
    jmp e_bad

h_fixed:
    cmp qword [nops], 0
    jne e_bad
    movzx ecx, byte [rbx + KW_P2]
    lea rsi, [rbx + KW_P3]
    xor edx, edx
    ; un 48 iniziale e' REX.W: va dopo i prefissi (rep)
    cmp byte [rsi], 0x48
    jne .l
    cmp qword [bits_], 64
    jne .bad64
    or byte [e_rex], 8
    inc rsi
    dec ecx
.l: cmp edx, ecx
    jae .e
    mov al, [rsi + rdx]
    mov [e_op + rdx], al
    inc edx
    jmp .l
.e: mov [e_opn], cl
    ; 66 iniziale: prefisso di dimensione (dopo rep, prima di REX)
    cmp byte [e_op], 0x66
    jne .emit
    cmp ecx, 1
    je .emit
    mov byte [e_osz], 1
    mov eax, [e_op + 1]
    mov [e_op], eax
    dec byte [e_opn]
    cmp qword [bits_], 16
    jne .emit
    mov byte [e_osz], 0
.emit:
    ; in modo 16 bit le forme a 32 bit (stosd...) vogliono 66: non gestito
    jmp e_emit
.bad64:
    lea rdi, [e_no64]
    jmp asm_error

; --- add or adc sbb and sub xor cmp
h_alu:
    cmp qword [nops], 2
    jne e_bad
    movzx r12d, byte [rbx + KW_P2]
    shl r12d, 3                 ; opcode base
    call two_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    lea rdi, [OPB]
    cmp byte [rdi + OP_TYPE], OT_IMM
    je .imm
    call is_gpr
    je .rmr
    ; reg, mem
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    cmp byte [OPB + OP_TYPE], OT_MEM
    jne e_bad
    lea eax, [r12 + 3]
    cmp r13d, 1
    jne .b1
    lea eax, [r12 + 2]
.b1: call e_op1
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.rmr:                           ; r/m, reg
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea eax, [r12 + 1]
    cmp r13d, 1
    jne .b2
    mov eax, r12d
.b2: call e_op1
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.imm:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    cmp r13d, 1
    je .imm8
    lea rdi, [OPB]
    mov esi, r13d
    call imm_sbyte
    jc .ib
    lea rdi, [OPA]
    call is_acc
    jne .i81
    lea eax, [r12 + 5]          ; eax, imm32
    call e_op1
    jmp .iw
.i81:
    mov eax, 0x81
    call e_op1
    lea rdi, [OPA]
    mov eax, [rbx + KW_P2]
    xor edx, edx
    call e_rm
.iw:
    mov esi, r13d
    cmp esi, 8
    jne .iw2
    mov esi, 4
.iw2:
    xor edx, edx
    cmp r13d, 8
    sete dl
    lea rdi, [OPB]
    call e_set_imm
    jmp e_emit
.ib:
    mov eax, 0x83
    call e_op1
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
    lea rdi, [OPB]
    mov esi, 1
    mov edx, 1
    call e_set_imm
    jmp e_emit
.imm8:
    lea rdi, [OPA]
    call is_acc
    jne .i80
    lea eax, [r12 + 4]
    call e_op1
    jmp .ib8
.i80:
    mov eax, 0x80
    call e_op1
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
.ib8:
    lea rdi, [OPB]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp e_emit

; --- rol ror rcl rcr shl shr sar
h_shift:
    mov rax, [nops]
    cmp eax, 1
    je .one
    cmp eax, 2
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    lea rdi, [OPB]
    cmp byte [rdi + OP_TYPE], OT_IMM
    je .imm
    ; per cl
    cmp byte [rdi + OP_TYPE], OT_REG
    jne e_bad
    cmp word [rdi + OP_REG], (RC_R8 << 8) | 1
    jne e_bad
    mov eax, 0xd3
    cmp r13d, 1
    jne .c1
    mov eax, 0xd2
.c1: call e_op1
    jmp .rm
.imm:
    ; per 1: D0/D1 (se il valore e' noto e vale 1)
    test word [rdi + OP_FL], OF_STRICT
    jnz .ib
    cmp byte [rdi + OP_EV + EV_SEGK], 0
    jne .ib
    cmp qword [rdi + OP_EV + EV_VAL], 1
    jne .ib
    cmp byte [rdi + OP_EV + EV_UNK], 0
    jne .ib
    mov eax, 0xd1
    cmp r13d, 1
    jne .o1
    mov eax, 0xd0
.o1: call e_op1
    jmp .rm
.ib:
    mov eax, 0xc1
    cmp r13d, 1
    jne .o2
    mov eax, 0xc0
.o2: call e_op1
    lea rdi, [OPB]
    mov esi, 1
    xor edx, edx
    call e_set_imm
.rm:
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
    jmp e_emit
.one:                           ; shl eax = shl eax, 1
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    mov eax, 0xd1
    cmp r13d, 1
    jne .o3
    mov eax, 0xd0
.o3: call e_op1
    jmp .rm

; --- not neg mul div idiv (e imul a un operando)
h_unary:
    cmp qword [nops], 1
    jne e_bad
h_unary1:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    mov eax, 0xf7
    cmp r13d, 1
    jne .o
    mov eax, 0xf6
.o: call e_op1
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
    jmp e_emit

; --- inc dec
h_incdec:
    cmp qword [nops], 1
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    ; in modo 32/16 bit: 40+r / 48+r per i registri
    cmp qword [bits_], 64
    je .ff
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .ff
    cmp r13d, 1
    je .ff
    movzx eax, byte [OPA + OP_REG]
    and eax, 7
    movzx ecx, byte [rbx + KW_P2]
    shl ecx, 3
    lea eax, [rax + rcx + 0x40]
    call e_op1
    jmp e_emit
.ff:
    mov eax, 0xff
    cmp r13d, 1
    jne .o
    mov eax, 0xfe
.o: call e_op1
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
    jmp e_emit

; --- mov
h_mov:
    cmp qword [nops], 2
    jne e_bad
    ; registri speciali
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .a_ok
    movzx eax, byte [OPA + OP_REG + 1]
    cmp eax, RC_SREG
    je .to_sreg
    cmp eax, RC_CR
    je .to_cr
    cmp eax, RC_DR
    je .to_dr
.a_ok:
    cmp byte [OPB + OP_TYPE], OT_REG
    jne .b_ok
    movzx eax, byte [OPB + OP_REG + 1]
    cmp eax, RC_SREG
    je .from_sreg
    cmp eax, RC_CR
    je .from_cr
    cmp eax, RC_DR
    je .from_dr
.b_ok:
    call two_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    cmp byte [OPB + OP_TYPE], OT_IMM
    je .imm
    lea rdi, [OPB]
    call is_gpr
    je .rmr
    ; reg, mem
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    cmp byte [OPB + OP_TYPE], OT_MEM
    jne e_bad
    mov eax, r13d
    call e_opsize
    lea rdi, [OPA]
    lea rsi, [OPB]
    mov edx, 0xa0
    call .moffs
    jc e_emit
    mov eax, 0x8b
    cmp r13d, 1
    jne .b1
    mov eax, 0x8a
.b1: call e_op1
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.rmr:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    mov eax, r13d
    call e_opsize
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne .rmr2
    lea rdi, [OPB]
    lea rsi, [OPA]
    mov edx, 0xa2
    call .moffs
    jc e_emit
.rmr2:
    mov eax, 0x89
    cmp r13d, 1
    jne .b2
    mov eax, 0x88
.b2: call e_op1
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.imm:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .immm
    ; registro, immediato
    cmp r13d, 8
    jne .ri
    ; 64 bit: B8 id (zero esteso) se sta in 32 bit senza segno, C7 se con segno, B8 io altrimenti
    test word [OPB + OP_FL], OF_STRICT
    jnz .ri64s
    cmp byte [OPB + OP_EV + EV_SEGK], 0
    jne .ri64
    mov rax, [OPB + OP_EV + EV_VAL]
    mov rcx, rax
    shr rcx, 32
    jz .ri32
    movsxd rcx, eax
    cmp rcx, rax
    jne .ri64
    ; C7 /0 id con segno
    mov eax, 8
    call e_opsize
    mov eax, 0xc7
    call e_op1
    lea rdi, [OPA]
    xor eax, eax
    xor edx, edx
    call e_rm
    lea rdi, [OPB]
    mov esi, 4
    mov edx, 1
    call e_set_imm
    jmp e_emit
.ri64s:                         ; strict qword: B8 io; strict dword: C7
    cmp byte [OPB + OP_SIZE], 4
    jne .ri64
    mov eax, 8
    call e_opsize
    mov eax, 0xc7
    call e_op1
    lea rdi, [OPA]
    xor eax, eax
    xor edx, edx
    call e_rm
    lea rdi, [OPB]
    mov esi, 4
    mov edx, 1
    call e_set_imm
    jmp e_emit
.ri32:
    mov r13d, 4
    jmp .ri
.ri64:
.ri:
    mov eax, r13d
    call e_opsize
    movzx eax, byte [OPA + OP_REG]
    xor ecx, ecx
    push rax
    mov ax, [OPA + OP_REG]
    mov ecx, 1
    call e_regbits
    pop rcx
    mov ecx, 0xb8
    cmp r13d, 1
    jne .rb
    mov ecx, 0xb0
.rb: add eax, ecx
    call e_op1
    lea rdi, [OPB]
    mov esi, r13d
    xor edx, edx
    call e_set_imm
    jmp e_emit
.immm:
    mov eax, r13d
    call e_opsize
    mov eax, 0xc7
    cmp r13d, 1
    jne .m1
    mov eax, 0xc6
.m1: call e_op1
    lea rdi, [OPA]
    xor eax, eax
    xor edx, edx
    call e_rm
    mov esi, r13d
    xor edx, edx
    cmp esi, 8
    jne .m2
    mov esi, 4
    mov edx, 1
.m2: lea rdi, [OPB]
    call e_set_imm
    jmp e_emit
.to_sreg:                       ; mov sreg, r/m16: 8E (senza 66)
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    mov eax, 0x8e
    call e_op1
    lea rdi, [OPB]
    movzx eax, byte [OPA + OP_REG]
    xor edx, edx
    call e_rm
    jmp e_emit
.from_sreg:                     ; mov r/m, sreg: 8C
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .fs1
    call e_opsize
.fs1:
    mov eax, 0x8c
    call e_op1
    lea rdi, [OPA]
    movzx eax, byte [OPB + OP_REG]
    xor edx, edx
    call e_rm
    jmp e_emit
.to_cr:
    mov eax, 0x0f | (0x22 << 8)
    lea rdi, [OPB]
    mov dx, [OPA + OP_REG]
    jmp .crx
.to_dr:
    mov eax, 0x0f | (0x23 << 8)
    lea rdi, [OPB]
    mov dx, [OPA + OP_REG]
    jmp .crx
.from_cr:
    mov eax, 0x0f | (0x20 << 8)
    lea rdi, [OPA]
    mov dx, [OPB + OP_REG]
    jmp .crx
.from_dr:
    mov eax, 0x0f | (0x21 << 8)
    lea rdi, [OPA]
    mov dx, [OPB + OP_REG]
.crx:                           ; rdi = registro generale, dx = cr/dr
    push rdi
    push rdx
    call e_op2
    pop rdx
    pop rdi
    mov ax, dx
    and eax, 15
    cmp eax, 8
    jb .crlo
    or byte [e_rex], 4
.crlo:
    and eax, 7
    push rax
    mov dx, [rdi + OP_REG]
    mov eax, edx
    mov ecx, 1
    call e_regbits
    pop rcx
    shl ecx, 3
    or eax, ecx
    or eax, 0xc0
    mov [e_modrm], al
    mov byte [e_hasmodrm], 1
    jmp e_emit

; .moffs(rdi = registro, rsi = memoria, edx = opcode base A0/A2): in modo 32/16 bit
; mov al/ax/eax, [indirizzo] usa A0-A3 (come NASM). CF = fatto
.moffs:
    cmp qword [bits_], 64
    je .mo_no
    push rsi
    push rdx
    call is_acc
    pop rdx
    pop rsi
    jne .mo_no
    cmp byte [rsi + OP_EV + EV_NR], 0
    jne .mo_no
    movzx eax, byte [rdi + OP_REG + 1]
    cmp eax, RC_R8
    je .mo8
    inc edx
.mo8:
    mov eax, edx
    push rsi
    call e_op1
    pop rsi
    mov al, [rsi + OP_SEGOV]
    test al, al
    jz .mo2
    mov [e_seg], al
.mo2:
    lea rax, [rsi + OP_EV]
    mov [e_disp], rax
    mov byte [e_dispsz], 4
    mov byte [e_dispkind], DK_ABS
    cmp qword [bits_], 16
    jne .mo3
    mov byte [e_dispsz], 2
.mo3:
    stc
    ret
.mo_no:
    clc
    ret

; --- test
h_test:
    cmp qword [nops], 2
    jne e_bad
    call two_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    cmp byte [OPB + OP_TYPE], OT_IMM
    je .imm
    ; test reg, mem -> come test mem, reg
    lea rdi, [OPB]
    call is_gpr
    je .rmr
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    cmp byte [OPB + OP_TYPE], OT_MEM
    jne e_bad
    lea rsi, [OPB]
    lea rdi, [OPA]
    jmp .go
.rmr:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    lea rsi, [OPB]
.go:                            ; rdi = r/m, rsi = registro
    push rdi
    push rsi
    mov eax, 0x85
    cmp r13d, 1
    jne .b
    mov eax, 0x84
.b: call e_op1
    pop rsi
    pop rdi
    mov ax, [rsi + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.imm:
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call is_acc
    jne .f7
    mov eax, 0xa9
    cmp r13d, 1
    jne .a1
    mov eax, 0xa8
.a1: call e_op1
    jmp .iw
.f7:
    mov eax, 0xf7
    cmp r13d, 1
    jne .f6
    mov eax, 0xf6
.f6: call e_op1
    lea rdi, [OPA]
    xor eax, eax
    xor edx, edx
    call e_rm
.iw:
    mov esi, r13d
    xor edx, edx
    cmp esi, 8
    jne .iw2
    mov esi, 4
    mov edx, 1
.iw2:
    lea rdi, [OPB]
    call e_set_imm
    jmp e_emit

; --- xchg
h_xchg:
    cmp qword [nops], 2
    jne e_bad
    call two_size
    test eax, eax
    jz e_nosize
    mov r13d, eax
    call e_opsize
    lea rdi, [OPA]
    call is_gpr
    jne .mem_a
    lea rdi, [OPB]
    call is_gpr
    jne .mem_b
    ; registro, registro: 90+r se uno e' l'accumulatore (non xchg eax,eax a 64 bit)
    cmp r13d, 1
    je .rr
    movzx eax, byte [OPA + OP_REG]
    movzx ecx, byte [OPB + OP_REG]
    test eax, eax
    jz .acc_a
    test ecx, ecx
    jnz .rr
    mov dx, [OPA + OP_REG]
    jmp .acc
.acc_a:
    mov dx, [OPB + OP_REG]
    test ecx, ecx
    jnz .acc
    cmp r13d, 4                 ; xchg eax, eax: a 64 bit 87 C0 (90 e' nop)
    jne .acc
    cmp qword [bits_], 64
    je .rr
.acc:
    mov eax, edx
    mov ecx, 1
    call e_regbits
    add eax, 0x90
    call e_op1
    jmp e_emit
.rr:                            ; 86/87: reg = primo, rm = secondo
    mov eax, 0x87
    cmp r13d, 1
    jne .r1
    mov eax, 0x86
.r1: call e_op1
    mov ax, [OPA + OP_REG]
    mov dx, [OPB + OP_REG]
    call e_rr
    jmp e_emit
.mem_a:                         ; xchg mem, reg
    lea rdi, [OPB]
    call is_gpr
    jne e_bad
    lea rdi, [OPA]
    lea rsi, [OPB]
    jmp .m
.mem_b:
    lea rdi, [OPB]
    lea rsi, [OPA]
.m: cmp byte [rdi + OP_TYPE], OT_MEM
    jne e_bad
    push rdi
    push rsi
    mov eax, 0x87
    cmp r13d, 1
    jne .m1
    mov eax, 0x86
.m1: call e_op1
    pop rsi
    pop rdi
    mov ax, [rsi + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- lea
h_lea:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    cmp byte [OPB + OP_TYPE], OT_MEM
    jne e_bad
    lea rdi, [OPA]
    call op_size
    call e_opsize
    mov eax, 0x8d
    call e_op1
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- movzx movsx
h_movx:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    cmp byte [rbx + KW_P2], 0xbe
    jne .gen
    call movsx_acc              ; movsx eax, ax -> cwde (come NASM)
    jnc e_emit
.gen:
    lea rdi, [OPA]
    call op_size
    call e_opsize
    lea rdi, [OPB]
    call op_size
    movzx ecx, byte [rbx + KW_P2]
    cmp eax, 2
    jne .b
    inc ecx
.b: mov eax, 0x0f
    mov ah, cl
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; movsx_acc: se la forma e' acc, acc della meta' -> prepara 98 (cbw/cwde/cdqe), CF = no
movsx_acc:
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .no
    cmp byte [OPB + OP_TYPE], OT_REG
    jne .no
    cmp byte [OPA + OP_REG], 0
    jne .no
    cmp byte [OPB + OP_REG], 0
    jne .no
    lea rdi, [OPB]
    call op_size
    mov ecx, eax
    lea rdi, [OPA]
    call op_size
    add ecx, ecx
    cmp eax, ecx
    jne .no
    call e_opsize
    mov eax, 0x98
    call e_op1
    clc
    ret
.no: stc
    ret

; --- movsxd
h_movsxd:
    cmp qword [nops], 2
    jne e_bad
    call movsx_acc              ; movsxd rax, eax -> cdqe
    jnc e_emit
    lea rdi, [OPA]
    call op_size
    call e_opsize
    mov eax, 0x63
    call e_op1
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- push / pop
h_push:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_IMM
    je .imm
    mov r12d, 0x50
    mov r13d, 0xff
    mov r14d, 6
    jmp pushpop
.imm:
    movzx eax, byte [OPA + OP_SIZE]
    cmp eax, 2
    jne .i1
    call e_opsize
.i1:
    mov esi, 4
    cmp eax, 2
    jne .i2
    mov esi, 2
.i2:
    cmp qword [bits_], 16
    jne .i3
    cmp eax, 4
    je .i3
    mov esi, 2
.i3:
    push rsi
    lea rdi, [OPA]
    call imm_sbyte
    pop rsi
    jc .ib
    mov eax, 0x68
    call e_op1
    lea rdi, [OPA]
    xor edx, edx
    cmp qword [bits_], 64
    sete dl
    call e_set_imm
    jmp e_emit
.ib:
    mov eax, 0x6a
    call e_op1
    lea rdi, [OPA]
    mov esi, 1
    mov edx, 1
    call e_set_imm
    jmp e_emit

h_pop:
    cmp qword [nops], 1
    jne e_bad
    mov r12d, 0x58
    mov r13d, 0x8f
    xor r14d, r14d
pushpop:
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .mem
    movzx eax, byte [OPA + OP_REG + 1]
    cmp eax, RC_SREG
    je .sreg
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPA]
    call op_size
    call .sz
    mov ax, [OPA + OP_REG]
    mov ecx, 1
    call e_regbits
    add eax, r12d
    call e_op1
    jmp e_emit
.mem:
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne e_bad
    movzx eax, byte [OPA + OP_SIZE]
    call .sz
    mov eax, r13d
    call e_op1
    lea rdi, [OPA]
    mov eax, r14d
    xor edx, edx
    call e_rm
    jmp e_emit
.sz:                            ; 16 bit -> 66; la dimensione naturale non vuole nulla
    cmp eax, 2
    jne .sz1
    cmp qword [bits_], 16
    je .szr
    mov byte [e_osz], 1
    ret
.sz1:
    cmp eax, 4
    jne .szr
    cmp qword [bits_], 16
    jne .szr
    mov byte [e_osz], 1
.szr:
    ret
.sreg:                          ; push/pop fs, gs (e es cs ss ds a 32 bit)
    movzx eax, byte [OPA + OP_REG]
    cmp eax, 4
    jae .fsgs
    shl eax, 3
    add eax, 6
    cmp r12d, 0x50
    je .s1
    inc eax
.s1: call e_op1
    jmp e_emit
.fsgs:
    sub eax, 4
    shl eax, 3
    add eax, 0xa0
    cmp r12d, 0x50
    je .s2
    inc eax
.s2: mov ah, al
    mov al, 0x0f
    call e_op2
    jmp e_emit

; --- jmp / call
h_jmp:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_IMM
    je .rel
    cmp byte [OPA + OP_TYPE], OT_FAR
    je .far
    mov r14d, 4
    jmp jmp_rm
.far:
    mov eax, 0xea
    jmp jmp_far
.rel:
    ; corto (EB) o vicino (E9)?
    lea rdi, [OPA]
    mov esi, 2
    call jmp_is_short
    jnc .near
    mov eax, 0xeb
    call e_op1
    lea rax, [OPA + OP_EV]
    mov [e_rel], rax
    mov byte [e_relsz], 1
    jmp e_emit
.near:
    mov eax, 0xe9
    call e_op1
    jmp jmp_rel32

h_call:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_IMM
    je .rel
    cmp byte [OPA + OP_TYPE], OT_FAR
    je .far
    mov r14d, 2
    jmp jmp_rm
.far:
    mov eax, 0x9a
    jmp jmp_far
.rel:
    mov eax, 0xe8
    call e_op1
jmp_rel32:
    lea rax, [OPA + OP_EV]
    mov [e_rel], rax
    mov byte [e_relsz], 4
    cmp qword [bits_], 16
    jne e_emit
    mov byte [e_relsz], 2
    jmp e_emit

jmp_rm:                         ; jmp/call r/m: FF /4, FF /2 (64 bit di default)
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_REG
    jne .m
    lea rdi, [OPA]
    call op_size
    jmp .s
.m: movzx eax, byte [OPA + OP_SIZE]
.s: cmp eax, 2
    jne .s2
    cmp qword [bits_], 16
    je .s2
    mov byte [e_osz], 1
.s2:
    mov eax, 0xff
    call e_op1
    lea rdi, [OPA]
    mov eax, r14d
    xor edx, edx
    call e_rm
    jmp e_emit

jmp_far:                        ; ptr16:32 (o 16:16)
    cmp qword [bits_], 64
    je e_bad
    call e_op1
    lea rax, [OPA + OP_EV]
    mov [e_imm], rax
    mov byte [e_immsz], 4
    cmp qword [bits_], 16
    jne .f
    mov byte [e_immsz], 2
.f: mov rax, [OPA + OP_SEGV]
    mov [e_imm2], rax
    mov byte [e_imm2sz], 2
    jmp e_emit

; jmp_is_short(rdi = OP, esi = lunghezza della forma corta) -> CF = forma corta
jmp_is_short:
    test word [rdi + OP_FL], OF_SHORT
    jnz .yes
    test word [rdi + OP_FL], OF_NEAR | OF_STRICT
    jnz .no
    cmp byte [rdi + OP_EV + EV_UNK], 0
    jne .yes                    ; ottimisti: ancora sconosciuto
    cmp byte [rdi + OP_EV + EV_SEGK], 1
    jne .no
    mov rax, [rdi + OP_EV + EV_SEG]
    cmp rax, [cur_sect]
    jne .no
    push rsi
    call cur_off
    pop rsi
    add rax, rsi
    mov rcx, [rdi + OP_EV + EV_VAL]
    sub rcx, rax
    movsx rax, cl
    cmp rax, rcx
    jne .no
.yes:
    stc
    ret
.no:
    clc
    ret

; --- jcc
h_jcc:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_IMM
    jne e_bad
    lea rdi, [OPA]
    mov esi, 2
    call jmp_is_short
    jnc .near
    movzx eax, byte [rbx + KW_P2]
    add eax, 0x70
    call e_op1
    lea rax, [OPA + OP_EV]
    mov [e_rel], rax
    mov byte [e_relsz], 1
    jmp e_emit
.near:
    movzx eax, byte [rbx + KW_P2]
    add eax, 0x80
    mov ah, al
    mov al, 0x0f
    call e_op2
    jmp jmp_rel32

; --- loop jrcxz
h_loop:
    cmp qword [nops], 1
    jne e_bad
    movzx eax, byte [rbx + KW_P3]
    test eax, eax
    jz .ok
    ; jrcxz (8), jecxz (4), jcxz (2): 67 se non e' la dimensione del modo
    mov ecx, [bits_]
    cmp ecx, 64
    jne .m32
    cmp eax, 8
    je .ok
    cmp eax, 4
    jne e_bad
    mov byte [e_asz], 1
    jmp .ok
.m32:
    shr ecx, 3
    cmp eax, ecx
    je .ok
    cmp eax, 8
    je e_bad
    mov byte [e_asz], 1
.ok:
    movzx eax, byte [rbx + KW_P2]
    call e_op1
    lea rax, [OPA + OP_EV]
    mov [e_rel], rax
    mov byte [e_relsz], 1
    jmp e_emit

; --- imul
h_imul:
    mov rax, [nops]
    cmp eax, 1
    jne .n1
    jmp .one
.n1:
    cmp eax, 2
    je .two
    cmp eax, 3
    jne e_bad
    lea r12, [OPB]
    lea r14, [OPC]
    jmp .three
.two:
    cmp byte [OPB + OP_TYPE], OT_IMM
    jne .rrm
    lea r12, [OPA]              ; imul r, imm = imul r, r, imm
    lea r14, [OPB]
    jmp .three
.rrm:
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    call e_opsize
    mov eax, 0x0f | (0xaf << 8)
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.three:                         ; r12 = r/m, r14 = immediato
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    mov rdi, r12
    call is_rm
    jne e_bad
    cmp byte [r14 + OP_TYPE], OT_IMM
    jne e_bad
    lea rdi, [OPA]
    call op_size
    mov r13d, eax
    call e_opsize
    mov rdi, r14
    mov esi, r13d
    call imm_sbyte
    jc .ib
    mov eax, 0x69
    call e_op1
    mov esi, r13d
    xor edx, edx
    cmp esi, 8
    jne .iw
    mov esi, 4
    mov edx, 1
.iw:
    mov rdi, r14
    call e_set_imm
    jmp .rm
.ib:
    mov eax, 0x6b
    call e_op1
    mov rdi, r14
    mov esi, 1
    mov edx, 1
    call e_set_imm
.rm:
    mov rdi, r12
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.one:
    lea rbx, [kw_imul1]
    jmp h_unary1

; --- bt bts btr btc
h_bt:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    call two_size
    test eax, eax
    jz e_nosize
    call e_opsize
    cmp byte [OPB + OP_TYPE], OT_IMM
    je .imm
    lea rdi, [OPB]
    call is_gpr
    jne e_bad
    movzx eax, byte [rbx + KW_P3]
    mov ah, al
    mov al, 0x0f
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.imm:
    mov eax, 0x0f | (0xba << 8)
    call e_op2
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P2]
    xor edx, edx
    call e_rm
    lea rdi, [OPB]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp e_emit

; --- bsf bsr cmovcc popcnt...: reg, r/m con 0F xx
h_rrm0f:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    mov al, [rbx + KW_P3]
    mov [e_mand], al
    lea rdi, [OPA]
    call op_size
    call e_opsize
    movzx eax, byte [rbx + KW_P2]
    mov ah, al
    mov al, 0x0f
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- setcc
h_setcc:
    cmp qword [nops], 1
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    movzx eax, byte [rbx + KW_P2]
    add eax, 0x90
    mov ah, al
    mov al, 0x0f
    call e_op2
    lea rdi, [OPA]
    xor eax, eax
    xor edx, edx
    call e_rm
    jmp e_emit

; --- bswap
h_bswap:
    cmp qword [nops], 1
    jne e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPA]
    call op_size
    call e_opsize
    mov ax, [OPA + OP_REG]
    mov ecx, 1
    call e_regbits
    add eax, 0xc8
    mov ah, al
    mov al, 0x0f
    call e_op2
    jmp e_emit

; --- shld shrd
h_shxd:
    cmp qword [nops], 3
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPB]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call op_size
    call e_opsize
    movzx ecx, byte [rbx + KW_P2]
    cmp byte [OPC + OP_TYPE], OT_IMM
    je .imm
    inc ecx                     ; per cl
    jmp .go
.imm:
    push rcx
    lea rdi, [OPC]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    pop rcx
.go:
    mov eax, 0x0f
    mov ah, cl
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- in / out
h_in:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    lea rsi, [OPB]
    mov r12d, 0xe4
    jmp inout
h_out:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPB]
    lea rsi, [OPA]
    mov r12d, 0xe6
inout:                          ; rdi = accumulatore, rsi = porta
    push rsi
    push rdi
    call is_acc
    pop rdi
    pop rsi
    jne e_bad
    movzx eax, byte [rdi + OP_REG + 1]
    movzx eax, byte [regsize + rax]
    cmp eax, 8
    je e_bad
    push rsi
    push rax
    call e_opsize
    pop rax
    pop rsi
    cmp eax, 1
    je .b
    inc r12d
.b: cmp byte [rsi + OP_TYPE], OT_IMM
    je .imm
    cmp word [rsi + OP_REG], (RC_R16 << 8) | 2
    jne e_bad
    lea eax, [r12 + 8]
    call e_op1
    jmp e_emit
.imm:
    mov eax, r12d
    push rsi
    call e_op1
    pop rdi
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp e_emit

; --- ret retf
h_ret:
    movzx eax, byte [rbx + KW_P2]
    cmp qword [nops], 0
    je .z
    cmp qword [nops], 1
    jne e_bad
    dec eax                     ; C2 / CA
    call e_op1
    lea rdi, [OPA]
    mov esi, 2
    xor edx, edx
    call e_set_imm
    jmp e_emit
.z: call e_op1
    jmp e_emit

; --- int
h_int:
    cmp qword [nops], 1
    jne e_bad
    mov eax, 0xcd
    call e_op1
    lea rdi, [OPA]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp e_emit

; prepara prefisso obbligatorio e opcode SSE (rbx: P2 = prefisso, P3 = mappa, P4 = opcode)
sse_op:
    mov al, [rbx + KW_P2]
    mov [e_mand], al
    movzx eax, byte [rbx + KW_P3]
    movzx ecx, byte [rbx + KW_P4]
sse_op2:                        ; eax = mappa, ecx = opcode
    mov byte [e_op], 0x0f
    cmp eax, 1
    je .m1
    mov dl, 0x38
    cmp eax, 2
    je .m2
    mov dl, 0x3a
.m2: mov [e_op + 1], dl
    mov [e_op + 2], cl
    mov byte [e_opn], 3
    ret
.m1: mov [e_op + 1], cl
    mov byte [e_opn], 2
    ret

; --- SSE: xmm, xmm/m [, imm8]
h_sse:
    lea rdi, [OPA]
    call is_xmm
    jne e_bad
    lea rdi, [OPB]
    call is_xm
    jne e_bad
    mov rax, [nops]
    test byte [rbx + KW_P5], 1
    jz .n2
    cmp eax, 3
    jne e_bad
    cmp byte [OPC + OP_TYPE], OT_IMM
    jne e_bad
    lea rdi, [OPC]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp .go
.n2:
    cmp eax, 2
    jne e_bad
    test byte [rbx + KW_P5], 2
    jz .go
    movzx eax, byte [rbx + KW_P6]   ; immediato fisso (pclmullqlqdq...)
    lea rdi, [ev_tmp]
    push rax
    call ev_clear
    pop rax
    mov [ev_tmp + EV_VAL], rax
    lea rax, [ev_tmp]
    mov [e_imm], rax
    mov byte [e_immsz], 1
.go:
    call sse_op
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- movss movsd movaps movdqu...: carico (xmm, xmm/m) o scrittura (m, xmm)
h_ssemov:
    cmp qword [nops], 0
    jne .ops
    movzx eax, byte [rbx + KW_P5]   ; movsd senza operandi: la stringa
    test eax, eax
    jz e_bad
    call e_op1
    jmp e_emit
.ops:
    cmp qword [nops], 2
    jne e_bad
    mov al, [rbx + KW_P2]
    mov [e_mand], al
    lea rdi, [OPA]
    call is_xmm
    jne .store
    lea rdi, [OPB]
    call is_xm
    jne e_bad
    movzx ecx, byte [rbx + KW_P3]
    test ecx, ecx
    jz e_bad
    mov eax, 1
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.store:
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne e_bad
    lea rdi, [OPB]
    call is_xmm
    jne e_bad
    movzx ecx, byte [rbx + KW_P4]
    test ecx, ecx
    jz e_bad
    mov eax, 1
    call sse_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- psrld & co.: xmm, xmm/m (66 0F P2) o xmm, imm8 (66 0F P3 /P4)
h_sseshift:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_xmm
    jne e_bad
    mov byte [e_mand], 0x66
    cmp byte [OPB + OP_TYPE], OT_IMM
    je .imm
    movzx ecx, byte [rbx + KW_P2]
    test ecx, ecx
    jz e_bad
    mov eax, 1
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.imm:
    movzx ecx, byte [rbx + KW_P3]
    mov eax, 1
    call sse_op2
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P4]
    xor edx, edx
    call e_rm
    lea rdi, [OPB]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp e_emit

; --- cvtsi2sd/ss xmm, r/m32|64
h_cvti2f:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_xmm
    jne e_bad
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    mov al, [rbx + KW_P2]
    mov [e_mand], al
    lea rdi, [OPB]
    call op_size
    call e_opsize
    mov eax, 1
    mov ecx, 0x2a
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- cvttsd2si & co.: r32|64, xmm/m
h_cvtf2i:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call is_xm
    jne e_bad
    mov al, [rbx + KW_P2]
    mov [e_mand], al
    lea rdi, [OPA]
    call op_size
    call e_opsize
    mov eax, 1
    movzx ecx, byte [rbx + KW_P3]
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- movq
h_movq:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_xmm
    jne .a_notx
    lea rdi, [OPB]
    call is_xm
    jne .xg
    ; xmm, xmm/m64: F3 0F 7E
    mov byte [e_mand], 0xf3
    mov eax, 0x0f | (0x7e << 8)
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.xg:                            ; xmm, r64: 66 REX.W 0F 6E
    lea rdi, [OPB]
    call is_gpr
    jne e_bad
    mov byte [e_mand], 0x66
    or byte [e_rex], 8
    mov eax, 0x0f | (0x6e << 8)
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.a_notx:
    lea rdi, [OPB]
    call is_xmm
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_MEM
    je .store
    lea rdi, [OPA]              ; r64, xmm: 66 REX.W 0F 7E
    call is_gpr
    jne e_bad
    mov byte [e_mand], 0x66
    or byte [e_rex], 8
    mov eax, 0x0f | (0x7e << 8)
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.store:                         ; m64, xmm: 66 0F D6
    mov byte [e_mand], 0x66
    mov eax, 0x0f | (0xd6 << 8)
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- movd: xmm, r/m32 (66 0F 6E) o r/m32, xmm (66 0F 7E)
h_movd:
    cmp qword [nops], 2
    jne e_bad
    mov byte [e_mand], 0x66
    lea rdi, [OPA]
    call is_xmm
    jne .st
    lea rdi, [OPB]
    call is_rm
    jne e_bad
    lea rdi, [OPB]
    call op_size
    cmp eax, 8
    jne .l1
    or byte [e_rex], 8
.l1:
    mov eax, 0x0f | (0x6e << 8)
    call e_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit
.st:
    lea rdi, [OPB]
    call is_xmm
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPA]
    call op_size
    cmp eax, 8
    jne .s1
    or byte [e_rex], 8
.s1:
    mov eax, 0x0f | (0x7e << 8)
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- pmovmskb, movmskps, pextrw: r32, xmm [, imm8]
h_gprxmm:
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call is_xmm
    jne e_bad
    mov al, [rbx + KW_P2]
    mov [e_mand], al
    test byte [rbx + KW_P4], 1
    jz .n
    cmp qword [nops], 3
    jne e_bad
    lea rdi, [OPC]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    jmp .go
.n: cmp qword [nops], 2
    jne e_bad
.go:
    lea rdi, [OPA]
    call op_size
    cmp eax, 8
    jne .g2
    or byte [e_rex], 8
.g2:
    movzx ecx, byte [rbx + KW_P3]
    mov eax, 1
    call sse_op2
    mov ax, [OPA + OP_REG]
    mov dx, [OPB + OP_REG]
    call e_rr
    jmp e_emit

; --- pinsrw xmm, r32/m16, imm8
h_pinsrw:
    cmp qword [nops], 3
    jne e_bad
    lea rdi, [OPA]
    call is_xmm
    jne e_bad
    mov byte [e_mand], 0x66
    lea rdi, [OPC]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    mov eax, 1
    mov ecx, 0xc4
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- movnti m, r
h_movnti:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPB]
    call op_size
    call e_opsize
    mov eax, 0x0f | (0xc3 << 8)
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- cmpsd: la stringa (senza operandi) o SSE (F2 0F C2 ib)
h_strsse:
    cmp qword [nops], 0
    jne .sse
    mov eax, 0xa7
    call e_op1
    jmp e_emit
.sse:
    cmp qword [nops], 3
    jne e_bad
    mov byte [e_mand], 0xf2
    lea rdi, [OPC]
    mov esi, 1
    xor edx, edx
    call e_set_imm
    mov eax, 1
    mov ecx, 0xc2
    call sse_op2
    lea rdi, [OPB]
    mov ax, [OPA + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- enter imm16, imm8
h_enter:
    cmp qword [nops], 2
    jne e_bad
    mov eax, 0xc8
    call e_op1
    lea rdi, [OPA]
    mov esi, 2
    xor edx, edx
    call e_set_imm
    mov rax, [OPB + OP_EV + EV_VAL]
    mov [e_imm2], rax
    mov byte [e_imm2sz], 1
    jmp e_emit

; --- xadd cmpxchg: r/m, reg (0F P2 / P2+1)
h_xadd:
    cmp qword [nops], 2
    jne e_bad
    lea rdi, [OPA]
    call is_rm
    jne e_bad
    lea rdi, [OPB]
    call is_gpr
    jne e_bad
    lea rdi, [OPB]
    call op_size
    mov r13d, eax
    call e_opsize
    movzx ecx, byte [rbx + KW_P2]
    cmp r13d, 1
    je .b
    inc ecx
.b: mov eax, 0x0f
    mov ah, cl
    call e_op2
    lea rdi, [OPA]
    mov ax, [OPB + OP_REG]
    mov edx, 1
    call e_rm
    jmp e_emit

; --- lgdt invlpg fxsave ltr...: P2 = byte di opcode, P3.. = opcode, P6 = /n, P7 = flag
;     (1: anche registro a 16 bit; 2: REX.W; 4: solo registro, dimensione libera; 8: REX.W)
h_m0f:
    cmp qword [nops], 1
    jne e_bad
    movzx eax, byte [rbx + KW_P7]
    test eax, 2 | 8
    jz .nw
    or byte [e_rex], 8
.nw:
    cmp byte [OPA + OP_TYPE], OT_MEM
    je .ok
    test eax, 1 | 4
    jz e_bad
    lea rdi, [OPA]
    call is_gpr
    jne e_bad
    test eax, 4
    jz .ok
    lea rdi, [OPA]
    call op_size
    call e_opsize
.ok:
    movzx ecx, byte [rbx + KW_P2]
    mov [e_opn], cl
    mov eax, [rbx + KW_P3]
    mov [e_op], eax
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P6]
    xor edx, edx
    call e_rm
    jmp e_emit

; --- x87
h_fpu:
    movzx eax, byte [rbx + KW_P2]
    cmp eax, 6
    je fpu_arith
    cmp eax, 7
    je fpu_arithp
    cmp eax, 8
    je fpu_fxch
    cmp eax, 9
    je fpu_mem
    cmp eax, 10
    je fpu_fnstsw
    cmp eax, 11
    je fpu_sti
    cmp qword [nops], 1
    jne e_bad
    ; fld fst fstp fild fist fistp fisttp: tabella per dimensione
    imul r12d, eax, 8           ; riga: m16, m32, m64, m80 (opcode, /n)
    lea r12, [fpu_ld_tab + r12]
    cmp byte [OPA + OP_TYPE], OT_REG
    je .st
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne e_bad
    movzx eax, byte [OPA + OP_SIZE]
    xor ecx, ecx
    cmp eax, 2
    je .sz
    mov ecx, 2
    cmp eax, 4
    je .sz
    mov ecx, 4
    cmp eax, 8
    je .sz
    mov ecx, 6
    cmp eax, 10
    je .sz
    jmp e_nosize
.sz:
    movzx eax, byte [r12 + rcx]
    test eax, eax
    jz e_bad
    call e_op1
    lea rdi, [OPA]
    movzx eax, byte [r12 + rcx + 1]
    xor edx, edx
    call e_rm
    jmp e_emit
.st:                            ; fld st(i): D9 C0+i, fst DD D0+i, fstp DD D8+i
    cmp byte [OPA + OP_REG + 1], RC_ST
    jne e_bad
    movzx eax, byte [rbx + KW_P2]
    movzx ecx, word [fpu_st_tab + rax * 2]
    test ecx, ecx
    jz e_bad
    movzx eax, byte [OPA + OP_REG]
    add ch, al
    mov eax, ecx
    call e_op2
    jmp e_emit

; fadd fmul fcom fcomp fsub fsubr fdiv fdivr (P3 = n)
fpu_arith:
    movzx r12d, byte [rbx + KW_P3]
    mov rax, [nops]
    cmp eax, 1
    je .one
    cmp eax, 2
    jne .zero
    cmp byte [OPA + OP_TYPE], OT_REG
    jne e_bad
    cmp byte [OPB + OP_TYPE], OT_REG
    jne e_bad
    cmp byte [OPA + OP_REG], 0
    jne .to_sti
    movzx ecx, byte [OPB + OP_REG]  ; fop st0, sti: D8 C0+n*8+i
    jmp .d8
.to_sti:                        ; fop sti, st0: DC, con sub/div scambiati
    cmp byte [OPB + OP_REG], 0
    jne e_bad
    movzx ecx, byte [OPA + OP_REG]
    mov eax, r12d
    cmp eax, 4
    jb .dc
    xor eax, 1
.dc: shl eax, 3
    lea eax, [rax + rcx + 0xc0]
    mov ah, al
    mov al, 0xdc
    call e_op2
    jmp e_emit
.zero:                          ; fadd senza operandi: faddp st1 (come NASM: fadd = DE C1)
    test eax, eax
    jnz e_bad
    mov ecx, 1
    jmp .d8
.one:
    cmp byte [OPA + OP_TYPE], OT_REG
    je .onest
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne e_bad
    movzx eax, byte [OPA + OP_SIZE]
    mov ecx, 0xd8
    cmp eax, 4
    je .m
    mov ecx, 0xdc
    cmp eax, 8
    jne e_nosize
.m: mov eax, ecx
    call e_op1
    lea rdi, [OPA]
    mov eax, r12d
    xor edx, edx
    call e_rm
    jmp e_emit
.onest:
    movzx ecx, byte [OPA + OP_REG]
.d8:
    mov eax, r12d
    shl eax, 3
    lea eax, [rax + rcx + 0xc0]
    mov ah, al
    mov al, 0xd8
    call e_op2
    jmp e_emit

; faddp fmulp fsubp fsubrp fdivp fdivrp: DE C0+n*8+i (P3 = n gia' scambiato)
fpu_arithp:
    mov ecx, 1
    mov rax, [nops]
    test eax, eax
    jz .go
    cmp byte [OPA + OP_TYPE], OT_REG
    jne e_bad
    movzx ecx, byte [OPA + OP_REG]
.go:
    movzx eax, byte [rbx + KW_P3]
    shl eax, 3
    lea eax, [rax + rcx + 0xc0]
    mov ah, al
    mov al, 0xde
    call e_op2
    jmp e_emit

fpu_fxch:
    mov ecx, 1
    mov rax, [nops]
    test eax, eax
    jz .go
    cmp byte [OPA + OP_TYPE], OT_REG
    jne e_bad
    movzx ecx, byte [OPA + OP_REG]
    cmp eax, 1
    je .go
    test ecx, ecx
    jnz .go
    movzx ecx, byte [OPB + OP_REG]
.go:
    lea eax, [rcx + 0xc8]
    mov ah, al
    mov al, 0xd9
    call e_op2
    jmp e_emit

; fcomi fucomi ffree fcmov...: P3, P4+i (st0, sti o sti)
fpu_sti:
    mov ecx, 1
    mov rax, [nops]
    test eax, eax
    jz .go
    lea rdi, [OPA]
    cmp eax, 1
    je .one
    lea rdi, [OPB]
.one:
    cmp byte [rdi + OP_TYPE], OT_REG
    jne e_bad
    movzx ecx, byte [rdi + OP_REG]
.go:
    movzx eax, byte [rbx + KW_P4]
    add eax, ecx
    mov ah, al
    mov al, [rbx + KW_P3]
    call e_op2
    jmp e_emit

; fldcw fnstcw...: memoria, opcode P3, /P4, prefisso P5 (9B)
fpu_mem:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [OPA + OP_TYPE], OT_MEM
    jne e_bad
    mov al, [rbx + KW_P5]
    mov [e_pre], al
    movzx eax, byte [rbx + KW_P3]
    call e_op1
    lea rdi, [OPA]
    movzx eax, byte [rbx + KW_P4]
    xor edx, edx
    call e_rm
    jmp e_emit

; fnstsw ax / m16 (fstsw: con 9B)
fpu_fnstsw:
    cmp qword [nops], 1
    jne e_bad
    cmp byte [rbx + KW_P3], 0
    je .n
    mov byte [e_pre], 0x9b
.n: cmp byte [OPA + OP_TYPE], OT_REG
    je .ax
    mov eax, 0xdd
    call e_op1
    lea rdi, [OPA]
    mov eax, 7
    xor edx, edx
    call e_rm
    jmp e_emit
.ax:
    cmp word [OPA + OP_REG], RC_R16 << 8
    jne e_bad
    mov eax, 0xdf | (0xe0 << 8)
    call e_op2
    jmp e_emit

section .rodata
; fld/fst/...: per m16, m32, m64, m80: opcode, /n (0 = non esiste)
fpu_ld_tab:
    db 0, 0,       0xd9, 0,  0xdd, 0,  0xdb, 5     ; fld
    db 0, 0,       0xd9, 2,  0xdd, 2,  0, 0        ; fst
    db 0, 0,       0xd9, 3,  0xdd, 3,  0xdb, 7     ; fstp
    db 0xdf, 0,    0xdb, 0,  0xdf, 5,  0, 0        ; fild
    db 0xdf, 2,    0xdb, 2,  0, 0,     0, 0        ; fist
    db 0xdf, 3,    0xdb, 3,  0xdf, 7,  0, 0        ; fistp
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0, 0,       0, 0,     0, 0,     0, 0
    db 0xdf, 1,    0xdb, 1,  0xdd, 1,  0, 0        ; fisttp
fpu_st_tab:     ; fld, fst, fstp con st(i): opcode, base
    db 0xd9, 0xc0,  0xdd, 0xd0,  0xdd, 0xd8,  0, 0, 0, 0, 0, 0
    times 16 db 0
kw_imul1:   dq 0, 0, 0
            db K_INSN, H_UNARY, 5, 0, 0, 0, 0, 0
e_no64:     db "istruzione o registro non validi in questo modo", 0
e_badea:    db "indirizzo non valido", 0
e_absreloc: db "rilocazione in una zona absolute", 0
e_shortrange: db "salto corto fuori portata", 0
e_rexbad_m: db "registro alto (ah..bh) con un'istruzione che vuole REX", 0
e_badops:   db "combinazione di operandi non valida", 0
e_opsizemiss: db "dimensione dell'operazione non specificata", 0
section .bss
nobits_warned: resq 1
section .text
