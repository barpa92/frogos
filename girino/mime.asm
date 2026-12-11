; =============================================================================
;  Libellula - mime.asm: i messaggi di posta (RFC 5322, MIME RFC 2045-2049)
;    decodifiche: base64, quoted-printable, intestazioni RFC 2047, parametri RFC 2231,
;    charset UTF-8 / ISO-8859-1 / ISO-8859-15 / Windows-1252 -> UTF-8, mUTF-7 (nomi IMAP);
;    struttura: multipart (mixed, alternative, related...) in una tabella di parti;
;    resa: il corpo diventa HTML per il motore di girino (text/plain con format=flowed,
;    citazioni e collegamenti; text/html cosi' com'e'), allegati in elenco;
;    codifiche per l'invio: base64, quoted-printable, parole codificate.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern sb_add, sb_cs, sb_ch, sb_z, sb_clr, sb_new, sb_esc, sb_num, ci_eqn, ci_starts, ci_find, lc_byte
extern cstr_len

global b64_dec, b64_enc, qp_dec, qp_enc, cs_id, cs_utf8, put_cp, hdr_dec, hdr_enc, mh_find, mh_param
global mp_parse, mp_n, mp_parts, mp_render, mp_att_n, mp_att, mp_cid, mp_decode, mp_text, utf7_dec
global addr_enc, addr_list, mp_html, mp_remote

PT_HDR      equ 0
PT_HLEN     equ 8
PT_BODY     equ 16
PT_BLEN     equ 24
PT_TYPE     equ 32              ; "tipo/sottotipo" in minuscolo (stringa C nell'arena)
PT_NAME     equ 40              ; nome del file (UTF-8, stringa C) o 0
PT_CID      equ 48              ; Content-ID senza <> (stringa C) o 0
PT_BOUND    equ 56              ; boundary (stringa C) o 0
PT_ENC      equ 64              ; 0 nessuna, 1 quoted-printable, 2 base64
PT_CS       equ 68              ; charset (cs_id)
PT_DISP     equ 72              ; 0 niente, 1 inline, 2 attachment
PT_PARENT   equ 76
PT_FLOW     equ 80              ; 1 format=flowed, 2 delsp=yes
PT_USED     equ 84              ; 1 = mostrato o saltato (non e' un allegato)
PT_FIRST    equ 88              ; primo figlio (-1)
PT_NEXT     equ 92              ; fratello seguente (-1)
PT_SIZE     equ 96
PT_MAX      equ 256
ATT_MAX     equ 64

section .bss
mp_n:       resd 1
mp_parts:   resb PT_MAX * PT_SIZE
mp_ar:      resq 3              ; arena delle stringhe della struttura (SB)
mp_tmp:     resq 3              ; lavoro: parte decodificata
mp_tmp2:    resq 3
mp_att_n:   resd 1
mp_att:     resd ATT_MAX
mp_html:    resd 1              ; 1 = il corpo mostrato viene da text/html
mp_remote:  resd 1              ; (lo imposta chi carica: immagini remote chieste)
ew_buf:     resb 4096           ; una parola codificata decodificata
pn_buf:     resb 80

section .rodata
cp1252:     dw 0x20AC,0xFFFD,0x201A,0x0192,0x201E,0x2026,0x2020,0x2021,0x02C6,0x2030,0x0160,0x2039,0x0152,0xFFFD,0x017D,0xFFFD
            dw 0xFFFD,0x2018,0x2019,0x201C,0x201D,0x2022,0x2013,0x2014,0x02DC,0x2122,0x0161,0x203A,0x0153,0xFFFD,0x017E,0x0178
latin9:     db 0xA4, 0xA6, 0xA8, 0xB4, 0xB8, 0xBC, 0xBD, 0xBE
latin9u:    dw 0x20AC, 0x0160, 0x0161, 0x017D, 0x017E, 0x0152, 0x0153, 0x0178
hexd:       db "0123456789ABCDEF"
b64c:       db "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
h_ctype:    db "content-type", 0
h_cte:      db "content-transfer-encoding", 0
h_cdisp:    db "content-disposition", 0
h_cid:      db "content-id", 0
p_charset:  db "charset", 0
p_boundary: db "boundary", 0
p_format:   db "format", 0
p_delsp:    db "delsp", 0
p_name:     db "name", 0
p_filename: db "filename", 0
s_qp:       db "quoted-printable", 0
s_b64:      db "base64", 0
s_attach:   db "attachment", 0
s_inline:   db "inline", 0
s_multi:    db "multipart/", 0
s_alt:      db "multipart/alternative", 0
s_rel:      db "multipart/related", 0
s_digest:   db "multipart/digest", 0
s_tplain:   db "text/plain", 0
s_thtml:    db "text/html", 0
s_text:     db "text/", 0
s_image:    db "image/", 0
s_rfc822:   db "message/rfc822", 0
s_flowed:   db "flowed", 0
s_yes:      db "yes", 0
s_8859_15:  db "8859-15", 0
s_latin9:   db "latin9", 0
s_l1a:      db "iso-8859-1", 0
s_l1b:      db "iso8859-1", 0
s_l1c:      db "latin1", 0
s_l1d:      db "windows-1252", 0
s_l1e:      db "cp1252", 0
s_l1f:      db "iso_8859-1", 0
s_l1g:      db "us-ascii", 0
s_cid:      db "cid:", 0
s_http:     db "http://", 0
s_https:    db "https://", 0
s_utf8b:    db "=?UTF-8?B?", 0
s_ewend:    db "?=", 0
s_fold:     db 13, 10, " ", 0
s_crlf:     db 13, 10, 0
; pezzi dell'HTML del corpo
t_head:     db "<html><head><meta charset=utf-8><style>body{margin:10px 14px;background:#fff;color:#1e1e1e}"
            db ".t{white-space:pre-wrap}.q{color:#2e6b3f}.s{color:#707870}hr{border:0;border-top:1px solid #ccd}"
            db "</style></head><body>", 0
t_div:      db "<div class=t>", 0
t_divend:   db "</div>", 0
t_q:        db "<span class=q>", 0
t_s:        db "<span class=s>", 0
t_send:     db "</span>", 0
t_hr:       db "<hr>", 0
t_imga:     db "<p><img src=", 34, "cid:#", 0
t_imgb:     db 34, " style=", 34, "max-width:100%", 34, "></p>", 0
t_aa:       db "<a href=", 34, 0
t_ab:       db 34, ">", 0
t_ac:       db "</a>", 0
t_empty:    db "<p style=", 34, "color:#707870", 34, ">(messaggio senza testo)</p>", 0
t_html_open: db "<html", 0

section .text

; ============================================================================
;  Base64
; ============================================================================
; b64v: al = carattere -> eax = valore 0..63, o -1 (anche ',' = 63 per mUTF-7)
b64v:
    movzx eax, al
    cmp eax, 'A'
    jb .d
    cmp eax, 'Z'
    ja .lo
    sub eax, 'A'
    ret
.lo: cmp eax, 'a'
    jb .no
    cmp eax, 'z'
    ja .no
    sub eax, 'a' - 26
    ret
.d: cmp eax, '0'
    jb .s
    cmp eax, '9'
    ja .no
    add eax, 52 - '0'
    ret
.s: cmp eax, '+'
    jne .s2
    mov eax, 62
    ret
.s2: cmp eax, '/'
    je .63
    cmp eax, ','
    jne .no
.63: mov eax, 63
    ret
.no: mov eax, -1
    ret

; b64_dec: rdi = testo, rsi = byte, rdx = uscita -> rax = byte scritti (salta cio' che non e' base64)
b64_dec:
    push rbx
    mov rbx, rdx
    mov r8, rdx
    xor r9d, r9d
    xor r10d, r10d
    lea r11, [rdi + rsi]
.l: cmp rdi, r11
    jae .e
    mov al, [rdi]
    inc rdi
    cmp al, '='
    je .e
    call b64v
    test eax, eax
    js .l
    shl r9d, 6
    or r9d, eax
    add r10d, 6
    cmp r10d, 8
    jb .l
    sub r10d, 8
    mov ecx, r10d
    mov eax, r9d
    shr eax, cl
    mov [r8], al
    inc r8
    mov eax, 1
    shl eax, cl
    dec eax
    and r9d, eax
    jmp .l
.e: mov rax, r8
    sub rax, rbx
    pop rbx
    ret

; b64_enc: rdi = SB, rsi = dati, rdx = byte, ecx = a capo ogni tanti caratteri (0 = mai)
b64_enc:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov r14d, ecx
    xor r15d, r15d              ; caratteri sulla riga
.l: mov rax, r13
    sub rax, r12
    jle .e
    xor ebp, ebp
    movzx ebp, byte [r12]
    shl ebp, 16
    mov ecx, 1                  ; byte veri in questo gruppo
    cmp rax, 1
    je .g
    movzx edx, byte [r12 + 1]
    shl edx, 8
    or ebp, edx
    inc ecx
    cmp rax, 2
    je .g
    movzx edx, byte [r12 + 2]
    or ebp, edx
    inc ecx
.g: add r12, rcx
    push rcx
    mov ecx, 18
    call .put
    mov ecx, 12
    call .put
    pop rcx
    push rcx
    cmp ecx, 2
    jb .p2
    mov ecx, 6
    call .put
    jmp .c3
.p2: mov esi, '='
    mov rdi, rbx
    call sb_ch
.c3: pop rcx
    cmp ecx, 3
    jb .p3
    xor ecx, ecx
    call .put
    jmp .wr
.p3: mov esi, '='
    mov rdi, rbx
    call sb_ch
.wr: add r15d, 4
    test r14d, r14d
    jz .l
    cmp r15d, r14d
    jb .l
    xor r15d, r15d
    mov rdi, rbx
    lea rsi, [s_crlf]
    call sb_cs
    jmp .l
.e: test r14d, r14d
    jz .o
    test r15d, r15d
    jz .o
    mov rdi, rbx
    lea rsi, [s_crlf]
    call sb_cs
.o: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.put:                           ; ebp >> ecx & 63 -> carattere
    mov eax, ebp
    shr eax, cl
    and eax, 63
    lea rdx, [b64c]
    movzx esi, byte [rdx + rax]
    mov rdi, rbx
    jmp sb_ch

; ============================================================================
;  Quoted-printable
; ============================================================================
hexv:                           ; al -> eax = 0..15 o -1
    movzx eax, al
    cmp eax, '0'
    jb .n
    cmp eax, '9'
    jbe .d
    or eax, 0x20
    cmp eax, 'a'
    jb .n
    cmp eax, 'f'
    ja .n
    sub eax, 'a' - 10
    ret
.d: sub eax, '0'
    ret
.n: mov eax, -1
    ret

; qp_dec: rdi = testo, rsi = byte, rdx = uscita, ecx = 1 intestazione ('_' = spazio) -> rax = byte
qp_dec:
    push rbx
    push r12
    mov rbx, rdx
    mov r8, rdx
    lea r11, [rdi + rsi]
    mov r12d, ecx
.l: cmp rdi, r11
    jae .e
    mov al, [rdi]
    inc rdi
    cmp al, '_'
    jne .ne
    test r12d, r12d
    jz .put
    mov al, ' '
    jmp .put
.ne: cmp al, '='
    jne .put
    mov rcx, r11
    sub rcx, rdi
    cmp rcx, 1
    jb .put
    mov dl, [rdi]
    cmp dl, 13
    je .soft
    cmp dl, 10
    je .soft1
    cmp rcx, 2
    jb .put
    push rax
    mov al, [rdi]
    call hexv
    mov r9d, eax
    mov al, [rdi + 1]
    call hexv
    mov r10d, eax
    pop rax
    test r9d, r9d
    js .put
    test r10d, r10d
    js .put
    shl r9d, 4
    or r9d, r10d
    mov al, r9b
    add rdi, 2
    jmp .put
.soft:                          ; "=\r\n": a capo morbido
    inc rdi
    cmp rdi, r11
    jae .l
    cmp byte [rdi], 10
    jne .l
.soft1:
    inc rdi
    jmp .l
.put:
    mov [r8], al
    inc r8
    jmp .l
.e: mov rax, r8
    sub rax, rbx
    pop r12
    pop rbx
    ret

; qp_enc: rdi = SB, rsi = testo (righe con \n o \r\n), rdx = byte: quoted-printable, righe CRLF <= 76
qp_enc:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    xor r14d, r14d              ; colonna
.l: cmp r12, r13
    jae .e
    movzx eax, byte [r12]
    inc r12
    cmp eax, 13
    je .l
    cmp eax, 10
    je .nl
    ; lo spazio prima di un a capo (o alla fine) si codifica
    cmp eax, ' '
    je .sp
    cmp eax, 9
    je .sp
    cmp eax, '='
    je .enc
    cmp eax, 126
    ja .enc
    cmp eax, 32
    jb .enc
    jmp .lit0
.lit:
    mov rdi, rbx
    mov esi, eax
    call sb_ch
    inc r14d
    jmp .l
.sp: cmp r12, r13
    jae .enc
    mov cl, [r12]
    cmp cl, 10
    je .enc
    cmp cl, 13
    je .enc
    jmp .lit0
.lit0:
    cmp r14d, 75
    jb .lit
    push rax
    call .soft
    pop rax
    jmp .lit
.enc:
    cmp r14d, 73
    jb .e1
    push rax
    call .soft
    pop rax
.e1: push rax
    mov rdi, rbx
    mov esi, '='
    call sb_ch
    mov rax, [rsp]
    shr eax, 4
    lea rcx, [hexd]
    movzx esi, byte [rcx + rax]
    mov rdi, rbx
    call sb_ch
    pop rax
    and eax, 15
    lea rcx, [hexd]
    movzx esi, byte [rcx + rax]
    mov rdi, rbx
    call sb_ch
    add r14d, 3
    jmp .l
.nl: mov rdi, rbx
    lea rsi, [s_crlf]
    call sb_cs
    xor r14d, r14d
    jmp .l
.e: pop r14
    pop r13
    pop r12
    pop rbx
    ret
.soft:
    mov rdi, rbx
    mov esi, '='
    call sb_ch
    mov rdi, rbx
    lea rsi, [s_crlf]
    call sb_cs
    xor r14d, r14d
    ret

; ============================================================================
;  Charset
; ============================================================================
; cs_id: rdi = nome, rsi = byte -> eax = 0 UTF-8 (e sconosciuti), 2 ISO-8859-15, 3 Windows-1252 / ISO-8859-1
cs_id:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [s_8859_15]
    call ci_find
    test rax, rax
    jns .l9
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [s_latin9]
    call ci_find
    test rax, rax
    jns .l9
    lea rax, [s_l1a]
    call .eq
    jnz .w
    lea rax, [s_l1b]
    call .eq
    jnz .w
    lea rax, [s_l1c]
    call .eq
    jnz .w
    lea rax, [s_l1d]
    call .eq
    jnz .w
    lea rax, [s_l1e]
    call .eq
    jnz .w
    lea rax, [s_l1f]
    call .eq
    jnz .w
    xor eax, eax
    jmp .o
.l9: mov eax, 2
    jmp .o
.w: mov eax, 3
.o: pop r12
    pop rbx
    ret
.eq:                            ; rax = nome noto: uguale (stessa lunghezza)? ZF = 0 se si'
    push rax
    mov rdi, rax
    call cstr_len
    mov rcx, rax
    pop rsi
    cmp rcx, r12
    jne .ne
    mov rdi, rbx
    mov rdx, r12
    call ci_eqn
    test eax, eax
    ret
.ne: xor eax, eax
    test eax, eax
    ret

; put_cp: rdi = SB, esi = carattere Unicode -> UTF-8
put_cp:
    sub rsp, 8
    cmp esi, 0x80
    jb .one
    cmp esi, 0x800
    jb .two
    cmp esi, 0x10000
    jb .three
    mov eax, esi
    shr eax, 18
    or al, 0xF0
    mov [rsp], al
    mov eax, esi
    shr eax, 12
    and al, 0x3F
    or al, 0x80
    mov [rsp + 1], al
    mov eax, esi
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    mov [rsp + 2], al
    mov eax, esi
    and al, 0x3F
    or al, 0x80
    mov [rsp + 3], al
    mov edx, 4
    jmp .w
.three:
    mov eax, esi
    shr eax, 12
    or al, 0xE0
    mov [rsp], al
    mov eax, esi
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    mov [rsp + 1], al
    mov eax, esi
    and al, 0x3F
    or al, 0x80
    mov [rsp + 2], al
    mov edx, 3
    jmp .w
.two:
    mov eax, esi
    shr eax, 6
    or al, 0xC0
    mov [rsp], al
    mov eax, esi
    and al, 0x3F
    or al, 0x80
    mov [rsp + 1], al
    mov edx, 2
    jmp .w
.one:
    mov [rsp], sil
    mov edx, 1
.w: mov rsi, rsp
    call sb_add
    add rsp, 8
    ret

; utf8_ok: rsi = testo, rdx = byte rimasti -> eax = lunghezza della sequenza UTF-8 valida qui (0 = no)
utf8_ok:
    movzx eax, byte [rsi]
    mov ecx, 1
    cmp eax, 0xC2
    jb .no
    cmp eax, 0xDF
    jbe .n
    mov ecx, 2
    cmp eax, 0xEF
    jbe .n
    mov ecx, 3
    cmp eax, 0xF4
    ja .no
.n: cmp rcx, rdx
    jae .no
    mov r8d, 1
.c: cmp r8d, ecx
    ja .y
    movzx eax, byte [rsi + r8]
    and eax, 0xC0
    cmp eax, 0x80
    jne .no
    inc r8d
    jmp .c
.y: lea eax, [rcx + 1]
    ret
.no: xor eax, eax
    ret

; cs_utf8: rdi = SB, rsi = testo, rdx = byte, ecx = charset -> UTF-8 (gli zeri si saltano;
; nel modo UTF-8 i byte non validi valgono come Windows-1252)
cs_utf8:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov r14d, ecx
.l: cmp r12, r13
    jae .e
    movzx eax, byte [r12]
    test eax, eax
    jz .skip
    cmp eax, 0x80
    jb .ascii
    test r14d, r14d
    jnz .single
    mov rsi, r12
    mov rdx, r13
    sub rdx, r12
    call utf8_ok
    test eax, eax
    jz .single0
    mov rdi, rbx
    mov rsi, r12
    mov edx, eax
    add r12, rax
    call sb_add
    jmp .l
.single0:
    movzx eax, byte [r12]
.single:
    inc r12
    cmp r14d, 2
    jne .w
    lea rcx, [latin9]
    xor edx, edx
.l9: cmp al, [rcx + rdx]
    je .l9y
    inc edx
    cmp edx, 8
    jb .l9
    jmp .cp
.l9y:
    lea rcx, [latin9u]
    movzx esi, word [rcx + rdx * 2]
    jmp .put
.w: cmp eax, 0xA0
    jae .cp
    lea rcx, [cp1252]
    movzx esi, word [rcx + rax * 2 - 0x100]
    jmp .put
.cp: mov esi, eax
.put:
    mov rdi, rbx
    call put_cp
    jmp .l
.ascii:
    mov rdi, rbx
    mov esi, eax
    call sb_ch
.skip:
    inc r12
    jmp .l
.e: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; utf7_dec: rdi = SB, rsi = nome IMAP (UTF-7 modificato), rdx = byte -> UTF-8
utf7_dec:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
.l: cmp r12, r13
    jae .e
    movzx esi, byte [r12]
    inc r12
    cmp esi, '&'
    jne .lit
    mov r14, r12                ; "&...-"
.f: cmp r12, r13
    jae .e
    cmp byte [r12], '-'
    je .end
    inc r12
    jmp .f
.end:
    mov rdx, r12
    sub rdx, r14
    inc r12
    test rdx, rdx
    jnz .dec
    mov esi, '&'
    jmp .lit
.dec:
    cmp rdx, 2000
    ja .l
    mov rdi, r14
    mov rsi, rdx
    lea rdx, [ew_buf]
    call b64_dec
    lea r14, [ew_buf]
    lea r15, [ew_buf + rax]
.u: lea rax, [r14 + 1]
    cmp rax, r15
    jae .l
    movzx esi, word [r14]
    xchg sil, sil
    rol si, 8
    add r14, 2
    mov eax, esi
    and eax, 0xFC00
    cmp eax, 0xD800
    jne .put
    lea rax, [r14 + 1]
    cmp rax, r15
    jae .l
    movzx eax, word [r14]
    rol ax, 8
    add r14, 2
    sub esi, 0xD800
    shl esi, 10
    sub eax, 0xDC00
    add esi, eax
    add esi, 0x10000
.put:
    mov rdi, rbx
    call put_cp
    jmp .u
.lit:
    mov rdi, rbx
    call sb_ch
    jmp .l
.e: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Intestazioni
; ============================================================================
; ew_parse: rsi = "=?...", rdx = fine -> CF = 0 se e' una parola codificata valida:
;   rax = fine (dopo "?="), r8 = charset, r9 = sua lunghezza, r10 = Q/B, r11 = testo, rcx = sua lunghezza
ew_parse:
    lea rax, [rsi + 2]
    mov r8, rax
.c: cmp rax, rdx
    jae .no
    cmp byte [rax], '?'
    je .c1
    cmp byte [rax], ' '
    jbe .no
    inc rax
    jmp .c
.c1: mov r9, rax
    sub r9, r8
    jz .no
    lea rcx, [rax + 3]
    cmp rcx, rdx
    ja .no
    movzx r10d, byte [rax + 1]
    or r10d, 0x20
    cmp r10d, 'q'
    je .ok1
    cmp r10d, 'b'
    jne .no
.ok1:
    cmp byte [rax + 2], '?'
    jne .no
    add rax, 3
    mov r11, rax
.t: lea rcx, [rax + 1]
    cmp rcx, rdx
    jae .no
    cmp byte [rax], '?'
    jne .t1
    cmp byte [rax + 1], '='
    je .t2
.t1: cmp byte [rax], ' '
    jbe .no
    inc rax
    jmp .t
.t2: mov rcx, rax
    sub rcx, r11
    add rax, 2
    push rax                    ; charset*lingua (RFC 2231): la lingua si toglie
    xor eax, eax
.st: cmp rax, r9
    jae .sd
    cmp byte [r8 + rax], '*'
    je .sc
    inc rax
    jmp .st
.sc: mov r9, rax
.sd: pop rax
    clc
    ret
.no: stc
    ret

; hdr_dec: rdi = SB, rsi = valore dell'intestazione (anche piegato), rdx = byte -> UTF-8
; (parole codificate RFC 2047, lo spazio fra due parole codificate sparisce, il testo
; non codificato a 8 bit vale come UTF-8 o Windows-1252)
hdr_dec:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    xor r14d, r14d              ; 1 = l'ultima cosa era una parola codificata
.l: cmp r12, r13
    jae .e
    movzx eax, byte [r12]
    cmp eax, 13
    je .ws
    cmp eax, 10
    je .ws
    cmp eax, ' '
    je .ws
    cmp eax, 9
    je .ws
    cmp eax, '='
    jne .raw
    lea rax, [r12 + 1]
    cmp rax, r13
    jae .raw
    cmp byte [r12 + 1], '?'
    jne .raw
    mov rsi, r12
    mov rdx, r13
    call ew_parse
    jc .raw
    mov r12, rax
    call .word
    mov r14d, 1
    jmp .l
.ws:                            ; spazi: si tengono, salvo fra due parole codificate
    mov r15, r12
.w1: inc r12
    cmp r12, r13
    jae .wend
    movzx eax, byte [r12]
    cmp eax, ' '
    je .w1
    cmp eax, 9
    je .w1
    cmp eax, 13
    je .w1
    cmp eax, 10
    je .w1
    test r14d, r14d
    jz .wsp
    cmp eax, '='
    jne .wsp
    mov rsi, r12
    mov rdx, r13
    call ew_parse
    jnc .l                      ; un'altra parola codificata: lo spazio sparisce
.wsp:
    mov rdi, rbx
    mov esi, ' '
    call sb_ch
    xor r14d, r14d
    jmp .l
.wend:
    jmp .e
.raw:                           ; testo normale fino a uno spazio
    mov rbp, r12
.r1: inc r12
    cmp r12, r13
    jae .r2
    movzx eax, byte [r12]
    cmp eax, ' '
    jbe .r2
    cmp eax, '='
    jne .r1
.r2: mov rdi, rbx
    mov rsi, rbp
    mov rdx, r12
    sub rdx, rbp
    xor ecx, ecx
    call cs_utf8
    xor r14d, r14d
    jmp .l
.e: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.word:                          ; decodifica la parola (r8..r11 da ew_parse) e la aggiunge
    push r8
    push r9
    cmp rcx, 3000
    jbe .w0
    mov ecx, 3000
.w0: mov rdi, r11
    mov rsi, rcx
    lea rdx, [ew_buf]
    cmp r10d, 'b'
    je .wb
    mov ecx, 1
    call qp_dec
    jmp .wc
.wb: call b64_dec
.wc: mov rbp, rax
    pop rsi                     ; lunghezza del charset
    pop rdi
    call cs_id
    mov ecx, eax
    mov rdi, rbx
    lea rsi, [ew_buf]
    mov rdx, rbp
    jmp cs_utf8

; hdr_enc: rdi = SB, rsi = testo UTF-8, rdx = byte: com'e' se e' ASCII, se no parole =?UTF-8?B?...?=
hdr_enc:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor ecx, ecx
.chk: cmp rcx, r13
    jae .ascii
    cmp byte [r12 + rcx], 0x80
    jae .enc
    inc rcx
    jmp .chk
.ascii:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call sb_add
    jmp .o
.enc:
    lea r13, [r12 + r13]
    xor r14d, r14d              ; prima parola?
.w: cmp r12, r13
    jae .o
    test r14d, r14d
    jz .w1
    mov rdi, rbx
    lea rsi, [s_fold]
    call sb_cs
.w1: mov r14d, 1
    mov rdi, rbx
    lea rsi, [s_utf8b]
    call sb_cs
    ; fino a 45 byte, senza spezzare un carattere
    mov rdx, r13
    sub rdx, r12
    cmp rdx, 45
    jbe .take
    mov edx, 45
.bk: movzx eax, byte [r12 + rdx]
    and eax, 0xC0
    cmp eax, 0x80
    jne .take
    dec rdx
    jmp .bk
.take:
    push rdx
    mov rdi, rbx
    mov rsi, r12
    xor ecx, ecx
    call b64_enc
    pop rdx
    add r12, rdx
    mov rdi, rbx
    lea rsi, [s_ewend]
    call sb_cs
    jmp .w
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; mh_find: rdi = intestazioni, rsi = byte, rdx = nome (minuscolo, senza ':')
;   -> rax = valore (dopo ':' e gli spazi, righe di continuazione comprese), rdx = byte; rax = 0 se manca
mh_find:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    lea r12, [rdi + rsi]
    mov r13, rdx
    mov rdi, rdx
    call cstr_len
    mov r14, rax
.line:
    cmp rbx, r12
    jae .no
    mov rdi, rbx
    mov rdx, r12
    sub rdx, rbx
    mov rsi, r13
    call ci_starts
    test eax, eax
    jz .skip
    lea rax, [rbx + r14]
    cmp rax, r12
    jae .skip
    cmp byte [rax], ':'
    jne .skip
    inc rax
.sp: cmp rax, r12
    jae .val
    cmp byte [rax], ' '
    je .sp1
    cmp byte [rax], 9
    jne .val
.sp1: inc rax
    jmp .sp
.val:
    mov rbx, rax                ; inizio
.v: cmp rax, r12
    jae .vend
    cmp byte [rax], 10
    je .lf
    inc rax
    jmp .v
.lf: lea rcx, [rax + 1]
    cmp rcx, r12
    jae .vend
    cmp byte [rcx], ' '
    je .cont
    cmp byte [rcx], 9
    jne .vend
.cont:
    mov rax, rcx
    jmp .v
.vend:
    mov rdx, rax
    sub rdx, rbx
.tr: test rdx, rdx
    jz .got
    mov cl, [rbx + rdx - 1]
    cmp cl, ' '
    ja .got
    dec rdx
    jmp .tr
.got:
    mov rax, rbx
    jmp .o
.skip:
    cmp rbx, r12
    jae .no
    cmp byte [rbx], 10
    je .nl
    inc rbx
    jmp .skip
.nl: inc rbx
    jmp .line
.no: xor eax, eax
    xor edx, edx
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; par_raw: rdi = valore, rsi = byte, rdx = nome esatto del parametro (stringa C)
;   -> rax = valore del parametro senza virgolette, rdx = byte; rax = 0 se manca
par_raw:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    lea r12, [rdi + rsi]
    mov r13, rdx
    mov rdi, rdx
    call cstr_len
    mov r14, rax
    ; si salta il primo pezzo (il tipo), poi ogni ';'
.semi:
    cmp rbx, r12
    jae .no
    mov al, [rbx]
    inc rbx
    cmp al, '"'
    je .q
    cmp al, ';'
    jne .semi
.par:
    cmp rbx, r12
    jae .no
    movzx eax, byte [rbx]
    cmp eax, ' '
    ja .nm
    inc rbx
    jmp .par
.nm: mov rdi, rbx
    mov rdx, r12
    sub rdx, rbx
    mov rsi, r13
    call ci_starts
    test eax, eax
    jz .semi
    lea rax, [rbx + r14]
.eq: cmp rax, r12
    jae .no
    cmp byte [rax], ' '
    je .eq1
    cmp byte [rax], 9
    je .eq1
    cmp byte [rax], '='
    jne .semi
    inc rax
.v0: cmp rax, r12
    jae .no
    cmp byte [rax], ' '
    ja .v
    inc rax
    jmp .v0
.eq1: inc rax
    jmp .eq
.v: cmp byte [rax], '"'
    je .vq
    mov rbx, rax
.vt: cmp rax, r12
    jae .vte
    cmp byte [rax], ';'
    je .vte
    cmp byte [rax], ' '
    jbe .vte
    inc rax
    jmp .vt
.vte:
    mov rdx, rax
    sub rdx, rbx
    mov rax, rbx
    jmp .o
.vq: inc rax
    mov rbx, rax
.vq1: cmp rax, r12
    jae .vte
    cmp byte [rax], '\'
    jne .vq2
    add rax, 2
    jmp .vq1
.vq2: cmp byte [rax], '"'
    je .vte
    inc rax
    jmp .vq1
.q: cmp rbx, r12                ; stringa fra virgolette nel tipo: si salta
    jae .no
    mov al, [rbx]
    inc rbx
    cmp al, '"'
    jne .q
    jmp .semi
.no: xor eax, eax
    xor edx, edx
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pct_utf8: rdi = SB, rsi = "charset'lingua'testo%XX", rdx = byte, ecx = 1 se c'e' il prefisso del charset
pct_utf8:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    xor r15d, r15d
    test ecx, ecx
    jz .body
    mov r14, r12                ; charset fino al primo '
.c: cmp r12, r13
    jae .o
    cmp byte [r12], 39
    je .c1
    inc r12
    jmp .c
.c1: mov rdi, r14
    mov rsi, r12
    sub rsi, r14
    call cs_id
    mov r15d, eax
    inc r12
.c2: cmp r12, r13               ; lingua fino al secondo '
    jae .o
    cmp byte [r12], 39
    je .c3
    inc r12
    jmp .c2
.c3: inc r12
.body:
    mov r14, r12
    lea rdi, [ew_buf]
.b: cmp r12, r13
    jae .bd
    lea rax, [ew_buf + 4000]
    cmp rdi, rax
    jae .bd
    mov al, [r12]
    inc r12
    cmp al, '%'
    jne .bp
    lea rcx, [r12 + 1]
    cmp rcx, r13
    jae .bp
    push rdi
    mov al, [r12]
    call hexv
    mov ecx, eax
    mov al, [r12 + 1]
    call hexv
    pop rdi
    test ecx, ecx
    js .bp0
    test eax, eax
    js .bp0
    shl ecx, 4
    or eax, ecx
    add r12, 2
    jmp .bp
.bp0: mov al, '%'
.bp: stosb
    jmp .b
.bd: lea rsi, [ew_buf]
    mov rdx, rdi
    sub rdx, rsi
    mov rdi, rbx
    mov ecx, r15d
    call cs_utf8
.o: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; mh_param: rdi = valore dell'intestazione, rsi = byte, rdx = nome del parametro, rcx = SB
;   -> eax = 1 se c'e' (il valore in UTF-8 aggiunto allo SB): name="..." (anche con parole
;   codificate dentro), name*=charset''%XX, name*0=..., name*1*=... (RFC 2231)
mh_param:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rdi, [pn_buf]           ; nome*
    mov rsi, r13
    call .cpy
    mov word [rdi], '*'
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [pn_buf]
    call par_raw
    test rax, rax
    jz .cont
    mov rdi, r14
    mov rsi, rax
    mov ecx, 1
    call pct_utf8
    jmp .yes
.cont:                          ; nome*0, nome*0*, nome*1...
    xor ebp, ebp
    xor r15d, r15d              ; trovati
.k: cmp ebp, 40
    jae .kend
    lea rdi, [pn_buf]
    mov rsi, r13
    call .cpy
    mov byte [rdi], '*'
    inc rdi
    mov eax, ebp
    cmp eax, 10
    jb .k1
    xor edx, edx
    mov ecx, 10
    div ecx
    add al, '0'
    stosb
    mov eax, edx
.k1: add al, '0'
    stosb
    mov word [rdi], '*'         ; prima con l'asterisco (codificato)
    push rdi
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [pn_buf]
    call par_raw
    pop rdi
    test rax, rax
    jz .k2
    mov rdi, r14
    mov rsi, rax
    xor ecx, ecx
    test ebp, ebp
    sete cl
    call pct_utf8
    jmp .knext
.k2: mov byte [rdi], 0
    mov rdi, rbx
    mov rsi, r12
    lea rdx, [pn_buf]
    call par_raw
    test rax, rax
    jz .kend
    mov rdi, r14
    mov rsi, rax
    call hdr_dec
.knext:
    inc r15d
    inc ebp
    jmp .k
.kend:
    test r15d, r15d
    jnz .yes
    mov rdi, rbx                ; nome="..."
    mov rsi, r12
    mov rdx, r13
    call par_raw
    test rax, rax
    jz .no
    mov rdi, r14
    mov rsi, rax
    call hdr_dec
.yes:
    mov eax, 1
    jmp .o
.no: xor eax, eax
.o: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.cpy:                           ; copia la stringa C rsi in rdi (rdi sul terminatore)
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .cr
    inc rsi
    inc rdi
    jmp .cpy
.cr: ret

; ============================================================================
;  Struttura MIME
; ============================================================================
; ar_mark: -> rax = posizione attuale nell'arena (diventera' una stringa C con ar_end)
ar_mark:
    mov rax, [mp_ar + 8]
    ret
; ar_end: rax = segno -> rax = stringa C (zero aggiunto)
ar_end:
    push rax
    lea rdi, [mp_ar]
    xor esi, esi
    call sb_ch
    pop rax
    add rax, [mp_ar]
    ret

; part: eax = indice -> rax = parte
part_ptr:
    imul eax, eax, PT_SIZE
    lea rcx, [mp_parts]
    add rax, rcx
    ret

; mp_parse: rdi = messaggio, rsi = byte -> mp_n parti (la 0 e' il messaggio)
mp_parse:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    cmp qword [mp_ar], 0
    jne .h
    lea rdi, [mp_ar]
    mov esi, 16 << 20
    call sb_new
    lea rdi, [mp_tmp]
    mov esi, 256 << 20
    call sb_new
    lea rdi, [mp_tmp2]
    mov esi, 256 << 20
    call sb_new
.h: lea rdi, [mp_ar]
    call sb_clr
    mov dword [mp_n], 0
    mov dword [mp_att_n], 0
    mov dword [mp_html], 0
    mov rdi, rbx
    lea rsi, [rbx + r12]
    mov edx, -1
    xor ecx, ecx
    call entity
    pop r12
    pop rbx
    ret

; entity: rdi = inizio, rsi = fine, edx = genitore, ecx = profondita' -> eax = indice (-1 se pieno)
entity:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, rdi
    mov r13, rsi
    mov r15d, ecx
    mov eax, [mp_n]
    cmp eax, PT_MAX
    jae .full
    inc dword [mp_n]
    mov ebp, eax
    push rdx
    call part_ptr
    mov rbx, rax
    mov rdi, rbx
    xor eax, eax
    mov ecx, PT_SIZE / 8
    rep stosq
    pop rdx
    mov [rbx + PT_PARENT], edx
    mov dword [rbx + PT_FIRST], -1
    mov dword [rbx + PT_NEXT], -1
    ; fine delle intestazioni: la prima riga vuota
    mov [rbx + PT_HDR], r12
    mov rax, r12
    cmp rax, r13
    jae .nohdr
    cmp byte [rax], 10
    je .empty1
    cmp byte [rax], 13
    jne .hl
    lea rcx, [rax + 1]
    cmp rcx, r13
    jae .hl
    cmp byte [rcx], 10
    jne .hl
    lea rax, [rax + 2]
    jmp .hend0
.empty1:
    inc rax
.hend0:
    mov qword [rbx + PT_HLEN], 0
    jmp .body
.hl: cmp rax, r13
    jae .nohdr
    cmp byte [rax], 10
    jne .hn
    lea rcx, [rax + 1]
    cmp rcx, r13
    jae .nohdr
    cmp byte [rcx], 10
    je .hend1
    cmp byte [rcx], 13
    jne .hn
    lea rdx, [rcx + 1]
    cmp rdx, r13
    jae .nohdr
    cmp byte [rdx], 10
    jne .hn
    lea rcx, [rax + 1]
    mov rdx, rcx
    sub rdx, r12
    mov [rbx + PT_HLEN], rdx
    lea rax, [rax + 3]
    jmp .body
.hend1:
    lea rcx, [rax + 1]
    mov rdx, rcx
    sub rdx, r12
    mov [rbx + PT_HLEN], rdx
    lea rax, [rax + 2]
    jmp .body
.hn: inc rax
    jmp .hl
.nohdr:
    mov rax, r13
    sub rax, r12
    mov [rbx + PT_HLEN], rax
    mov rax, r13
.body:
    mov [rbx + PT_BODY], rax
    mov rcx, r13
    sub rcx, rax
    mov [rbx + PT_BLEN], rcx
    ; Content-Type
    mov rdi, [rbx + PT_HDR]
    mov rsi, [rbx + PT_HLEN]
    lea rdx, [h_ctype]
    call mh_find
    mov r14, rax
    push rdx
    call ar_mark
    push rax
    test r14, r14
    jz .deftype
    mov rcx, [rsp + 8]
    xor edx, edx
.ty: cmp rdx, rcx
    jae .tyd
    mov al, [r14 + rdx]
    cmp al, ';'
    je .tyd
    cmp al, ' '
    jbe .tyd
    call lc_byte
    push rdx
    push rcx
    lea rdi, [mp_ar]
    movzx esi, al
    call sb_ch
    pop rcx
    pop rdx
    inc rdx
    jmp .ty
.tyd: test rdx, rdx
    jnz .tyok
.deftype:                       ; senza Content-Type: text/plain (message/rfc822 dentro un digest)
    lea rsi, [s_tplain]
    mov eax, [rbx + PT_PARENT]
    test eax, eax
    js .dt
    call part_ptr
    mov rdi, [rax + PT_TYPE]
    lea rsi, [s_digest]
    mov edx, 64
    call ci_starts
    lea rsi, [s_tplain]
    test eax, eax
    jz .dt
    lea rsi, [s_rfc822]
.dt: lea rdi, [mp_ar]
    call sb_cs
.tyok:
    pop rax
    call ar_end
    mov [rbx + PT_TYPE], rax
    pop rdx                     ; lunghezza del valore di Content-Type
    test r14, r14
    jz .noparams
    push rdx
    ; charset
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_charset]
    lea rcx, [mp_ar]
    call mh_param
    pop rax
    push rax
    call ar_end
    mov rdi, rax
    call cstr_len
    mov rsi, rax
    pop rdi
    add rdi, [mp_ar]
    call cs_id
    mov [rbx + PT_CS], eax
    ; boundary
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_boundary]
    lea rcx, [mp_ar]
    call mh_param
    mov ecx, eax
    pop rax
    test ecx, ecx
    jz .nob
    call ar_end
    mov [rbx + PT_BOUND], rax
.nob:
    ; format=flowed, delsp=yes
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_format]
    lea rcx, [mp_ar]
    call mh_param
    pop rax
    call ar_end
    mov rdi, rax
    mov edx, 6
    lea rsi, [s_flowed]
    call ci_starts
    test eax, eax
    jz .nofl
    or dword [rbx + PT_FLOW], 1
