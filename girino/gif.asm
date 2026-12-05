; =============================================================================
;  Girino - gif.asm: GIF (anche animate), BMP e ICO (favicon)
;
;  gif_decode(rdi = dati, rsi = byte) -> rax = pixel ARGB (img_alloc), edx = larghezza, ecx = altezza
;  Le GIF animate si compongono tutte (smaltimento 0-3, trasparenza): i fotogrammi stanno uno dopo
;  l'altro nello stesso blocco, e anim_find(pixel) da' quanti sono e i loro tempi, per farle muovere.
;  bmp_decode / ico_decode: BMP 1/4/8/24/32 bit (anche con la maschera AND delle icone), ICO con
;  dentro PNG o BMP (si sceglie l'immagine piu' grande).
; =============================================================================
bits 64
default rel
%include "g.inc"

global gif_decode, bmp_decode, ico_decode, anim_find, anim_reset, an_cnt
extern img_alloc, png_decode

MAXPIX      equ 16 * 1024 * 1024
GF_MAX      equ 512                 ; fotogrammi al massimo
AN_MAX      equ 32                  ; GIF animate ricordate

section .bss
g_p:        resq 1
g_end:      resq 1
g_w:        resd 1
g_h:        resd 1
g_gct:      resd 256                ; tavolozza globale (ARGB)
g_lct:      resd 256                ; locale
g_bg:       resd 1
g_trans:    resd 1                  ; indice trasparente (-1 nessuno)
g_delay:    resd 1
g_disp:     resd 1
g_nf:       resd 1                  ; fotogrammi
g_out:      resq 1                  ; tutti i fotogrammi
g_canvas:   resq 1
g_prev:     resq 1                  ; per lo smaltimento 3
g_idx:      resq 1                  ; indici di un fotogramma
g_delays:   resd GF_MAX
lz_pre:     resw 4096
lz_suf:     resb 4096
lz_first:   resb 4096
lz_stack:   resb 4097
an_pix:     resq AN_MAX
an_n:       resd AN_MAX
an_fsz:     resd AN_MAX
an_map:     resq AN_MAX           ; byte riservati per tutti i fotogrammi
an_del:     resq AN_MAX
an_cnt:     resd 1

section .text

