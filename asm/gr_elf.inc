; =============================================================================
;  gr_elf.inc - gracida: il file oggetto ELF64 (come lo scrive NASM 3) e il
;  binario piatto (-f bin).
;  ELF: intestazione, tabella delle sezioni subito dopo, poi i dati delle
;  sezioni (ognuno a un multiplo di 16), .shstrtab, .symtab, .strtab, .rela.*
; =============================================================================

section .bss
alignb 8
outb:       resq 3              ; il file
shstr:      resq 3
strt:       resq 3
symt:       resq 3
nrela:      resq 1
relasect:   resq MAXSECT        ; sezioni con rilocazioni
fname_p:    resq 1              ; nome del file sorgente (per il simbolo FILE)
fname_n:    resq 1
nsh:        resq 1
firstglob:  resq 1
symcount:   resq 1

section .text

; sym_entry(edi = nome in strtab, esi = info, edx = shndx, rcx = valore, r8 = dimensione)
sym_entry:
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    lea rdi, [symt]
    mov esi, 24
    call buf_need
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    mov [rax], edi
    mov [rax + 4], sil
    mov byte [rax + 5], 0
    mov [rax + 6], dx
    mov [rax + 8], rcx
    mov [rax + 16], r8
    add qword [symt + BUF_LEN], 24
    inc qword [symcount]
    ret

; strtab_add(rdi = buf, rsi = nome, rdx = lunghezza) -> eax = posizione
strtab_add:
    push qword [rdi + BUF_LEN]
    push rdi
    call buf_put
    pop rdi
    xor esi, esi
    call buf_byte
    pop rax
    ret

; out_align16: zeri fino a un multiplo di 16
out_align16:
    mov rax, [outb + BUF_LEN]
    neg rax
    and rax, 15
    jz .r
    lea rdi, [outb]
    mov rsi, rax
    jmp buf_zeros
.r: ret

; shdr(rdi = indice, esi = nome, edx = tipo, rcx = flag, r8 = offset, r9 = size,
;      [rsp+8] = link, [rsp+16] = info, [rsp+24] = align, [rsp+32] = entsize)
shdr:
    shl rdi, 6
    add rdi, [outb + BUF_PTR]
    add rdi, 64
    mov [rdi], esi
    mov [rdi + 4], edx
    mov [rdi + 8], rcx
    mov qword [rdi + 16], 0
    mov [rdi + 24], r8
    mov [rdi + 32], r9
    mov eax, [rsp + 8]
    mov [rdi + 40], eax
    mov eax, [rsp + 16]
    mov [rdi + 44], eax
    mov rax, [rsp + 24]
    mov [rdi + 48], rax
    mov rax, [rsp + 32]
    mov [rdi + 56], rax
    ret

; write_elf: costruisce il file in outb
write_elf:
    push rbx
    push r12
    push r13
    push r14
    push r15
    ; numero delle sezioni ELF
    mov qword [nrela], 0
    xor ecx, ecx
.cr: cmp rcx, [nsect]
    jae .cre
    mov rax, [sections + rcx * 8]
    cmp qword [rax + SE_REL + BUF_LEN], 0
    je .crn
    mov rdx, [nrela]
    mov [relasect + rdx * 8], rax
    inc qword [nrela]
.crn: inc rcx
    jmp .cr
.cre:
    mov rax, [nsect]
    add rax, 4                  ; nulla, .shstrtab, .symtab, .strtab
    add rax, [nrela]
    mov [nsh], rax
    ; spazio per intestazione e tabella delle sezioni
    lea rdi, [outb]
    mov rsi, rax
    shl rsi, 6
    add rsi, 64
    call buf_zeros
    ; intestazione
    mov rbx, [outb + BUF_PTR]
    mov dword [rbx], 0x464c457f
    mov dword [rbx + 4], 0x00010102
    mov word [rbx + 16], 1      ; ET_REL
    mov word [rbx + 18], 62     ; x86-64
    mov dword [rbx + 20], 1
    mov qword [rbx + 40], 64    ; e_shoff
    mov word [rbx + 52], 64
    mov word [rbx + 58], 64
    mov rax, [nsh]
    mov [rbx + 60], ax
    mov rax, [nsect]
    inc rax
    mov [rbx + 62], ax          ; e_shstrndx
    ; .shstrtab
    lea rdi, [shstr]
    xor esi, esi
    call buf_byte
    xor r12d, r12d
