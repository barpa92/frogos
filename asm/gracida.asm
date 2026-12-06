; =============================================================================
;  gracida - l'assemblatore di Frog OS, compatibile con NASM.
;  Tutto in assembly, senza libreria C: solo chiamate di sistema Linux.
;
;    gracida [-f elf64|bin] [-o uscita] [-I cartella/] [-D nome[=valore]] [-E] file.asm
;
;  Passata 1: il preprocessore legge i file e ogni riga espansa viene
;  assemblata e messa da parte. Passate 2..n: si riassemblano le righe salvate
;  finche' nessuna etichetta cambia valore (i salti si accorciano o si
;  allungano come in NASM -Ox); l'ultima passata e' quella che si scrive.
; =============================================================================
bits 64
default rel

MAXPASS     equ 100

%include "lib.inc"
%include "gr_lex.inc"
%include "gr_kw.inc"
%include "gr_sym.inc"
%include "gr_expr.inc"
%include "gr_oper.inc"
%include "gr_enc.inc"
%include "gr_float.inc"
%include "gr_asm.inc"
%include "gr_elf.inc"
%include "gr_pp.inc"

section .bss
alignb 8
in_name:    resq 1
out_name:   resq 1
fmt:        resq 1              ; 0 = elf64, 1 = bin
pp_only:    resq 1
lines:      resq 3              ; righe salvate: [len32, riga32, file64, testo...]
cur_file:   resq 1
cur_line:   resq 1
perr:       resq 3              ; errori della passata
nerr:       resq 1
outbuf_o:   resb 4096

section .rodata
progname:   db "gracida", 0
m_usage:    db "uso: gracida [-f elf64|bin] [-o uscita] [-I cartella] [-D nome[=valore]] [-E] file.asm", 0
m_version:  db "gracida 1.0 (compatibile con NASM 3.02)", 10, 0
e_open:     db "impossibile aprire il file sorgente", 0
e_write:    db "impossibile scrivere il file di uscita", 0
e_passes:   db "le passate non convergono", 0
e_fmt:      db "formato di uscita sconosciuto (elf64 o bin)", 0
s_elf64:    db "elf64", 0
s_elf:      db "elf", 0
s_bin:      db "bin", 0
s_o:        db ".o", 0
s_text:     db ".text"

section .text
global _start
_start:
    mov rax, [rsp]
    mov [argc_], rax
    lea rax, [rsp + 8]
    mov [argv_], rax
    call kw_init
    call sym_init
    call pp_init
    call parse_args
    cmp qword [in_name], 0
    je usage
    ; file principale
    mov rdi, [in_name]
    call pp_open
    jc .noopen
    mov rdi, [in_name]
    call strlen
    mov rcx, [in_name]
    mov [fname_p], rcx
    mov [fname_n], rax
    cmp qword [pp_only], 0
    jne preprocess_only
    ; .text implicita
    lea rdi, [s_text]
    mov esi, 5
    call sect_new
    mov qword [rax + SE_IMPL], 1
    mov [text_sect], rax
    ; passata 1
    mov qword [pass], 1
    call pass_reset
.p1:
    call pp_getline
    test rax, rax
    jz .p1e
    mov r12, rax
    mov r13, rdx
    ; salva la riga
    lea rdi, [lines]
    lea rsi, [r13 + 24]
    call buf_need
    mov [rax], r13d
    mov rcx, [pp_line]
    mov [rax + 4], ecx
    mov rcx, [pp_file]
    mov [rax + 8], rcx
    mov [cur_line], rcx
    mov rcx, [pp_line]
    mov [cur_line], rcx
    mov rcx, [pp_file]
    mov [cur_file], rcx
    lea rdi, [rax + 16]
    mov rsi, r12
    mov rdx, r13
    call memcpy
    lea rax, [r13 + 16 + 7]
    and rax, -8
    add [lines + BUF_LEN], rax
    test r13, r13
    jz .p1
    mov rdi, r12
    mov rsi, r13
    call asm_line
    jmp .p1
.p1e:
    cmp qword [pp_err], 0
    jne fail
    ; passate successive
.pn:
    inc qword [pass]
    cmp qword [pass], MAXPASS
    ja .noconv
    call pass_reset
    mov rbx, [lines + BUF_PTR]
    mov r12, rbx
    add r12, [lines + BUF_LEN]
