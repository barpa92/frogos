; =============================================================================
;  Rospo - main.asm: il driver, con le opzioni di gcc.
;  Ogni file .c si compila in un processo figlio (fork): lo stato globale del
;  preprocessore e del parser resta pulito. Poi nasm per gli oggetti e ld per
;  il collegamento statico con musl.
; =============================================================================
bits 64
%include "rospo.inc"

extern tokenize_file, preprocess, preprocess2, init_macros, pp_define_text
extern include_paths, base_file, parse, codegen, g_argc, g_argv, g_envp
extern write_all, sys_exit, out_fd, convert_pp_tokens, opt_O, opt_fpic, opt_fcommon
extern cur_file

section .bss
opt_o:      resq 1
opt_c:      resq 1
opt_S:      resq 1
opt_E:      resq 1
opt_v:      resq 1
opt_nostdinc: resq 1
opt_nostdlib: resq 1
opt_s:      resq 1
opt_shared: resq 1
opt_M:      resq 1
in_files:   resq 3          ; file da compilare/assemblare
ld_items:   resq 3          ; oggetti e -l nell'ordine della riga di comando
ld_paths:   resq 3          ; -L
inc_user:   resq 3          ; -I
inc_after:  resq 3          ; -idirafter
pre_incl:   resq 3          ; -include
defs:       resq 3          ; sb: testo di #define/#undef
tmp_files:  resq 3
tmp_ctr:    resq 1
as_cmd:     resq 1
ld_cmd:     resq 1
libc_dir:   resq 1
rospo_inc:  resq 1
any_obj_out: resq 1

section .text
global main

; ends_with(s, suf) -> eax
ends_with:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    call strlen_
    push rax
    mov rdi, r12
    call strlen_
    pop rcx
    cmp rax, rcx
    ja .n
    sub rcx, rax
    lea rdi, [rbx+rcx]
    mov rsi, r12
    call strcmp_
    test eax, eax
    jnz .n
    mov eax, 1
    jmp .r
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret

; replace_ext(path, ext): nome base con estensione nuova (nella cartella corrente)
replace_ext:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rsi
    mov rbx, rdi
    mov esi, '/'
    call strrchr_
    test rax, rax
    jz .b
    lea rbx, [rax+1]
.b: mov rdi, rbx
    call strdup_
    mov rbx, rax
    mov rdi, rax
    mov esi, '.'
    call strrchr_
    test rax, rax
    jz .n
    mov byte [rax], 0
.n: LSTR rdi, "%s%s"
    mov rsi, rbx
    mov rdx, r12
    call format
    add rsp, 8
    pop r12
    pop rbx
    ret

; run(argv) -> codice d'uscita del programma
global run_prog
FN run_prog, 2
    mov rbx, rdi
    cmp qword [opt_v], 0
    je .nv
    mov r12, rbx
.vl:mov rdi, [r12]
    test rdi, rdi
    jz .vd
    call err_str
    LSTR rdi, " "
    call err_str
    add r12, 8
    jmp .vl
.vd:LSTR rdi, `\n`
    call err_str
    call err_flush
.nv:
    call out_flush
    call err_flush
    SYS 57                      ; fork
    test rax, rax
    js .fail
    jz .child
    mov r12, rax
.w: mov rdi, r12
    lea rsi, LA(1)
    xor edx, edx
    xor r10d, r10d
    SYS 61
    cmp rax, -4
    je .w
    test rax, rax
    js .fail
    mov eax, LA(1)
    test eax, 0x7f
    jnz .sig
    shr eax, 8
    and eax, 0xff
    RET_
.sig:
    mov eax, 128
    RET_
.fail:
    mov eax, 127
    RET_
.child:
    mov rdi, [rbx]
    call find_exec
    mov rdi, rax
    mov rsi, rbx
    mov rdx, [g_envp]
    SYS 59
    LSTR rdi, "rospo: non riesco a eseguire %s"
    mov rsi, [rbx]
    call error

; find_exec(nome) -> percorso (cerca nel PATH)
FN find_exec, 0
    mov rbx, rdi
    mov esi, '/'
    call strchr_
    test rax, rax
    jnz .as
    LSTR rdi, "PATH"
    call getenv_
    test rax, rax
    jnz .p
    LSTR rax, "/usr/local/bin:/usr/bin:/bin"
.p: mov r12, rax
.l: cmp byte [r12], 0
    je .as
    mov r13, r12