.sn: cmp r12, [nsect]
    jae .sne
    mov rbx, [sections + r12 * 8]
    lea r13, [r12 + 1]
    mov [rbx + SE_INDEX], r13d
    lea rdi, [shstr]
    mov rsi, [rbx + HE_NAME]
    mov rdx, [rbx + HE_LEN]
    call strtab_add
    mov [rbx + SE_SHNAME], eax
    inc r12
    jmp .sn
.sne:
    lea rdi, [shstr]
    lea rsi, [s_shstrtab]
    mov edx, 9
    call strtab_add
    mov r13d, eax               ; nome di .shstrtab
    lea rdi, [shstr]
    lea rsi, [s_symtab]
    mov edx, 7
    call strtab_add
    mov r14d, eax
    lea rdi, [shstr]
    lea rsi, [s_strtab]
    mov edx, 7
    call strtab_add
    mov r15d, eax
    ; .rela.X: nomi
    xor r12d, r12d
.rn: cmp r12, [nrela]
    jae .rne
    mov rbx, [relasect + r12 * 8]
    lea rdi, [shstr]
    push qword [shstr + BUF_LEN]
    lea rsi, [s_rela]
    mov edx, 5
    call buf_put
    lea rdi, [shstr]
    mov rsi, [rbx + HE_NAME]
    mov rdx, [rbx + HE_LEN]
    call strtab_add
    pop rax
    mov [rbx + SE_RELIDX], eax  ; (qui: nome della .rela)
    inc r12
    jmp .rn
.rne:
    push r13
    push r14
    push r15
    ; .symtab e .strtab
    lea rdi, [strt]
    xor esi, esi
    call buf_byte
    mov qword [symcount], 0
    xor edi, edi
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call sym_entry
    lea rdi, [strt]
    mov rsi, [fname_p]
    mov rdx, [fname_n]
    call strtab_add
    mov edi, eax
    mov esi, 4                  ; STT_FILE
    mov edx, 0xfff1
    xor ecx, ecx
    xor r8d, r8d
    call sym_entry
    xor r12d, r12d
.ss: cmp r12, [nsect]
    jae .sse
    mov rbx, [sections + r12 * 8]
    mov rax, [symcount]
    mov [rbx + SE_SYMIDX], eax
    xor edi, edi
    mov esi, 3                  ; STT_SECTION
    mov edx, [rbx + SE_INDEX]
    xor ecx, ecx
    xor r8d, r8d
    call sym_entry
    inc r12
    jmp .ss
.sse:
    ; nomi in strtab nell'ordine di definizione
    mov r12, [emitlist + BUF_PTR]
    mov r13, r12
    add r13, [emitlist + BUF_LEN]
.st: cmp r12, r13
    jae .ste
    mov rbx, [r12]
    lea rdi, [strt]
    mov rsi, [rbx + HE_NAME]
    mov rdx, [rbx + HE_LEN]
    call strtab_add
    mov [rbx + SY_STROFF], eax
    add r12, 8
    jmp .st
.ste:
    ; prima i locali, poi i globali
    xor r15d, r15d              ; 0 = locali, 1 = globali
.pass:
    mov r12, [emitlist + BUF_PTR]
.sy: cmp r12, r13
    jae .sye
    mov rbx, [r12]
    add r12, 8
    xor eax, eax
    movzx ecx, byte [rbx + SY_KIND]
    cmp ecx, SK_DEF
    jne .g
    test byte [rbx + SY_FLAGS], SF_GLOBAL
    jz .l
.g: mov eax, 1
.l: cmp eax, r15d
    jne .sy
    mov rax, [symcount]
    mov [rbx + SY_INDEX], eax
    mov edi, [rbx + SY_STROFF]
    mov esi, r15d
    shl esi, 4                  ; STB_GLOBAL << 4
    xor r8d, r8d
    cmp ecx, SK_COMMON
    je .com
    cmp ecx, SK_DEF
    jne .und
    mov rcx, [rbx + SY_VAL]
    mov rax, [rbx + SY_SECT]
    mov edx, 0xfff1
    test rax, rax
    jz .put
    mov edx, [rax + SE_INDEX]
    jmp .put