.nofl:
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_delsp]
    lea rcx, [mp_ar]
    call mh_param
    pop rax
    call ar_end
    mov rdi, rax
    mov edx, 3
    lea rsi, [s_yes]
    call ci_starts
    test eax, eax
    jz .nods
    or dword [rbx + PT_FLOW], 2
.nods:
    ; name (nome del file di riserva)
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_name]
    lea rcx, [mp_ar]
    call mh_param
    mov ecx, eax
    pop rax
    test ecx, ecx
    jz .non
    call ar_end
    mov [rbx + PT_NAME], rax
.non:
    pop rdx
.noparams:
    ; Content-Transfer-Encoding
    mov rdi, [rbx + PT_HDR]
    mov rsi, [rbx + PT_HLEN]
    lea rdx, [h_cte]
    call mh_find
    test rax, rax
    jz .nocte
    mov rdi, rax
    push rdi
    push rdx
    lea rsi, [s_qp]
    call ci_starts
    pop rdx
    pop rdi
    test eax, eax
    jz .cte2
    mov dword [rbx + PT_ENC], 1
    jmp .nocte
.cte2:
    lea rsi, [s_b64]
    call ci_starts
    test eax, eax
    jz .nocte
    mov dword [rbx + PT_ENC], 2
.nocte:
    ; Content-Disposition
    mov rdi, [rbx + PT_HDR]
    mov rsi, [rbx + PT_HLEN]
    lea rdx, [h_cdisp]
    call mh_find
    test rax, rax
    jz .nodisp
    mov r14, rax
    push rdx
    mov rdi, rax
    lea rsi, [s_attach]
    call ci_starts
    mov ecx, 2
    test eax, eax
    jnz .dset
    mov rdi, r14
    mov rdx, [rsp]
    lea rsi, [s_inline]
    call ci_starts
    mov ecx, eax