.e: cmp byte [r13], 0
    je .e1
    cmp byte [r13], ':'
    je .e1
    inc r13
    jmp .e
.e1:LSTR rdi, "%S/%s"
    mov rsi, r12
    mov rdx, r13
    sub rdx, r12
    mov rcx, rbx
    call format
    mov r14, rax
    mov rdi, rax
    mov esi, 1                  ; X_OK
    SYS 21
    test rax, rax
    jz .found
    mov r12, r13
    cmp byte [r12], 0
    je .as
    inc r12
    jmp .l
.found:
    mov rax, r14
    RET_
.as:mov rax, rbx
    RET_

; tmp_name(ext) -> nome di file temporaneo
FN tmp_name, 0
    mov rbx, rdi
    SYS 39
    mov r12, rax
    inc qword [tmp_ctr]
    LSTR rdi, "TMPDIR"
    call getenv_
    test rax, rax
    jnz .t
    LSTR rax, "/tmp"
.t: LSTR rdi, "%s/rospo-%d-%d%s"
    mov rsi, rax
    mov rdx, r12
    mov rcx, [tmp_ctr]
    mov r8, rbx
    call format
    mov rbx, rax
    lea rdi, [tmp_files]
    mov rsi, rax
    call sa_push
    mov rax, rbx
    RET_

cleanup:
    push rbx
    xor ebx, ebx
.l: cmp rbx, [tmp_files+SA_LEN]
    jae .d
    mov rax, [tmp_files+SA_DATA]
    mov rdi, [rax+rbx*8]
    SYS 87
    inc rbx
    jmp .l
.d: pop rbx
    ret

; write_file(path, p, n): "-" = stdout
FN write_file, 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, 1
    cmp word [rbx], '-'
    je .w
    mov rdi, rbx
    mov esi, 0x241              ; O_WRONLY|O_CREAT|O_TRUNC
    mov edx, 0o644
    SYS 2
    test rax, rax
    js .err
    mov r14, rax
.w: mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    call write_all
    cmp r14, 1
    je .r
    mov rdi, r14
    SYS 3
.r: RET_
.err:
    LSTR rdi, "rospo: non riesco a scrivere %s"
    mov rsi, rbx
    call error

; ---------------------------------------------------------------------------
; compile_one(file c, uscita, modo): modo 0 = -E, 1 = assembly
FN compile_one, 4
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [base_file], rbx
    call init_macros
    ; -D e -U
    mov rdi, defs
    call sb_cstr
    mov rdi, rax
    call pp_define_text
    mov rdi, rbx
    call tokenize_file
    test rax, rax
    jnz .ok
    LSTR rdi, "rospo: %s: file non trovato"
    mov rsi, rbx
    call error
.ok:mov r14, rax
    ; -include: i file davanti
    mov r15, [pre_incl+SA_LEN]
.pi:test r15, r15
    jz .pid
    dec r15
    mov rax, [pre_incl+SA_DATA]
    mov rdi, [rax+r15*8]
    call tokenize_file
    test rax, rax
    jz .pi
    ; aggancia: fino all'EOF, poi r14
    mov rcx, rax
.pl:mov rdx, [rcx+T_NEXT]
    cmp qword [rdx+T_KIND], TK_EOF
    je .pl2
    mov rcx, rdx
    jmp .pl
.pl2:
    cmp qword [rax+T_KIND], TK_EOF
    je .pi
    mov [rcx+T_NEXT], r14
    mov r14, rax
    jmp .pi
.pid:
    test r13, r13
    jnz .comp
    ; -E
    mov rdi, r14
    call preprocess2
    mov r14, rax
    sub rsp, 32
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    xor r15d, r15d
.el:cmp qword [r14+T_KIND], TK_EOF
    je .ed
    test r15, r15
    jz .e1
    cmp byte [r14+T_BOL], 0
    je .e1
    mov rdi, rsp
    mov esi, 10
    call sb_putc
.e1:cmp byte [r14+T_SPACE], 0
    je .e2
    cmp byte [r14+T_BOL], 0
    jne .e2
    mov rdi, rsp
    mov esi, ' '
    call sb_putc
.e2:mov rdi, rsp
    mov rsi, [r14+T_LOC]
    mov rdx, [r14+T_LEN]
    call sb_putn
    inc r15
    mov r14, [r14+T_NEXT]
    jmp .el
