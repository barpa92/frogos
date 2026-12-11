; =============================================================================
;  Girino - h264test.asm: modo di prova del decodificatore H.264 (girino --h264)
;
;  girino --h264 FILE [yuv|tempo]: decodifica un flusso Annex B (.h264/.264) e scrive
;    - senza opzione: una riga per fotogramma come "ffmpeg -f framemd5" (MD5 del fotogramma
;      I420 ritagliato): "0, n, n, 1, byte, md5";
;    - yuv: i fotogrammi I420 ritagliati, nell'ordine di uscita;
;    - tempo: niente per fotogramma.
;  Alla fine scrive su stderr fotogrammi, millisecondi e fotogrammi al secondo.
;  Codice d'uscita: 0, 1 se ci sono stati errori, 2 se manca memoria.
; =============================================================================
bits 64
default rel
%include "h264off.inc"
global h264_test
extern h264_new, h264_decode, h264_frame, h264_flush, h264_free
extern md5_init, md5_update, md5_final

T_CTX equ 0                         ; contesto MD5 (96)
T_DIG equ 96                        ; 16
T_LINE equ 112                      ; riga di testo (128)
T_T0 equ 240                        ; tempo d'inizio (16)
T_T1 equ 256
T_ERR equ 272
T_BUF equ 280                       ; buffer del fotogramma (yuv)
T_BSZ equ 288
T_SZ equ 304

section .text
; h264_test(rdi dati, rsi byte, edx modo: 0 md5, 1 yuv, 2 tempo) -> eax codice d'uscita
h264_test:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, T_SZ + 8
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    xor r15d, r15d                  ; fotogrammi
    mov qword [rsp + T_ERR], 0
    mov qword [rsp + T_BUF], 0
    mov qword [rsp + T_BSZ], 0
    mov [t_base], rsp
    call h264_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov edi, 1                      ; CLOCK_MONOTONIC
    lea rsi, [rsp + T_T0]
    mov eax, 228
    syscall
    ; un NAL alla volta: dal suo codice d'inizio al successivo
    xor ebp, ebp                    ; inizio del NAL corrente (posizione del codice)
    mov rcx, 0                      ; i
.scan:
    lea rax, [rcx + 2]
    cmp rax, r13
    jge .last
    cmp byte [r12 + rcx + 2], 1
    ja .s3
    jne .s1
    cmp word [r12 + rcx], 0
    jne .s1
    ; codice d'inizio in rcx
    cmp rcx, rbp
    je .s4                          ; il primo
    push rcx
    push rcx
    mov rdi, rbx
    lea rsi, [r12 + rbp]
    mov rdx, rcx
    sub rdx, rbp
    xor ecx, ecx
    xor r8d, r8d
    call h264_decode
    or [rsp + 16 + T_ERR], eax
    call .drain
    pop rcx
    pop rcx
    mov rbp, rcx
.s4:
    add rcx, 3
    jmp .scan
.s3:
    add rcx, 3
    jmp .scan
.s1:
    inc rcx
    jmp .scan
.last:
    mov rdi, rbx
    lea rsi, [r12 + rbp]
    mov rdx, r13
    sub rdx, rbp
    xor ecx, ecx
    xor r8d, r8d
    call h264_decode
    or [rsp + T_ERR], eax
    call .drain
    mov rdi, rbx
    call h264_flush
    call .drain
    mov edi, 1
    lea rsi, [rsp + T_T1]
    mov eax, 228
    syscall
    ; resoconto su stderr: "h264: N fotogrammi, T ms, F fps"
    mov rax, [rsp + T_T1]
    sub rax, [rsp + T_T0]
    imul rax, rax, 1000
    mov rcx, [rsp + T_T1 + 8]
    sub rcx, [rsp + T_T0 + 8]
    add rcx, 500000
    mov r8, rax
    mov rax, rcx
    cqo
    mov ecx, 1000000
    idiv rcx
    add rax, r8                     ; ms
    mov r8, rax
    lea rdi, [rsp + T_LINE]
    lea rsi, [s_h264]
    call .str
    mov rax, r15
    call .num
    lea rsi, [s_fot]
    call .str
    mov rax, r8
    call .num
    lea rsi, [s_ms]
    call .str
    mov rax, r15
    imul rax, rax, 1000
    mov rcx, r8
    test rcx, rcx
    jnz .fps
    inc rcx
.fps:
    xor edx, edx
    div rcx
    call .num
    lea rsi, [s_fps]
    call .str
    lea rsi, [rsp + T_LINE]
    mov rdx, rdi
    sub rdx, rsi
    mov edi, 2
    mov eax, 1
    syscall
    mov rdi, rbx
    call h264_free
    xor eax, eax
    cmp dword [rsp + T_ERR], 0
    je .ret
    mov eax, 1
    jmp .ret
.nomem:
    mov eax, 2
.ret:
    add rsp, T_SZ + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; scrive i fotogrammi pronti (pila: indirizzo di ritorno + eventuali push del chiamante)
.drain:
    push rbp
    push r12
    push r13
    sub rsp, 8
.dl:
    mov rdi, rbx
    call h264_frame
    test rax, rax
    jz .dd
    mov r12, rax
    inc r15
    call .emit
    jmp .dl
.dd:
    add rsp, 8
    pop r13
    pop r12
    pop rbp
    ret

