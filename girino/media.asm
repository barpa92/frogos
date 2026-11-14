; =============================================================================
;  Girino - media.asm: audio per <audio> e <video> (per ora file WAV, PCM 8/16 bit)
;
;  __mediaOpen(url)        -> id (>= 0), o -1: scarica il file e ne legge l'intestazione
;  __mediaInfo(id, k)      -> k = 0 canali, 1 frequenza, 2 bit, 3 durata in secondi
;  __mediaPlay(id, ms)     -> 1 se parte: un processo figlio suona su /dev/dsp da ms in poi
;                             (la finestra resta viva: il figlio scrive e aspetta la scheda)
;  __mediaStop(id)         -> ferma il figlio e svuota subito la coda della scheda
;  __mediaDone(id)         -> 1 se non sta suonando (finito o fermato)
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "js.inc"

extern fetch, url_resolve, cur_url, cs_of

MEDIA_MAX   equ 16
; un elemento della tabella
M_DATA      equ 0               ; campioni PCM (nell'arena della pagina)
M_LEN       equ 8               ; byte di campioni
M_CH        equ 16              ; dword
M_RATE      equ 20
M_BITS      equ 24
M_PID       equ 28              ; figlio che suona (0 = nessuno)
M_SIZE      equ 32

section .bss
m_tab:      resb MEDIA_MAX * M_SIZE
m_n:        resd 1
m_url:      resb 2048
m_ints:     resd 4

section .rodata
dsp_path:   db "/dev/dsp", 0

section .text
global nat_media_open, nat_media_info, nat_media_play, nat_media_stop, nat_media_done, media_reset

; num: rax intero -> rax numero JS
%macro RETNUM 0
    cvtsi2sd xmm0, rax
    movq rax, xmm0
%endmacro

; arg_int: rsi = argomenti, rdx = quanti, %1 = indice -> eax (0 se manca)
arg_int:                        ; rdi = valore JS -> rax intero (numeri; il resto 0)
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .z
    movq xmm0, rdi
    cvttsd2si rax, xmm0
    ret
.z:
    xor eax, eax
    ret

; entry: rdi = valore JS dell'id -> rbx = elemento, CF se non valido
entry:
    call arg_int
    cmp eax, [m_n]
    jae .bad
    test eax, eax
    js .bad
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    cmp qword [rbx + M_DATA], 0
    je .bad
    clc
    ret
.bad:
    stc
    ret

; media_reset: pagina nuova: si fermano i figli e la tabella si svuota
media_reset:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, [m_n]
    jae .z
    imul rdi, rbx, M_SIZE
    lea rax, [m_tab]
    add rdi, rax
    call stop_entry
    inc ebx
    jmp .l
.z:
    mov dword [m_n], 0
    pop rbx
    ret

; ----------------------------------------------------------------------------
nat_media_open:
    push rbx
    push r12
    push r13
    mov rax, -1
    test rdx, rdx
    jz .ret
    mov eax, [m_n]
    cmp eax, MEDIA_MAX
    jae .fail
    mov rdi, [rsi]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [m_url]
    lea rsi, [cur_url]
    call url_resolve
    lea rdi, [m_url]
    call fetch
    test rax, rax
    jz .fail
    mov r12, rax                ; file
    lea r13, [rax + rdx]        ; fine
    cmp rdx, 44
    jb .fail
    cmp dword [r12], 'RIFF'
    jne .fail
    cmp dword [r12 + 8], 'WAVE'
    jne .fail
    mov eax, [m_n]
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    mov dword [rbx + M_CH], 0
    lea rsi, [r12 + 12]         ; i pezzi: "fmt " e "data"
.chunk:
    lea rax, [rsi + 8]
    cmp rax, r13
    ja .fail
    mov ecx, [rsi + 4]          ; dimensione
    cmp dword [rsi], 'fmt '
    jne .notfmt
    movzx eax, word [rsi + 8]   ; 1 = PCM, 0xFFFE = esteso (si accetta)
    cmp eax, 1
    je .pcm
    cmp eax, 0xFFFE
    jne .fail
.pcm:
    movzx eax, word [rsi + 10]
    mov [rbx + M_CH], eax
    mov eax, [rsi + 12]
    mov [rbx + M_RATE], eax
    movzx eax, word [rsi + 22]
    mov [rbx + M_BITS], eax
    jmp .nextc
.notfmt:
    cmp dword [rsi], 'data'
    jne .nextc
    cmp dword [rbx + M_CH], 0   ; "data" prima di "fmt ": non va
    je .fail
    lea rax, [rsi + 8]
    mov [rbx + M_DATA], rax
    mov rdx, r13                ; non oltre la fine del file
    sub rdx, rax
    cmp rcx, rdx
    jbe .len
    mov rcx, rdx
.len:
    mov [rbx + M_LEN], rcx
    jmp .check
.nextc:
    lea rsi, [rsi + rcx + 8]
    test ecx, 1                 ; i pezzi sono allineati a 2 byte
    jz .chunk
    inc rsi
    jmp .chunk
.check:
    mov eax, [rbx + M_CH]       ; solo cio' che /dev/dsp sa suonare
    cmp eax, 1
    jb .bad
    cmp eax, 2
    ja .bad
    mov eax, [rbx + M_BITS]
    cmp eax, 8
    je .okb
    cmp eax, 16
    jne .bad
.okb:
    mov dword [rbx + M_PID], 0
    mov eax, [m_n]
    inc dword [m_n]
    jmp .ret
.bad:
    mov qword [rbx + M_DATA], 0
.fail:
    mov rax, -1
.ret:
    RETNUM
    pop r13
    pop r12
    pop rbx
    ret

; __mediaInfo(id, k)
nat_media_info:
    push rbx
    push r12
    mov r12, rsi
    cmp rdx, 2
    jb .nan
    mov rdi, [rsi]
    call entry
    jc .nan
    mov rdi, [r12 + 8]
    call arg_int
    cmp eax, 3
    je .dur
    cmp eax, 2
    ja .nan
    mov eax, [rbx + M_CH + rax * 4]
    RETNUM
    jmp .out
.dur:                           ; byte / (frequenza * canali * bit/8)
    mov eax, [rbx + M_RATE]
    imul eax, [rbx + M_CH]
    imul eax, [rbx + M_BITS]
    shr eax, 3
    test eax, eax
    jz .nan
    cvtsi2sd xmm1, rax
    mov rax, [rbx + M_LEN]
    cvtsi2sd xmm0, rax
    divsd xmm0, xmm1
    movq rax, xmm0
    jmp .out
.nan:
    mov rax, 0x7FF8000000000000
.out:
    pop r12
    pop rbx
    ret

; stop_entry: rdi = elemento: il figlio si ferma, la coda della scheda si svuota
stop_entry:
    push rbx
    mov rbx, rdi
    mov edi, [rbx + M_PID]
    test edi, edi
    jz .r
    mov esi, 9                  ; SIGKILL
    SYS 62
    mov edi, [rbx + M_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov dword [rbx + M_PID], 0
    lea rdi, [dsp_path]         ; cio' che era gia' in coda smette subito (SNDCTL_DSP_RESET)
    mov esi, 1
    xor edx, edx
    SYS 2
    test eax, eax
    js .r
    push rax
    mov edi, eax
    mov esi, 0x5000
    xor edx, edx
    SYS 16
    pop rdi
    SYS 3
.r:
    pop rbx
    ret

nat_media_stop:
    push rbx
    test rdx, rdx
    jz .r
    mov rdi, [rsi]
    call entry
    jc .r
    mov rdi, rbx
    call stop_entry
.r:
    mov rax, V_UNDEF
    pop rbx
    ret

; __mediaDone(id) -> true se nessun figlio sta suonando
nat_media_done:
    push rbx
    test rdx, rdx
    jz .yes
    mov rdi, [rsi]
    call entry
    jc .yes
    mov edi, [rbx + M_PID]
    test edi, edi
    jz .yes
    xor esi, esi
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    test eax, eax
    jz .no                      ; ancora vivo
    mov dword [rbx + M_PID], 0
.yes:
    mov rax, V_TRUE
    pop rbx
    ret
.no:
    mov rax, V_FALSE
    pop rbx
    ret

; __mediaPlay(id, ms)
nat_media_play:
    push rbx
    push r12
    push r13
    mov r12, rsi
    cmp rdx, 1
    jb .no
    mov rdi, [rsi]
    call entry
    jc .no
    mov rdi, rbx
    call stop_entry
    xor r13d, r13d              ; da dove (byte)
    mov rdi, [r12 + 8]
    call arg_int
    test rax, rax
    jle .from
    mov ecx, [rbx + M_RATE]     ; ms * frequenza / 1000 frame
    imul rax, rcx
    xor edx, edx
    mov ecx, 1000
    div rcx
    mov ecx, [rbx + M_CH]
    imul ecx, [rbx + M_BITS]
    shr ecx, 3
    imul rax, rcx
    mov r13, rax
    cmp r13, [rbx + M_LEN]
    jae .no
.from:
    SYS 57                      ; fork
    test eax, eax
    js .no
    jz .child
    mov [rbx + M_PID], eax
    mov rax, V_TRUE
    jmp .out
.no:
    mov rax, V_FALSE
.out:
    pop r13
    pop r12
    pop rbx
    ret
.child:                         ; --- nel figlio: /dev/dsp, formato, e via
    lea rdi, [dsp_path]
    mov esi, 1                  ; O_WRONLY
    xor edx, edx
    SYS 2
    test eax, eax
    js .exit
    mov r12d, eax
    mov eax, 0x10               ; AFMT_S16_LE
    cmp dword [rbx + M_BITS], 8
    jne .f
    mov eax, 0x08               ; AFMT_U8
.f:
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045005         ; SNDCTL_DSP_SETFMT
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_CH]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045006         ; SNDCTL_DSP_CHANNELS
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_RATE]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045002         ; SNDCTL_DSP_SPEED
    lea rdx, [m_ints]
    SYS 16
    mov rsi, [rbx + M_DATA]
    add rsi, r13
    mov rdx, [rbx + M_LEN]
    sub rdx, r13
.w:
    test rdx, rdx
    jle .sync
    mov rcx, rdx
    cmp rcx, 16384
    jbe .w1
    mov ecx, 16384
.w1:
    push rsi
    push rdx
    mov edi, r12d
    mov rdx, rcx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .sync
    add rsi, rax
    sub rdx, rax
    jmp .w
.sync:
    mov edi, r12d               ; aspetta che la scheda abbia suonato tutto
    mov esi, 0x5001             ; SNDCTL_DSP_SYNC
    xor edx, edx
    SYS 16
.exit:
    xor edi, edi
    SYS 231
