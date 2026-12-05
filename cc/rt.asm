; =============================================================================
;  Rospo - rt.asm: le fondamenta senza libreria C.
;  Memoria ad arena (non si libera mai nulla: un compilatore vive poco),
;  stringhe, buffer crescenti, formattazione, tabelle hash, file, errori.
; =============================================================================
bits 64
%include "rospo.inc"

CHUNK equ 64 << 20

section .bss
global g_argc, g_argv, g_envp
g_argc:     resq 1
g_argv:     resq 1
g_envp:     resq 1
heap_ptr:   resq 1
heap_end:   resq 1
outbuf:     resb 65536
outlen:     resq 1
errbuf:     resb 4096
errlen:     resq 1
fmtargs:    resq 8
global cur_file
cur_file:   resq 1          ; File in lettura (per error_at)

section .text
extern main

global _start
_start:
    xor ebp, ebp
    mov rdi, [rsp]
    lea rsi, [rsp+8]
    lea rdx, [rsi+rdi*8+8]
    mov [g_argc], rdi
    mov [g_argv], rsi
    mov [g_envp], rdx
    and rsp, -16
    call main
    push rax
    call out_flush
    call err_flush
    pop rdi
global sys_exit
sys_exit:
    SYS 231
    hlt

; ---------------------------------------------------------------------------
; alloc(n): memoria azzerata, allineata a 16
global alloc
alloc:
    add rdi, 15
    and rdi, -16
    mov rax, [heap_ptr]
    lea rdx, [rax+rdi]
    cmp rdx, [heap_end]
    ja .grow
    mov [heap_ptr], rdx
    ret
.grow:
    push rdi
    mov rsi, CHUNK
    cmp rdi, CHUNK / 4
    jb .small
    ; blocco grande: una mappatura tutta sua
    lea rsi, [rdi+4095]
    and rsi, -4096
    xor edi, edi
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    pop rdi
    cmp rax, -4096
    ja .oom
    ret
.small:
    xor edi, edi
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    pop rdi
    cmp rax, -4096
    ja .oom
    lea rdx, [rax+CHUNK]
    mov [heap_end], rdx
    lea rdx, [rax+rdi]
    mov [heap_ptr], rdx
    ret
.oom:
    LSTR rdi, "rospo: memoria esaurita"
    call error

; ---------------------------------------------------------------------------
; stringhe e memoria
global memcpy_, memset_, memcmp_, strlen_, strcmp_, strncmp_, strdup_, strndup_
global strchr_, strrchr_, startswith
memcpy_:
    mov rax, rdi
    mov rcx, rdx
    rep movsb
    ret
memset_:
    mov r8, rdi
    mov eax, esi
    mov rcx, rdx
    rep stosb
    mov rax, r8
    ret
memcmp_:
    xor eax, eax
    test rdx, rdx
    jz .eq
    xor ecx, ecx
.l: movzx eax, byte [rdi+rcx]
    movzx r8d, byte [rsi+rcx]
    sub eax, r8d
    jnz .ret
    inc rcx
    cmp rcx, rdx
    jb .l
.eq:
.ret:
    ret
strlen_:
    mov rax, rdi
.l: cmp byte [rax], 0
    je .e
    inc rax
    jmp .l
.e: sub rax, rdi
    ret
strcmp_:
.l: movzx eax, byte [rdi]
    movzx ecx, byte [rsi]
    sub eax, ecx
    jnz .r
    test ecx, ecx
    jz .r
    inc rdi
    inc rsi
    jmp .l
.r: ret
strncmp_:
    xor eax, eax
.l: test rdx, rdx
    jz .r
    movzx eax, byte [rdi]
    movzx ecx, byte [rsi]
    sub eax, ecx
    jnz .r
    test ecx, ecx
    jz .r
    inc rdi
    inc rsi
    dec rdx
    jmp .l
.r: ret
; startswith(p, q): eax = 1 se p comincia con q
startswith:
.l: movzx ecx, byte [rsi]
    test ecx, ecx
    jz .y
    cmp cl, [rdi]
    jne .n
    inc rdi
    inc rsi
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret
strchr_:
.l: movzx eax, byte [rdi]
    cmp eax, esi
    je .y
    test eax, eax
    jz .n
    inc rdi
    jmp .l