; anim_find: rdi = pixel di un fotogramma -> rax = primo fotogramma (0 se non e' animata),
; ecx = fotogrammi, rdx = tempi (ms, dword), r8 = byte di un fotogramma
anim_find:
    xor r9d, r9d
.l:
    cmp r9d, [an_cnt]
    jae .no
    mov rax, [an_pix + r9 * 8]
    cmp rdi, rax
    jb .n
    mov r8d, [an_fsz + r9 * 4]
    mov ecx, [an_n + r9 * 4]
    mov r10, r8
    imul r10, rcx
    add r10, rax
    cmp rdi, r10
    jb .y
.n:
    inc r9d
    jmp .l
.y:
    mov rdx, [an_del + r9 * 8]
    ret
.no:
    xor eax, eax
    ret

; anim_reset: pagina nuova (img_reset libera il primo fotogramma): via il resto e i tempi
anim_reset:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, [an_cnt]
    jae .d
    mov edi, [an_fsz + rbx * 4]
    add rdi, 4095
    and rdi, -4096
    mov rsi, [an_map + rbx * 8]
    add rsi, 4095
    and rsi, -4096
    sub rsi, rdi
    jbe .m
    add rdi, [an_pix + rbx * 8]
    SYS 11
.m:
    mov rdi, [an_del + rbx * 8]
    mov esi, 4096
    SYS 11
    inc ebx
    jmp .l
.d:
    mov dword [an_cnt], 0
    pop rbx
    ret

; g_byte: -> eax = prossimo byte (CF = finito)
g_byte:
    mov rax, [g_p]
    cmp rax, [g_end]
    jae .e
    inc qword [g_p]
    movzx eax, byte [rax]
    clc
    ret
.e:
    xor eax, eax
    stc
    ret

; g_pal: rdi = tavolozza, ecx = colori -> letti dai dati
g_pal:
    push rbx
    mov rbx, rdi
    mov rsi, [g_p]
    lea rax, [rcx + rcx * 2]
    add rax, rsi
    cmp rax, [g_end]
    ja .r
    xor edx, edx
.l:
    cmp edx, ecx
    jae .d
    movzx eax, byte [rsi]
    shl eax, 16
    movzx r8d, byte [rsi + 1]
    shl r8d, 8
    or eax, r8d
    movzx r8d, byte [rsi + 2]
    or eax, r8d
    or eax, 0xFF000000
    mov [rbx + rdx * 4], eax
    add rsi, 3
    inc edx
    jmp .l
.d:
    mov [g_p], rsi
.r:
    pop rbx
    ret

; g_skip_blocks: salta i sotto-blocchi fino a quello vuoto
g_skip_blocks:
.l:
    call g_byte
    jc .r
    test eax, eax
    jz .r
    add [g_p], rax
    jmp .l
.r:
    ret

gif_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72
    mov [g_p], rdi
    lea rax, [rdi + rsi]
    mov [g_end], rax
    cmp rsi, 13
    jb .fail
    cmp dword [rdi], 0x38464947     ; "GIF8"
    jne .fail
    movzx eax, word [rdi + 6]
    mov [g_w], eax
    movzx ecx, word [rdi + 8]
    mov [g_h], ecx
    test eax, eax
    jz .fail
    test ecx, ecx
    jz .fail
    imul eax, ecx
    cmp eax, MAXPIX / 4
    ja .fail
    movzx ebx, byte [rdi + 10]      ; bandiere della schermata
    add qword [g_p], 13
    mov dword [g_bg], 0
    test bl, 0x80
    jz .nogct
    mov ecx, ebx
    and ecx, 7
    mov eax, 2
    shl eax, cl
    mov ecx, eax
    lea rdi, [g_gct]
    call g_pal
.nogct:
    ; memoria: fotogrammi (fino a GF_MAX, ma non oltre MAXPIX in tutto), tela, copia, indici
    mov eax, [g_w]
    imul eax, [g_h]
    mov [rsp], rax                  ; pixel per fotogramma
    mov rdi, rax
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov [g_canvas], rax
    mov rdi, [rsp]
    shl rdi, 2
    call img_alloc
    mov [g_prev], rax
    mov rdi, [rsp]
    call img_alloc
    mov [g_idx], rax
    mov rax, [rsp]                  ; quanti fotogrammi ci stanno
    xor edx, edx
    mov ecx, eax
    mov eax, MAXPIX
    div ecx
    cmp eax, GF_MAX
    jbe .fm
    mov eax, GF_MAX
.fm:
    mov [rsp + 8], eax              ; fotogrammi al massimo
    imul rdi, rax, 4
    imul rdi, [rsp]
    call img_alloc                  ; (pagine pigre: si usa solo cio' che serve)
    test rax, rax
    jz .fail
    mov [g_out], rax
    mov [rsp + 16], rdi
    mov dword [g_nf], 0
    mov dword [g_trans], -1
    mov dword [g_delay], 0
    mov dword [g_disp], 0
.blk:
    call g_byte
    jc .done
    cmp eax, 0x3B                   ; fine
    je .done
    cmp eax, 0x21
    je .ext
    cmp eax, 0x2C
    je .img
    jmp .done
.ext:
    call g_byte
    jc .done
    cmp eax, 0xF9                   ; controllo grafico
    jne .eskip
    call g_byte                     ; 4
    jc .done
    mov rsi, [g_p]
    lea rax, [rsi + 4]
    cmp rax, [g_end]
    ja .done
    movzx eax, byte [rsi]
    mov ecx, eax
    shr ecx, 2
    and ecx, 7
    mov [g_disp], ecx
    mov dword [g_trans], -1
    test al, 1
    jz .nt
    movzx ecx, byte [rsi + 3]
    mov [g_trans], ecx
.nt:
    movzx eax, word [rsi + 1]
    imul eax, eax, 10
    mov [g_delay], eax
    add qword [g_p], 4
.eskip:
    call g_skip_blocks
    jmp .blk
.img:
    mov rsi, [g_p]
    lea rax, [rsi + 9]
    cmp rax, [g_end]
    ja .done
    movzx r12d, word [rsi]          ; x
    movzx r13d, word [rsi + 2]      ; y
    movzx r14d, word [rsi + 4]      ; larghezza
    movzx r15d, word [rsi + 6]      ; altezza
    movzx ebx, byte [rsi + 8]
    add qword [g_p], 9
    lea rbp, [g_gct]
    test bl, 0x80
    jz .nolct
    mov ecx, ebx
    and ecx, 7
    mov eax, 2
    shl eax, cl
    mov ecx, eax
    lea rdi, [g_lct]
    call g_pal
    lea rbp, [g_lct]
.nolct:
    mov [rsp + 24], ebx             ; interlacciata = bit 6
    mov eax, r14d
    imul eax, r15d
    mov [rsp + 32], eax             ; indici attesi
    cmp eax, [rsp]
    ja .done                        ; piu' grande della schermata: guasta
    call g_byte                     ; dimensione minima del codice
    jc .done
    cmp eax, 1
    jb .done
    cmp eax, 11
    ja .done
    mov edi, eax
    mov rsi, [g_idx]
    mov edx, [rsp + 32]
    call lzw
    ; smaltimento 3: si salva la tela prima di disegnare
    cmp dword [g_disp], 3
    jne .nos
    mov rdi, [g_prev]
    mov rsi, [g_canvas]
    mov rcx, [rsp]
    rep movsd
.nos:
    ; disegno degli indici sulla tela
    xor ecx, ecx                    ; riga del fotogramma
.row:
    cmp ecx, r15d
    jae .drawn
    mov eax, ecx                    ; riga sorgente (interlacciata: 4 passate)
    test dword [rsp + 24], 0x40
    jz .ri
    call inter_row
.ri:
    lea edx, [r13 + rcx]            ; y sulla tela
    cmp edx, [g_h]
    jae .rn
    imul eax, r14d
    mov rsi, [g_idx]
    add rsi, rax
    imul edx, [g_w]
    mov rdi, [g_canvas]
    lea rdi, [rdi + rdx * 4]
    xor r8d, r8d
.px:
    cmp r8d, r14d
    jae .rn
    lea eax, [r12 + r8]
    cmp eax, [g_w]
    jae .rn
    movzx r9d, byte [rsi + r8]
    cmp r9d, [g_trans]
    je .pn
    mov r9d, [rbp + r9 * 4]
    mov [rdi + rax * 4], r9d
.pn:
    inc r8d
    jmp .px
.rn:
    inc ecx
    jmp .row
.drawn:
    ; il fotogramma composto va nell'uscita
    mov eax, [g_nf]
    cmp eax, [rsp + 8]
    jae .afterout
    mov rdi, rax
    imul rdi, [rsp]
    shl rdi, 2
    add rdi, [g_out]
    mov rsi, [g_canvas]
    mov rcx, [rsp]
    rep movsd
    mov eax, [g_nf]
    cmp eax, GF_MAX
    jae .nd
    mov ecx, [g_delay]
    cmp ecx, 20                     ; come i browser: meno di 20 ms vale 100
    jge .dl
    mov ecx, 100
.dl:
    mov [g_delays + rax * 4], ecx
.nd:
    inc dword [g_nf]
.afterout:
    ; smaltimento per il prossimo
    mov eax, [g_disp]
    cmp eax, 2
    je .d2
    cmp eax, 3
    jne .dd
    mov rdi, [g_canvas]
    mov rsi, [g_prev]
    mov rcx, [rsp]
    rep movsd
    jmp .dd
.d2:                                ; il riquadro torna trasparente
    xor ecx, ecx
.d2r:
    cmp ecx, r15d
    jae .dd
    lea edx, [r13 + rcx]
    cmp edx, [g_h]
    jae .dd
    imul edx, [g_w]
    mov rdi, [g_canvas]
    lea rdi, [rdi + rdx * 4]
    xor r8d, r8d
.d2p:
    cmp r8d, r14d
    jae .d2n
    lea eax, [r12 + r8]
    cmp eax, [g_w]
    jae .d2n
    mov dword [rdi + rax * 4], 0
    inc r8d
    jmp .d2p
.d2n:
    inc ecx
    jmp .d2r
.dd:
    mov dword [g_trans], -1
    mov dword [g_delay], 0
    mov dword [g_disp], 0
    jmp .blk
.done:
    cmp dword [g_nf], 0
    je .fail
    mov rdi, [g_canvas]             ; tele di lavoro non piu' utili
    mov rsi, [rsp]
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    SYS 11
    mov rdi, [g_prev]
    mov rsi, [rsp]
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    SYS 11
    mov rdi, [g_idx]
    mov rsi, [rsp]
    add rsi, 4095
    and rsi, -4096
    SYS 11
    cmp dword [g_nf], 1             ; animata: la si ricorda
    ja .anim
    mov rdi, [rsp]                  ; ferma: via lo spazio degli altri fotogrammi
    shl rdi, 2
    add rdi, 4095
    and rdi, -4096
    mov rsi, [rsp + 16]
    add rsi, 4095
    and rsi, -4096
    sub rsi, rdi
    jbe .ret
    add rdi, [g_out]
    SYS 11
    jmp .ret
.anim:
    mov ecx, [an_cnt]
    cmp ecx, AN_MAX
    jb .an
    xor ecx, ecx                    ; piena: si ricomincia (le pagine nuove svuotano la cache)
    mov dword [an_cnt], 0
.an:
    mov rax, [g_out]
    mov [an_pix + rcx * 8], rax
    mov eax, [g_nf]
    cmp eax, [rsp + 8]
    jbe .an1
    mov eax, [rsp + 8]
.an1:
    mov [an_n + rcx * 4], eax
    mov edx, [rsp]
    shl edx, 2
    mov [an_fsz + rcx * 4], edx
    mov rdx, [rsp + 16]
    mov [an_map + rcx * 8], rdx
    push rcx
    lea rdi, [rax * 4]
    call img_alloc
    pop rcx
    mov [an_del + rcx * 8], rax
    test rax, rax
    jz .ret
    push rcx
    mov rdi, rax
    lea rsi, [g_delays]
    mov ecx, [an_n + rcx * 4]
    rep movsd
    pop rcx
    inc dword [an_cnt]
.ret:
    mov rax, [g_out]
    mov edx, [g_w]
    mov ecx, [g_h]
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; inter_row: eax = riga mostrata (r15d = altezza) -> eax = riga nei dati interlacciati
; passate: 0,8,16.. | 4,12.. | 2,6,10.. | 1,3,5..
inter_row:
    push rcx
    push rdx
    mov ecx, eax
    xor edx, edx                    ; righe delle passate prima
    test ecx, 7
    jnz .p2
    shr ecx, 3
    mov eax, ecx
    jmp .r
.p2:
    lea eax, [r15 + 7]
    shr eax, 3
    add edx, eax                    ; righe della passata 1
    mov eax, ecx
    and eax, 7
    cmp eax, 4
    jne .p3
    mov eax, ecx
    shr eax, 3
    add eax, edx
    jmp .r
.p3:
    lea eax, [r15 + 3]
    shr eax, 3
    add edx, eax
    test ecx, 1
    jnz .p4
    mov eax, ecx
    shr eax, 2
    add eax, edx
    jmp .r
.p4:
    lea eax, [r15 + 1]
    shr eax, 2
    add edx, eax
    mov eax, ecx
    shr eax, 1
    add eax, edx
.r:
    pop rdx
    pop rcx
    ret

; lzw: edi = dimensione minima del codice, rsi = uscita, edx = indici attesi
; (legge i sotto-blocchi da g_p fino al blocco vuoto; i pixel mancanti restano 0)
lzw:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov [rsp], rsi                  ; uscita
    mov [rsp + 8], edx              ; quanti
    mov dword [rsp + 12], 0         ; scritti
    mov r12d, edi                   ; min
    mov ecx, r12d
    mov eax, 1
    shl eax, cl
    mov [rsp + 16], eax             ; clear
    inc eax
    mov [rsp + 20], eax             ; end
    xor r13d, r13d                  ; riserva di bit
    xor r14d, r14d                  ; bit nella riserva
    xor ebx, ebx                    ; byte rimasti nel sotto-blocco
    mov dword [rsp + 24], -1        ; codice precedente
    call .reset
.code:
    ; servono rbp bit (dimensione attuale del codice)
.fill:
    cmp r14d, ebp
    jae .have
    test ebx, ebx
    jnz .byte
    call g_byte
    jc .end
    mov ebx, eax
    test ebx, ebx
    jz .endb
    jmp .fill
.byte:
    call g_byte
    jc .end
    dec ebx
    mov ecx, r14d
    shl eax, cl
    or r13d, eax
    add r14d, 8
    jmp .fill
.have:
    mov eax, 1
    mov ecx, ebp
    shl eax, cl
    dec eax
    and eax, r13d                   ; codice
    shr r13d, cl
    sub r14d, ebp
    cmp eax, [rsp + 16]
    je .clr
    cmp eax, [rsp + 20]
    je .end
    mov ecx, [rsp + 24]
    cmp ecx, -1
    je .firstc
    ; codice nella tabella o quello nuovo (KwKwK)
    mov r15d, eax                   ; codice letto
    cmp eax, [rsp + 28]             ; prossimo libero
    jb .known
    ja .end                         ; guasto
    ; nuovo = prev + first(prev)
    mov eax, ecx
    call .emit
    movzx eax, byte [lz_first + rcx]
    call .put
    jmp .add
.known:
    call .emit
.add:
    mov eax, [rsp + 28]
    cmp eax, 4096
    jae .noadd
    mov ecx, [rsp + 24]
    mov [lz_pre + rax * 2], cx
    movzx edx, byte [lz_first + rcx]
    mov [lz_first + rax], dl
    cmp r15d, eax               ; codice nuovo (KwKwK): finisce col primo del precedente
    je .sf
    movzx edx, byte [lz_first + r15]
.sf:
    mov [lz_suf + rax], dl
    inc eax
    mov [rsp + 28], eax
    mov ecx, ebp
    mov edx, 1
    shl edx, cl
    cmp eax, edx
    jb .noadd
    cmp ebp, 12
    jae .noadd
    inc ebp
.noadd:
    mov [rsp + 24], r15d
    jmp .code
.firstc:
    cmp eax, [rsp + 16]
    jae .end
    mov [rsp + 24], eax
    call .put
    jmp .code
.clr:
    call .reset
    mov dword [rsp + 24], -1
    jmp .code
.endb:
    jmp .done
.end:                               ; salta il resto dei sotto-blocchi
    test ebx, ebx
    jz .skip
    add [g_p], rbx
.skip:
    call g_skip_blocks
.done:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .reset: tabella iniziale
.reset:
    lea ebp, [r12 + 1]              ; dimensione del codice
    mov eax, [rsp + 8 + 20]         ; end (lo stack ha l'indirizzo di ritorno)
    inc eax
    mov [rsp + 8 + 28], eax         ; prossimo libero
    xor ecx, ecx
.rl:
    cmp ecx, [rsp + 8 + 16]
    jae .rd
    mov [lz_suf + rcx], cl
    mov [lz_first + rcx], cl
    mov word [lz_pre + rcx * 2], -1
    inc ecx
    jmp .rl
.rd:
    ret
; .emit: eax = codice -> la sua stringa nell'uscita
.emit:
    push rbx
    push rcx
    xor ebx, ebx
.e1:
    cmp ebx, 4096
    jae .e2
    mov cl, [lz_suf + rax]
    mov [lz_stack + rbx], cl
    inc ebx
    movsx eax, word [lz_pre + rax * 2]
    cmp eax, 0
    jge .e1
.e2:
    test ebx, ebx
    jz .e3
    dec ebx
    movzx eax, byte [lz_stack + rbx]
    call .put2
    jmp .e2
.e3:
    pop rcx
    pop rbx
    ret
; .put: al = indice -> uscita (dentro .emit lo stack e' piu' profondo: .put2)
.put:
    mov ecx, [rsp + 8 + 12]
    cmp ecx, [rsp + 8 + 8]
    jae .pr
    mov rdx, [rsp + 8]
    mov [rdx + rcx], al
    inc dword [rsp + 8 + 12]
.pr:
    ret
.put2:                              ; chiamata da .emit: 3 qword in piu' sullo stack (rbx, rcx, ritorno)
    mov ecx, [rsp + 32 + 12]
    cmp ecx, [rsp + 32 + 8]
    jae .pr2
    mov rdx, [rsp + 32]
    mov [rdx + rcx], al
    inc dword [rsp + 32 + 12]
.pr2:
    ret

; ---------------------------------------------------------------------------
;  BMP e ICO
; ---------------------------------------------------------------------------
; bmp_dib: rdi = intestazione DIB, rsi = fine dei dati, edx = 1 se e' dentro un ICO (altezza doppia,
; maschera AND), r8 = pixel (0 = dopo la tavolozza) -> rax = pixel ARGB, edx, ecx
bmp_dib:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56
    mov rbx, rdi
    mov [rsp], rsi                  ; fine
    mov [rsp + 8], edx              ; icona
    mov [rsp + 16], r8
    mov eax, [rbx]                  ; dimensione dell'intestazione
    cmp eax, 40
    jb .fail
    mov r12d, [rbx + 4]             ; larghezza
    mov r13d, [rbx + 8]             ; altezza (negativa = dall'alto)
    xor ebp, ebp                    ; 1 = dall'alto
    test r13d, r13d
    jns .h
    neg r13d
    mov ebp, 1
.h:
    cmp dword [rsp + 8], 0
    je .h2
    shr r13d, 1
.h2:
    test r12d, r12d
    jle .fail
    test r13d, r13d
    jle .fail
    mov eax, r12d
    imul eax, r13d
    cmp eax, MAXPIX / 4
    ja .fail
    movzx r14d, word [rbx + 14]     ; bit per pixel
    mov eax, [rbx + 16]             ; compressione: 0 o 3 (maschere: si assume BGRA)
    cmp eax, 0
    je .c
    cmp eax, 3
    jne .fail
.c:
    mov eax, [rbx + 32]             ; colori della tavolozza
    cmp r14d, 8
    ja .np
    test eax, eax
    jnz .pc
    mov ecx, r14d
    mov eax, 1
    shl eax, cl
.pc:
    cmp eax, 256
    ja .fail
.np:
    mov [rsp + 24], eax
    mov ecx, [rbx]
    lea r15, [rbx + rcx]            ; tavolozza
    cmp qword [rsp + 16], 0
    jne .pix
    lea rax, [r15 + rax * 4]
    cmp r14d, 8
    jbe .pp
    mov rax, r15
    cmp dword [rbx + 16], 3         ; BITFIELDS in un'intestazione da 40: 3 maschere dopo
    jne .pp
    cmp dword [rbx], 40
    jne .pp
    add rax, 12
.pp:
    mov [rsp + 16], rax
.pix:
    ; righe: (larghezza * bpp + 31) / 32 * 4
    mov eax, r12d
    imul eax, r14d
    add eax, 31
    shr eax, 5
    shl eax, 2
    mov [rsp + 32], eax             ; passo
    imul eax, r13d
    add rax, [rsp + 16]
    cmp rax, [rsp]
    ja .fail
    mov [rsp + 40], rax             ; la maschera AND (icone) comincia qui
    mov edi, r12d
    imul edi, r13d
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov [rsp + 48], rax
    xor ecx, ecx                    ; riga sullo schermo
.row:
    cmp ecx, r13d
    jae .mask
    mov eax, ecx                    ; riga nei dati
    test ebp, ebp
    jnz .td
    mov eax, r13d
    dec eax
    sub eax, ecx
.td:
    imul eax, [rsp + 32]
    mov rsi, [rsp + 16]
    add rsi, rax
    mov eax, ecx
    imul eax, r12d
    mov rdi, [rsp + 48]
    lea rdi, [rdi + rax * 4]
    xor edx, edx
.px:
    cmp edx, r12d
    jae .rn
    cmp r14d, 32
    je .b32
    cmp r14d, 24
    je .b24
    ; tavolozza: 1, 4, 8 bit
    mov eax, edx
    imul eax, r14d                  ; bit
    mov r8d, eax
    shr r8d, 3
    movzx r8d, byte [rsi + r8]
    and eax, 7
    push rcx
    mov ecx, 8
    sub ecx, r14d
    sub ecx, eax                    ; spostamento
    shr r8d, cl
    mov ecx, r14d
    mov eax, 1
    shl eax, cl
    dec eax
    and r8d, eax
    pop rcx
    cmp r8d, [rsp + 24]
    jb .pi
    xor r8d, r8d
.pi:
    mov eax, [r15 + r8 * 4]
    or eax, 0xFF000000
    jmp .st
.b24:
    lea eax, [rdx + rdx * 2]
    movzx r8d, byte [rsi + rax]
    movzx r9d, byte [rsi + rax + 1]
    shl r9d, 8
    or r8d, r9d
    movzx r9d, byte [rsi + rax + 2]
    shl r9d, 16
    or r8d, r9d
    mov eax, r8d
    or eax, 0xFF000000
    jmp .st
.b32:
    mov eax, [rsi + rdx * 4]
.st:
    mov [rdi + rdx * 4], eax
    inc edx
    jmp .px
.rn:
    inc ecx
    jmp .row
.mask:
    ; 32 bit senza alfa (tutto 0): opaco. Icone a meno di 32 bit: maschera AND
    cmp r14d, 32
    jne .and
    mov rdi, [rsp + 48]
    mov ecx, r12d
    imul ecx, r13d
    xor eax, eax
.a0:
    test ecx, ecx
    jz .a1
    dec ecx
    or eax, [rdi + rcx * 4]
    jmp .a0
.a1:
    test eax, 0xFF000000
    jnz .ok
    mov ecx, r12d
    imul ecx, r13d
.a2:
    test ecx, ecx
    jz .ok
    dec ecx
    or dword [rdi + rcx * 4], 0xFF000000
    jmp .a2
.and:
    cmp dword [rsp + 8], 0
    je .ok
    mov eax, r12d                   ; passo della maschera (1 bit)
    add eax, 31
    shr eax, 5
    shl eax, 2
    mov r9d, eax
    imul eax, r13d
    add rax, [rsp + 40]
    cmp rax, [rsp]
    ja .ok
    xor ecx, ecx
.mr:
    cmp ecx, r13d
    jae .ok
    mov eax, r13d
    dec eax
    sub eax, ecx
    imul eax, r9d
    mov rsi, [rsp + 40]
    add rsi, rax
    mov eax, ecx
    imul eax, r12d
    mov rdi, [rsp + 48]
    lea rdi, [rdi + rax * 4]
    xor edx, edx
.mp:
    cmp edx, r12d
    jae .mn
    mov eax, edx
    shr eax, 3
    movzx eax, byte [rsi + rax]
    push rcx
    mov ecx, edx
    and ecx, 7
    shl eax, cl
    pop rcx
    test al, 0x80
    jz .mk
    mov dword [rdi + rdx * 4], 0    ; trasparente
.mk:
    inc edx
    jmp .mp
.mn:
    inc ecx
    jmp .mr
.ok:
    mov rax, [rsp + 48]
    mov edx, r12d
    mov ecx, r13d
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; bmp_decode: rdi = dati ("BM"), rsi = byte
bmp_decode:
    cmp rsi, 54
    jb .no
    lea r9, [rdi + rsi]
    mov r8d, [rdi + 10]             ; inizio dei pixel
    cmp r8, rsi
    jae .no
    add r8, rdi
    mov rsi, r9
    add rdi, 14
    xor edx, edx
    jmp bmp_dib
.no:
    xor eax, eax
    ret

; ico_decode: rdi = dati, rsi = byte -> l'immagine piu' grande (PNG o BMP)
ico_decode:
    push rbx
    push r12
    push r13
    cmp rsi, 6
    jb .no
    mov rbx, rdi
    lea r12, [rdi + rsi]            ; fine
    movzx ecx, word [rdi + 4]       ; quante
    test ecx, ecx
    jz .no
    lea rax, [rcx * 8]
    lea rax, [rax + rcx * 8 + 6]
    cmp rax, rsi
    ja .no
    xor r13, r13                    ; voce migliore
    xor r8d, r8d                    ; sua area
    lea rdx, [rdi + 6]
.l:
    movzx eax, byte [rdx]           ; 0 = 256
    test eax, eax
    jnz .w
    mov eax, 256
.w:
    movzx r9d, byte [rdx + 1]
    test r9d, r9d
    jnz .hh
    mov r9d, 256
.hh:
    imul eax, r9d
    cmp eax, r8d
    jbe .n
    mov r8d, eax
    mov r13, rdx
.n:
    add rdx, 16
    dec ecx
    jnz .l
    test r13, r13
    jz .no
    mov eax, [r13 + 12]             ; posizione
    mov ecx, [r13 + 8]              ; byte
    lea rdi, [rbx + rax]
    lea rsi, [rdi + rcx]
    cmp rsi, r12
    ja .no
    cmp rdi, r12
    jae .no
    mov rsi, rcx
    cmp rsi, 8
    jb .no
    cmp dword [rdi], 0x474E5089
    jne .bmp
    pop r13
    pop r12
    pop rbx
    jmp png_decode
.bmp:
    lea rsi, [rdi + rsi]
    mov edx, 1
    xor r8d, r8d
    pop r13
    pop r12
    pop rbx
    jmp bmp_dib
.no:
    xor eax, eax
    pop r13
    pop r12
    pop rbx
    ret