.ed:mov rdi, rsp
    mov esi, 10
    call sb_putc
    mov rdi, r12
    mov rsi, [rsp+SB_DATA]
    mov rdx, [rsp+SB_LEN]
    call write_file
    add rsp, 32
    RET_
.comp:
    mov rdi, r14
    call preprocess
    mov rdi, rax
    call parse
    mov r14, rax
    sub rsp, 32
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    mov rdi, r14
    mov rsi, rsp
    call codegen
    mov rdi, r12
    mov rsi, [rsp+SB_DATA]
    mov rdx, [rsp+SB_LEN]
    call write_file
    add rsp, 32
    RET_

; in_child(fn, a, b, c): esegue fn in un processo figlio, eax = esito
FN in_child, 2
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call out_flush
    call err_flush
    SYS 57
    test rax, rax
    jz .child
    mov r15, rax
.w: mov rdi, r15
    lea rsi, LA(1)
    xor edx, edx
    xor r10d, r10d
    SYS 61
    cmp rax, -4
    je .w
    mov eax, LA(1)
    test eax, 0x7f
    jnz .sig
    shr eax, 8
    and eax, 0xff
    RET_
.sig:
    LSTR rdi, "rospo: il compilatore e' terminato con un segnale"
    call err_str
    LSTR rdi, `\n`
    call err_str
    mov eax, 1
    RET_
.child:
    mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    call rbx
    call out_flush
    call err_flush
    xor edi, edi
    jmp sys_exit

; assemble(file.s, file.o) -> esito
FN assemble, 7
    mov LV(1), 0
    mov rax, [as_cmd]
    mov LV(7), rax
    LSTR rax, "-f"
    mov LV(6), rax
    LSTR rax, "elf64"
    mov LV(5), rax
    LSTR rax, "-o"
    mov LV(4), rax
    mov LV(3), rsi
    mov LV(2), rdi
    lea rdi, LA(7)
    call run_prog
    RET_

; arg(s): aggiunge s agli argomenti del linker (r15 = StrArr)
%macro LDARG 1
    lea rdi, [r15]
    mov rsi, %1
    call sa_push
%endmacro

; link(uscita) -> esito
FN link_all, 4
    mov rbx, rdi
    sub rsp, 32
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    mov r15, rsp
    LDARG [ld_cmd]
    LSTR rax, "-static"
    LDARG rax
    cmp qword [opt_s], 0
    je .ns
    LSTR rax, "-s"
    LDARG rax
.ns:LSTR rax, "-o"
    LDARG rax
    LDARG rbx
    cmp qword [opt_nostdlib], 0
    jne .nc1
    LSTR rdi, "%s/lib/crt1.o"
    mov rsi, [libc_dir]
    call format
    LDARG rax
    LSTR rdi, "%s/lib/crti.o"
    mov rsi, [libc_dir]
    call format
    LDARG rax
.nc1:
    xor r12d, r12d
.lp:cmp r12, [ld_paths+SA_LEN]
    jae .lpd
    mov rax, [ld_paths+SA_DATA]
    LSTR rdi, "-L%s"
    mov rsi, [rax+r12*8]
    call format
    LDARG rax
    inc r12
    jmp .lp
.lpd:
    cmp qword [opt_nostdlib], 0
    jne .nc2
    LSTR rdi, "-L%s/lib"
    mov rsi, [libc_dir]
    call format
    LDARG rax
.nc2:
    xor r12d, r12d
.li:cmp r12, [ld_items+SA_LEN]
    jae .lid
    mov rax, [ld_items+SA_DATA]
    LDARG [rax+r12*8]
    inc r12
    jmp .li
.lid:
    cmp qword [opt_nostdlib], 0
    jne .nc3
    LSTR rax, "--start-group"
    LDARG rax
    LSTR rax, "-lc"
    LDARG rax
    ; runtime di rospo (se c'e'): divisioni a 128 bit e simili
    LSTR rdi, "%s/lib/librospo.a"
    mov rsi, [libc_dir]
    call format
    mov r12, rax
    mov rdi, rax
    call file_exists
    test eax, eax
    jz .nr
    LDARG r12
.nr:LSTR rax, "--end-group"
    LDARG rax
    LSTR rdi, "%s/lib/crtn.o"
    mov rsi, [libc_dir]
    call format
    LDARG rax