.y: mov rax, rdi
    ret
.n: xor eax, eax
    ret
strrchr_:
    xor eax, eax
.l: movzx ecx, byte [rdi]
    cmp ecx, esi
    jne .s
    mov rax, rdi
.s: test ecx, ecx
    jz .e
    inc rdi
    jmp .l
.e: ret
strdup_:
    push rdi
    call strlen_
    mov rsi, rax
    pop rdi
strndup_:                       ; (p, n): copia con lo zero finale
    push rdi
    push rsi
    lea rdi, [rsi+1]
    call alloc
    pop rcx
    pop rsi
    mov rdi, rax
    rep movsb
    mov byte [rdi], 0
    ret

; ---------------------------------------------------------------------------
; sb: buffer crescente. sb_putn(sb, p, n)
global sb_putc, sb_puts, sb_putn, sb_printf, sb_cstr, sb_reserve
sb_reserve:                     ; (sb, n): spazio per altri n byte
    mov rax, [rdi+SB_LEN]
    add rax, rsi
    cmp rax, [rdi+SB_CAP]
    jbe .ok
    push rbx
    push r12
    mov rbx, rdi
    mov r12, [rdi+SB_CAP]
    shl r12, 1
    cmp r12, 256
    jae .c1
    mov r12, 256
.c1:cmp r12, rax
    jae .c2
    mov r12, rax
    add r12, rax
.c2:mov rdi, r12
    call alloc
    mov rdi, rax
    mov rsi, [rbx+SB_DATA]
    mov rcx, [rbx+SB_LEN]
    mov [rbx+SB_DATA], rax
    mov [rbx+SB_CAP], r12
    test rsi, rsi
    jz .c3
    rep movsb
.c3:pop r12
    pop rbx
.ok:ret
sb_putc:
    push rsi
    push rdi
    mov esi, 2
    call sb_reserve
    pop rdi
    pop rsi
    mov rax, [rdi+SB_DATA]
    mov rcx, [rdi+SB_LEN]
    mov [rax+rcx], sil
    inc rcx
    mov [rdi+SB_LEN], rcx
    ret
sb_puts:
    push rdi
    push rsi
    mov rdi, rsi
    call strlen_
    mov rdx, rax
    pop rsi
    pop rdi
sb_putn:
    push rdi
    push rsi
    push rdx
    lea rsi, [rdx+1]
    call sb_reserve
    pop rcx
    pop rsi
    pop rdx
    mov rdi, [rdx+SB_DATA]
    add rdi, [rdx+SB_LEN]
    add [rdx+SB_LEN], rcx
    rep movsb
    ret
; sb_cstr(sb): puntatore al testo terminato da zero (lo zero non conta)
sb_cstr:
    push rdi
    mov esi, 1
    call sb_reserve
    pop rdi
    mov rax, [rdi+SB_DATA]
    mov rcx, [rdi+SB_LEN]
    mov byte [rax+rcx], 0
    ret

; sb_printf(sb, fmt, a1, a2, a3, a4)
sb_printf:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    mov [rbp-48], rdx
    mov [rbp-40], rcx
    mov [rbp-32], r8
    mov [rbp-24], r9
    lea rdx, [rbp-48]
    call vfmt
    leave
    ret

; format(fmt, a1..a5): nuova stringa
global format
format:
    push rbp
    mov rbp, rsp
    sub rsp, 80
    mov [rbp-48], rsi
    mov [rbp-40], rdx
    mov [rbp-32], rcx
    mov [rbp-24], r8
    mov [rbp-16], r9
    mov qword [rbp-80], 0
    mov qword [rbp-72], 0
    mov qword [rbp-64], 0
    mov rsi, rdi
    lea rdi, [rbp-80]
    lea rdx, [rbp-48]
    call vfmt
    lea rdi, [rbp-80]
    call sb_cstr
    leave
    ret

; vfmt(sb, fmt, args): %s %d %u %x %c %S(ptr,len) %%; 'l' ignorato
global vfmt
vfmt:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.loop:
    movzx eax, byte [r12]
    test eax, eax
    jz .done
    inc r12
    cmp eax, '%'
    je .pct
.lit:
    mov rdi, rbx
    mov esi, eax
    call sb_putc
    jmp .loop
