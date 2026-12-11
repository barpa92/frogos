; =============================================================================
;  Girino - ogg.asm: contenitore Ogg (RFC 3533) con audio Opus (RFC 7845) o Vorbis
;
;  ogg_scan(rdi = file, rsi = byte, rdx = tabella o 0, rcx = buffer di unione o 0)
;      -> eax = pacchetti audio (le intestazioni escluse)
;      Solo il primo flusso logico. Tabella: 16 byte per pacchetto: puntatore, byte,
;      posizione d'inizio (granule della pagina prima) se e' il primo pacchetto che
;      finisce nella sua pagina, altrimenti -1. I pacchetti a cavallo di piu' pagine
;      si copiano nel buffer di unione (byte necessari: ogg_join, dopo la prima passata).
;      Dopo: ogg_codec (1 Opus, 2 Vorbis, 0 altro), ogg_ch, ogg_rate, ogg_preskip,
;      ogg_end (granule dell'ultima pagina), ogg_hdr (le 3 intestazioni Vorbis: puntatore, byte;
;      con Opus la seconda e' OpusTags).
; =============================================================================
bits 64
default rel

section .bss
global ogg_codec, ogg_ch, ogg_rate, ogg_preskip, ogg_end, ogg_join, ogg_hdr
ogg_codec:  resd 1
ogg_ch:     resd 1
ogg_rate:   resd 1
ogg_preskip: resd 1
ogg_end:    resq 1
ogg_join:   resq 1
ogg_hdr:    resq 6
og_serial:  resd 1
og_first:   resd 1              ; 1 = il prossimo pacchetto completo e' il primo della pagina
og_prevg:   resq 1              ; granule della pagina precedente del flusso
og_cur:     resq 1              ; pacchetto in costruzione
og_curlen:  resd 1
og_joined:  resd 1
og_npk:     resd 1              ; pacchetti finiti (intestazioni comprese)
og_n:       resd 1              ; pacchetti audio
og_tab:     resq 1
og_buf:     resq 1
og_jpos:    resq 1              ; posizione nel buffer di unione

section .text
global ogg_scan

; og_append: rsi = pezzo, edx = byte  (aggiunge al pacchetto in costruzione)
og_append:
    mov eax, [og_curlen]
    test eax, eax
    jnz .more
    cmp dword [og_joined], 0
    jne .more
    mov [og_cur], rsi
    mov [og_curlen], edx
    ret
.more:
    cmp dword [og_joined], 0
    jne .cp
    mov rax, [og_cur]           ; contiguo? (stessa pagina)
    mov ecx, [og_curlen]
    add rax, rcx
    cmp rax, rsi
    jne .join
    add [og_curlen], edx
    ret
.join:                          ; a cavallo di due pagine: si copia cio' che c'e' nel buffer
    mov dword [og_joined], 1
    push rsi
    push rdx
    mov rax, [og_jpos]
    mov rcx, [og_buf]
    test rcx, rcx
    jz .j0
    push rdi
    lea rdi, [rcx + rax]
    mov rsi, [og_cur]
    mov ecx, [og_curlen]
    rep movsb
    pop rdi
    mov rax, [og_jpos]
    add rax, [og_buf]
.j0:
    mov [og_cur], rax
    mov ecx, [og_curlen]
    add [og_jpos], rcx
    pop rdx
    pop rsi
.cp:
    mov rcx, [og_buf]
    test rcx, rcx
    jz .c0
    push rdi
    mov rax, [og_jpos]
    lea rdi, [rcx + rax]
    mov ecx, edx
    push rsi
    rep movsb
    pop rsi
    pop rdi
.c0:
    add [og_jpos], rdx
    add [og_curlen], edx
    ret

; og_emit: il pacchetto in costruzione e' completo
og_emit:
    push rbx
    mov rsi, [og_cur]
    mov edx, [og_curlen]
    mov eax, [og_npk]
    inc dword [og_npk]
    test eax, eax
    jnz .notfirst
    ; prima intestazione: Opus o Vorbis?
    mov dword [ogg_codec], 0
    cmp edx, 19
    jb .done
    mov rax, 'OpusHead'
    cmp [rsi], rax
    jne .vb
    mov dword [ogg_codec], 1
    movzx eax, byte [rsi + 9]
    mov [ogg_ch], eax
    movzx eax, word [rsi + 10]
    mov [ogg_preskip], eax
    mov dword [ogg_rate], 48000
    cmp byte [rsi + 18], 1      ; famiglia di mappatura: 0 (mono/stereo) o 1 fino a 2 canali
    jbe .done
    mov dword [ogg_codec], 0
    jmp .done
.vb:
    cmp edx, 30
    jb .done
    cmp byte [rsi], 1
    jne .done
    mov eax, [rsi + 1]
    cmp eax, 'vorb'
    jne .done
    cmp word [rsi + 5], 'is'
    jne .done
    mov dword [ogg_codec], 2
    movzx eax, byte [rsi + 11]
    mov [ogg_ch], eax
    mov eax, [rsi + 12]
    mov [ogg_rate], eax
    mov dword [ogg_preskip], 0
    mov [ogg_hdr], rsi
    mov [ogg_hdr + 8], rdx
    jmp .done
.notfirst:
    cmp dword [ogg_codec], 1
    jne .nv
    cmp eax, 2                  ; Opus: OpusHead e OpusTags (i commenti: in ogg_hdr + 16)
    jae .audio
    mov [ogg_hdr + 16], rsi
    mov [ogg_hdr + 24], rdx
    jmp .done
.nv:
    cmp dword [ogg_codec], 2
    jne .done
    cmp eax, 3                  ; Vorbis: identificazione, commenti, impostazioni
    jae .audio
    shl eax, 4
    lea rcx, [ogg_hdr]
    mov [rcx + rax], rsi
    mov [rcx + rax + 8], rdx
    jmp .done
.audio:
    test edx, edx               ; i pacchetti vuoti non servono
    jz .done
    mov rcx, [og_tab]
    test rcx, rcx
    jz .cnt
    mov eax, [og_n]
    shl rax, 4
    mov [rcx + rax], rsi
    mov [rcx + rax + 8], edx
    mov ebx, -1
    cmp dword [og_first], 0
    je .st
    mov rbx, [og_prevg]
.st:
    mov [rcx + rax + 12], ebx
.cnt:
    inc dword [og_n]
.done:
    mov dword [og_first], 0
    mov qword [og_cur], 0
    mov dword [og_curlen], 0
    mov dword [og_joined], 0
    pop rbx
    ret

ogg_scan:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi                ; p
    lea r13, [rdi + rsi]        ; fine
    mov [og_tab], rdx
    mov [og_buf], rcx
    xor eax, eax
    mov [og_jpos], rax
    mov [og_prevg], rax
    mov [og_cur], rax
    mov [og_curlen], eax
    mov [og_joined], eax
    mov [og_npk], eax
    mov [og_n], eax
    mov [ogg_codec], eax
    mov [ogg_end], rax
    mov dword [og_serial], -1
.page:
    lea rax, [r12 + 27]
    cmp rax, r13
    ja .end
    cmp dword [r12], 'OggS'
    je .hdr
    inc r12                     ; si cerca la pagina seguente
    jmp .page
.hdr:
    movzx ebx, byte [r12 + 26]  ; segmenti
    lea r14, [r12 + 27]         ; tabella dei segmenti
    lea rax, [r14 + rbx]
    cmp rax, r13
    ja .end
    xor ecx, ecx
    xor edx, edx
.sum:
    cmp ecx, ebx
    jae .sd
    movzx eax, byte [r14 + rcx]
    add edx, eax
    inc ecx
    jmp .sum
.sd:
    lea r15, [r14 + rbx]        ; corpo
    lea rax, [r15 + rdx]
    cmp rax, r13
    ja .end
    mov rbp, rax                ; pagina seguente
    mov eax, [r12 + 14]         ; numero di serie
    cmp dword [og_serial], -1
    jne .ser
    mov [og_serial], eax
.ser:
    cmp eax, [og_serial]
    jne .next
    mov dword [og_first], 1
    xor ecx, ecx
.seg:
    cmp ecx, ebx
    jae .pend
    movzx edx, byte [r14 + rcx]
    push rcx
    mov rsi, r15
    push rdx
    call og_append
    pop rdx
    pop rcx
    add r15, rdx
    cmp edx, 255
    je .sn
    push rcx
    call og_emit
    pop rcx
.sn:
    inc ecx
    jmp .seg
.pend:
    mov rax, [r12 + 6]          ; granule (-1 = nessun pacchetto finisce qui)
    cmp rax, -1
    je .next
    mov [og_prevg], rax
    mov [ogg_end], rax
.next:
    mov r12, rbp
    jmp .page
.end:
    mov rax, [og_jpos]
    mov [ogg_join], rax
    mov eax, [og_n]
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