.pl:
    cmp rbx, r12
    jae .ple
    mov r13d, [rbx]
    mov eax, [rbx + 4]
    mov [cur_line], rax
    mov rax, [rbx + 8]
    mov [cur_file], rax
    lea rdi, [rbx + 16]
    mov rsi, r13
    lea rax, [r13 + 16 + 7]
    and rax, -8
    add rbx, rax
    test rsi, rsi
    jz .pl
    call asm_line
    jmp .pl
.ple:
    cmp qword [changed], 0
    jne .pn
    ; errori dell'ultima passata
    cmp qword [nerr], 0
    jne .perr
    ; scrittura
    call sect_drop_unused
    cmp qword [fmt], 1
    je .bin
    call write_elf
    jmp .wr
.bin:
    call write_bin
.wr:
    call make_outname
    mov rdi, [out_name]
    mov rsi, [outb + BUF_PTR]
    mov rdx, [outb + BUF_LEN]
    mov ecx, 0o644
    call write_file
    test rax, rax
    jnz .nowrite
    xor edi, edi
    jmp exit_
.perr:
    mov edi, 2
    mov rsi, [perr + BUF_PTR]
    mov rdx, [perr + BUF_LEN]
    call write_all
    jmp fail
.noopen:
    lea rdi, [e_open]
    jmp die
.nowrite:
    lea rdi, [e_write]
    jmp die
.noconv:
    lea rdi, [e_passes]
    jmp die

fail:
    mov edi, 1
    jmp exit_

usage:
    lea rdi, [m_usage]
    jmp die

; -E: solo il preprocessore, le righe su stdout
preprocess_only:
.l: call pp_getline
    test rax, rax
    jz .e
    lea rdi, [outb]
    mov rsi, rax
    call buf_put
    lea rdi, [outb]
    mov esi, 10
    call buf_byte
    jmp .l
.e: mov edi, 1
    mov rsi, [outb + BUF_PTR]
    mov rdx, [outb + BUF_LEN]
    call write_all
    xor edi, edi
    cmp qword [pp_err], 0
    je .ok
    inc edi
.ok: jmp exit_

; pass_reset: stato iniziale di ogni passata
pass_reset:
    call sect_reset
    mov rax, [text_sect]
    mov [cur_sect], rax
    mov qword [bits_], 64
    cmp qword [fmt], 1
    jne .b
    mov qword [bits_], 16
.b: mov qword [def_rel], 0
    mov qword [last_lablen], 0
    mov qword [abs_off], 0
    mov qword [abs_base], 0
    mov qword [changed], 0
    mov qword [perr + BUF_LEN], 0
    mov qword [nerr], 0
    ; i simboli della passata prima non sono ancora "emessi"
    mov rsi, [emitlist + BUF_PTR]
    mov rcx, rsi
    add rcx, [emitlist + BUF_LEN]
.l: cmp rsi, rcx
    jae .e
    mov rax, [rsi]
    and byte [rax + SY_FLAGS], ~SF_EMIT
    add rsi, 8
    jmp .l
.e: mov qword [emitlist + BUF_LEN], 0
    ret

; asm_error(rdi = messaggio): annota "file:riga: errore: messaggio"
asm_error:
    xor esi, esi
asm_error_sym:                  ; rsi = simbolo (o 0)
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    ; un errore per riga basta
    mov rax, [cur_line]
    cmp rax, [last_err_line]
    jne .new
    mov rax, [cur_file]
    cmp rax, [last_err_file]
    jne .new
    mov rax, [pass]
    cmp rax, [last_err_pass]
    je .out
.new:
    mov rax, [cur_line]
    mov [last_err_line], rax
    mov rax, [cur_file]
    mov [last_err_file], rax
    mov rax, [pass]
    mov [last_err_pass], rax
    inc qword [nerr]
    mov rsi, [cur_file]
    test rsi, rsi
    jz .nf
    lea rdi, [perr]
    call buf_cstr
    lea rdi, [perr]
    mov esi, ':'
    call buf_byte
    lea rdi, [perr]
    mov rsi, [cur_line]
    call buf_dec
    lea rdi, [perr]
    mov esi, ':'
    call buf_byte
    lea rdi, [perr]
    mov esi, ' '
    call buf_byte
