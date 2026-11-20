; =============================================================================
;  Frog OS - rtc.asm: ora reale dall'orologio CMOS (RTC), letta all'avvio
;  e convertita in secondi Unix (UTC). Il tempo poi avanza col timer.
; =============================================================================
bits 64

extern ticks, mticks

section .bss
global boot_epoch
boot_epoch: resq 1              ; secondi Unix al momento dell'avvio (tick 0)
rtc_raw:    resb 8              ; sec, min, ora, giorno, mese, anno, secolo

section .text
global rtc_init, epoch_now

; cmos: al = registro -> al = valore
cmos:
    out 0x70, al
    in al, 0x71
    ret

; rtc_read: legge i campi in rtc_raw (attende la fine di un aggiornamento)
rtc_read:
.wait:
    mov al, 0x0A
    call cmos
    test al, 0x80               ; aggiornamento in corso
    jnz .wait
    mov al, 0x00
    call cmos
    mov [rtc_raw], al
    mov al, 0x02
    call cmos
    mov [rtc_raw + 1], al
    mov al, 0x04
    call cmos
    mov [rtc_raw + 2], al
    mov al, 0x07
    call cmos
    mov [rtc_raw + 3], al
    mov al, 0x08
    call cmos
    mov [rtc_raw + 4], al
    mov al, 0x09
    call cmos
    mov [rtc_raw + 5], al
    ret

; bcd: al (BCD) -> al (binario)
bcd:
    movzx edx, al
    shr edx, 4                  ; decine
    and eax, 0x0F
    lea edx, [edx + edx*4]
    lea eax, [eax + edx*2]      ; unita' + decine * 10
    ret

rtc_init:
    push rbx
    push r12
.again:                         ; due letture uguali = lettura coerente
    call rtc_read
    mov rbx, [rtc_raw]
    call rtc_read
    cmp rbx, [rtc_raw]
    jne .again
    mov al, 0x0B
    call cmos
    mov r12b, al                ; formato: bit 2 = binario, bit 1 = 24 ore
    test r12b, 4
    jnz .binary
    xor ecx, ecx
.conv:
    mov al, [rtc_raw + rcx]
    cmp ecx, 2                  ; l'ora ha il bit 7 per il PM nel formato 12h
    jne .c
    and al, 0x7F
.c:
    push rcx
    call bcd
    pop rcx
    cmp ecx, 2
    jne .s
    mov dl, [rtc_raw + 2]
    and dl, 0x80
    or al, dl
.s:
    mov [rtc_raw + rcx], al
    inc ecx
    cmp ecx, 6
    jne .conv
.binary:
    test r12b, 2                ; 12 ore: converte in 24
    jnz .h24
    mov al, [rtc_raw + 2]
    test al, 0x80
    jz .am
    and al, 0x7F
    add al, 12
    cmp al, 24
    jne .pm
    mov al, 12
.pm:
    jmp .hset
.am:
    cmp al, 12
    jne .hset
    xor eax, eax
.hset:
    mov [rtc_raw + 2], al
.h24:
    ; giorni dal 1970-01-01 (algoritmo "days from civil" di H. Hinnant)
    movzx eax, byte [rtc_raw + 5]
    add eax, 2000               ; anno (l'RTC ne tiene solo due cifre)
    movzx ecx, byte [rtc_raw + 4]   ; mese
    movzx edx, byte [rtc_raw + 3]   ; giorno
    cmp ecx, 2
    ja .y
    dec eax                     ; gennaio e febbraio contano nell'anno prima
.y:
    mov r8d, eax                ; y
    xor edx, edx
    mov r9d, 400
    div r9d                     ; eax = era, edx = anno dell'era (yoe)
    mov r10d, eax               ; era
    mov r11d, edx               ; yoe
    movzx ecx, byte [rtc_raw + 4]
    lea eax, [ecx - 3]
    cmp ecx, 2
    ja .m
    lea eax, [ecx + 9]
.m:
    imul eax, eax, 153
    add eax, 2
    xor edx, edx
    mov ecx, 5
    div ecx
    movzx ecx, byte [rtc_raw + 3]
    lea r9d, [eax + ecx - 1]    ; giorno dell'anno (da marzo)
    imul eax, r11d, 365         ; giorno dell'era
    mov ecx, r11d
    shr ecx, 2
    add eax, ecx
    mov ecx, r11d
    push rax
    mov eax, ecx
    xor edx, edx
    mov ecx, 100
    div ecx
    mov ecx, eax
    pop rax
    sub eax, ecx
    add eax, r9d
    imul r10, r10, 146097
    add rax, r10
    sub rax, 719468             ; giorni dal 1970
    imul rax, rax, 86400
    movzx ecx, byte [rtc_raw + 2]
    imul ecx, ecx, 3600
    add rax, rcx
    movzx ecx, byte [rtc_raw + 1]
    imul ecx, ecx, 60
    add rax, rcx
    movzx ecx, byte [rtc_raw]
    add rax, rcx
    mov [boot_epoch], rax
    pop r12
    pop rbx
    ret

; epoch_now: rax = secondi Unix adesso, rdx = centesimi
epoch_now:                      ; -> rax = ora Unix, rdx = millisecondi
    mov rax, [mticks]
    xor edx, edx
    mov ecx, 1000
    div rcx
    add rax, [boot_epoch]
    ret