.dset:
    mov [rbx + PT_DISP], ecx
    call ar_mark
    push rax
    mov rdi, r14
    mov rsi, [rsp + 8]
    lea rdx, [p_filename]
    lea rcx, [mp_ar]
    call mh_param
    mov ecx, eax
    pop rax
    test ecx, ecx
    jz .nofn
    call ar_end
    mov [rbx + PT_NAME], rax
.nofn:
    pop rdx
.nodisp:
    ; Content-ID
    mov rdi, [rbx + PT_HDR]
    mov rsi, [rbx + PT_HLEN]
    lea rdx, [h_cid]
    call mh_find
    test rax, rax
    jz .nocid
    cmp byte [rax], '<'
    jne .cid1
    inc rax
    dec rdx
.cid1: test rdx, rdx
    jz .nocid
    cmp byte [rax + rdx - 1], '>'
    jne .cid2
    dec rdx
.cid2: push rax
    push rdx
    call ar_mark
    mov r14, rax
    pop rdx
    pop rsi
    lea rdi, [mp_ar]
    call sb_add
    mov rax, r14
    call ar_end
    mov [rbx + PT_CID], rax
.nocid:
    ; multipart: le parti fra le righe --boundary
    mov rdi, [rbx + PT_TYPE]
    lea rsi, [s_multi]
    mov edx, 10
    call ci_starts
    test eax, eax
    jz .leaf
    cmp qword [rbx + PT_BOUND], 0
    je .leaf
    cmp r15d, 12
    jae .leaf
    call split_parts
