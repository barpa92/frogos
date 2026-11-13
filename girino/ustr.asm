; =============================================================================
;  Girino - ustr.asm: indici e lunghezze delle stringhe in unita' UTF-16.
;  Le stringhe restano UTF-8 (surrogati isolati in forma WTF-8, 3 byte): per JavaScript
;  pero' length, charCodeAt, slice, indexOf ecc. contano unita' UTF-16, come nei browser.
;  Il caso ASCII e' veloce (indice = byte); per le altre un piccolo cache (stringa, punto di
;  controllo) rende lineare una scansione sequenziale.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern gc_count, galloc_str, str_new

section .bss
uc_ptr:   resq 1
uc_gc:    resq 1
uc_ascii: resq 1
uc_ulen:  resq 1
uc_ku:    resq 1
uc_kb:    resq 1

section .text
global u16_len, u16_to_byte, u16_from_byte, str_slice_u, decode_at, concat_needs_merge, concat_merge
global uc_ascii

; ustr_prep: rdi = stringa (raw). Conserva rdi. Clobbera rax, rcx, rdx, rsi, r8
ustr_prep:
    mov rax, [gc_count]
    cmp rdi, [uc_ptr]
    jne .miss
    cmp rax, [uc_gc]
    je .ret
.miss:
    mov [uc_ptr], rdi
    mov [uc_gc], rax
    mov ecx, [rdi + JS_LEN]
    lea rsi, [rdi + JS_DATA]
    mov r8, 0x8080808080808080
    mov edx, ecx
.q:
    cmp edx, 8
    jb .t
    test [rsi], r8
    jnz .non
    add rsi, 8
    sub edx, 8
    jmp .q
.t:
    test edx, edx
    jz .asc
    test byte [rsi], 0x80
    jnz .non
    inc rsi
    dec edx
    jmp .t
.asc:
    mov qword [uc_ascii], 1
    mov [uc_ulen], rcx
    mov qword [uc_ku], 0
    mov qword [uc_kb], 0
.ret:
    ret
.non:
    mov qword [uc_ascii], 0
    lea rsi, [rdi + JS_DATA]
    xor eax, eax
    mov edx, ecx
.n:
    test edx, edx
    jz .nd
    movzx ecx, byte [rsi]
    inc rsi
    dec edx
    mov r8d, ecx
    and r8d, 0xC0
    cmp r8d, 0x80
    je .n
    inc eax
    cmp ecx, 0xF0
    jb .n
    inc eax
    jmp .n
.nd:
    mov [uc_ulen], rax
    mov qword [uc_ku], 0
    mov qword [uc_kb], 0
    ret

; u16_len: rdi = stringa -> eax = unita'
u16_len:
    call ustr_prep
    mov eax, [uc_ulen]
    ret

; u16_to_byte: rdi = stringa, esi = unita' -> rax = scarto in byte, edx = 1 se cade a meta' di una coppia
u16_to_byte:
    push rsi
    call ustr_prep
    pop rsi
    mov esi, esi
    cmp qword [uc_ascii], 0
    je .na
    mov eax, esi
    xor edx, edx
    ret
.na:
    mov rax, [uc_ku]
    mov rcx, [uc_kb]
    cmp rax, rsi
    jbe .go
    xor eax, eax
    xor ecx, ecx
.go:
    mov r8d, [rdi + JS_LEN]
.w:
    cmp rax, rsi
    jae .done
    cmp ecx, r8d
    jae .done
    movzx edx, byte [rdi + JS_DATA + rcx]
    mov r9d, 1
    cmp edx, 0xC0
    jb .adv
    mov r9d, 2
    cmp edx, 0xE0
    jb .adv
    mov r9d, 3
    cmp edx, 0xF0
    jb .adv
    lea r10, [rax + 2]
    cmp r10, rsi
    ja .mid
    add rax, 2
    add rcx, 4
    jmp .w
.adv:
    inc rax
    add rcx, r9
    jmp .w
.mid:
    mov rax, rcx
    mov edx, 1
    ret
.done:
    mov [uc_ku], rax
    mov [uc_kb], rcx
    mov rax, rcx
    xor edx, edx
    ret