.pct:
    movzx eax, byte [r12]
    inc r12
    cmp eax, 'l'
    je .pct
    cmp eax, 'z'
    je .pct
    cmp eax, '%'
    je .lit
    mov rsi, [r13]
    add r13, 8
    cmp eax, 's'
    je .s
    cmp eax, 'd'
    je .d
    cmp eax, 'u'
    je .u
    cmp eax, 'x'
    je .x
    cmp eax, 'c'
    je .c
    cmp eax, 'S'
    je .S
    jmp .loop
.s: mov rdi, rbx
    test rsi, rsi
    jnz .s1
    LSTR rsi, "(null)"
.s1:call sb_puts
    jmp .loop
.S: mov rdx, [r13]
    add r13, 8
    mov rdi, rbx
    call sb_putn
    jmp .loop
.c: mov rdi, rbx
    call sb_putc
    jmp .loop
.d: mov rdi, rbx
    call sb_int
    jmp .loop
.u: mov rdi, rbx
    call sb_uint
    jmp .loop
.x: mov rdi, rbx
    call sb_hex
    jmp .loop
.done:
    pop r13
    pop r12
    pop rbx
    ret

; sb_int(sb, v) / sb_uint(sb, v) / sb_hex(sb, v)
global sb_int, sb_uint, sb_hex
sb_int:
    test rsi, rsi
    jns sb_uint
    push rdi
    push rsi
    mov esi, '-'
    call sb_putc
    pop rsi
    pop rdi
    neg rsi
sb_uint:
    sub rsp, 40
    mov rax, rsi
    lea r8, [rsp+32]
    mov ecx, 10
.l: xor edx, edx
    div rcx
    add dl, '0'
    dec r8
    mov [r8], dl
    test rax, rax
    jnz .l
    lea rdx, [rsp+32]
    sub rdx, r8
    mov rsi, r8
    call sb_putn
    add rsp, 40
    ret
sb_hex:
    sub rsp, 40
    mov rax, rsi
    lea r8, [rsp+32]
.l: mov edx, eax
    and edx, 15
    cmp edx, 10
    jb .d
    add edx, 'a' - 10 - '0'
.d: add edx, '0'
    dec r8
    mov [r8], dl
    shr rax, 4
    jnz .l
    lea rdx, [rsp+32]
    sub rdx, r8
    mov rsi, r8
    call sb_putn
    add rsp, 40
    ret

; ---------------------------------------------------------------------------
; uscita: out_str/out_putn su stdout (con buffer), err_str su stderr
global out_str, out_putn, out_flush, err_str, err_putn, err_flush, err_num, out_fd
section .data
out_fd: dq 1
section .text
out_str:
    push rdi
    call strlen_
    pop rsi
    mov rdi, rsi
    mov rsi, rax
out_putn:                       ; (p, n)
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, [outlen]
    add rax, r12
    cmp rax, 65536
    jbe .cp
    call out_flush
    cmp r12, 65536
    jbe .cp
    mov rdi, [out_fd]
    mov rsi, rbx
    mov rdx, r12
    call write_all
    jmp .r
.cp:lea rdi, [outbuf]
    add rdi, [outlen]
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    add [outlen], r12
.r: pop r12
    pop rbx
    ret
out_flush:
    mov rdx, [outlen]
    test rdx, rdx
    jz .r
    mov rdi, [out_fd]
    lea rsi, [outbuf]
    call write_all
    mov qword [outlen], 0
.r: ret
; write_all(fd, p, n)
global write_all
write_all:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.l: test r13, r13
    jz .r
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    SYS 1
    cmp rax, -4
    je .l
    test rax, rax
    jle .r
    add r12, rax
    sub r13, rax
    jmp .l
.r: pop r13
    pop r12
    pop rbx
    ret
err_str:
    push rdi
    call strlen_
    pop rsi
    mov rdi, rsi
    mov rsi, rax
err_putn:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, [errlen]
    add rax, r12
    cmp rax, 4096
    jbe .cp
    call err_flush
    cmp r12, 4096
    jbe .cp
    mov edi, 2
    mov rsi, rbx
    mov rdx, r12
    call write_all
    jmp .r
.cp:lea rdi, [errbuf]
    add rdi, [errlen]
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    add [errlen], r12
.r: pop r12
    pop rbx
    ret