.leaf:
    mov eax, ebp
    jmp .o
.full:
    mov eax, -1
.o: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; split_parts: rbx = parte multipart, ebp = suo indice, r15d = profondita' (registri di entity)
split_parts:
    push r12
    push r13
    push r14
    sub rsp, 24
    mov rdi, [rbx + PT_BOUND]
    call cstr_len
    mov [rsp], rax              ; lunghezza del boundary
    mov qword [rsp + 8], 0      ; inizio della parte in corso (0 = prima del primo)
    mov dword [rsp + 16], -1    ; ultimo figlio
    mov r12, [rbx + PT_BODY]
    mov r13, r12
    add r13, [rbx + PT_BLEN]
.line:                          ; r12 = inizio di una riga
    cmp r12, r13
    jae .end
    mov rax, r13
    sub rax, r12
    mov rcx, [rsp]
    add rcx, 2
    cmp rax, rcx
    jb .next
    cmp word [r12], '--'
    jne .next
    lea rdi, [r12 + 2]
    mov rsi, [rbx + PT_BOUND]
    mov rdx, [rsp]
    call mem_eqn
    test eax, eax
    jz .next
    ; delimitatore: chiude la parte in corso (senza il CRLF prima della riga)
    mov rax, [rsp + 8]
    test rax, rax
    jz .open
    mov rsi, r12
    cmp rsi, rax
    jbe .open
    dec rsi
    cmp byte [rsi], 10
    jne .c1
    cmp rsi, rax
    jbe .c1
    cmp byte [rsi - 1], 13
    jne .c1
    dec rsi
