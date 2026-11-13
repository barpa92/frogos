; =============================================================================
;  Girino - chacha.asm: ChaCha20-Poly1305 (RFC 8439), la cifratura del TLS 1.3.
;  Senza tabelle e senza istruzioni speciali: leggero, veloce, a tempo costante.
;
;  aead_seal(rdi = chiave 32, rsi = nonce 12, rdx = aad, rcx = lung. aad,
;            r8 = buffer, r9 = lung.)   cifra sul posto e scrive il tag di 16 byte dopo
;  aead_open(stessi argomenti, r9 = lung. del testo cifrato senza tag)
;            verifica il tag dopo il testo; eax = 0 se e' valido (e decifra sul posto), -1 altrimenti
; =============================================================================
bits 64
default rel

section .rodata
sigma: db "expand 32-byte k"

section .text
global chacha_block, chacha20_xor, poly_init, poly_update_pad, poly_final, aead_seal, aead_open

%macro QR 4
    mov eax, [rsp + %1*4]
    mov ebx, [rsp + %2*4]
    mov ecx, [rsp + %3*4]
    mov edx, [rsp + %4*4]
    add eax, ebx
    xor edx, eax
    rol edx, 16
    add ecx, edx
    xor ebx, ecx
    rol ebx, 12
    add eax, ebx
    xor edx, eax
    rol edx, 8
    add ecx, edx
    xor ebx, ecx
    rol ebx, 7
    mov [rsp + %1*4], eax
    mov [rsp + %2*4], ebx
    mov [rsp + %3*4], ecx
    mov [rsp + %4*4], edx
%endmacro

; rdi = stato (16 dword), rsi = 64 byte in uscita
chacha_block:
    push rbx
    sub rsp, 64
    mov rax, [rdi]
    mov [rsp], rax
    mov rax, [rdi + 8]
    mov [rsp + 8], rax
    mov rax, [rdi + 16]
    mov [rsp + 16], rax
    mov rax, [rdi + 24]
    mov [rsp + 24], rax
    mov rax, [rdi + 32]
    mov [rsp + 32], rax
    mov rax, [rdi + 40]
    mov [rsp + 40], rax
    mov rax, [rdi + 48]
    mov [rsp + 48], rax
    mov rax, [rdi + 56]
    mov [rsp + 56], rax
    mov r8d, 10
.dr:
    QR 0, 4, 8, 12
    QR 1, 5, 9, 13
    QR 2, 6, 10, 14
    QR 3, 7, 11, 15
    QR 0, 5, 10, 15
    QR 1, 6, 11, 12
    QR 2, 7, 8, 13
    QR 3, 4, 9, 14
    dec r8d
    jnz .dr
    xor ecx, ecx
.add:
    mov eax, [rsp + rcx*4]
    add eax, [rdi + rcx*4]
    mov [rsi + rcx*4], eax
    inc ecx
    cmp ecx, 16
    jne .add
    add rsp, 64
    pop rbx
    ret

; rdi = stato (il contatore, dword 12, avanza), rsi = dati, rdx = uscita, rcx = lunghezza
chacha20_xor:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
.blk:
    test r14, r14
    jz .end
    mov rdi, rbx
    mov rsi, rsp
    call chacha_block
    inc dword [rbx + 48]
    mov r15, 64
    cmp r15, r14
    cmova r15, r14              ; byte da trattare in questo blocco
    xor ecx, ecx
.x: movzx eax, byte [r12 + rcx]
    xor al, [rsp + rcx]
    mov [r13 + rcx], al
    inc ecx
    cmp rcx, r15
    jb .x
    add r12, r15
    add r13, r15
    sub r14, r15
    jmp .blk
.end:
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; --- Poly1305. Contesto: h0 h1 h2 | r0 r1 | s0 s1  (56 byte) ---------------------
poly_init:                      ; rdi = ctx, rsi = chiave di 32 byte
    mov rax, [rsi]
    mov rcx, [rsi + 8]
    mov rdx, 0x0ffffffc0fffffff
    and rax, rdx
    mov rdx, 0x0ffffffc0ffffffc
    and rcx, rdx
    mov [rdi + 24], rax
    mov [rdi + 32], rcx
    mov rax, [rsi + 16]
    mov rcx, [rsi + 24]
    mov [rdi + 40], rax
    mov [rdi + 48], rcx
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    ret

; elabora dati come blocchi da 16 byte: l'ultimo, se corto, e' completato con zeri
poly_update_pad:                ; rdi = ctx, rsi = dati, rdx = lunghezza
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbp, rdi
    mov rcx, rdx
    mov r8,  [rbp]
    mov r9,  [rbp + 8]
    mov r10, [rbp + 16]
    mov r11, [rbp + 24]
    mov r12, [rbp + 32]
.next:
    test rcx, rcx
    jz .store
    cmp rcx, 16
    jae .full
    xor eax, eax                ; blocco corto: copia e riempi di zeri
    mov [rsp], rax
    mov [rsp + 8], rax
    mov rdi, rsp
    rep movsb
    mov rsi, rsp
    mov ecx, 16
