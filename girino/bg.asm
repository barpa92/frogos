; =============================================================================
;  Girino - bg.asm: richieste di rete in sottofondo, senza fermare la pagina
;
;  Una scheda (o un iframe) crea all'inizio qualche processo di servizio: ognuno ha il suo
;  TLS e la sua connessione tenuta aperta, e aspetta un byte su una pipe. Richiesta e risposta
;  passano in una zona di memoria condivisa per servente (R_*); chi serve scrive R_STATE = 2 e
;  il ciclo degli eventi se ne accorge (bg_tick, da timers_run). Si creano presto, quando la
;  scheda e' ancora piccola: una fork con centinaia di MB di pagina costerebbe molto.
;  PNG, JPEG e WebP si decodificano nel servente. Senza serventi (--run, --shot) tutto resta sincrono.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern page_reset, palloc, memcpy_, copy_cstr, cstr_len, fetch, cookie_init, cache_init, kc_drop
extern net_msg, final_url, ref_url, req_method, req_headers, req_body, req_blen, resp_status, resp_hdr, resp_hlen
extern img_decode, img_free, img_done, img_stat, pf_put, dom_dirty
extern find_global, js_call_safe, wrap_node, now_ms2, get_attr

global bg_init, bg_reset, bg_tick, bg_delay, bg_on, bg_add, bg_data, bg_len, iw_add

BG_N        equ 6               ; serventi di una scheda (come le connessioni per sito dei browser)
BG_RES      equ 2               ; le immagini ne lasciano liberi almeno tanti
JOBS        equ 1024
IW_MAX      equ 2048
RELAY_MS    equ 400             ; fra un'impaginazione per immagini arrivate e l'altra

; zona condivisa di un servente
R_STATE     equ 0               ; 0 libero, 1 richiesta, 2 risposta pronta
R_KIND      equ 4               ; BK_*
R_RES       equ 8               ; 0 errore, 1 byte, 2 pixel
R_W         equ 12
R_H         equ 16
R_STATUS    equ 20
R_LEN       equ 24              ; byte del corpo (richiesta, poi risposta)
R_HLEN      equ 32
R_HAS       equ 40              ; bit: 1 metodo, 2 intestazioni, 4 corpo
R_URL       equ 64
R_REF       equ R_URL + 2048
R_FINAL     equ R_REF + 2048
R_METH      equ R_FINAL + 2048  ; 64 byte
R_HDR       equ 8192
R_HCAP      equ 65536
R_DATA      equ R_HDR + R_HCAP
R_DCAP      equ 25 << 20
R_SIZE      equ R_DATA + R_DCAP