.nc3:
    xor esi, esi
    LDARG rsi
    mov rdi, [r15+SA_DATA]
    call run_prog
    add rsp, 32
    RET_

; ---------------------------------------------------------------------------
; opzioni
; next_arg: rbx = indice corrente, r12 = argv; rax = argomento dopo l'opzione
; (attaccato, es. -Ifoo, o separato, es. -I foo). rdi = lunghezza del prefisso
%macro OPTARG 1
    mov rdi, [r12+rbx*8]
    add rdi, %1
    cmp byte [rdi], 0
    jne %%att
    inc rbx
    mov rdi, [r12+rbx*8]
    test rdi, rdi
    jnz %%att
    LSTR rdi, "rospo: manca l'argomento di un'opzione"
    call error
%%att:
    mov rax, rdi
%endmacro

%macro OPT 2                    ; OPT "testo", etichetta (uguaglianza esatta)
    mov rdi, r13
    LSTR rsi, %1
    call strcmp_
    test eax, eax
    jz %2
%endmacro
%macro OPTP 2                   ; OPTP "prefisso", etichetta
    mov rdi, r13
    LSTR rsi, %1
    call startswith
    test eax, eax
    jnz %2
%endmacro

FN main, 6
    mov rax, [g_argv]
    mov r12, rax
    mov r14, [g_argc]
    ; configurazione dall'ambiente
    LSTR rdi, "ROSPO_AS"
    call getenv_
    test rax, rax
    jnz .a1
    LSTR rax, "nasm"
.a1:mov [as_cmd], rax
    LSTR rdi, "ROSPO_LD"
    call getenv_
    test rax, rax
    jnz .a2
    LSTR rax, "ld"
.a2:mov [ld_cmd], rax
    LSTR rdi, "ROSPO_LIBC"
    call getenv_
    test rax, rax
    jnz .a3
    LSTR rax, "/usr/lib/musl"
.a3:mov [libc_dir], rax
    LSTR rdi, "ROSPO_INC"
    call getenv_
    test rax, rax
    jnz .a4
    LSTR rax, "/usr/lib/rospo/include"
.a4:mov [rospo_inc], rax
    mov ebx, 1
.opt:
    cmp rbx, r14
    jae .optd
    mov r13, [r12+rbx*8]
    cmp byte [r13], '-'
    jne .input
    cmp byte [r13+1], 0
    je .input
    OPT "-o", .o_o
    OPT "-c", .o_c
    OPT "-S", .o_S
    OPT "-E", .o_E
    OPT "-v", .o_v
    OPT "--version", .o_version
    OPT "-dumpversion", .o_dumpver
    OPT "-dumpmachine", .o_dumpmach
    OPT "-static", .next
    OPT "-s", .o_s
    OPT "-shared", .o_shared
    OPT "-nostdinc", .o_nostdinc
    OPT "-nostdlib", .o_nostdlib
    OPT "-include", .o_include
    OPT "-idirafter", .o_idirafter
    OPT "-isystem", .o_isystem
    OPT "-x", .o_x
    OPT "-MF", .skip1
    OPT "-MT", .skip1
    OPT "-MQ", .skip1
    OPT "-pthread", .next
    OPT "-pipe", .next
    OPT "-pedantic", .next
    OPT "-ansi", .next
    OPT "-rdynamic", .next
    OPT "-no-pie", .next
    OPT "-ffreestanding", .next
    OPT "-fpic", .o_fpic
    OPT "-fPIC", .o_fpic
    OPT "-fcommon", .o_fcommon
    OPT "-fno-common", .o_fnocommon
    OPTP "-I", .o_I
    OPTP "-D", .o_D
    OPTP "-U", .o_U
    OPTP "-L", .o_L
    OPTP "-l", .o_l
    OPTP "-O", .o_O
    OPTP "-g", .next
    OPTP "-W", .next
    OPTP "-w", .next
    OPTP "-std=", .next
    OPTP "-f", .next
    OPTP "-m", .next
    OPTP "-M", .next
    OPTP "-print", .next
    LSTR rdi, "rospo: opzione sconosciuta: %s"
    mov rsi, r13
    call error
.next:
    inc rbx
    jmp .opt
.skip1:
    add rbx, 2
    jmp .opt