.full:
    add r8,  [rsi]
    adc r9,  [rsi + 8]
    adc r10, 1                  ; il bit 2^128 di ogni blocco
    xor ebx, ebx
    mov rax, r8
    mul r11
    mov r13, rax
    mov r14, rdx
    mov rax, r9
    mul r11
    add r14, rax
    adc rdx, 0
    mov r15, rdx
    mov rax, r8
    mul r12
    add r14, rax
    adc r15, rdx
    adc rbx, 0
    mov rax, r9
    mul r12
    add r15, rax
    adc rbx, rdx
    mov rax, r10
    mul r11
    add r15, rax
    adc rbx, rdx
    mov rax, r10
    imul rax, r12
    add rbx, rax
    mov r10, r15                ; riduzione mod 2^130 - 5
    and r10d, 3
    mov rax, r15
    and rax, -4
    mov rdi, rbx
    mov r8, r13
    mov r9, r14
    add r8, rax
    adc r9, rdi
    adc r10, 0
    shrd rax, rdi, 2
    shr rdi, 2
    add r8, rax
    adc r9, rdi
    adc r10, 0
    add rsi, 16
    sub rcx, 16
    jbe .store
    jmp .next
.store:
    mov [rbp], r8
    mov [rbp + 8], r9
    mov [rbp + 16], r10
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

poly_final:                     ; rdi = ctx, rsi = tag di 16 byte
    mov r8,  [rdi]
    mov r9,  [rdi + 8]
    mov r10, [rdi + 16]
    mov rax, r8
    mov rcx, r9
    mov rdx, r10
    sub rax, -5
    sbb rcx, -1
    sbb rdx, 3
    cmovnc r8, rax              ; se h >= p si usa h - p
    cmovnc r9, rcx
    add r8,  [rdi + 40]
    adc r9,  [rdi + 48]
    mov [rsi], r8
    mov [rsi + 8], r9
    ret

; --- AEAD -------------------------------------------------------------------------
; frame: 0 stato (64) | 64 keystream (64) | 128 poly (56) | 192 lunghezze (16) | 208 tag (16)
%define ST 0
%define KS 64
%define PC 128
%define LN 192
%define TG 208
%define AFRAME 224

; imposta lo stato con chiave e nonce, calcola la chiave di Poly1305 (blocco 0), lascia contatore = 1
aead_start:                     ; rbp = frame, rdi = chiave, rsi = nonce
    mov rax, [sigma]
    mov [rbp + ST], rax
    mov rax, [sigma + 8]
    mov [rbp + ST + 8], rax
    mov rax, [rdi]
    mov [rbp + ST + 16], rax
    mov rax, [rdi + 8]
    mov [rbp + ST + 24], rax
    mov rax, [rdi + 16]
    mov [rbp + ST + 32], rax
    mov rax, [rdi + 24]
    mov [rbp + ST + 40], rax
    mov dword [rbp + ST + 48], 0
    mov rax, [rsi]
    mov [rbp + ST + 52], rax
    mov eax, [rsi + 8]
    mov [rbp + ST + 60], eax
    lea rdi, [rbp + ST]
    lea rsi, [rbp + KS]
    call chacha_block
    mov dword [rbp + ST + 48], 1
    lea rdi, [rbp + PC]
    lea rsi, [rbp + KS]
    call poly_init
    ret

; calcola il tag su aad (r12, r13) e testo cifrato (r14, r15) -> [rbp + TG]
aead_mac:
    lea rdi, [rbp + PC]
    mov rsi, r12
    mov rdx, r13
    call poly_update_pad
    lea rdi, [rbp + PC]
    mov rsi, r14
    mov rdx, r15
    call poly_update_pad
    mov [rbp + LN], r13
    mov [rbp + LN + 8], r15
    lea rdi, [rbp + PC]
    lea rsi, [rbp + LN]
    mov edx, 16
    call poly_update_pad
    lea rdi, [rbp + PC]
    lea rsi, [rbp + TG]
    call poly_final
    ret

aead_seal:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, AFRAME
    mov rbp, rsp
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    call aead_start
    lea rdi, [rbp + ST]
    mov rsi, r14
    mov rdx, r14
    mov rcx, r15
    call chacha20_xor
    call aead_mac
    mov rax, [rbp + TG]
    mov [r14 + r15], rax
    mov rax, [rbp + TG + 8]
    mov [r14 + r15 + 8], rax
    add rsp, AFRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

aead_open:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, AFRAME
    mov rbp, rsp
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    call aead_start
    call aead_mac
    mov rax, [rbp + TG]         ; confronto a tempo costante
    xor rax, [r14 + r15]
    mov rcx, [rbp + TG + 8]
    xor rcx, [r14 + r15 + 8]
    or rax, rcx
    mov eax, -1
    jnz .done
    lea rdi, [rbp + ST]
    mov rsi, r14
    mov rdx, r14
    mov rcx, r15
    call chacha20_xor
    xor eax, eax
.done:
    add rsp, AFRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