.nf:
    lea rdi, [perr]
    lea rsi, [m_error]
    call buf_cstr
    lea rdi, [perr]
    mov rsi, rbx
    call buf_cstr
    test r12, r12
    jz .nl
    lea rdi, [perr]
    mov esi, ' '
    call buf_byte
    lea rdi, [perr]
    mov esi, '`'
    call buf_byte
    lea rdi, [perr]
    mov rsi, [r12 + HE_NAME]
    mov rdx, [r12 + HE_LEN]
    call buf_put
    lea rdi, [perr]
    mov esi, "'"
    call buf_byte
.nl:
    lea rdi, [perr]
    mov esi, 10
    call buf_byte
.out:
    pop r12
    pop rbx
    ret

; parse_args
parse_args:
    push rbx
    push r12
    mov rbx, [argv_]
    add rbx, 8                  ; salta il nome del programma
.l: mov r12, [rbx]
    test r12, r12
    jz .done
    add rbx, 8
    cmp byte [r12], '-'
    jne .file
    movzx eax, byte [r12 + 1]
    cmp al, 'f'
    je .f
    cmp al, 'o'
    je .o
    cmp al, 'I'
    je .i
    cmp al, 'i'
    je .i
    cmp al, 'D'
    je .d
    cmp al, 'd'
    je .d
    cmp al, 'E'
    je .e
    cmp al, 'e'
    je .e
    cmp al, 'v'
    je .v
    cmp al, 'l'
    je .skiparg
    cmp al, 'F'
    je .skiparg
    cmp al, 'M'
    je .l
    jmp .l                      ; -g -w... -O...: ignorati
.skiparg:
    cmp byte [r12 + 2], 0
    jne .l
    cmp qword [rbx], 0
    je .l
    add rbx, 8
    jmp .l
.file:
    mov [in_name], r12
    jmp .l
.f: call .arg
    mov r12, rax
    mov rdi, rax
    lea rsi, [s_elf64]
    call cstr_eq
    je .felf
    mov rdi, r12
    lea rsi, [s_elf]
    call cstr_eq
    je .felf
    mov rdi, r12
    lea rsi, [s_bin]
    call cstr_eq
    jne .badfmt
    mov qword [fmt], 1
    jmp .l
.felf:
    mov qword [fmt], 0
    jmp .l
.badfmt:
    lea rdi, [e_fmt]
    jmp die
.o: call .arg
    mov [out_name], rax
    jmp .l
.i: call .arg
    mov rcx, [ninc]
    cmp rcx, 32
    jae .l
    mov [inc_paths + rcx * 8], rax
    inc qword [ninc]
    jmp .l
.d: call .arg
    mov rdi, rax
    call pp_define_cmd
    jmp .l
.e: mov qword [pp_only], 1
    jmp .l
.v: mov edi, 1
    lea rsi, [m_version]
    mov edx, 40
    call write_all
    xor edi, edi
    jmp exit_
.arg:                           ; -xVALORE o -x VALORE -> rax
    lea rax, [r12 + 2]
    cmp byte [rax], 0
    jne .ar
    mov rax, [rbx]
    test rax, rax
    jz usage
    add rbx, 8
.ar: ret
.done:
    pop r12
    pop rbx
    ret

; make_outname: senza -o, il nome del sorgente con .o (o senza estensione per bin)
make_outname:
    cmp qword [out_name], 0
    jne .r
    mov rdi, [in_name]
    call strlen
    mov rcx, rax
    mov rsi, [in_name]
    ; ultima '.' dopo l'ultima '/'
    mov rdx, rcx
.l: test rdx, rdx
    jz .noext
    dec rdx
    cmp byte [rsi + rdx], '/'
    je .noext
    cmp byte [rsi + rdx], '.'
    jne .l
    jmp .have
.noext:
    mov rdx, rcx
.have:
    push rdx
    lea rdi, [rdx + 4]
    call alloc
    mov [out_name], rax
    mov rdi, rax
    mov rsi, [in_name]
    pop rdx
    push rdx
    call memcpy
    pop rdx
    mov rdi, [out_name]
    cmp qword [fmt], 1
    je .z
    mov byte [rdi + rdx], '.'
    mov byte [rdi + rdx + 1], 'o'
    add rdx, 2
.z: mov byte [rdi + rdx], 0
.r: ret

section .bss
text_sect:  resq 1
last_err_line: resq 1
last_err_file: resq 1
last_err_pass: resq 1