.input:
    ; .o .a .so e simili vanno al linker, gli altri si compilano
    mov rdi, r13
    LSTR rsi, ".c"
    call ends_with
    test eax, eax
    jnz .in_c
    mov rdi, r13
    LSTR rsi, ".s"
    call ends_with
    test eax, eax
    jnz .in_c
    mov rdi, r13
    LSTR rsi, ".S"
    call ends_with
    test eax, eax
    jnz .in_c
    cmp word [r13], '-'
    je .in_c
    lea rdi, [ld_items]
    mov rsi, r13
    call sa_push
    jmp .next
.in_c:
    lea rdi, [in_files]
    mov rsi, r13
    call sa_push
    ; segnaposto nell'ordine del linker: l'oggetto prodotto
    lea rdi, [ld_items]
    xor esi, esi
    call sa_push
    jmp .next
.o_o:
    OPTARG 2
    mov [opt_o], rax
    jmp .next
.o_c:
    mov qword [opt_c], 1
    jmp .next
.o_S:
    mov qword [opt_S], 1
    jmp .next
.o_E:
    mov qword [opt_E], 1
    jmp .next
.o_v:
    mov qword [opt_v], 1
    LSTR rdi, `rospo 1.0 (compilatore C di Frog OS)\n`
    call err_str
    jmp .next
.o_version:
    LSTR rdi, `rospo 1.0 (compilatore C di Frog OS, C17)\n`
    call out_str
    xor eax, eax
    RET_
.o_dumpver:
    LSTR rdi, `1.0\n`
    call out_str
    xor eax, eax
    RET_
.o_dumpmach:
    LSTR rdi, `x86_64-linux-musl\n`
    call out_str
    xor eax, eax
    RET_
.o_s:
    mov qword [opt_s], 1
    jmp .next
.o_shared:
    LSTR rdi, "rospo: -shared non e' supportato (solo collegamento statico)"
    call error
.o_nostdinc:
    mov qword [opt_nostdinc], 1
    jmp .next
.o_nostdlib:
    mov qword [opt_nostdlib], 1
    jmp .next
.o_include:
    OPTARG 8
    lea rdi, [pre_incl]
    mov rsi, rax
    call sa_push
    jmp .next
.o_idirafter:
    OPTARG 10
    lea rdi, [inc_after]
    mov rsi, rax
    call sa_push
    jmp .next
.o_isystem:
    OPTARG 8
    lea rdi, [inc_user]
    mov rsi, rax
    call sa_push
    jmp .next
.o_x:
    OPTARG 2
    jmp .next
.o_fpic:
    mov qword [opt_fpic], 1
    jmp .next
.o_fcommon:
    mov qword [opt_fcommon], 1
    jmp .next
.o_fnocommon:
    mov qword [opt_fcommon], 0
    jmp .next
.o_I:
    OPTARG 2
    lea rdi, [inc_user]
    mov rsi, rax
    call sa_push
    jmp .next
.o_D:
    OPTARG 2
    ; nome=valore -> #define nome valore
    mov r15, rax
    mov rdi, rax
    mov esi, '='
    call strchr_
    test rax, rax
    jz .d1
    mov rdx, rax
    sub rdx, r15
    lea rcx, [rax+1]
    lea rdi, [defs]
    LSTR rsi, `#define %S %s\n`
    mov r8, rcx
    mov rcx, rdx
    mov rdx, r15
    call sb_printf
    jmp .next
.d1:lea rdi, [defs]
    LSTR rsi, `#define %s 1\n`
    mov rdx, r15
    call sb_printf
    jmp .next
.o_U:
    OPTARG 2
    lea rdi, [defs]
    LSTR rsi, `#undef %s\n`
    mov rdx, rax
    call sb_printf
    jmp .next
.o_L:
    OPTARG 2
    lea rdi, [ld_paths]
    mov rsi, rax
    call sa_push
    jmp .next
.o_l:
    OPTARG 2
    LSTR rdi, "-l%s"
    mov rsi, rax
    call format
    lea rdi, [ld_items]
    mov rsi, rax
    call sa_push
    jmp .next
.o_O:
    xor eax, eax
    cmp byte [r13+2], '0'
    je .o_O1
    mov eax, 1
.o_O1:
    mov [opt_O], rax
    jmp .next
.optd:
    ; cartelle degli include: -I, rospo, libc, -idirafter
    xor ebx, ebx
.i1:cmp rbx, [inc_user+SA_LEN]
    jae .i1d
    mov rax, [inc_user+SA_DATA]
    lea rdi, [include_paths]
    mov rsi, [rax+rbx*8]
    call sa_push
    inc rbx
    jmp .i1