.c1: mov rdi, rax
    call .child
.open:
    mov rax, [rsp]
    lea rcx, [r12 + rax + 2]
    lea rdx, [rcx + 1]
    cmp rdx, r13
    ja .skipnl
    cmp word [rcx], '--'
    je .end                     ; --boundary--: fine
.skipnl:
    mov r12, rcx
.s1: cmp r12, r13
    jae .end
    cmp byte [r12], 10
    je .s2
    inc r12
    jmp .s1
.s2: inc r12
    mov [rsp + 8], r12
    jmp .line
.next:
    cmp r12, r13
    jae .end
    cmp byte [r12], 10
    je .n1
    inc r12
    jmp .next
.n1: inc r12
    jmp .line
.end:
    mov rax, [rsp + 8]          ; parte senza chiusura (messaggio troncato)
    test rax, rax
    jz .o
    cmp rax, r13
    jae .o
    cmp r12, r13
    jb .o
    mov rdi, rax
    mov rsi, r13
    call .child
.o: add rsp, 24
    pop r14
    pop r13
    pop r12
    ret
.child:                         ; rdi..rsi = parte
    push rbx
    mov edx, ebp
    lea ecx, [r15 + 1]
    call entity
    pop rbx
    test eax, eax
    js .cr
    mov ecx, [rsp + 8 + 16]     ; ultimo figlio
    mov [rsp + 8 + 16], eax
    test ecx, ecx
    jns .sib
    mov [rbx + PT_FIRST], eax
    ret
.sib:
    push rax
    mov eax, ecx
    call part_ptr
    pop rcx
    mov [rax + PT_NEXT], ecx