err_flush:
    mov rdx, [errlen]
    test rdx, rdx
    jz .r
    mov edi, 2
    lea rsi, [errbuf]
    call write_all
    mov qword [errlen], 0
.r: ret
err_num:
    push rbp
    mov rbp, rsp
    sub rsp, 32
    mov qword [rbp-32], 0
    mov qword [rbp-24], 0
    mov qword [rbp-16], 0
    mov rsi, rdi
    lea rdi, [rbp-32]
    call sb_int
    mov rdi, [rbp-32]
    mov rsi, [rbp-24]
    call err_putn
    leave
    ret

; ---------------------------------------------------------------------------
; errori: error(fmt, a1..a5) stampa e termina
global error, error_at, error_tok, warn_tok, verror_tok
error:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    mov [rbp-48], rsi
    mov [rbp-40], rdx
    mov [rbp-32], rcx
    mov [rbp-24], r8
    mov [rbp-16], r9
    lea rdx, [rbp-48]
    mov rsi, rdi
    call err_vfmt
    LSTR rdi, `\n`
    call err_str
    call out_flush
    call err_flush
    mov edi, 1
    jmp sys_exit

; err_vfmt(fmt, args): formatta su stderr
err_vfmt:
    push rbp
    mov rbp, rsp
    sub rsp, 32
    mov qword [rbp-32], 0
    mov qword [rbp-24], 0
    mov qword [rbp-16], 0
    lea rdi, [rbp-32]
    call vfmt
    mov rdi, [rbp-32]
    mov rsi, [rbp-24]
    call err_putn
    leave
    ret

; verror_at(file, loc, line, kind, fmt, args): "file:riga:col: kind: msg" + riga + ^
; rdi=File, rsi=loc, rdx=riga, rcx="error"/"warning", r8=fmt, r9=args
global verror_at
verror_at:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, r8
    mov r15, r9
    mov [rbp-48], rcx
    ; inizio della riga
    mov rax, r12
    mov rdx, [rbx+FL_TEXT]
.b: cmp rax, rdx
    jbe .bd
    cmp byte [rax-1], 10
    je .bd
    dec rax
    jmp .b
.bd:mov [rbp-56], rax
    mov rdi, [rbx+FL_DISP]
    test rdi, rdi
    jnz .n1
    mov rdi, [rbx+FL_NAME]
.n1:call err_str
    LSTR rdi, ":"
    call err_str
    mov rdi, r13
    call err_num
    LSTR rdi, ":"
    call err_str
    mov rdi, r12
    sub rdi, [rbp-56]
    inc rdi
    call err_num
    LSTR rdi, ": "
    call err_str
    mov rdi, [rbp-48]
    call err_str
    LSTR rdi, ": "
    call err_str
    mov rdi, r14
    mov rsi, r15
    call err_vfmt
    LSTR rdi, `\n `
    call err_str
    ; la riga
    mov rdi, [rbp-56]
    mov rsi, rdi
.e: cmp byte [rsi], 10
    je .ed
    cmp byte [rsi], 0
    je .ed
    inc rsi
    jmp .e
.ed:sub rsi, rdi
    call err_putn
    LSTR rdi, `\n `
    call err_str
    mov rbx, [rbp-56]
.sp:cmp rbx, r12
    jae .spd
    LSTR rdi, " "
    cmp byte [rbx], 9
    jne .sp1
    LSTR rdi, `\t`
.sp1:
    call err_str
    inc rbx
    jmp .sp
.spd:
    LSTR rdi, `^\n`
    call err_str
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; error_tok(tok, fmt, a1..a4)
error_tok:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    mov [rbp-48], rdx
    mov [rbp-40], rcx
    mov [rbp-32], r8
    mov [rbp-24], r9
    lea r9, [rbp-48]
    LSTR rcx, "errore"
    call tok_report
    call out_flush
    call err_flush
    mov edi, 1
    jmp sys_exit
warn_tok:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    mov [rbp-48], rdx
    mov [rbp-40], rcx
    mov [rbp-32], r8
    mov [rbp-24], r9
    lea r9, [rbp-48]
    LSTR rcx, "avviso"
    call tok_report
    leave
    ret