; un fotogramma: r12 = figura
.emit:
    cmp r14d, 2
    je .er
    mov eax, [r12 + PIC_CROP_W]
    imul eax, [r12 + PIC_CROP_H]
    mov ecx, eax
    shr ecx, 1
    add eax, ecx                    ; byte I420 (w, h pari)
    mov r13d, eax
    cmp r14d, 1
    je .yuv
    sub rsp, 112
    mov rdi, rsp
    call md5_init
    mov rdi, rsp
    xor r8d, r8d
    call .planes
    mov rdi, rsp
    lea rsi, [rsp + 96]
    call md5_final
    ; riga
    sub rsp, 128
    mov rdi, rsp
    lea rsi, [s_z]
    call .str
    lea rax, [r15 - 1]
    call .num
    lea rsi, [s_c]
    call .str
    lea rax, [r15 - 1]
    call .num
    lea rsi, [s_c1]
    call .str
    mov eax, r13d
    call .num
    lea rsi, [s_c]
    call .str
    xor ecx, ecx
.hx:
    movzx eax, byte [rsp + 128 + 96 + rcx]
    mov edx, eax
    shr eax, 4
    and edx, 15
    lea rsi, [s_hex]
    mov al, [rsi + rax]
    mov dl, [rsi + rdx]
    mov [rdi], al
    mov [rdi + 1], dl
    add rdi, 2
    inc ecx
    cmp ecx, 16
    jl .hx
    mov byte [rdi], 10
    inc rdi
    mov rsi, rsp
    mov rdx, rdi
    sub rdx, rsi
    call .write
    add rsp, 128 + 112
.er:
    ret
.yuv:
    ; buffer di un fotogramma
    push rbp
    mov rbp, [t_base]
    call .yuv1
    pop rbp
    ret
.yuv1:
    mov rax, [rbp + T_BSZ]
    cmp rax, r13
    jae .yb
    mov rdi, [rbp + T_BUF]
    mov rsi, [rbp + T_BSZ]
    test rdi, rdi
    jz .ya
    mov eax, 11
    syscall
.ya:
    xor edi, edi
    mov rsi, r13
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js .er
    mov [rbp + T_BUF], rax
    mov [rbp + T_BSZ], r13
.yb:
    mov rdi, [rbp + T_BUF]
    mov r8d, 1
    call .planes
    mov rsi, [rbp + T_BUF]
    mov rdx, r13
    jmp .write

; percorre i piani ritagliati: r8d = 0 md5 (rdi = contesto), 1 copia (rdi = destinazione)
.planes:
    push rbx
    push rbp
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov ebp, r8d
    mov r13, [r12 + PIC_Y]
    movsxd r14, dword [r12 + PIC_STRIDE]
    mov eax, [r12 + PIC_CROP_T]
    imul rax, r14
    add r13, rax
    movsxd rax, dword [r12 + PIC_CROP_L]
    add r13, rax
    mov r15d, [r12 + PIC_CROP_H]
    mov ecx, [r12 + PIC_CROP_W]
    call .rows
    xor r9d, r9d
.pc:
    mov r13, [r12 + PIC_U]
    test r9d, r9d
    jz .pu
    mov r13, [r12 + PIC_V]
.pu:
    movsxd r14, dword [r12 + PIC_CSTRIDE]
    mov eax, [r12 + PIC_CROP_T]
    shr eax, 1
    imul rax, r14
    add r13, rax
    mov eax, [r12 + PIC_CROP_L]
    shr eax, 1
    add r13, rax
    mov r15d, [r12 + PIC_CROP_H]
    shr r15d, 1
    mov ecx, [r12 + PIC_CROP_W]
    shr ecx, 1
    push r9
    push r9
    call .rows
    pop r9
    pop r9
    inc r9d
    cmp r9d, 2
    jl .pc
    pop r15
    pop r14
    pop r13
    pop rbp
    pop rbx
    ret
; r15d righe di ecx byte da r13 (passo r14)
.rows:
    push r12
    mov r12d, ecx
.rl:
    test r15d, r15d
    jz .rr
    test ebp, ebp
    jnz .rc
    mov rdi, rbx
    mov rsi, r13
    mov edx, r12d
    call md5_update
    jmp .rn
.rc:
    mov rdi, rbx
    mov rsi, r13
    mov ecx, r12d
    rep movsb
    mov rbx, rdi
.rn:
    add r13, r14
    dec r15d
    jmp .rl
.rr:
    pop r12
    ret

; scrive rdx byte da rsi su stdout
.write:
    test rdx, rdx
    jle .wr
    mov edi, 1
    mov eax, 1
    push rsi
    push rdx
    syscall
    pop rdx
    pop rsi
    test rax, rax
    jle .wr
    add rsi, rax
    sub rdx, rax
    jmp .write
.wr:
    ret
; copia la stringa C rsi in rdi (rdi avanza)
.str:
    mov al, [rsi]
    test al, al
    jz .sr
    mov [rdi], al
    inc rsi
    inc rdi
    jmp .str
.sr:
    ret
; numero rax (senza segno) in rdi (cambia rax, rcx, rdx, rsi)
.num:
    sub rsp, 24
    lea rsi, [rsp + 24]
    mov ecx, 10
.nl:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .nl
.nc:
    mov al, [rsi]
    mov [rdi], al
    inc rdi
    inc rsi
    lea rax, [rsp + 24]
    cmp rsi, rax
    jb .nc
    add rsp, 24
    ret

section .bss
t_base: resq 1
section .rodata
s_h264: db "h264: ", 0
s_fot: db " fotogrammi, ", 0
s_ms: db " ms, ", 0
s_fps: db " fps", 10, 0
s_z: db "0, ", 0
s_c: db ", ", 0
s_c1: db ", 1, ", 0
s_hex: db "0123456789abcdef"