.cr: ret

; mem_eqn: rdi, rsi, rdx byte -> eax = 1 se uguali
mem_eqn:
    xor ecx, ecx
.l: cmp rcx, rdx
    jae .y
    mov al, [rdi + rcx]
    cmp al, [rsi + rcx]
    jne .n
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret

; mp_decode: edi = parte, rsi = SB -> aggiunge il contenuto decodificato (base64 / quoted-printable)
mp_decode:
    push rbx
    push r12
    mov r12, rsi
    mov eax, edi
    call part_ptr
    mov rbx, rax
    mov eax, [rbx + PT_ENC]
    test eax, eax
    jnz .enc
    mov rdi, r12
    mov rsi, [rbx + PT_BODY]
    mov rdx, [rbx + PT_BLEN]
    call sb_add
    jmp .o
.enc:
    ; si decodifica direttamente nello spazio libero dello SB (l'uscita e' piu' corta)
    mov rdx, [r12 + 8]
    mov rcx, rdx
    add rcx, [rbx + PT_BLEN]
    cmp rcx, [r12 + 16]
    jae .o
    add rdx, [r12]
    mov rdi, [rbx + PT_BODY]
    mov rsi, [rbx + PT_BLEN]
    cmp eax, 2
    je .b
    xor ecx, ecx
    call qp_dec
    jmp .s
.b: call b64_dec
.s: add [r12 + 8], rax
.o: pop r12
    pop rbx
    ret

; is_type: rbx = parte, rsi = prefisso -> eax = 1 se il tipo comincia cosi'
is_type:
    mov rdi, [rbx + PT_TYPE]
    mov edx, 64
    jmp ci_starts

; ============================================================================
;  Resa in HTML
; ============================================================================
; mp_render: rdi = SB -> il corpo del messaggio in HTML (per il motore di girino) e mp_att
mp_render:
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [mp_tmp2]
    call sb_clr
    mov dword [mp_att_n], 0
    mov dword [mp_html], 0
    cmp dword [mp_n], 0
    je .o
    xor edi, edi
    call rend
    ; se c'e' un solo text/html, si passa cosi' com'e' (ha i suoi <html><head>); se no la testa nostra
    mov rdi, r12
    cmp dword [mp_html], 1
    je .raw
    lea rsi, [t_head]
    call sb_cs
.raw:
    mov rax, [mp_tmp2 + 8]
    test rax, rax
    jnz .body
    mov rdi, r12
    lea rsi, [t_empty]
    call sb_cs
    jmp .att
.body:
    mov rdi, r12
    mov rsi, [mp_tmp2]
    mov rdx, [mp_tmp2 + 8]
    call sb_add
.att:
    ; allegati: le foglie non usate
    xor ebx, ebx
.a: cmp ebx, [mp_n]
    jae .o
    mov eax, ebx
    call part_ptr
    cmp dword [rax + PT_USED], 0
    jne .an
    cmp dword [rax + PT_FIRST], -1
    jne .an
    push rax
    mov rdi, [rax + PT_TYPE]
    lea rsi, [s_multi]
    mov edx, 10
    call ci_starts
    pop rcx
    test eax, eax
    jnz .an
    test ebx, ebx               ; il messaggio stesso non e' un allegato (salvo se non e' testo)
    jnz .ad
    cmp qword [rcx + PT_NAME], 0
    je .an
.ad: mov eax, [mp_att_n]
    cmp eax, ATT_MAX
    jae .o
    lea rcx, [mp_att]
    mov [rcx + rax * 4], ebx
    inc dword [mp_att_n]
.an: inc ebx
    jmp .a
.o: pop r12
    pop rbx
    ret

; rend: edi = parte -> aggiunge a mp_tmp2 (mp_html: 0 niente ancora, 1 un HTML, 2 altro)
rend:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov eax, edi
    call part_ptr
    mov rbx, rax
    lea rsi, [s_alt]
    call is_type
    test eax, eax
    jnz .alt
    lea rsi, [s_rel]
    call is_type
    test eax, eax
    jnz .rel
    lea rsi, [s_multi]
    call is_type
    test eax, eax
    jnz .mixed
    cmp dword [rbx + PT_DISP], 2  ; allegato dichiarato: non si mostra
    je .o
    lea rsi, [s_thtml]
    call is_type
    test eax, eax
    jnz .html
    lea rsi, [s_tplain]
    call is_type
    test eax, eax
    jnz .plain
    lea rsi, [s_image]
    call is_type
    test eax, eax
    jnz .img
    jmp .o
.html:                          ; il primo HTML da solo tiene la sua testa (mp_html = 1)
    mov eax, 1
    cmp dword [mp_tmp2 + 8], 0
    je .h1
    mov eax, 2
.h1: mov [mp_html], eax
    mov dword [rbx + PT_USED], 1
    mov edi, r12d
    call text_utf8
    lea rdi, [mp_tmp2]
    mov rsi, [mp_tmp]
    mov rdx, [mp_tmp + 8]
    call sb_add
    jmp .o
.plain:
    cmp qword [rbx + PT_NAME], 0  ; un .txt con il nome e' un allegato (anche inline)
    je .p1
    cmp r12d, 0
    jne .o
.p1: mov dword [rbx + PT_USED], 1
    cmp dword [mp_html], 1
    jne .p2
    mov dword [mp_html], 2
.p2: cmp dword [mp_tmp2 + 8], 0
    je .p3
    lea rdi, [mp_tmp2]
    lea rsi, [t_hr]
    call sb_cs
.p3: mov edi, r12d
    call text_utf8
    call plain_html
    jmp .o
.img:                           ; immagine non allegata: si mostra (anche fra gli allegati, se ha un nome)
    cmp qword [rbx + PT_NAME], 0
    jne .i1
    mov dword [rbx + PT_USED], 1
.i1: cmp dword [mp_html], 1
    jne .i2
    mov dword [mp_html], 2
.i2: lea rdi, [mp_tmp2]
    lea rsi, [t_imga]
    call sb_cs
    lea rdi, [mp_tmp2]
    mov esi, r12d
    call sb_num
    lea rdi, [mp_tmp2]
    lea rsi, [t_imgb]
    call sb_cs
    jmp .o
.alt:                           ; alternative: l'ultimo HTML, se no l'ultimo testo
    mov dword [rbx + PT_USED], 1
    mov r13d, -1
    mov eax, [rbx + PT_FIRST]
.al: test eax, eax
    js .ald
    push rax
    call part_ptr
    push rbx
    mov rbx, rax
    lea rsi, [s_thtml]
    call is_type
    test eax, eax
    jnz .alh
    lea rsi, [s_rel]
    call is_type
    test eax, eax
    jnz .alh
    lea rsi, [s_tplain]
    call is_type
    test eax, eax
    jz .aln
    test r13d, r13d             ; testo: solo se non c'e' ancora un HTML
    js .alt1
    mov eax, r13d
    call part_ptr
    mov rdi, [rax + PT_TYPE]
    lea rsi, [s_tplain]
    mov edx, 64
    call ci_starts
    test eax, eax
    jz .aln
.alt1: mov r13d, [rsp + 8]
    jmp .aln
.alh: mov r13d, [rsp + 8]
.aln: mov dword [rbx + PT_USED], 1   ; le altre versioni non sono allegati
    mov eax, [rbx + PT_NEXT]
    pop rbx
    add rsp, 8
    jmp .al
.ald: test r13d, r13d
    js .o
    mov edi, r13d
    call rend
    jmp .o
.rel:                           ; related: la radice; le altre parti sono risorse (cid:)
    mov dword [rbx + PT_USED], 1
    mov eax, [rbx + PT_FIRST]
    test eax, eax
    js .o
    push rax
    mov edi, eax
    call rend
    pop rax
    call part_ptr
    mov eax, [rax + PT_NEXT]
.rl: test eax, eax
    js .o
    push rax
    call part_ptr
    cmp qword [rax + PT_NAME], 0    ; con un nome resta anche fra gli allegati
    jne .rl1
    mov dword [rax + PT_USED], 1
.rl1: pop rax
    call part_ptr
    mov eax, [rax + PT_NEXT]
    jmp .rl
.mixed:
    mov dword [rbx + PT_USED], 1
    mov eax, [rbx + PT_FIRST]
.ml: test eax, eax
    js .o
    push rax
    mov edi, eax
    call rend
    pop rax
    call part_ptr
    mov eax, [rax + PT_NEXT]
    jmp .ml
.o: pop r13
    pop r12
    pop rbx
    ret

; text_utf8: edi = parte di testo -> mp_tmp = contenuto decodificato in UTF-8
text_utf8:
    push rbx
    push r12
    mov r12d, edi
    lea rdi, [mp_tmp]
    call sb_clr
    mov edi, r12d
    lea rsi, [mp_tmp]
    call mp_decode
    ; dalla fine di mp_tmp a UTF-8 in coda, poi si sposta in testa
    mov eax, r12d
    call part_ptr
    mov ecx, [rax + PT_CS]
    mov rbx, [mp_tmp + 8]
    lea rdi, [mp_tmp]
    mov rsi, [mp_tmp]
    mov rdx, rbx
    call cs_utf8
    mov rcx, [mp_tmp + 8]
    sub rcx, rbx
    mov rdi, [mp_tmp]
    lea rsi, [rdi + rbx]
    mov [mp_tmp + 8], rcx
    rep movsb
    pop r12
    pop rbx
    ret