; tok_report(tok, fmt, _, kind, _, args): risale all'origine delle macro
tok_report:
    push rbx
    mov rbx, rdi
    mov r8, rsi
    mov rdi, [rbx+T_FILE]
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LINE]
    call verror_at
    ; se il token viene da una macro, mostra anche dove
    pop rbx
    ret

; error_at(loc, fmt, a1..a4): errore nel file in lettura
error_at:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    mov [rbp-48], rdx
    mov [rbp-40], rcx
    mov [rbp-32], r8
    mov [rbp-24], r9
    mov r8, rsi
    mov rsi, rdi
    ; numero di riga contando gli a capo
    mov rax, [cur_file]
    mov rcx, [rax+FL_TEXT]
    mov edx, 1
.c: cmp rcx, rsi
    jae .cd
    cmp byte [rcx], 10
    jne .c1
    inc rdx
.c1:inc rcx
    jmp .c
.cd:mov rdi, rax
    LSTR rcx, "errore"
    lea r9, [rbp-48]
    call verror_at
    call out_flush
    call err_flush
    mov edi, 1
    jmp sys_exit

; ---------------------------------------------------------------------------
; token: equal(tok, "op"), skip(tok, "op"), consume(&rest, tok, "op")
global equal, skip, consume
equal:
    mov rcx, [rdi+T_LEN]
    mov rdi, [rdi+T_LOC]
    xor edx, edx
.l: cmp rdx, rcx
    jae .end
    movzx eax, byte [rsi+rdx]
    cmp al, [rdi+rdx]
    jne .n
    inc rdx
    jmp .l
.end:
    cmp byte [rsi+rdx], 0
    jne .n
    mov eax, 1
    ret
.n: xor eax, eax
    ret
skip:
    push rdi
    push rsi
    call equal
    pop rsi
    pop rdi
    test eax, eax
    jz .err
    mov rax, [rdi+T_NEXT]
    ret
.err:
    mov rdx, rsi
    LSTR rsi, "atteso '%s'"
    call error_tok
consume:
    push rdi
    push rsi
    mov rdi, rsi
    mov rsi, rdx
    call equal
    pop rsi
    pop rdi
    test eax, eax
    jz .n
    mov rsi, [rsi+T_NEXT]
.n: mov [rdi], rsi
    ret

; ---------------------------------------------------------------------------
; file: read_file(path) -> rax testo (con "\n\0" in fondo) o 0, rdx lunghezza
global read_file, file_exists, sys_open, sys_close
read_file:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rbx, rdi
    cmp word [rdi], '-'
    jne .open
    xor r12d, r12d
    jmp .rd
.open:
    mov rdi, rbx
    xor esi, esi
    xor edx, edx
    SYS 2
    test rax, rax
    js .fail
    mov r12, rax
.rd:
    sub rsp, SB_SIZE
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
.l: mov rdi, rsp
    mov esi, 65536
    call sb_reserve
    mov rdi, r12
    mov rsi, [rsp+SB_DATA]
    add rsi, [rsp+SB_LEN]
    mov rdx, 65536
    SYS 0
    cmp rax, -4
    je .l
    test rax, rax
    jle .eof
    add [rsp+SB_LEN], rax
    jmp .l
.eof:
    test r12, r12
    jz .nc
    mov rdi, r12
    SYS 3
.nc:
    mov rcx, [rsp+SB_LEN]
    test rcx, rcx
    jz .addnl
    mov rax, [rsp+SB_DATA]
    cmp byte [rax+rcx-1], 10
    je .nl
.addnl:
    mov rdi, rsp
    mov esi, 10
    call sb_putc
.nl:mov rdi, rsp
    call sb_cstr
    mov rdx, [rsp+SB_LEN]
    add rsp, SB_SIZE
    jmp .r
.fail:
    xor eax, eax
.r: add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; file_exists(path): eax = 1 se e' un file (o una cartella) leggibile
file_exists:
    sub rsp, 152
    mov rsi, rsp
    SYS 4
    add rsp, 152
    test rax, rax
    setz al
    movzx eax, al
    ret