; u16_from_byte: rdi = stringa, rsi = scarto in byte (su un confine) -> eax = unita'
u16_from_byte:
    push rsi
    call ustr_prep
    pop rsi
    cmp qword [uc_ascii], 0
    je .na
    mov eax, esi
    ret
.na:
    xor eax, eax
    xor ecx, ecx
.l:
    cmp rcx, rsi
    jae .r
    movzx edx, byte [rdi + JS_DATA + rcx]
    inc rcx
    mov r8d, edx
    and r8d, 0xC0
    cmp r8d, 0x80
    je .l
    inc eax
    cmp edx, 0xF0
    jb .l
    inc eax
    jmp .l
.r:
    ret

; decode_at: rdi = stringa, rsi = scarto -> eax = punto di codice, edx = larghezza in byte
decode_at:
    mov r8d, [rdi + JS_LEN]
    sub r8d, esi
    lea r9, [rdi + JS_DATA + rsi]
    movzx eax, byte [r9]
    mov edx, 1
    cmp eax, 0xC0
    jb .r
    cmp eax, 0xE0
    jb .two
    cmp eax, 0xF0
    jb .three
    cmp r8d, 4
    jb .r
    and eax, 7
    shl eax, 18
    movzx ecx, byte [r9 + 1]
    and ecx, 0x3F
    shl ecx, 12
    or eax, ecx
    movzx ecx, byte [r9 + 2]
    and ecx, 0x3F
    shl ecx, 6
    or eax, ecx
    movzx ecx, byte [r9 + 3]
    and ecx, 0x3F
    or eax, ecx
    mov edx, 4
    ret
.three:
    cmp r8d, 3
    jb .r
    and eax, 0xF
    shl eax, 12
    movzx ecx, byte [r9 + 1]
    and ecx, 0x3F
    shl ecx, 6
    or eax, ecx
    movzx ecx, byte [r9 + 2]
    and ecx, 0x3F
    or eax, ecx
    mov edx, 3
    ret
.two:
    cmp r8d, 2
    jb .r
    and eax, 0x1F
    shl eax, 6
    movzx ecx, byte [r9 + 1]
    and ecx, 0x3F
    or eax, ecx
    mov edx, 2
.r:
    ret

; enc3: eax = unita' (BMP) -> 3 byte in [rdi], rdi avanza
enc3:
    mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 0x3F
    or cl, 0x80
    mov [rdi + 1], cl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 2], al
    add rdi, 3
    ret