; plain_html: rbx = parte, mp_tmp = testo UTF-8 -> mp_tmp2 += <div class=t>...</div>
; format=flowed (RFC 3676): le righe che finiscono con uno spazio continuano nella seguente
; (stessa profondita' di citazione); citazioni "> " colorate; "-- " firma in grigio; http(s) cliccabili.
plain_html:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 16
    mov r12, [mp_tmp]
    mov r13, r12
    add r13, [mp_tmp + 8]
    mov dword [rsp], 0          ; 1 = dentro la firma
    mov dword [rsp + 4], 0      ; 1 = la riga prima continua (flowed)
    lea rdi, [mp_tmp2]
    lea rsi, [t_div]
    call sb_cs
.line:
    cmp r12, r13
    jae .end
    mov r14, r12                ; inizio
.f: cmp r12, r13
    jae .le
    cmp byte [r12], 10
    je .le
    inc r12
    jmp .f
.le: mov r15, r12               ; fine (senza \n)
    cmp r12, r13
    jae .le1
    inc r12
.le1: cmp r15, r14
    jbe .le2
    cmp byte [r15 - 1], 13
    jne .le2
    dec r15
.le2:
    ; profondita' della citazione
    xor ebp, ebp
    mov rax, r14
.qd: cmp rax, r15
    jae .qe
    cmp byte [rax], '>'
    jne .qe
    inc ebp
    inc rax
    test dword [rbx + PT_FLOW], 1
    jnz .qd
    cmp rax, r15                ; non flowed: "> > " conta ogni '>' con spazi
    jae .qe
    cmp byte [rax], ' '
    jne .qd
    lea rcx, [rax + 1]
    cmp rcx, r15
    jae .qe
    cmp byte [rcx], '>'
    jne .qe
    mov rax, rcx
    jmp .qd
.qe:
    ; firma: "-- " da sola
    mov rcx, r15
    sub rcx, r14
    cmp rcx, 3
    jne .nsig
    cmp word [r14], '--'
    jne .nsig
    cmp byte [r14 + 2], ' '
    jne .nsig
    cmp dword [rsp + 4], 0
    jne .nsig
    mov dword [rsp], 1
.nsig:
    test dword [rbx + PT_FLOW], 1
    jz .emit
    ; flowed: il testo della riga senza '>' e senza lo spazio di "stuffing"
    mov rax, r14
    add rax, rbp
    cmp ebp, 0
    jne .fs
    cmp rax, r15
    jae .fs1
    cmp byte [rax], ' '
    jne .fs1
    inc rax
    jmp .fs1
.fs: cmp rax, r15
    jae .fs1
    cmp byte [rax], ' '
    jne .fs1
    inc rax
.fs1:
    cmp dword [rsp + 4], 0      ; continuazione: niente apertura di riga
    jne .cont
    call .open
.cont:
    mov r14, rax
    ; continua se finisce con uno spazio (e non e' la firma)
    mov dword [rsp + 4], 0
    cmp r15, r14
    jbe .fw
    cmp byte [r15 - 1], ' '
    jne .fw
    mov rcx, r15
    sub rcx, r14
    cmp rcx, 3
    jne .soft
    cmp word [r14], '--'
    je .fw
.soft:
    mov dword [rsp + 4], 1
    test dword [rbx + PT_FLOW], 2
    jz .fw
    dec r15                     ; delsp=yes: lo spazio si toglie
.fw: mov rdi, r14
    mov rsi, r15
    call .text
    cmp dword [rsp + 4], 0
    jne .line
    call .close
    jmp .line
.emit:
    call .open
    mov rdi, r14
    mov rsi, r15
    call .text
    call .close
    jmp .line
.end:
    cmp dword [rsp + 4], 0
    je .end1
    call .close
.end1:
    lea rdi, [mp_tmp2]
    lea rsi, [t_divend]
    call sb_cs
    add rsp, 16
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.open:                          ; apre la riga: colore per citazioni e firma (rax conservato)
    push rax
    test ebp, ebp
    jz .o1
    lea rdi, [mp_tmp2]
    lea rsi, [t_q]
    call sb_cs
    jmp .o3
.o1: cmp dword [rsp + 16], 1
    jne .o3
    lea rdi, [mp_tmp2]
    lea rsi, [t_s]
    call sb_cs
.o3: test ebp, ebp              ; nel flowed i '>' si riscrivono
    jz .o4
    test dword [rbx + PT_FLOW], 1
    jz .o4
    mov ecx, ebp
.o5: push rcx
    lea rdi, [mp_tmp2]
    lea rsi, [e_gt]
    call sb_cs
    pop rcx
    dec ecx
    jnz .o5
    lea rdi, [mp_tmp2]
    mov esi, ' '
    call sb_ch
.o4: pop rax
    ret
.close:
    test ebp, ebp
    jnz .c1
    cmp dword [rsp + 8], 1
    jne .c2
.c1: lea rdi, [mp_tmp2]
    lea rsi, [t_send]
    call sb_cs
.c2: lea rdi, [mp_tmp2]
    mov esi, 10
    jmp sb_ch
.text:                          ; rdi..rsi: testo con entita' e collegamenti
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
.t0: mov r14, r12
.t1: cmp r12, r13
    jae .tf
    mov rdi, r12
    mov rdx, r13
    sub rdx, r12
    cmp byte [r12], 'h'
    jne .tn
    lea rsi, [s_http]
    call ci_starts
    test eax, eax
    jnz .url
    mov rdi, r12
    mov rdx, r13
    sub rdx, r12
    lea rsi, [s_https]
    call ci_starts
    test eax, eax
    jnz .url
.tn: inc r12
    jmp .t1
.url:
    call .flush
    mov r14, r12
.u1: cmp r12, r13
    jae .u2
    movzx eax, byte [r12]
    cmp eax, ' '
    jbe .u2
    cmp eax, '<'
    je .u2
    cmp eax, '>'
    je .u2
    cmp eax, '"'
    je .u2
    inc r12
    jmp .u1
.u2: mov rax, r12               ; punteggiatura finale fuori dal collegamento
.u3: cmp rax, r14
    jbe .u4
    movzx ecx, byte [rax - 1]
    cmp ecx, '.'
    je .u5
    cmp ecx, ','
    je .u5
    cmp ecx, ')'
    je .u5
    cmp ecx, ';'
    je .u5
    jmp .u4
.u5: dec rax
    jmp .u3
.u4: mov r12, rax
    lea rdi, [mp_tmp2]
    lea rsi, [t_aa]
    call sb_cs
    call .flush0
    lea rdi, [mp_tmp2]
    lea rsi, [t_ab]
    call sb_cs
    call .flush
    lea rdi, [mp_tmp2]
    lea rsi, [t_ac]
    call sb_cs
    mov r14, r12
    jmp .t1
.tf: call .flush
    pop r14
    pop r13
    pop r12
    ret
.flush0:                        ; r14..r12 con entita', senza spostare r14
    lea rdi, [mp_tmp2]
    mov rsi, r14
    mov rdx, r12
    sub rdx, r14
    jmp sb_esc
.flush:
    call .flush0
    mov r14, r12
    ret

; mp_cid: rdi = "cid:..." (stringa C) -> CF = 0: rax = dati decodificati (rdx byte, 0 se non c'e')
mp_cid:
    push rbx
    push r12
    push r13
    lea r12, [rdi + 4]
    cmp byte [r12], '#'         ; cid:#N = la parte N (immagini senza Content-ID)
    jne .byid
    lea rsi, [r12 + 1]
    xor eax, eax
.n: movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .nd
    imul eax, eax, 10
    add eax, ecx
    inc rsi
    jmp .n
.nd: cmp eax, [mp_n]
    jae .none
    mov ebx, eax
    jmp .got
.byid:
    mov rdi, r12
    call cstr_len
    mov r13, rax
    xor ebx, ebx
.l: cmp ebx, [mp_n]
    jae .none
    mov eax, ebx
    call part_ptr
    mov rdi, [rax + PT_CID]
    test rdi, rdi
    jz .nx
    push rdi
    call cstr_len
    pop rdi
    cmp rax, r13
    jne .nx
    mov rsi, r12
    mov rdx, r13
    call ci_eqn
    test eax, eax
    jnz .got
.nx: inc ebx
    jmp .l
.got:
    lea rdi, [mp_tmp]
    call sb_clr
    mov edi, ebx
    lea rsi, [mp_tmp]
    call mp_decode
    mov rax, [mp_tmp]
    mov rdx, [mp_tmp + 8]
    jmp .o
.none:
    xor eax, eax
    xor edx, edx
.o: clc
    pop r13
    pop r12
    pop rbx
    ret

; mp_text: rdi = SB -> il testo del messaggio (per citarlo rispondendo): il primo text/plain
; (format=flowed ricomposto), se no il primo text/html senza tag
mp_text:
    push rbx
    push r12
    push r13
    mov r12, rdi
    xor r13d, r13d              ; passata: 0 testo, 1 HTML
.pass:
    xor ebx, ebx
.l: cmp ebx, [mp_n]
    jae .np
    mov eax, ebx
    call part_ptr
    cmp dword [rax + PT_DISP], 2
    je .nx
    push rbx
    mov rbx, rax
    lea rsi, [s_tplain]
    test r13d, r13d
    jz .t
    lea rsi, [s_thtml]
.t: call is_type
    mov rcx, rbx
    pop rbx
    test eax, eax
    jnz .found
.nx: inc ebx
    jmp .l
.np: inc r13d
    cmp r13d, 2
    jb .pass
    jmp .o
.found:
    mov edi, ebx
    call text_utf8
    test r13d, r13d
    jnz .strip
    mov eax, ebx
    call part_ptr
    test dword [rax + PT_FLOW], 1
    jz .copy
    ; flowed: si uniscono le righe morbide
    mov rsi, [mp_tmp]
    mov rdx, rsi
    add rdx, [mp_tmp + 8]
.fl: cmp rsi, rdx
    jae .o
    movzx eax, byte [rsi]
    inc rsi
    cmp eax, 13
    je .fl
    cmp eax, 10
    jne .fp
    cmp rsi, rdx                ; lo spazio prima del \n: si salta il \n
    jb .fl0
    jmp .fp
.fl0: mov rcx, [r12 + 8]
    test rcx, rcx
    jz .fp
    add rcx, [r12]
    cmp byte [rcx - 1], ' '
    jne .fp
    cmp byte [rsi], '>'         ; (non dentro le citazioni: semplice)
    je .fp
    jmp .fl
.fp: push rsi
    push rdx
    mov rdi, r12
    mov esi, eax
    call sb_ch
    pop rdx
    pop rsi
    jmp .fl
.copy:
    mov rdi, r12
    mov rsi, [mp_tmp]
    mov rdx, [mp_tmp + 8]
    call sb_add
    jmp .o
.strip:                         ; HTML -> testo: via i tag, a capo per <br> <p> <div> <tr> <li>
    mov rbx, [mp_tmp]
    mov r13, rbx
    add r13, [mp_tmp + 8]
.s: cmp rbx, r13
    jae .o
    movzx eax, byte [rbx]
    inc rbx
    cmp eax, '<'
    je .tag
    cmp eax, '&'
    je .ent
    cmp eax, 13
    je .s
    cmp eax, 10
    jne .sp
    mov eax, ' '
.sp: mov rdi, r12
    mov esi, eax
    call sb_ch
    jmp .s
.tag:
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_br]
    call ci_starts
    test eax, eax
    jnz .nl
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_p]
    call ci_starts
    test eax, eax
    jnz .nl
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_div]
    call ci_starts
    test eax, eax
    jnz .nl
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_tr]
    call ci_starts
    test eax, eax
    jnz .nl
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_li]
    call ci_starts
    test eax, eax
    jnz .nl
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_style]
    call ci_starts
    test eax, eax
    jnz .skipst
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea rsi, [k_head]
    call ci_starts
    test eax, eax
    jnz .skiphd
    jmp .te