; un servente
W_MEM       equ 0
W_FD        equ 8
W_PID       equ 12              ; 0 = non c'e' (piu')
W_JOB       equ 16              ; lavoro in corso (0 = nessuno)
W_HOST      equ 24              ; impronta dell'ultimo sito
W_SIZE      equ 32

; un lavoro
J_STATE     equ 0               ; 0 vuoto, 1 in attesa, 2 in corso
J_KIND      equ 4
J_ID        equ 8
J_DEAD      equ 12              ; la pagina se n'e' andata: la risposta si butta
J_URL       equ 16
J_HASH      equ 24              ; immagini: impronta nella cache
J_METH      equ 32
J_HEAD      equ 40
J_BODY      equ 48
J_BLEN      equ 56
J_SIZE      equ 64

section .bss
bg_on:      resd 1              ; serventi vivi
bg_work:    resb BG_N * W_SIZE
bg_jobs:    resb JOBS * J_SIZE
bg_wait:    resd 1              ; lavori in attesa
bg_run:     resd 1              ; in corso
bg_imgs:    resd 1              ; immagini in corso
bg_imgw:    resd 1              ; immagini in attesa
bg_id:      resd 1
bg_fds:     resd 2
bg_byte:    resq 1
bg_data:    resq 1              ; corpo della risposta consegnata ora a __bgDone
bg_len:     resq 1
bg_args:    resq 2
bg_alive:   resq 1              ; ultimo controllo dei serventi
img_new:    resd 1              ; immagini arrivate e non ancora impaginate
img_last:   resq 1
iw_n:       resd 1
iw_tab:     resq IW_MAX         ; <img> che aspettano l'evento load o error

section .rodata
c_bgdone:   db "__bgDone", 0
c_imgev:    db "__imgEv", 0
a_src:      db "src", 0

section .text
; ----------------------------------------------------------------------------
; bg_init: edi = quanti serventi: li crea (da chiamare prima di caricare la pagina)
bg_init:
    push rbx
    push r12
    push r13
    mov r12d, edi
    call cookie_init            ; biscotti e cache in comune con i serventi
    call cache_init
    xor r13d, r13d
    lea rbx, [bg_work]
.l:
    cmp r13d, r12d
    jae .out
    xor edi, edi
    mov esi, R_SIZE
    mov edx, 3
    mov r10d, 0x4021            ; MAP_SHARED | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .out
    mov [rbx + W_MEM], rax
    lea rdi, [bg_fds]
    mov esi, 0x80000            ; O_CLOEXEC: gli iframe non devono ereditarla
    SYS 293
    test eax, eax
    jnz .unmap
    SYS 57                      ; fork
    test eax, eax
    js .close
    jz bg_child
    mov [rbx + W_PID], eax
    mov edi, [bg_fds]
    SYS 3
    mov eax, [bg_fds + 4]
    mov [rbx + W_FD], eax
    inc dword [bg_on]
    add rbx, W_SIZE
    inc r13d
    jmp .l
.close:
    mov edi, [bg_fds]
    SYS 3
    mov edi, [bg_fds + 4]
    SYS 3
.unmap:
    mov rdi, [rbx + W_MEM]
    mov esi, R_SIZE
    SYS 11
    mov qword [rbx + W_MEM], 0
.out:
    pop r13
    pop r12
    pop rbx
    ret

; --- nel servente: rbx = il suo posto in bg_work
bg_child:
    mov rbp, [rbx + W_MEM]
    mov r12d, [bg_fds]
    mov dword [bg_on], 0
    mov r13d, 3                 ; via i descrittori della scheda (il padre deve accorgersi se muore)
.c:
    cmp r13d, r12d
    je .cn
    mov edi, r13d
    SYS 3
.cn:
    inc r13d
    cmp r13d, 256
    jb .c
.loop:
    mov edi, r12d
    lea rsi, [bg_byte]
    mov edx, 1
    SYS 0
    cmp rax, -4                 ; EINTR
    je .loop
    test rax, rax
    jle .exit                   ; la scheda non c'e' piu'
    cmp dword [rbp + R_STATE], 1
    jne .loop
    lea rdi, [ref_url]
    lea rsi, [rbp + R_REF]
    call copy_cstr
    xor eax, eax
    mov [req_method], rax
    mov [req_headers], rax
    mov [req_body], rax
    mov [req_blen], rax
    mov ecx, [rbp + R_HAS]
    test ecx, 1
    jz .nm
    lea rax, [rbp + R_METH]
    mov [req_method], rax
.nm:
    test ecx, 2
    jz .nh
    lea rax, [rbp + R_HDR]
    mov [req_headers], rax
.nh:
    test ecx, 4
    jz .nb
    lea rax, [rbp + R_DATA]
    mov [req_body], rax
    mov rax, [rbp + R_LEN]
    mov [req_blen], rax
.nb:
    mov dword [resp_status], 0
    mov qword [resp_hdr], 0
    mov qword [resp_hlen], 0
    lea rdi, [rbp + R_URL]
    call fetch
    mov r13, rax                ; corpo
    mov r14, rdx
    mov dword [rbp + R_RES], 0
    mov qword [rbp + R_LEN], 0
    mov qword [rbp + R_HLEN], 0
    test r13, r13
    jz .done
    mov eax, [resp_status]
    mov [rbp + R_STATUS], eax
    lea rdi, [rbp + R_FINAL]
    mov byte [rdi], 0
    mov rsi, [final_url]
    test rsi, rsi
    jz .nf
    call copy_cstr
.nf:
    mov rsi, [resp_hdr]
    test rsi, rsi
    jz .body
    mov rdx, [resp_hlen]
    cmp rdx, R_HCAP
    ja .body
    mov [rbp + R_HLEN], rdx
    lea rdi, [rbp + R_HDR]
    call memcpy_
.body:
    cmp dword [rbp + R_KIND], BK_IMG
    jne .raw
    cmp r14, 12                 ; GIF (animate), SVG e il resto: li decodifica la scheda
    jb .raw
    cmp dword [r13], 0x474E5089
    je .dec
    cmp word [r13], 0xD8FF
    je .dec
    cmp dword [r13], 'RIFF'
    jne .raw
.dec:
    mov rdi, r13
    mov rsi, r14
    call img_decode
    test rax, rax
    jz .done
    mov r13, rax
    mov [rbp + R_W], edx
    mov [rbp + R_H], ecx
    imul rdx, rcx
    mov r14, rdx                ; pixel
    shl rdx, 2
    cmp rdx, R_DCAP
    ja .done                    ; enorme: non si mostra
    mov [rbp + R_LEN], rdx
    lea rdi, [rbp + R_DATA]
    mov rsi, r13
    call memcpy_
    mov rdi, r13
    mov rsi, r14
    call img_free
    mov dword [rbp + R_RES], 2
    jmp .done
.raw:
    cmp r14, R_DCAP
    ja .done
    mov [rbp + R_LEN], r14
    lea rdi, [rbp + R_DATA]
    mov rsi, r13
    mov rdx, r14
    call memcpy_
    mov dword [rbp + R_RES], 1
.done:
    call page_reset
    mov dword [rbp + R_STATE], 2
    jmp .loop
.exit:
    xor edi, edi
    SYS 231

; ----------------------------------------------------------------------------
; bg_add: edi = BK_*, rsi = indirizzo (stringa C), rdx = impronta (immagini); per BK_FETCH anche
; req_method, req_headers, req_body, req_blen (nell'arena della pagina) -> eax = numero, -1 = non si puo'
bg_add:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13, rsi
    mov r14, rdx
    cmp dword [bg_on], 0
    je .no
    mov eax, [r13]              ; solo http e https
    or eax, 0x20202020
    cmp eax, 'http'
    jne .no
    mov rdi, r13
    call cstr_len
    cmp rax, 2047
    ja .no
    cmp r12d, BK_FETCH
    jne .slot
    mov rdi, [req_method]
    test rdi, rdi
    jz .c1
    call cstr_len
    cmp rax, 63
    ja .no
.c1:
    mov rdi, [req_headers]
    test rdi, rdi
    jz .c2
    call cstr_len
    cmp rax, R_HCAP - 1
    ja .no
.c2:
    cmp qword [req_blen], R_DCAP
    ja .no
.slot:
    lea rbx, [bg_jobs]
    mov ecx, JOBS
.f:
    cmp dword [rbx + J_STATE], 0
    je .got
    add rbx, J_SIZE
    dec ecx
    jnz .f
.no:
    mov eax, -1
    jmp .out
.got:
    mov [rbx + J_KIND], r12d
    mov [rbx + J_HASH], r14
    mov dword [rbx + J_DEAD], 0
    mov rdi, r13
    call cstr_len
    lea rdi, [rax + 1]
    call palloc
    mov [rbx + J_URL], rax
    mov rdi, rax
    mov rsi, r13
    call copy_cstr
    xor eax, eax
    mov [rbx + J_METH], rax
    mov [rbx + J_HEAD], rax
    mov [rbx + J_BODY], rax
    mov [rbx + J_BLEN], rax
    cmp r12d, BK_FETCH
    jne .set
    mov rax, [req_method]
    mov [rbx + J_METH], rax
    mov rax, [req_headers]
    mov [rbx + J_HEAD], rax
    mov rax, [req_body]
    mov [rbx + J_BODY], rax
    mov rax, [req_blen]
    mov [rbx + J_BLEN], rax
.set:
    mov eax, [bg_id]
    inc eax
    and eax, 0x3FFFFFFF
    mov [bg_id], eax
    mov [rbx + J_ID], eax
    mov dword [rbx + J_STATE], 1
    inc dword [bg_wait]
    cmp r12d, BK_IMG
    jne .p
    inc dword [bg_imgw]
.p:
    push rax
    call bg_pump
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; host_hash: rdi = indirizzo -> rax = impronta di protocollo, nome e porta
host_hash:
    mov rax, 0xcbf29ce484222325
    mov rcx, 0x100000001b3
    xor esi, esi                ; barre viste
.l:
    movzx edx, byte [rdi]
    test edx, edx
    jz .r
    cmp edx, '/'
    jne .x
    inc esi
    cmp esi, 3
    je .r
.x:
    xor rax, rdx
    imul rax, rcx
    inc rdi
    jmp .l
.r:
    ret

; bg_pump: i lavori in attesa ai serventi liberi; le immagini dopo tutto il resto
bg_pump:
    push rbx
    push rbp
    push r12
    push r13
    push r14
.again:
    cmp dword [bg_wait], 0
    je .out
    mov eax, [bg_run]
    cmp eax, [bg_on]
    jae .out
    xor r12d, r12d              ; il piu' vecchio; r13 = la piu' vecchia fra le immagini
    xor r13d, r13d
    lea rbx, [bg_jobs]
    mov ecx, JOBS
.s:
    cmp dword [rbx + J_STATE], 1
    jne .sn
    mov eax, [rbx + J_ID]
    cmp dword [rbx + J_KIND], BK_IMG
    je .si
    test r12, r12
    jz .s1
    cmp eax, [r12 + J_ID]
    jae .sn
.s1:
    mov r12, rbx
    jmp .sn
.si:
    test r13, r13
    jz .s2
    cmp eax, [r13 + J_ID]
    jae .sn
.s2:
    mov r13, rbx
.sn:
    add rbx, J_SIZE
    dec ecx
    jnz .s
    test r12, r12
    jnz .have
    mov r12, r13
    test r12, r12
    jz .out
    mov eax, [bg_on]
    sub eax, BG_RES
    jg .lim
    mov eax, 1
.lim:
    cmp [bg_imgs], eax
    jge .out
.have:
    mov rdi, [r12 + J_URL]
    call host_hash
    mov r14, rax
    xor r13d, r13d              ; un servente libero, meglio se collegato allo stesso sito
    lea rbx, [bg_work]
    mov ecx, BG_N
.w:
    cmp dword [rbx + W_PID], 0
    je .wn
    cmp qword [rbx + W_JOB], 0
    jne .wn
    cmp [rbx + W_HOST], r14
    je .wgot
    test r13, r13               ; altrimenti uno mai usato, o il primo
    jz .wt
    cmp qword [r13 + W_HOST], 0
    je .wn
    cmp qword [rbx + W_HOST], 0
    jne .wn
.wt:
    mov r13, rbx
.wn:
    add rbx, W_SIZE
    dec ecx
    jnz .w
    mov rbx, r13
    test rbx, rbx
    jz .out
.wgot:
    mov [rbx + W_HOST], r14
    mov [rbx + W_JOB], r12
    mov rbp, [rbx + W_MEM]
    mov eax, [r12 + J_KIND]
    mov [rbp + R_KIND], eax
    lea rdi, [rbp + R_URL]
    mov rsi, [r12 + J_URL]
    call copy_cstr
    lea rdi, [rbp + R_REF]
    lea rsi, [ref_url]
    call copy_cstr
    mov dword [rbp + R_HAS], 0
    mov rsi, [r12 + J_METH]
    test rsi, rsi
    jz .nm
    or dword [rbp + R_HAS], 1
    lea rdi, [rbp + R_METH]
    call copy_cstr
.nm:
    mov rsi, [r12 + J_HEAD]
    test rsi, rsi
    jz .nh
    or dword [rbp + R_HAS], 2
    lea rdi, [rbp + R_HDR]
    call copy_cstr
.nh:
    mov rsi, [r12 + J_BODY]
    test rsi, rsi
    jz .nb
    or dword [rbp + R_HAS], 4
    mov rdx, [r12 + J_BLEN]
    mov [rbp + R_LEN], rdx
    lea rdi, [rbp + R_DATA]
    call memcpy_
.nb:
    mov dword [r12 + J_STATE], 2
    dec dword [bg_wait]
    inc dword [bg_run]
    cmp dword [r12 + J_KIND], BK_IMG
    jne .go
    dec dword [bg_imgw]
    inc dword [bg_imgs]
.go:
    mov dword [rbp + R_STATE], 1
    mov edi, [rbx + W_FD]
    lea rsi, [bg_byte]
    mov edx, 1
    SYS 1
    jmp .again
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; bg_reset: pagina nuova: i lavori in attesa si tolgono, quelli in corso finiscono per nessuno
bg_reset:
    lea rax, [bg_jobs]
    mov ecx, JOBS
.l:
    mov dword [rax + J_DEAD], 1
    cmp dword [rax + J_STATE], 1
    jne .n
    mov dword [rax + J_STATE], 0
.n:
    add rax, J_SIZE
    dec ecx
    jnz .l
    mov dword [bg_wait], 0
    mov dword [bg_imgw], 0
    mov dword [img_new], 0
    mov dword [iw_n], 0
    ret

; bg_delay: eax = ms di attesa (-1 = senza fine) -> eax, al massimo 8 con risposte in arrivo
bg_delay:
    cmp dword [bg_run], 0
    jne .s
    cmp dword [img_new], 0
    jne .s
    cmp dword [iw_n], 0
    je .r
.s:
    cmp eax, 8
    jbe .r                      ; senza segno: -1 e' il massimo
    mov eax, 8
.r:
    ret

; ----------------------------------------------------------------------------
; bg_tick: consegna le risposte arrivate, gli eventi delle immagini, e fa partire altri lavori.
; -> eax = 1 se ha chiamato JavaScript
bg_tick:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    xor r14d, r14d
    cmp dword [bg_run], 0
    je .imgs
    call bg_check
    lea rbx, [bg_work]
    mov r13d, BG_N
.l:
    mov r12, [rbx + W_JOB]
    test r12, r12
    jz .n
    mov rbp, [rbx + W_MEM]
    cmp dword [rbp + R_STATE], 2
    jne .n
    call bg_done
.n:
    add rbx, W_SIZE
    dec r13d
    jnz .l
    call bg_pump
.imgs:
    call iw_tick
    cmp dword [img_new], 0      ; immagini nuove: si reimpagina, ma non a ogni immagine
    je .out
    mov eax, [bg_imgs]
    or eax, [bg_imgw]
    jz .rel
    call now_ms2
    sub rax, [img_last]
    cmp rax, RELAY_MS
    jl .out
.rel:
    call now_ms2
    mov [img_last], rax
    mov dword [img_new], 0
    mov byte [dom_dirty], 1
.out:
    mov eax, r14d
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; bg_done: rbx = servente, rbp = la sua zona, r12 = lavoro: risposta pronta (R_RES = 0: errore)
bg_done:
    dec dword [bg_run]
    cmp dword [r12 + J_KIND], BK_IMG
    je .img
    cmp dword [r12 + J_DEAD], 0
    jne .free
    mov eax, [rbp + R_RES]
    test eax, eax
    jz .call
    cmp dword [r12 + J_KIND], BK_PRE
    jne .meta
    mov rdi, [r12 + J_URL]      ; script: fetch() lo trovera' gia' scaricato
    lea rsi, [rbp + R_FINAL]
    lea rdx, [rbp + R_DATA]
    mov rcx, [rbp + R_LEN]
    call pf_put
    jmp .call
.meta:                          ; __bgTake e __fetchMeta leggono da qui
    mov eax, [rbp + R_STATUS]
    mov [resp_status], eax
    xor eax, eax
    mov rcx, [rbp + R_HLEN]
    mov [resp_hlen], rcx
    test rcx, rcx
    jz .m1
    lea rax, [rbp + R_HDR]
.m1:
    mov [resp_hdr], rax
    xor eax, eax
    cmp byte [rbp + R_FINAL], 0
    je .m2
    lea rax, [rbp + R_FINAL]
.m2:
    mov [final_url], rax
    lea rax, [rbp + R_DATA]
    mov [bg_data], rax
    mov rax, [rbp + R_LEN]
    mov [bg_len], rax
.call:                          ; posto e servente si liberano dopo: gli script possono chiedere altro
    cvtsi2sd xmm0, dword [r12 + J_ID]
    movq [bg_args], xmm0
    cvtsi2sd xmm0, dword [rbp + R_RES]
    movq [bg_args + 8], xmm0
    lea rdi, [c_bgdone]
    call find_global
    test edx, edx
    jz .clr
    mov rdi, rax
    mov rsi, V_UNDEF
    lea rdx, [bg_args]
    mov ecx, 2
    call js_call_safe
    mov r14d, 1
.clr:
    xor eax, eax
    mov [bg_data], rax
    mov [bg_len], rax
    mov [resp_hdr], rax
    mov [resp_hlen], rax
    mov [final_url], rax
    jmp .free
.img:
    dec dword [bg_imgs]
    cmp dword [r12 + J_DEAD], 0
    jne .free
    mov rdi, [r12 + J_HASH]
    mov esi, [rbp + R_RES]
    lea rdx, [rbp + R_DATA]
    mov rcx, [rbp + R_LEN]
    mov r8d, [rbp + R_W]
    mov r9d, [rbp + R_H]
    call img_done
    mov dword [img_new], 1
.free:
    mov dword [r12 + J_STATE], 0
    mov qword [rbx + W_JOB], 0
    mov dword [rbp + R_STATE], 0
    ret

; bg_check: un servente morto (memoria finita, dati malformati) non deve lasciare la pagina in attesa
bg_check:
    push rbx
    push rbp
    push r12
    push r13
    call now_ms2
    mov rcx, rax
    sub rcx, [bg_alive]
    cmp rcx, 500
    jl .out
    mov [bg_alive], rax
    lea rbx, [bg_work]
    mov r13d, BG_N
.l:
    mov r12, [rbx + W_JOB]
    test r12, r12
    jz .n
    mov rbp, [rbx + W_MEM]
    cmp dword [rbp + R_STATE], 2
    je .n
    mov edi, [rbx + W_PID]
    test edi, edi
    jz .n
    xor esi, esi
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    test eax, eax
    jz .n
    mov dword [rbx + W_PID], 0
    dec dword [bg_on]
    mov edi, [rbx + W_FD]
    SYS 3
    mov dword [rbp + R_RES], 0
    mov dword [rbp + R_STATE], 2    ; errore: lo consegna bg_tick
.n:
    add rbx, W_SIZE
    dec r13d
    jnz .l
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ----------------------------------------------------------------------------
; iw_add: rdi = <img> con un src nuovo: ricevera' load o error. Conserva tutti i registri.
iw_add:
    push rax
    push rcx
    or dword [rdi + N_NFLAGS], NF_IMGW
    mov ecx, [iw_n]
    cmp ecx, IW_MAX
    jae .r
    xor eax, eax
.l:
    cmp eax, ecx
    jae .add
    cmp [iw_tab + rax * 8], rdi
    je .r
    inc eax
    jmp .l
.add:
    mov [iw_tab + rcx * 8], rdi
    inc dword [iw_n]
.r:
    pop rcx
    pop rax
    ret

; iw_tick: gli eventi delle immagini gia' decise (r14d = 1 se chiama JavaScript)
iw_tick:
    push rbx
    push r12
    push r13
    mov r13d, [iw_n]            ; quelle aggiunte dagli ascoltatori aspettano il prossimo giro
    xor r12d, r12d              ; indice
.l:
    test r13d, r13d
    jz .out
    dec r13d
    cmp r12d, [iw_n]
    jae .out
    mov rbx, [iw_tab + r12 * 8]
    mov rdi, rbx
    call img_stat               ; -> eax = -2 senza src, -1 in arrivo, 0 errore, 1 pronta
    cmp eax, -1
    jne .rm
    inc r12d
    jmp .l
.rm:
    mov ecx, [iw_n]             ; si toglie mantenendo l'ordine
    dec ecx
    mov [iw_n], ecx
    mov edx, r12d
.m:
    cmp edx, ecx
    jae .md
    mov r8, [iw_tab + rdx * 8 + 8]
    mov [iw_tab + rdx * 8], r8
    inc edx
    jmp .m
.md:
    test eax, eax
    js .l
    cvtsi2sd xmm0, eax
    movq [bg_args + 8], xmm0
    mov rdi, rbx
    call wrap_node
    mov [bg_args], rax
    lea rdi, [c_imgev]
    call find_global
    test edx, edx
    jz .l
    mov rdi, rax
    mov rsi, V_UNDEF
    lea rdx, [bg_args]
    mov ecx, 2
    call js_call_safe
    mov r14d, 1
    jmp .l
.out:
    pop r13
    pop r12
    pop rbx
    ret