; ---------------------------------------------------------------------------
; tabella hash (indirizzamento aperto, capacita' potenza di 2)
; voce: chiave, lunghezza, valore (24 byte); chiave -1 = cancellata
global hm_get, hm_get2, hm_put, hm_put2, hm_del2, hm_get_ent
fnv:                            ; (p, n) -> rax
    mov rax, 0xcbf29ce484222325
    mov r8, 0x100000001b3
    xor ecx, ecx
.l: cmp rcx, rsi
    jae .e
    imul rax, r8
    movzx edx, byte [rdi+rcx]
    xor rax, rdx
    inc rcx
    jmp .l
.e: ret

hm_get:
    push rdi
    push rsi
    mov rdi, rsi
    call strlen_
    mov rdx, rax
    pop rsi
    pop rdi
hm_get2:
    call hm_get_ent
    test rax, rax
    jz .r
    mov rax, [rax+16]
.r: ret

; hm_get_ent(map, key, len) -> voce o 0
hm_get_ent:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp qword [rbx+HM_BUCKETS], 0
    je .none
    mov rdi, r12
    mov rsi, r13
    call fnv
    mov r14, rax
    mov r15, [rbx+HM_CAP]
.l: dec r15
    js .none
    mov rcx, [rbx+HM_CAP]
    dec rcx
    and r14, rcx
    lea rax, [r14+r14*2]
    mov rcx, [rbx+HM_BUCKETS]
    lea rax, [rcx+rax*8]
    mov rcx, [rax]
    test rcx, rcx
    jz .none
    cmp rcx, -1
    je .next
    cmp [rax+8], r13
    jne .next
    push rax
    mov rdi, rcx
    mov rsi, r12
    mov rdx, r13
    call memcmp_
    mov ecx, eax
    pop rax
    test ecx, ecx
    jz .found
.next:
    inc r14
    jmp .l
.none:
    xor eax, eax
.found:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

hm_put:
    push rdi
    push rsi
    push rdx
    mov rdi, rsi
    call strlen_
    pop rcx
    pop rsi
    pop rdi
    mov rdx, rax
hm_put2:                        ; (map, key, len, val)
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    cmp qword [rbx+HM_BUCKETS], 0
    jne .h1
    mov rdi, 16*24
    call alloc
    mov [rbx+HM_BUCKETS], rax
    mov qword [rbx+HM_CAP], 16
    jmp .h2
.h1:mov rax, [rbx+HM_USED]
    imul rax, 100
    xor edx, edx
    div qword [rbx+HM_CAP]
    cmp rax, 70
    jb .h2
    mov rdi, rbx
    call hm_rehash
.h2:
    ; esiste gia'?
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call hm_get_ent
    test rax, rax
    jz .ins
    mov [rax+16], r14
    jmp .r
.ins:
    mov rdi, r12
    mov rsi, r13
    call fnv
    mov r15, rax
.l: mov rcx, [rbx+HM_CAP]
    dec rcx
    and r15, rcx
    lea rax, [r15+r15*2]
    mov rcx, [rbx+HM_BUCKETS]
    lea rax, [rcx+rax*8]
    mov rcx, [rax]
    test rcx, rcx
    jz .new
    cmp rcx, -1
    je .tomb
    inc r15
    jmp .l
.new:
    inc qword [rbx+HM_USED]
.tomb:
    mov [rax], r12
    mov [rax+8], r13
    mov [rax+16], r14
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

hm_rehash:                      ; (map)
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov rbx, rdi
    ; conta le chiavi vive
    xor r12d, r12d
    xor ecx, ecx
    mov rsi, [rbx+HM_BUCKETS]
.c: cmp rcx, [rbx+HM_CAP]
    jae .cd
    lea rax, [rcx+rcx*2]
    mov rax, [rsi+rax*8]
    test rax, rax
    jz .c1
    cmp rax, -1
    je .c1
    inc r12
.c1:inc rcx
    jmp .c
.cd:mov r13, [rbx+HM_CAP]
.g: mov rax, r12
    imul rax, 100
    xor edx, edx
    div r13
    cmp rax, 50
    jb .gd
    shl r13, 1
    jmp .g
.gd:
    lea rdi, [r13+r13*2]
    shl rdi, 3
    call alloc
    mov [rsp], rax
    mov [rsp+8], r13
    mov qword [rsp+16], 0
    xor r14d, r14d
    mov r15, [rbx+HM_BUCKETS]
.cp:cmp r14, [rbx+HM_CAP]
    jae .cpd
    lea rax, [r14+r14*2]
    lea rax, [r15+rax*8]
    mov rsi, [rax]
    test rsi, rsi
    jz .cp1
    cmp rsi, -1
    je .cp1
    mov rdx, [rax+8]
    mov rcx, [rax+16]
    mov rdi, rsp
    call hm_put2
.cp1:
    inc r14
    jmp .cp
.cpd:
    mov rax, [rsp]
    mov [rbx+HM_BUCKETS], rax
    mov rax, [rsp+8]
    mov [rbx+HM_CAP], rax
    mov rax, [rsp+16]
    mov [rbx+HM_USED], rax
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

hm_del2:
    call hm_get_ent
    test rax, rax
    jz .r
    mov qword [rax], -1
.r: ret

; sa_push(arr, s)
global sa_push
sa_push:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx+SA_LEN]
    cmp rax, [rbx+SA_CAP]
    jb .ok
    mov rdi, [rbx+SA_CAP]
    shl rdi, 1
    cmp rdi, 8
    jae .c
    mov edi, 8