.nl: mov rdi, r12
    mov esi, 10
    call sb_ch
.te: cmp rbx, r13
    jae .o
    cmp byte [rbx], '>'
    je .te1
    inc rbx
    jmp .te
.te1: inc rbx
    jmp .s
.skipst:
    lea rdx, [k_est]
    jmp .skipto
.skiphd:
    lea rdx, [k_ehead]
.skipto:
    mov rdi, rbx
    mov rsi, r13
    sub rsi, rbx
    call ci_find
    test rax, rax
    js .o
    add rbx, rax
    jmp .te
.ent:
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    lea r8, [ents]
.en: mov rsi, [r8]
    test rsi, rsi
    jz .eno
    push r8
    push rdi
    push rdx
    call ci_starts
    pop rdx
    pop rdi
    pop r8
    test eax, eax
    jnz .eny
    add r8, 16
    jmp .en
.eny: mov rdi, [r8]
    call cstr_len
    add rbx, rax
    mov rdi, r12
    mov rsi, [r8 + 8]
    call sb_cs
    jmp .s
.eno: mov eax, '&'
    jmp .sp
.o: pop r13
    pop r12
    pop rbx
    ret

section .rodata
k_br:   db "br", 0
k_p:    db "p", 0
k_div:  db "div", 0
k_tr:   db "tr", 0
k_li:   db "li", 0
k_style: db "style", 0
k_est:  db "</style", 0
k_head: db "head", 0
k_ehead: db "</head", 0
en_amp: db "amp;", 0
en_lt:  db "lt;", 0
en_gt:  db "gt;", 0
en_nb:  db "nbsp;", 0
en_q:   db "quot;", 0
en_ap:  db "#39;", 0
v_amp:  db "&", 0
v_lt:   db "<", 0
v_gt:   db ">", 0
v_sp:   db " ", 0
v_q:    db '"', 0
v_ap:   db "'", 0
ents:   dq en_amp, v_amp, en_lt, v_lt, en_gt, v_gt, en_nb, v_sp, en_q, v_q, en_ap, v_ap, 0, 0
e_gt:   db "&gt;", 0
section .text

; ============================================================================
;  Indirizzi
; ============================================================================
; addr_list: rdi = elenco "Nome <a@b>, c@d" (rsi byte), rdx = SB -> indirizzi nudi, uno per riga (\n)
;   -> eax = quanti
addr_list:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov r14, rdx
    xor r15d, r15d
.item:
    cmp r12, r13
    jae .o
    mov rbx, r12                ; inizio della voce: fino a ',' fuori dalle virgolette
    xor ecx, ecx
.f: cmp r12, r13
    jae .fe
    mov al, [r12]
    cmp al, '"'
    jne .f1
    xor ecx, 1
.f1: test ecx, ecx
    jnz .f2
    cmp al, ','
    je .fe
    cmp al, ';'
    je .fe
.f2: inc r12
    jmp .f
.fe: ; dentro la voce: <...> se c'e', se no la parola con @
    mov rsi, rbx
.lt: cmp rsi, r12
    jae .bare
    cmp byte [rsi], '<'
    je .ang
    inc rsi
    jmp .lt
.ang: inc rsi
    mov rdx, rsi
.gt: cmp rdx, r12
    jae .bare
    cmp byte [rdx], '>'
    je .put
    inc rdx
    jmp .gt
.bare:
    mov rsi, rbx
.b1: cmp rsi, r12
    jae .next
    cmp byte [rsi], ' '
    ja .b2
    inc rsi
    jmp .b1
.b2: mov rdx, rsi
.b3: cmp rdx, r12
    jae .put
    cmp byte [rdx], ' '
    jbe .put
    inc rdx
    jmp .b3
.put:
    sub rdx, rsi
    jz .next
    push rsi                    ; deve avere una @
    push rdx
    xor ecx, ecx
    xor eax, eax
.at: cmp rcx, rdx
    jae .atd
    cmp byte [rsi + rcx], '@'
    sete al
    jz .atd
    inc rcx
    jmp .at
.atd: pop rdx
    pop rsi
    test eax, eax
    jz .next
    mov rdi, r14
    call sb_add
    mov rdi, r14
    mov esi, 10
    call sb_ch
    inc r15d
.next:
    cmp r12, r13
    jae .o
    inc r12
    jmp .item
.o: mov eax, r15d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; addr_enc: rdi = SB, rsi = elenco scritto dall'utente, rdx = byte -> intestazione con i nomi
;   non ASCII codificati (Nome <a@b> -> =?UTF-8?B?...?= <a@b>)
addr_enc:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
    xor r15d, r15d              ; voci scritte
.item:
    cmp r12, r13
    jae .o
    mov r14, r12
    xor ecx, ecx
.f: cmp r12, r13
    jae .fe
    mov al, [r12]
    cmp al, '"'
    jne .f1
    xor ecx, 1
.f1: test ecx, ecx
    jnz .f2
    cmp al, ','
    je .fe
.f2: inc r12
    jmp .f
.fe: ; r14..r12 = una voce; spazi ai lati via
.t0: cmp r14, r12
    jae .next
    cmp byte [r14], ' '
    ja .t1
    inc r14
    jmp .t0
.t1: mov rdx, r12
.t2: cmp rdx, r14
    jbe .next
    cmp byte [rdx - 1], ' '
    ja .t3
    dec rdx
    jmp .t2
.t3: push rdx
    test r15d, r15d
    jz .first
    mov rdi, rbx
    lea rsi, [s_comma]
    call sb_cs
.first:
    inc r15d
    pop rdx
    ; cerca '<'
    mov rsi, r14
.lt: cmp rsi, rdx
    jae .plain
    cmp byte [rsi], '<'
    je .name
    inc rsi
    jmp .lt
.plain:
    mov rdi, rbx
    mov rsi, r14
    sub rdx, r14
    call sb_add
    jmp .next
.name:
    push rsi                    ; '<'
    push rdx
    mov rcx, rsi                ; nome = r14..rcx senza spazi e virgolette
.n1: cmp rcx, r14
    jbe .n2
    cmp byte [rcx - 1], ' '
    ja .n2
    dec rcx
    jmp .n1
.n2: mov rsi, r14
    cmp rcx, rsi
    jbe .noname
    cmp byte [rsi], '"'
    jne .n3
    cmp byte [rcx - 1], '"'
    jne .n3
    inc rsi
    dec rcx
.n3: mov rdx, rcx
    sub rdx, rsi
    jle .noname
    ; ASCII? allora fra virgolette, se no codificato
    xor eax, eax
    xor r8d, r8d
.n4: cmp r8, rdx
    jae .n5
    cmp byte [rsi + r8], 0x80
    jae .n6
    inc r8
    jmp .n4
.n5: push rsi
    push rdx
    mov rdi, rbx
    mov esi, '"'
    call sb_ch
    pop rdx
    pop rsi
    mov rdi, rbx
    call sb_add
    mov rdi, rbx
    mov esi, '"'
    call sb_ch
    jmp .n7
.n6: mov rdi, rbx
    call hdr_enc
.n7: mov rdi, rbx
    mov esi, ' '
    call sb_ch
.noname:
    pop rdx
    pop rsi
    mov rdi, rbx
    sub rdx, rsi
    call sb_add
.next:
    cmp r12, r13
    jae .o
    inc r12
    jmp .item
.o: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .rodata
s_comma: db ", ", 0