.und:
    xor edx, edx
    xor ecx, ecx
    jmp .put
.com:
    mov edx, 0xfff2
    mov rcx, [rbx + SY_CALIGN]
    mov r8, [rbx + SY_CSIZE]
.put:
    call sym_entry
    jmp .sy
.sye:
    test r15d, r15d
    jnz .syd
    mov rax, [symcount]
    mov [firstglob], rax
    inc r15d
    jmp .pass
.syd:
    pop r15
    pop r14
    pop r13
    ; dati delle sezioni
    xor r12d, r12d
.sd: cmp r12, [nsect]
    jae .sde
    mov rbx, [sections + r12 * 8]
    call out_align16
    mov rax, [outb + BUF_LEN]
    mov [rbx + SE_FOFF], rax
    cmp dword [rbx + SE_TYPE], 8
    je .sdn
    lea rdi, [outb]
    mov rsi, [rbx + SE_DATA + BUF_PTR]
    mov rdx, [rbx + SE_DATA + BUF_LEN]
    call buf_put
.sdn:
    ; intestazione
    lea rdi, [r12 + 1]
    mov esi, [rbx + SE_SHNAME]
    mov edx, [rbx + SE_TYPE]
    mov ecx, [rbx + SE_FLAGS]
    mov r8, [rbx + SE_FOFF]
    mov r9, [rbx + SE_OFF]
    push 0
    push qword [rbx + SE_ALIGN]
    push 0
    push 0
    call shdr
    add rsp, 32
    inc r12
    jmp .sd
.sde:
    ; .shstrtab
    call out_align16
    mov rbx, [outb + BUF_LEN]
    lea rdi, [outb]
    mov rsi, [shstr + BUF_PTR]
    mov rdx, [shstr + BUF_LEN]
    call buf_put
    mov rdi, [nsect]
    inc rdi
    mov esi, r13d
    mov edx, 3
    xor ecx, ecx
    mov r8, rbx
    mov r9, [shstr + BUF_LEN]
    push 0
    push 1
    push 0
    push 0
    call shdr
    add rsp, 32
    ; .symtab
    call out_align16
    mov rbx, [outb + BUF_LEN]
    lea rdi, [outb]
    mov rsi, [symt + BUF_PTR]
    mov rdx, [symt + BUF_LEN]
    call buf_put
    mov rdi, [nsect]
    add rdi, 2
    mov esi, r14d
    mov edx, 2
    xor ecx, ecx
    mov r8, rbx
    mov r9, [symt + BUF_LEN]
    push 24
    push 8
    push qword [firstglob]
    mov rax, [nsect]
    add rax, 3
    push rax                    ; link = .strtab
    call shdr
    add rsp, 32
    ; .strtab
    call out_align16
    mov rbx, [outb + BUF_LEN]
    lea rdi, [outb]
    mov rsi, [strt + BUF_PTR]
    mov rdx, [strt + BUF_LEN]
    call buf_put
    mov rdi, [nsect]
    add rdi, 3
    mov esi, r15d
    mov edx, 3
    xor ecx, ecx
    mov r8, rbx
    mov r9, [strt + BUF_LEN]
    push 0
    push 1
    push 0
    push 0
    call shdr
    add rsp, 32
    ; .rela.X
    xor r12d, r12d
.rl: cmp r12, [nrela]
    jae .rle
    mov rbx, [relasect + r12 * 8]
    call out_align16
    mov r13, [outb + BUF_LEN]
    mov r14, [rbx + SE_REL + BUF_PTR]
    mov r15, r14
    add r15, [rbx + SE_REL + BUF_LEN]
.re: cmp r14, r15
    jae .ree
    lea rdi, [outb]
    mov esi, 24
    call buf_need
    mov rcx, [r14 + RL_OFF]
    mov [rax], rcx
    mov rdx, [r14 + RL_SYM]
    cmp qword [r14 + RL_ISSEC], 1
    jne .rsym
    mov edx, [rdx + SE_SYMIDX]
    jmp .rinfo