.i1d:
    cmp qword [opt_nostdinc], 0
    jne .i2
    lea rdi, [include_paths]
    mov rsi, [rospo_inc]
    call sa_push
    LSTR rdi, "%s/include"
    mov rsi, [libc_dir]
    call format
    lea rdi, [include_paths]
    mov rsi, rax
    call sa_push
.i2:xor ebx, ebx
.i3:cmp rbx, [inc_after+SA_LEN]
    jae .i3d
    mov rax, [inc_after+SA_DATA]
    lea rdi, [include_paths]
    mov rsi, [rax+rbx*8]
    call sa_push
    inc rbx
    jmp .i3
.i3d:
    cmp qword [in_files+SA_LEN], 0
    jne .have
    cmp qword [ld_items+SA_LEN], 0
    jne .have
    LSTR rdi, "rospo: nessun file in ingresso"
    call error
.have:
    ; con -o e piu' file, -c/-S/-E non si possono usare
    cmp qword [opt_o], 0
    je .ok1
    cmp qword [in_files+SA_LEN], 1
    jbe .ok1
    mov rax, [opt_c]
    or rax, [opt_S]
    or rax, [opt_E]
    jz .ok1
    LSTR rdi, "rospo: -o con -c, -S o -E vuole un solo file"
    call error
.ok1:
    ; un file alla volta
    xor ebx, ebx                ; indice in in_files
    xor r15d, r15d              ; indice in ld_items
    mov LV(5), 0                ; esito
.f: cmp rbx, [in_files+SA_LEN]
    jae .fd
    mov rax, [in_files+SA_DATA]
    mov r13, [rax+rbx*8]        ; file
    ; trova il segnaposto
.fp:mov rax, [ld_items+SA_DATA]
    cmp qword [rax+r15*8], 0
    je .fpd
    inc r15
    jmp .fp
.fpd:
    cmp qword [opt_E], 0
    jne .doE
    mov rdi, r13
    LSTR rsi, ".s"
    call ends_with
    test eax, eax
    jnz .isasm
    ; assembly: con -S nel file finale, altrimenti temporaneo
    cmp qword [opt_S], 0
    je .tmpS
    mov rax, [opt_o]
    test rax, rax
    jnz .sS
    mov rdi, r13
    LSTR rsi, ".s"
    call replace_ext
.sS:mov LV(1), rax
    jmp .cc
.tmpS:
    LSTR rdi, ".s"
    call tmp_name
    mov LV(1), rax
.cc:lea rdi, [compile_one]
    mov rsi, r13
    mov rdx, LV(1)
    mov ecx, 1
    call in_child
    test eax, eax
    jnz .failed
    cmp qword [opt_S], 0
    jne .nextf
    mov rax, LV(1)
    jmp .asm
.isasm:
    mov rax, r13
.asm:
    mov LV(1), rax
    ; oggetto: con -c nel file finale, altrimenti temporaneo
    cmp qword [opt_c], 0
    je .tmpo
    mov rax, [opt_o]
    test rax, rax
    jnz .so
    mov rdi, r13
    LSTR rsi, ".o"
    call replace_ext
.so:mov LV(2), rax
    jmp .as
.tmpo:
    LSTR rdi, ".o"
    call tmp_name
    mov LV(2), rax
.as:mov rdi, LV(1)
    mov rsi, LV(2)
    call assemble
    test eax, eax
    jnz .failed
    mov rax, [ld_items+SA_DATA]
    mov rcx, LV(2)
    mov [rax+r15*8], rcx
    jmp .nextf
.doE:
    mov rax, [opt_o]
    test rax, rax
    jnz .eo
    LSTR rax, "-"
.eo:lea rdi, [compile_one]
    mov rsi, r13
    mov rdx, rax
    xor ecx, ecx
    call in_child
    test eax, eax
    jnz .failed
.nextf:
    inc rbx
    inc r15
    jmp .f
.failed:
    mov LV(5), 1
    jmp .end
.fd:
    mov rax, [opt_c]
    or rax, [opt_S]
    or rax, [opt_E]
    jnz .end
    mov rdi, [opt_o]
    test rdi, rdi
    jnz .lk
    LSTR rdi, "a.out"
.lk:call link_all
    test eax, eax
    jz .end
    mov LV(5), 1
.end:
    call cleanup
    mov rax, LV(5)
    RET_