; str_slice_u: rdi = stringa, esi = da, edx = a (unita') -> rax = nuova stringa
; Cornice: [rsp] fine, [rsp+8] flag fine-a-meta', [rsp+16] byte intermedi, [rsp+24] lunghezza totale
str_slice_u:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    call u16_len
    cmp r13d, eax
    jbe .c1
    mov r13d, eax
.c1:
    cmp r12d, r13d
    jae .empty
    cmp qword [uc_ascii], 0
    je .na
    lea rdi, [rbx + JS_DATA + r12]
    mov esi, r13d
    sub esi, r12d
    call str_new
    jmp .out
.empty:
    lea rdi, [rbx + JS_DATA]
    xor esi, esi
    call str_new
    jmp .out
.na:
    mov rdi, rbx
    mov esi, r12d
    call u16_to_byte
    mov r14, rax                ; scarto di partenza
    mov r15d, edx               ; a meta' di una coppia?
    mov rdi, rbx
    mov esi, r13d
    call u16_to_byte
    mov [rsp], rax              ; scarto di fine
    mov [rsp + 8], rdx
    mov r12, r14                ; inizio dei byte interi
    test r15d, r15d
    jz .s1
    add r12, 4
.s1:
    xor esi, esi
    cmp rax, r12
    jbe .m0
    mov rsi, rax
    sub rsi, r12
.m0:
    mov [rsp + 16], rsi
    mov rax, rsi
    test r15d, r15d
    jz .p0
    add rax, 3
.p0:
    cmp qword [rsp + 8], 0
    je .t0
    add rax, 3
.t0:
    mov [rsp + 24], rax
    lea rdi, [rax + 9]
    call galloc_str
    mov rcx, [rsp + 24]
    mov [rax + JS_LEN], ecx
    mov r13, rax
    lea rdi, [rax + JS_DATA]
    test r15d, r15d
    jz .nopre
    push rdi
    mov rdi, rbx
    mov rsi, r14
    call decode_at
    pop rdi
    sub eax, 0x10000
    and eax, 0x3FF
    add eax, 0xDC00
    call enc3
.nopre:
    lea rsi, [rbx + JS_DATA + r12]
    mov rcx, [rsp + 16]
    rep movsb
    cmp qword [rsp + 8], 0
    je .nosuf
    push rdi
    mov rdi, rbx
    mov rsi, [rsp + 8]          ; scarto di fine (dopo il push)
    call decode_at
    pop rdi
    sub eax, 0x10000
    shr eax, 10
    add eax, 0xD800
    call enc3
.nosuf:
    mov rax, r13
.out:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; concat_needs_merge: rdi = a, rsi = b -> ZF=0 se a finisce con un surrogato alto isolato e b comincia con uno basso
concat_needs_merge:
    mov ecx, [rdi + JS_LEN]
    cmp ecx, 3
    jb .no
    cmp dword [rsi + JS_LEN], 3
    jb .no
    cmp byte [rsi + JS_DATA], 0xED
    jne .no
    movzx eax, byte [rsi + JS_DATA + 1]
    and eax, 0xF0
    cmp eax, 0xB0
    jne .no
    lea rdx, [rdi + JS_DATA + rcx - 3]
    cmp byte [rdx], 0xED
    jne .no
    movzx eax, byte [rdx + 1]
    and eax, 0xF0
    cmp eax, 0xA0
    jne .no
    or eax, 1                   ; ZF=0
    ret
.no:
    xor eax, eax                ; ZF=1
    ret

; concat_merge: rdi = a, rsi = b (con coppia da unire) -> rax = a+b con il carattere a 4 byte
concat_merge:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13d, [rbx + JS_LEN]
    mov eax, [r12 + JS_LEN]
    lea rdi, [r13 + rax - 2 + 9]
    call galloc_str
    mov ecx, [rbx + JS_LEN]
    add ecx, [r12 + JS_LEN]
    sub ecx, 2
    mov [rax + JS_LEN], ecx
    push rax
    lea rdi, [rax + JS_DATA]
    lea rsi, [rbx + JS_DATA]
    lea ecx, [r13d - 3]
    rep movsb
    ; alto = 0xD000 | ((a[-2]&0x3F)<<6) | (a[-1]&0x3F) ; basso analogo
    movzx eax, byte [rbx + JS_DATA + r13 - 2]
    and eax, 0x3F
    shl eax, 6
    movzx ecx, byte [rbx + JS_DATA + r13 - 1]
    and ecx, 0x3F
    or eax, ecx                 ; 10 bit-ish: (hi - 0xD000) con hi = 0xD800 + h10 -> h10 = eax - 0x800
    sub eax, 0x800              ; 10 bit alti
    movzx ecx, byte [r12 + JS_DATA + 1]
    and ecx, 0x3F
    shl ecx, 6
    movzx edx, byte [r12 + JS_DATA + 2]
    and edx, 0x3F
    or ecx, edx
    and ecx, 0x3FF              ; 10 bit bassi
    shl eax, 10
    or eax, ecx
    add eax, 0x10000            ; punto di codice
    mov edx, eax
    shr eax, 18
    or al, 0xF0
    mov [rdi], al
    mov eax, edx
    shr eax, 12
    and al, 0x3F
    or al, 0x80
    mov [rdi + 1], al
    mov eax, edx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    mov [rdi + 2], al
    and dl, 0x3F
    or dl, 0x80
    mov [rdi + 3], dl
    add rdi, 4
    lea rsi, [r12 + JS_DATA + 3]
    mov ecx, [r12 + JS_LEN]
    sub ecx, 3
    rep movsb
    pop rax
    pop r13
    pop r12
    pop rbx
    ret