.rsym:
    mov edx, [rdx + SY_INDEX]
.rinfo:
    shl rdx, 32
    or rdx, [r14 + RL_TYPE]
    mov [rax + 8], rdx
    mov rcx, [r14 + RL_ADD]
    mov [rax + 16], rcx
    add qword [outb + BUF_LEN], 24
    add r14, RL_SIZE
    jmp .re
.ree:
    mov rdi, [nsect]
    add rdi, 4
    add rdi, r12
    mov esi, [rbx + SE_RELIDX]
    mov edx, 4
    xor ecx, ecx
    mov r8, r13
    mov r9, [rbx + SE_REL + BUF_LEN]
    mov rax, r9
    xor edx, edx
    mov r10d, RL_SIZE
    div r10
    imul r9, rax, 24
    mov edx, 4
    push 24
    push 8
    mov eax, [rbx + SE_INDEX]
    push rax
    mov rax, [nsect]
    add rax, 2
    push rax                    ; link = .symtab
    call shdr
    add rsp, 32
    inc r12
    jmp .rl
.rle:
    call out_align16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; write_bin: -f bin, le sezioni progbits una dopo l'altra (.text prima),
; ciascuna allineata; le rilocazioni si risolvono con l'indirizzo di partenza
write_bin:
    push rbx
    push r12
    push r13
    push r14
    push r15
    ; indirizzi: org + posizione
    mov r13, [org_addr]
    xor r12d, r12d
.a: cmp r12, [nsect]
    jae .ae
    mov rbx, [sections + r12 * 8]
    mov rcx, [rbx + SE_ALIGN]
    test rcx, rcx
    jnz .a1
    mov ecx, 1
.a1: mov rax, r13
    add rax, rcx
    dec rax
    neg rcx
    and rax, rcx
    mov r13, rax
    mov [rbx + SE_START], r13
    add r13, [rbx + SE_OFF]
    inc r12
    jmp .a
.ae:
    ; dati e rilocazioni
    xor r12d, r12d
.d: cmp r12, [nsect]
    jae .de
    mov rbx, [sections + r12 * 8]
    cmp dword [rbx + SE_TYPE], 8
    je .dn
    mov rax, [rbx + SE_START]
    sub rax, [org_addr]
    sub rax, [outb + BUF_LEN]
    jbe .d2
    lea rdi, [outb]
    mov rsi, rax
    call buf_zeros
.d2:
    mov r14, [outb + BUF_LEN]   ; inizio nel file
    lea rdi, [outb]
    mov rsi, [rbx + SE_DATA + BUF_PTR]
    mov rdx, [rbx + SE_DATA + BUF_LEN]
    call buf_put
    mov r15, [rbx + SE_REL + BUF_PTR]
    mov rcx, r15
    add rcx, [rbx + SE_REL + BUF_LEN]
.r: cmp r15, rcx
    jae .dn
    push rcx
    mov rax, [r15 + RL_ADD]
    cmp qword [r15 + RL_ISSEC], 1
    jne .rext
    mov rdx, [r15 + RL_SYM]
    add rax, [rdx + SE_START]
    mov rdi, [outb + BUF_PTR]
    add rdi, r14
    add rdi, [r15 + RL_OFF]
    mov rdx, [r15 + RL_TYPE]
    cmp edx, R_PC32
    jne .r1
    mov rsi, [rbx + SE_START]
    add rsi, [r15 + RL_OFF]
    sub rax, rsi
.r1: cmp edx, R_64
    je .q
    cmp edx, R_16
    je .w
    cmp edx, R_8
    je .b
    mov [rdi], eax
    jmp .rn
.q: mov [rdi], rax
    jmp .rn
.w: mov [rdi], ax
    jmp .rn
.b: mov [rdi], al
    jmp .rn
.rext:
    lea rdi, [e_binext]
    call die
.rn:
    pop rcx
    add r15, RL_SIZE
    jmp .r
.dn:
    inc r12
    jmp .d
.de:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .rodata
s_shstrtab: db ".shstrtab"
s_symtab:   db ".symtab"
s_strtab:   db ".strtab"
s_rela:     db ".rela"
e_binext:   db "-f bin: simbolo esterno", 0
section .text