.c: mov [rbx+SA_CAP], rdi
    shl rdi, 3
    call alloc
    mov rdi, rax
    mov rsi, [rbx+SA_DATA]
    mov rcx, [rbx+SA_LEN]
    shl rcx, 3
    mov [rbx+SA_DATA], rax
    test rsi, rsi
    jz .ok
    rep movsb
.ok:mov rax, [rbx+SA_DATA]
    mov rcx, [rbx+SA_LEN]
    mov [rax+rcx*8], r12
    inc qword [rbx+SA_LEN]
    add rsp, 8
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; UTF-8: u_decode(p) -> eax carattere, rdx posizione dopo
global u_decode, u_encode
u_decode:
    movzx eax, byte [rdi]
    lea rdx, [rdi+1]
    cmp eax, 0x80
    jb .r
    cmp eax, 0xf0
    jae .l4
    cmp eax, 0xe0
    jae .l3
    cmp eax, 0xc0
    jae .l2
    ret                         ; byte isolato: lo prende com'e'
.l4:and eax, 7
    mov ecx, 3
    jmp .go
.l3:and eax, 15
    mov ecx, 2
    jmp .go
.l2:and eax, 31
    mov ecx, 1
.go:movzx r8d, byte [rdx]
    mov r9d, r8d
    and r9d, 0xc0
    cmp r9d, 0x80
    jne .r
    shl eax, 6
    and r8d, 63
    or eax, r8d
    inc rdx
    dec ecx
    jnz .go
.r: ret
; u_encode(buf, c) -> eax byte scritti
u_encode:
    mov eax, esi
    cmp esi, 0x7f
    ja .m2
    mov [rdi], sil
    mov eax, 1
    ret
.m2:cmp esi, 0x7ff
    ja .m3
    shr eax, 6
    or al, 0xc0
    mov [rdi], al
    mov eax, esi
    and al, 63
    or al, 0x80
    mov [rdi+1], al
    mov eax, 2
    ret
.m3:cmp esi, 0xffff
    ja .m4
    shr eax, 12
    or al, 0xe0
    mov [rdi], al
    mov eax, esi
    shr eax, 6
    and al, 63
    or al, 0x80
    mov [rdi+1], al
    mov eax, esi
    and al, 63
    or al, 0x80
    mov [rdi+2], al
    mov eax, 3
    ret
.m4:shr eax, 18
    or al, 0xf0
    mov [rdi], al
    mov eax, esi
    shr eax, 12
    and al, 63
    or al, 0x80
    mov [rdi+1], al
    mov eax, esi
    shr eax, 6
    and al, 63
    or al, 0x80
    mov [rdi+2], al
    mov eax, esi
    and al, 63
    or al, 0x80
    mov [rdi+3], al
    mov eax, 4
    ret

; getenv_(nome) -> valore o 0
global getenv_
getenv_:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    mov rbx, [g_envp]
.l: mov rdi, [rbx]
    test rdi, rdi
    jz .n
    mov rsi, r12
    call startswith
    test eax, eax
    jz .nx
    ; rdi e' avanzato fino alla fine del nome
    cmp byte [rdi], '='
    jne .nx
    lea rax, [rdi+1]
    jmp .r
.nx:add rbx, 8
    jmp .l
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret
