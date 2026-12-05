; =============================================================================
;  Frog OS - alsa.asm: interfaccia ALSA nativa per la scheda AC97 (audio.asm)
;
;  /dev/snd/controlC0 e /dev/snd/pcmC0D0p come li usa alsa-lib (plugin "hw"),
;  senza configurazione: il driver si chiama "FrogAC97", per cui alsa-lib non
;  trova un cards/*.conf e "default" diventa plug:hw (niente dmix).
;  - la scheda suona direttamente dal buffer circolare di ALSA (dsp_bufs, 1
;    MiB contiguo): un periodo = un descrittore della lista (BDL); i
;    descrittori si riscrivono man mano (period = indice assoluto mod periodi)
;  - formato della scheda: S16_LE, 2 canali, 8000-48000 Hz (VRA); plug
;    converte il resto. Accesso MMAP_INTERLEAVED e RW_INTERLEAVED
;  - mmap: dati (offset 0), stato e controllo (SNDRV_PCM_MMAP_OFFSET_*), cioe'
;    le pagine dove il kernel scrive hw_ptr e lo stato e il programma appl_ptr
;  - niente interrupt: la posizione (CIV, PICB) si legge a ogni tick (10 ms)
;    e a ogni chiamata; li' si riempiono i descrittori e si vede l'underrun
;  - HW_REFINE/HW_PARAMS: gli intervalli e le regole del kernel Linux (aperti,
;    interi, mul/div/muldivk/mulkdiv) ripetute fino al punto fisso
;  - mixer: Master e PCM, volume e interruttore (registri del codec)
; =============================================================================
bits 64
default rel
%include "vfs.inc"
%include "alsa.inc"

extern copy_from_user, copy_to_user, sleep_on, timer_chan, signal_pending, mticks, pmm_refs
extern nabm_port, nam_port, dsp_bufs, dsp_bdl, dsp_vra, audio_present, dsp_hwreset, set_rate
extern mknode_path

global alsa_init, alsa_busy, alsa_tick, alsa_frame, snd_open, pcm_release, pcm_ioctl, pcm_poll
global ctl_ioctl, ctl_poll, mixer_ioctl

KERNEL_VMA  equ 0xFFFFFFFF80000000
EINTR       equ 4
ENXIO       equ 6
EAGAIN      equ 11
EFAULT      equ 14
EINVAL      equ 22
ENOTTY      equ 25
EPIPE       equ 32
EBADFD      equ 77
POLLOUT     equ 4
POLLERR     equ 8
POLLWRNORM  equ 0x100
PO_BDBAR    equ 0x10
PO_CIV      equ 0x14
PO_LVI      equ 0x15
PO_SR       equ 0x16
PO_PICB     equ 0x18
PO_CR       equ 0x1B
NAM_MASTER  equ 0x02
NAM_PCMOUT  equ 0x18
RINGMAX     equ 1048576         ; dsp_bufs
AHEAD       equ 30              ; descrittori pronti davanti a quello che suona

; stati del PCM
S_OPEN      equ 0
S_SETUP     equ 1
S_PREPARED  equ 2
S_RUNNING   equ 3
S_XRUN      equ 4
S_DRAINING  equ 5
S_PAUSED    equ 6

; parametri di hw_params
P_ACCESS    equ 0
P_FORMAT    equ 1
P_SUBFORMAT equ 2
P_SBITS     equ 8
P_FBITS     equ 9
P_CHANNELS  equ 10
P_RATE      equ 11
P_PTIME     equ 12
P_PSIZE     equ 13
P_PBYTES    equ 14
P_PERIODS   equ 15
P_BTIME     equ 16
P_BSIZE     equ 17
P_BBYTES    equ 18
P_TICK      equ 19
; bit degli intervalli (openmin:1, openmax:1, integer:1, empty:1)
IF_OMIN     equ 1
IF_OMAX     equ 2
IF_INT      equ 4
IF_EMPTY    equ 8
%define IV(k) (hp + HWP_INTERVALS + ((k) - 8) * IVAL_SIZE)

; operazioni delle regole
R_MUL       equ 0
R_DIV       equ 1
R_MULDIVK   equ 2
R_MULKDIV   equ 3

section .bss
alignb 4096
st_page:    resb 4096           ; struct snd_pcm_mmap_status (mmap, sola lettura)
ctl_page:   resb 4096           ; struct snd_pcm_mmap_control (mmap, del programma)
alignb 16
hp:         resb HWP_SIZE       ; hw_params in lavorazione
snap:       resb 256            ; intervalli prima di un giro di regole
tv:         resb 16             ; intervallo calcolato da una regola
pbuf:       resb 512            ; strutture del PCM (info, status, sync_ptr, ...)
cbuf:       resb 1280           ; strutture del controllo
alsa_busy:  resd 1              ; il PCM e' aperto (OSS aspetta)
a_rate:     resd 1
a_psize:    resd 1              ; frame per periodo
a_periods:  resd 1
a_pbytes:   resd 1
a_civ:      resd 1              ; ultimo CIV letto
alignb 8
a_bsize:    resq 1              ; frame del buffer
a_hw:       resq 1              ; frame suonati dalla PREPARE (mai indietro)
a_dabs:     resq 1              ; indice assoluto del descrittore che suona
a_filled:   resq 1              ; indice assoluto dell'ultimo descrittore scritto
a_start:    resq 1              ; start_threshold
a_stop:     resq 1              ; stop_threshold
a_boundary: resq 1
a_trig:     resq 1              ; millisecondi della partenza
a_zend:     resq 1              ; DRAIN: silenzio scritto fin qui (frame assoluto)

section .data
align 8
; vincoli della scheda: parametro, min, max, bit
hwc:        dd P_SBITS, 16, 16, IF_INT
            dd P_FBITS, 32, 32, IF_INT
            dd P_CHANNELS, 2, 2, IF_INT
hwc_rate:   dd P_RATE, 8000, 48000, IF_INT
            dd P_PSIZE, 64, 16384, IF_INT
            dd P_PBYTES, 256, 65536, IF_INT
            dd P_PERIODS, 2, 1024, IF_INT
            dd P_BSIZE, 128, 262144, IF_INT
            dd P_BBYTES, 512, RINGMAX, IF_INT
            dd -1

section .rodata
align 8
; regole di Linux (pcm_native.c): destinazione, operazione, a, b, k
rules:      dd P_SBITS, R_DIV, P_FBITS, P_CHANNELS, 0
            dd P_FBITS, R_MUL, P_SBITS, P_CHANNELS, 0
            dd P_FBITS, R_MULKDIV, P_PBYTES, P_PSIZE, 8
            dd P_FBITS, R_MULKDIV, P_BBYTES, P_BSIZE, 8
            dd P_CHANNELS, R_DIV, P_FBITS, P_SBITS, 0
            dd P_RATE, R_MULKDIV, P_PSIZE, P_PTIME, 1000000
            dd P_RATE, R_MULKDIV, P_BSIZE, P_BTIME, 1000000
            dd P_PERIODS, R_DIV, P_BSIZE, P_PSIZE, 0
            dd P_PSIZE, R_DIV, P_BSIZE, P_PERIODS, 0
            dd P_PSIZE, R_MULKDIV, P_PBYTES, P_FBITS, 8
            dd P_PSIZE, R_MULDIVK, P_PTIME, P_RATE, 1000000
            dd P_BSIZE, R_MUL, P_PSIZE, P_PERIODS, 0
            dd P_BSIZE, R_MULKDIV, P_BBYTES, P_FBITS, 8
            dd P_BSIZE, R_MULDIVK, P_BTIME, P_RATE, 1000000
            dd P_PBYTES, R_MULDIVK, P_PSIZE, P_FBITS, 8
            dd P_PTIME, R_MULKDIV, P_PSIZE, P_RATE, 1000000
            dd P_BBYTES, R_MULDIVK, P_BSIZE, P_FBITS, 8
            dd P_BTIME, R_MULKDIV, P_BSIZE, P_RATE, 1000000
            dd -1
; ordine della scelta finale (Linux): parametro, 0 = il primo, 1 = l'ultimo
choose:     dd P_CHANNELS, 0, P_RATE, 0, P_PTIME, 0, P_PSIZE, 0, P_PBYTES, 0
            dd P_BTIME, 1, P_BSIZE, 1, P_BBYTES, 1, P_TICK, 0, -1

t_name:     db "Frog AC97", 0
t_subname:  db "subdevice #0", 0
t_cid:      db "AC97", 0
t_driver:   db "FrogAC97", 0
t_long:     db "Frog AC97 (Intel 82801AA ICH)", 0
; mixer: nome (44 byte), registro, 0 = volume / 1 = interruttore
align 8
mixer:      db "Master Playback Volume"
            times 44 - 22 db 0
            dd NAM_MASTER, 0
            db "Master Playback Switch"
            times 44 - 22 db 0
            dd NAM_MASTER, 1
            db "PCM Playback Volume"
            times 44 - 19 db 0
            dd NAM_PCMOUT, 0
            db "PCM Playback Switch"
            times 44 - 19 db 0
            dd NAM_PCMOUT, 1
MIXN        equ 4
MIXSZ       equ 52

; /proc/asound
p_dir:      db "proc/asound", 0
p_version:  db "proc/asound/version", 0
p_cards:    db "proc/asound/cards", 0
p_devices:  db "proc/asound/devices", 0
p_pcm:      db "proc/asound/pcm", 0
p_id:       db "proc/asound/card0/id", 0
p_pinfo:    db "proc/asound/card0/pcm0p/info", 0
d_snd:      db "dev/snd", 0
d_ctl:      db "dev/snd/controlC0", 0
d_pcm:      db "dev/snd/pcmC0D0p", 0
d_mixer:    db "dev/mixer", 0
t_oss:      db "AC97", 0
c_version:  db "Advanced Linux Sound Architecture Driver Version k6.1.0-frog.", 10
c_version_e:
c_cards:    db " 0 [AC97           ]: FrogAC97 - Frog AC97", 10
            db "                      Frog AC97 (Intel 82801AA ICH)", 10
c_cards_e:
c_devices:  db "  0: [ 0]   : control", 10
            db " 16: [ 0- 0]: digital audio playback", 10
c_devices_e:
c_pcm:      db "00-00: Frog AC97 : Frog AC97 : playback 1", 10
c_pcm_e:
c_id:       db "AC97", 10
c_id_e:
c_pinfo:    db "card: 0", 10, "device: 0", 10, "subdevice: 0", 10, "stream: PLAYBACK", 10
            db "id: Frog AC97", 10, "name: Frog AC97", 10, "subname: subdevice #0", 10
            db "class: 0", 10, "subclass: 0", 10, "subdevices_count: 1", 10
            db "subdevices_avail: 1", 10
c_pinfo_e:

section .text
; ----------------------------------------------------------------------------
; alsa_init: dopo audio_init, se la scheda c'e': nodi in /dev/snd, /proc/asound,
; e le pagine che si mappano non tornano mai all'allocatore (un proprietario in piu')
alsa_init:
    cmp byte [audio_present], 0
    je .r
    push rbx
    lea rbx, [dsp_bufs]
    mov rcx, KERNEL_VMA
    sub rbx, rcx
    shr rbx, 12
    mov r8, [pmm_refs]
    xor ecx, ecx
.refs:
    inc word [r8 + rbx * 2]
    inc rbx
    inc ecx
    cmp ecx, RINGMAX / 4096
    jb .refs
    lea rbx, [st_page]
    mov rcx, KERNEL_VMA
    sub rbx, rcx
    shr rbx, 12
    inc word [r8 + rbx * 2]     ; st_page e ctl_page: due pagine di fila
    inc word [r8 + rbx * 2 + 2]
    pop rbx
    cmp byte [dsp_vra], 0       ; senza VRA: solo 48 kHz
    jne .vra
    mov dword [hwc_rate + 4], 48000
.vra:
%macro MKN 4
    lea rdi, [%1]
    mov esi, %2
    mov rdx, %3
    mov rcx, %4
    call mknode_path
%endmacro
    MKN d_snd, S_IFDIR | 0o755, 0, 0
    MKN d_ctl, S_IFCHR | 0o666, DEV_SNDCTL, 0x7400
    MKN d_pcm, S_IFCHR | 0o666, DEV_SNDPCM, 0x7410
    MKN d_mixer, S_IFCHR | 0o666, DEV_MIXER, 0x0E00
    MKN p_dir, S_IFDIR | 0o555, 0, 0
%macro MKF 2
    lea rdi, [%1]
    mov esi, S_IFREG | 0o444
    lea rdx, [%2]
    mov ecx, %{2}_e - %2
    call mknode_path
%endmacro
    MKF p_version, c_version
    MKF p_cards, c_cards
    MKF p_devices, c_devices
    MKF p_pcm, c_pcm
    MKF p_id, c_id
    MKF p_pinfo, c_pinfo
.r:
    ret

; snd_open: rdi = inode che si apre -> rax = lo stesso, o -EBUSY (un solo PCM)
snd_open:
    mov rax, rdi
    mov ecx, [rdi + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFCHR
    jne .r
    cmp qword [rdi + I_DEV], DEV_SNDPCM
    jne .r
    cmp dword [alsa_busy], 0
    jne .busy
    mov dword [alsa_busy], 1
    push rdi
    pushfq
    cli
    call hw_stop
    mov dword [st_page + MS_STATE], S_OPEN
    mov qword [st_page + MS_HW], 0
    mov qword [ctl_page + MC_APPL], 0
    mov qword [ctl_page + MC_AVAIL_MIN], 1
    mov qword [a_hw], 0
    popfq
    pop rax
.r:
    ret
.busy:
    mov rax, -EBUSY
    ret

; pcm_release: l'ultimo riferimento al PCM si chiude: la scheda si ferma e torna a OSS
pcm_release:
    cmp dword [alsa_busy], 0
    je .r
    pushfq
    cli
    call hw_stop
    mov dword [st_page + MS_STATE], S_OPEN
    popfq
    mov dword [alsa_busy], 0
    call dsp_hwreset
.r:
    ret

; alsa_frame: rdi = offset di mmap -> rax = indirizzo fisico della pagina, 0 se non c'e'
alsa_frame:
    mov rax, SNDRV_PCM_MMAP_OFFSET_STATUS
    cmp rdi, rax
    je .st
    mov rax, SNDRV_PCM_MMAP_OFFSET_CONTROL
    cmp rdi, rax
    je .ct
    cmp rdi, RINGMAX
    jae .no
    lea rax, [dsp_bufs + rdi]
    jmp .phys
.st:
    lea rax, [st_page]
    jmp .phys
.ct:
    lea rax, [ctl_page]
.phys:
    mov rcx, KERNEL_VMA
    sub rax, rcx
    ret
.no:
    xor eax, eax
    ret

; alsa_tick: dal timer (interrupt disabilitati)
alsa_tick:
    cmp dword [alsa_busy], 0
    je .r
    call hw_sync
.r:
    ret

; ============================================================================
;  La scheda
; ============================================================================
; hw_stop: canale fermo (CR = 0)
hw_stop:
    cmp byte [audio_present], 0
    je .r
    mov edx, [nabm_port]
    add edx, PO_CR
    xor eax, eax
    out dx, al
.r:
    ret

; set_desc: rcx = indice assoluto del descrittore: il periodo (rcx mod periodi)
set_desc:
    mov rax, rcx
    xor edx, edx
    mov r8d, [a_periods]
    div r8
    mov eax, edx
    imul eax, [a_pbytes]
    lea rax, [dsp_bufs + rax]
    mov rdx, KERNEL_VMA
    sub rax, rdx
    mov edx, ecx
    and edx, 31
    lea r8, [dsp_bdl]
    mov [r8 + rdx * 8], eax
    mov eax, [a_pbytes]
    shr eax, 1                  ; campioni a 16 bit
    mov [r8 + rdx * 8 + 4], ax
    mov word [r8 + rdx * 8 + 6], 0
    ret

; hw_start: (interrupt disabilitati) la scheda parte dal frame 0 del buffer
hw_start:
    mov edx, [nabm_port]
    add edx, PO_CR
    xor eax, eax
    out dx, al
    mov al, 2                   ; reset dei registri del canale
    out dx, al
    mov ecx, 100000
.w:
    in al, dx
    test al, 2
    jz .ok
    dec ecx
    jnz .w
.ok:
    xor ecx, ecx
.d:
    push rcx
    call set_desc
    pop rcx
    inc ecx
    cmp ecx, AHEAD
    jbe .d
    mov qword [a_filled], AHEAD
    mov qword [a_dabs], 0
    mov dword [a_civ], 0
    lea rax, [dsp_bdl]
    mov rcx, KERNEL_VMA
    sub rax, rcx
    mov edx, [nabm_port]
    add edx, PO_BDBAR
    out dx, eax
    mov edx, [nabm_port]
    add edx, PO_LVI
    mov al, AHEAD
    out dx, al
    mov edx, [nabm_port]
    add edx, PO_CR
    mov al, 1
    out dx, al
    mov dword [st_page + MS_STATE], S_RUNNING
    mov rax, [mticks]
    mov [a_trig], rax
    ret

; hw_sync: (interrupt disabilitati) posizione, descrittori, underrun, fine della DRAIN
hw_sync:
    mov eax, [st_page + MS_STATE]
    cmp eax, S_RUNNING
    je .go
    cmp eax, S_DRAINING
    je .go
    ret
.go:
    push rbx
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    movzx r10d, ax
    mov edx, [nabm_port]
    add edx, PO_CIV
    in al, dx
    movzx ecx, al
    and ecx, 31
    mov edx, [nabm_port]
    add edx, PO_PICB
    in ax, dx
    movzx r9d, ax
    mov eax, ecx
    sub eax, [a_civ]
    and eax, 31
    add [a_dabs], rax
    mov [a_civ], ecx
    mov rax, [a_dabs]           ; inizio del descrittore che suona
    mov r8d, [a_psize]
    imul rax, r8
    test r9d, r9d
    jnz .mid
    test r10d, 1                ; PICB = 0: non ancora caricato, o fermo alla fine
    jz .pos
    add rax, r8
    jmp .pos
.mid:
    shr r9d, 1                  ; campioni -> frame stereo
    add rax, r8
    sub rax, r9
.pos:
    cmp rax, [a_hw]
    jb .keep
    mov [a_hw], rax
.keep:
    mov rax, [a_hw]
    mov [st_page + MS_HW], rax
    lea rdi, [st_page + MS_TSTAMP]
    call now_ts
    mov rbx, [a_dabs]
    add rbx, AHEAD
.fill:
    cmp [a_filled], rbx
    jae .lvi
    inc qword [a_filled]
    mov rcx, [a_filled]
    call set_desc
    jmp .fill
.lvi:
    mov eax, [a_filled]
    and eax, 31
    mov edx, [nabm_port]
    add edx, PO_LVI
    out dx, al
    test r10d, 1                ; era ferma (tick persi): riparte
    jz .chk
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    test al, 1
    jz .chk
    mov edx, [nabm_port]
    add edx, PO_CR
    mov al, 1
    out dx, al
.chk:
    mov rax, [a_hw]
    cmp dword [st_page + MS_STATE], S_DRAINING
    je .drain
    add rax, [a_bsize]          ; avail
    sub rax, [ctl_page + MC_APPL]
    cmp rax, [a_stop]
    jl .r
    call hw_stop
    mov dword [st_page + MS_STATE], S_XRUN
    jmp .r
.drain:                         ; dopo i dati si suona silenzio: QEMU ha ancora
    add rax, [a_bsize]          ; qualche decina di ms nella sua coda, che uscirebbero
    mov rsi, rax                ; solo alla partenza seguente
    sub rsi, [a_zend]
    jle .dz
    mov rdi, [a_zend]
    mov [a_zend], rax
    call zero_ring
.dz:
    mov eax, [a_rate]           ; finita: 50 ms oltre l'ultimo frame
    xor edx, edx
    mov ecx, 20
    div ecx
    add rax, [ctl_page + MC_APPL]
    cmp [a_hw], rax
    jl .r
    call hw_stop
    mov dword [st_page + MS_STATE], S_SETUP
.r:
    pop rbx
    ret

; now_ts: rdi = struct timespec <- tempo monotono (millisecondi del timer)
now_ts:
    mov rax, [mticks]
ms_ts:                          ; rax = millisecondi
    xor edx, edx
    mov ecx, 1000
    div rcx
    mov [rdi], rax
    imul rdx, rdx, 1000000
    mov [rdi + 8], rdx
    ret

; avail -> rax = frame liberi nel buffer (hw + buffer - appl)
avail:
    mov rax, [a_hw]
    add rax, [a_bsize]
    sub rax, [ctl_page + MC_APPL]
    ret

; zero_ring: rdi = frame assoluto, rsi = quanti: silenzio nel buffer (con il giro)
zero_ring:
    push rbx
    mov rbx, rsi
.l:
    test rbx, rbx
    jle .r
    mov rax, rdi
    xor edx, edx
    div qword [a_bsize]         ; rdx = posizione nel buffer
    mov rcx, [a_bsize]
    sub rcx, rdx
    cmp rcx, rbx
    jbe .n
    mov rcx, rbx
.n:
    add rdi, rcx
    sub rbx, rcx
    push rdi
    lea rdi, [dsp_bufs + rdx * 4]
    xor eax, eax
    rep stosd
    pop rdi
    jmp .l
.r:
    pop rbx
    ret

; ============================================================================
;  Intervalli (come snd_interval di Linux)
; ============================================================================
; iv_refine: rdi = intervallo, rsi = vincolo -> eax = 0 o -EINVAL
iv_refine:
    mov r8d, [rdi + 8]
    test r8d, IF_EMPTY
    jnz .bad
    mov r9d, [rsi + 8]
    test r9d, IF_EMPTY
    jnz .empty
    mov eax, [rsi]
    cmp [rdi], eax
    jae .m1
    mov [rdi], eax
    and r8d, ~IF_OMIN
    mov ecx, r9d
    and ecx, IF_OMIN
    or r8d, ecx
    jmp .m2
.m1:
    jne .m2
    test r9d, IF_OMIN
    jz .m2
    or r8d, IF_OMIN
.m2:
    mov eax, [rsi + 4]
    cmp [rdi + 4], eax
    jbe .x1
    mov [rdi + 4], eax
    and r8d, ~IF_OMAX
    mov ecx, r9d
    and ecx, IF_OMAX
    or r8d, ecx
    jmp .x2
.x1:
    jne .x2
    test r9d, IF_OMAX
    jz .x2
    or r8d, IF_OMAX
.x2:
    test r9d, IF_INT
    jz .i0
    or r8d, IF_INT
.i0:
    test r8d, IF_INT
    jz .ni
    test r8d, IF_OMIN
    jz .i1
    cmp dword [rdi], -1
    je .empty
    inc dword [rdi]
    and r8d, ~IF_OMIN
.i1:
    test r8d, IF_OMAX
    jz .chk
    cmp dword [rdi + 4], 0
    je .empty
    dec dword [rdi + 4]
    and r8d, ~IF_OMAX
    jmp .chk
.ni:
    test r8d, IF_OMIN | IF_OMAX
    jnz .chk
    mov eax, [rdi]
    cmp eax, [rdi + 4]
    jne .chk
    or r8d, IF_INT
.chk:
    mov eax, [rdi]
    cmp eax, [rdi + 4]
    ja .empty
    jb .ok
    test r8d, IF_OMIN | IF_OMAX
    jnz .empty
.ok:
    and r8d, 15
    mov [rdi + 8], r8d
    xor eax, eax
    ret
.empty:
    or r8d, IF_EMPTY
    mov [rdi + 8], r8d
.bad:
    mov eax, -EINVAL
    ret

; muldiv32: rax * rcx / r8 -> eax (saturato), edx = resto (0 se saturato)
muldiv32:
    imul rax, rcx
    test r8, r8
    jz .sat
    xor edx, edx
    div r8
    mov rcx, 0xFFFFFFFF
    cmp rax, rcx
    ja .sat
    ret
.sat:
    mov eax, 0xFFFFFFFF
    xor edx, edx
    ret

; le operazioni: rdi = a, rsi = b, r10d = k -> tv
iv_mul:
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    test eax, IF_EMPTY
    jnz iv_none
    mov eax, [rdi]
    mov ecx, [rsi]
    mov r8d, 1
    call muldiv32
    mov [tv], eax
    mov eax, [rdi + 4]
    mov ecx, [rsi + 4]
    mov r8d, 1
    call muldiv32
    mov [tv + 4], eax
    mov eax, [rdi + 8]
    mov ecx, [rsi + 8]
    mov edx, eax
    or edx, ecx
    and edx, IF_OMIN | IF_OMAX
    and eax, ecx
    and eax, IF_INT
    or eax, edx
    mov [tv + 8], eax
    ret
iv_none:
    mov dword [tv + 8], IF_EMPTY
    ret

iv_div:
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    test eax, IF_EMPTY
    jnz iv_none
    xor r11d, r11d              ; bit
    mov eax, [rdi]              ; min = a.min / b.max
    mov ecx, 1
    mov r8d, [rsi + 4]
    call muldiv32
    mov [tv], eax
    test edx, edx
    jnz .om
    test dword [rdi + 8], IF_OMIN
    jnz .om
    test dword [rsi + 8], IF_OMAX
    jz .mx
.om:
    or r11d, IF_OMIN
.mx:
    mov r8d, [rsi]
    test r8d, r8d
    jz .inf
    mov eax, [rdi + 4]          ; max = a.max / b.min
    mov ecx, 1
    call muldiv32
    mov [tv + 4], eax
    test edx, edx
    jz .nr
    inc dword [tv + 4]
    or r11d, IF_OMAX
    jmp .o
.nr:
    test dword [rdi + 8], IF_OMAX
    jnz .oM
    test dword [rsi + 8], IF_OMIN
    jz .o
.oM:
    or r11d, IF_OMAX
    jmp .o
.inf:
    mov dword [tv + 4], 0xFFFFFFFF
.o:
    mov [tv + 8], r11d
    ret

iv_muldivk:
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    test eax, IF_EMPTY
    jnz iv_none
    xor r11d, r11d
    mov eax, [rdi]
    mov ecx, [rsi]
    mov r8d, r10d
    call muldiv32
    mov [tv], eax
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    test edx, edx
    jz .m
    or eax, IF_OMIN
.m:
    and eax, IF_OMIN
    or r11d, eax
    mov eax, [rdi + 4]
    mov ecx, [rsi + 4]
    mov r8d, r10d
    call muldiv32
    mov [tv + 4], eax
    test edx, edx
    jz .nr
    inc dword [tv + 4]
    or r11d, IF_OMAX
    jmp .o
.nr:
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    and eax, IF_OMAX
    or r11d, eax
.o:
    mov [tv + 8], r11d
    ret

iv_mulkdiv:                     ; a * k / b
    mov eax, [rdi + 8]
    or eax, [rsi + 8]
    test eax, IF_EMPTY
    jnz iv_none
    xor r11d, r11d
    mov eax, [rdi]
    mov ecx, r10d
    mov r8d, [rsi + 4]
    call muldiv32
    mov [tv], eax
    test edx, edx
    jnz .om
    test dword [rdi + 8], IF_OMIN
    jnz .om
    test dword [rsi + 8], IF_OMAX
    jz .mx
.om:
    or r11d, IF_OMIN
.mx:
    mov r8d, [rsi]
    test r8d, r8d
    jz .inf
    mov eax, [rdi + 4]
    mov ecx, r10d
    call muldiv32
    mov [tv + 4], eax
    test edx, edx
    jz .nr
    inc dword [tv + 4]
    or r11d, IF_OMAX
    jmp .o
.nr:
    test dword [rdi + 8], IF_OMAX
    jnz .oM
    test dword [rsi + 8], IF_OMIN
    jz .o
.oM:
    or r11d, IF_OMAX
    jmp .o
.inf:
    mov dword [tv + 4], 0xFFFFFFFF
.o:
    mov [tv + 8], r11d
    ret

; ivp: ecx = parametro -> rax = puntatore all'intervallo in hp
ivp:
    lea eax, [rcx - 8]
    imul eax, IVAL_SIZE
    lea rax, [hp + HWP_INTERVALS + rax]
    ret

; refine_all: hp contro la scheda e le regole -> eax = 0 o -EINVAL
refine_all:
    push rbx
    push r12
    mov eax, [hp + HWP_MASKS + P_ACCESS * MASK_SIZE]
    and eax, 9                  ; MMAP_INTERLEAVED, RW_INTERLEAVED
    jz .bad
    mov [hp + HWP_MASKS + P_ACCESS * MASK_SIZE], eax
    mov eax, [hp + HWP_MASKS + P_FORMAT * MASK_SIZE]
    and eax, 4                  ; S16_LE
    jz .bad
    mov [hp + HWP_MASKS + P_FORMAT * MASK_SIZE], eax
    mov eax, [hp + HWP_MASKS + P_SUBFORMAT * MASK_SIZE]
    and eax, 1                  ; STD
    jz .bad
    mov [hp + HWP_MASKS + P_SUBFORMAT * MASK_SIZE], eax
    lea rdi, [hp + HWP_MASKS]   ; il resto delle maschere: vuoto
    mov ecx, 3
.mk:
    mov dword [rdi + 4], 0
    mov dword [rdi + 8], 0
    mov dword [rdi + 12], 0
    mov dword [rdi + 16], 0
    mov dword [rdi + 20], 0
    mov dword [rdi + 24], 0
    mov dword [rdi + 28], 0
    add rdi, MASK_SIZE
    dec ecx
    jnz .mk
    lea rbx, [hwc]
.hw:
    mov ecx, [rbx]
    cmp ecx, -1
    je .rules
    call ivp
    mov rdi, rax
    lea rsi, [rbx + 4]
    call iv_refine
    test eax, eax
    jnz .bad
    add rbx, 16
    jmp .hw
.rules:
    mov r12d, 64                ; giri al massimo
.round:
    lea rsi, [hp + HWP_INTERVALS]
    lea rdi, [snap]
    mov ecx, 12 * IVAL_SIZE
    rep movsb
    lea rbx, [rules]
.rule:
    mov ecx, [rbx]
    cmp ecx, -1
    je .done
    mov ecx, [rbx + 8]
    call ivp
    mov rdi, rax
    mov ecx, [rbx + 12]
    call ivp
    mov rsi, rax
    mov r10d, [rbx + 16]
    mov eax, [rbx + 4]
    cmp eax, R_MUL
    jne .r1
    call iv_mul
    jmp .ap
.r1:
    cmp eax, R_DIV
    jne .r2
    call iv_div
    jmp .ap
.r2:
    cmp eax, R_MULDIVK
    jne .r3
    call iv_muldivk
    jmp .ap
.r3:
    call iv_mulkdiv
.ap:
    mov ecx, [rbx]
    call ivp
    mov rdi, rax
    lea rsi, [tv]
    call iv_refine
    test eax, eax
    jnz .bad
    add rbx, 20
    jmp .rule
.done:
    lea rsi, [hp + HWP_INTERVALS]
    lea rdi, [snap]
    mov ecx, 12 * IVAL_SIZE
    repe cmpsb
    je .fixed
    dec r12d
    jnz .round
.fixed:
    xor eax, eax
    jmp .r
.bad:
    mov eax, -EINVAL
.r:
    pop r12
    pop rbx
    ret

; ivval: ecx = parametro -> eax = valore (il minimo incluso)
ivval:
    call ivp
    mov edx, [rax + 8]
    mov eax, [rax]
    test edx, IF_OMIN
    jz .r
    inc eax
.r:
    ret

; hw_refine: hp gia' copiato -> eax = 0 o -EINVAL; info, msbits, frequenza
hw_refine:
    push rbx
    lea rsi, [hp + HWP_MASKS]   ; per cmask: com'era
    lea rdi, [pbuf]
    mov ecx, HWP_RMASK - HWP_MASKS
    rep movsb
    call refine_all
    test eax, eax
    jnz .r
    xor ebx, ebx                ; cmask: i parametri cambiati
    xor ecx, ecx
.cm:
    mov eax, ecx
    imul eax, MASK_SIZE
    cmp ecx, 3
    jb .cmp
    lea eax, [rcx - 8]
    imul eax, IVAL_SIZE
    add eax, HWP_INTERVALS - HWP_MASKS
    mov edx, [hp + HWP_MASKS + rax]
    cmp edx, [pbuf + rax]
    jne .ch
    mov edx, [hp + HWP_MASKS + rax + 4]
    cmp edx, [pbuf + rax + 4]
    jne .ch
    mov edx, [hp + HWP_MASKS + rax + 8]
    cmp edx, [pbuf + rax + 8]
    jne .ch
    jmp .nx
.cmp:
    mov edx, [hp + HWP_MASKS + rax]
    cmp edx, [pbuf + rax]
    je .nx
.ch:
    bts ebx, ecx
.nx:
    inc ecx
    cmp ecx, 3
    jne .c8
    mov ecx, 8
.c8:
    cmp ecx, 20
    jb .cm
    mov [hp + HWP_CMASK], ebx
    mov dword [hp + HWP_RMASK], 0
    mov dword [hp + HWP_INFO], 0x100 | 0x10000 | 0x80000 | 0x1 | 0x2
                                ; INTERLEAVED, BLOCK_TRANSFER, PAUSE, MMAP, MMAP_VALID
    mov dword [hp + HWP_MSBITS], 16
    mov dword [hp + HWP_FIFO], 0
    mov ecx, P_RATE
    call ivp
    mov ecx, [rax]
    cmp ecx, [rax + 4]
    jne .ok
    test dword [rax + 8], IF_OMIN | IF_OMAX
    jnz .ok
    mov [hp + HWP_RATE_NUM], ecx
    mov dword [hp + HWP_RATE_DEN], 1
.ok:
    xor eax, eax
.r:
    pop rbx
    ret

; hw_choose: un valore per ogni parametro (come Linux) -> eax = 0 o -EINVAL
hw_choose:
    push rbx
    mov eax, [hp + HWP_MASKS + P_ACCESS * MASK_SIZE]
    bsf ecx, eax                ; maschere: il primo bit
    mov eax, 1
    shl eax, cl
    mov [hp + HWP_MASKS + P_ACCESS * MASK_SIZE], eax
    lea rbx, [choose]
.l:
    mov ecx, [rbx]
    cmp ecx, -1
    je .ok
    call ivp
    mov r8d, [rax]              ; gia' un valore solo?
    mov r9d, [rax + 4]
    mov r10d, [rax + 8]
    cmp r8d, r9d
    je .next
    lea edx, [r8 + 1]
    cmp edx, r9d
    jne .pick
    test r10d, IF_OMIN | IF_OMAX
    jnz .next
.pick:
    cmp dword [rbx + 4], 0
    jne .last
    mov [rax + 4], r8d          ; il primo
    test r10d, IF_OMIN
    jz .f1
    inc dword [rax + 4]
.f1:
    mov edx, [rax + 4]          ; openmax solo se lo era e max >= vecchio max
    and r10d, ~IF_OMAX
    test dword [rax + 8], IF_OMAX
    jz .set
    cmp edx, r9d
    jb .set
    or r10d, IF_OMAX
    jmp .set
.last:
    mov [rax], r9d
    test r10d, IF_OMAX
    jz .l1
    dec dword [rax]
.l1:
    mov edx, [rax]
    and r10d, ~IF_OMIN
    test dword [rax + 8], IF_OMIN
    jz .set
    cmp edx, r8d
    ja .set
    or r10d, IF_OMIN
.set:
    mov [rax + 8], r10d
    call refine_all
    test eax, eax
    jnz .r
.next:
    add rbx, 8
    jmp .l
.ok:
    xor eax, eax
.r:
    pop rbx
    ret

; ============================================================================
;  ioctl del PCM: rdi = file, esi = richiesta, rdx = argomento
; ============================================================================
pcm_ioctl:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rdx
    mov r13d, esi
    cmp byte [audio_present], 0
    je .enodev
    cmp esi, SNDRV_PCM_IOCTL_WRITEI_FRAMES
    je .writei
    cmp esi, SNDRV_PCM_IOCTL_HWSYNC
    je .hwsync
    cmp esi, SNDRV_PCM_IOCTL_SYNC_PTR
    je .syncptr
    cmp esi, SNDRV_PCM_IOCTL_DELAY
    je .delay
    cmp esi, SNDRV_PCM_IOCTL_STATUS
    je .status
    cmp esi, SNDRV_PCM_IOCTL_STATUS_EXT
    je .status
    cmp esi, SNDRV_PCM_IOCTL_PVERSION
    je .pversion
    cmp esi, SNDRV_PCM_IOCTL_INFO
    je .info
    cmp esi, SNDRV_PCM_IOCTL_TSTAMP
    je .zero
    cmp esi, SNDRV_PCM_IOCTL_TTSTAMP
    je .zero
    cmp esi, SNDRV_PCM_IOCTL_USER_PVERSION
    je .zero
    cmp esi, SNDRV_PCM_IOCTL_HW_REFINE
    je .refine
    cmp esi, SNDRV_PCM_IOCTL_HW_PARAMS
    je .refine
    cmp esi, SNDRV_PCM_IOCTL_HW_FREE
    je .hwfree
    cmp esi, SNDRV_PCM_IOCTL_SW_PARAMS
    je .swparams
    cmp esi, SNDRV_PCM_IOCTL_CHANNEL_INFO
    je .chinfo
    cmp esi, SNDRV_PCM_IOCTL_PREPARE
    je .prepare
    cmp esi, SNDRV_PCM_IOCTL_RESET
    je .reset
    cmp esi, SNDRV_PCM_IOCTL_START
    je .start
    cmp esi, SNDRV_PCM_IOCTL_DROP
    je .drop
    cmp esi, SNDRV_PCM_IOCTL_DRAIN
    je .drain
    cmp esi, SNDRV_PCM_IOCTL_PAUSE
    je .pause
    cmp esi, SNDRV_PCM_IOCTL_REWIND
    je .rewind
    cmp esi, SNDRV_PCM_IOCTL_FORWARD
    je .forward
    cmp esi, SNDRV_PCM_IOCTL_XRUN
    je .xrun
    cmp esi, SNDRV_PCM_IOCTL_RESUME
    je .nosys
    cmp esi, SNDRV_PCM_IOCTL_LINK
    je .inval
    cmp esi, SNDRV_PCM_IOCTL_UNLINK
    je .inval
    cmp esi, SNDRV_PCM_IOCTL_READI_FRAMES
    je .inval
    cmp esi, SNDRV_PCM_IOCTL_WRITEN_FRAMES
    je .inval
    mov rax, -ENOTTY
    jmp .out
.enodev:
    mov rax, -19
    jmp .out
.nosys:
    mov rax, -38
    jmp .out
.inval:
    mov rax, -EINVAL
    jmp .out
.badfd:
    mov rax, -EBADFD
    jmp .out
.fault:
    mov rax, -EFAULT
    jmp .out
.zero:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

.pversion:
    mov dword [pbuf], 0x2000F   ; 2.0.15
    mov ecx, 4
.put:                           ; pbuf (ecx byte) -> utente
    mov rdi, r12
    lea rsi, [pbuf]
    mov edx, ecx
    call copy_to_user
    test rax, rax
    jnz .fault
    jmp .zero
.get:                           ; utente -> pbuf (ecx byte), CF se non si puo'
    lea rdi, [pbuf]
    mov rsi, r12
    mov edx, ecx
    call copy_from_user
    test rax, rax
    jnz .getf
    clc
    ret
.getf:
    stc
    ret

.info:
    call pcm_info
    mov ecx, PI_SIZE
    jmp .put

.refine:
    lea rdi, [hp]
    mov rsi, r12
    mov edx, HWP_SIZE
    call copy_from_user
    test rax, rax
    jnz .fault
    call hw_refine
    test eax, eax
    jnz .rerr
    cmp r13d, SNDRV_PCM_IOCTL_HW_PARAMS
    jne .rput
    mov eax, [st_page + MS_STATE]
    cmp eax, S_PREPARED
    ja .badfd
    call hw_choose
    test eax, eax
    jnz .rerr
    call hw_refine
    call hw_setup
    test eax, eax
    jnz .rerr
.rput:
    mov rdi, r12
    lea rsi, [hp]
    mov edx, HWP_SIZE
    call copy_to_user
    test rax, rax
    jnz .fault
    jmp .zero
.rerr:
    movsxd rax, eax
    jmp .out

.hwfree:
    pushfq
    cli
    call hw_stop
    mov dword [st_page + MS_STATE], S_OPEN
    popfq
    jmp .zero

.swparams:
    mov ecx, SWP_SIZE
    call .get
    jc .fault
    mov rax, [pbuf + SWP_AVAIL_MIN]
    test rax, rax
    jnz .sw1
    inc eax
.sw1:
    mov [ctl_page + MC_AVAIL_MIN], rax
    mov rax, [pbuf + SWP_START]
    mov [a_start], rax
    mov rax, [pbuf + SWP_STOP]
    test rax, rax
    jns .sw2
    mov rax, 0x7FFFFFFFFFFFFFFF
.sw2:
    mov [a_stop], rax
    mov rax, [a_boundary]
    mov [pbuf + SWP_BOUNDARY], rax
    mov ecx, SWP_SIZE
    jmp .put

.chinfo:
    mov ecx, CI_SIZE
    call .get
    jc .fault
    mov eax, [pbuf + CI_CHANNEL]
    cmp eax, 2
    jae .inval
    mov qword [pbuf + CI_OFFSET], 0
    shl eax, 4
    mov [pbuf + CI_FIRST], eax
    mov dword [pbuf + CI_STEP], 32
    mov ecx, CI_SIZE
    jmp .put

.prepare:
    cmp dword [st_page + MS_STATE], S_OPEN
    je .badfd
    pushfq
    cli
    call hw_stop
    mov qword [a_hw], 0
    mov qword [st_page + MS_HW], 0
    mov qword [ctl_page + MC_APPL], 0
    mov dword [st_page + MS_STATE], S_PREPARED
    popfq
    jmp .zero

.reset:
    pushfq
    cli
    call hw_sync
    mov rax, [a_hw]
    mov [ctl_page + MC_APPL], rax
    popfq
    jmp .zero

.start:
    cmp dword [st_page + MS_STATE], S_PREPARED
    jne .badfd
    mov rax, [ctl_page + MC_APPL]
    cmp rax, [a_hw]
    je .epipe
    pushfq
    cli
    call hw_start
    popfq
    jmp .zero
.epipe:
    mov rax, -EPIPE
    jmp .out

.drop:
    cmp dword [st_page + MS_STATE], S_OPEN
    je .badfd
    pushfq
    cli
    call hw_stop
    mov dword [st_page + MS_STATE], S_SETUP
    popfq
    jmp .zero

.xrun:
    pushfq
    cli
    call hw_stop
    cmp dword [st_page + MS_STATE], S_PREPARED
    jb .xr1
    mov dword [st_page + MS_STATE], S_XRUN
.xr1:
    popfq
    jmp .zero

.pause:
    pushfq
    cli
    call hw_sync
    mov eax, [st_page + MS_STATE]
    test r12, r12
    jz .resume
    cmp eax, S_RUNNING
    jne .pbad
    call hw_stop
    mov dword [st_page + MS_STATE], S_PAUSED
    popfq
    jmp .zero
.resume:
    cmp eax, S_PAUSED
    jne .pbad
    mov edx, [nabm_port]
    add edx, PO_CR
    mov al, 1
    out dx, al
    mov dword [st_page + MS_STATE], S_RUNNING
    popfq
    jmp .zero
.pbad:
    popfq
    jmp .badfd

.rewind:                        ; indietro solo su cio' che non sta per suonare
    mov ecx, 8
    call .get
    jc .fault
    pushfq
    cli
    call hw_sync
    mov rax, [ctl_page + MC_APPL]
    sub rax, [a_hw]
    cmp dword [st_page + MS_STATE], S_PREPARED
    je .rw1
    mov ecx, [a_psize]          ; il periodo che suona e il seguente restano
    shl rcx, 1
    sub rax, rcx
.rw1:
    test rax, rax
    jns .rw2
    xor eax, eax
.rw2:
    cmp rax, [pbuf]
    jbe .rw3
    mov rax, [pbuf]
.rw3:
    sub [ctl_page + MC_APPL], rax
    popfq
    mov [pbuf], rax
    mov ecx, 8
    jmp .put

.forward:
    mov ecx, 8
    call .get
    jc .fault
    pushfq
    cli
    call hw_sync
    call avail
    test rax, rax
    jns .fw1
    xor eax, eax
.fw1:
    cmp rax, [pbuf]
    jbe .fw2
    mov rax, [pbuf]
.fw2:
    add [ctl_page + MC_APPL], rax
    popfq
    mov [pbuf], rax
    mov ecx, 8
    jmp .put

.hwsync:
    pushfq
    cli
    call hw_sync
    popfq
    cmp dword [st_page + MS_STATE], S_XRUN
    je .epipe
    jmp .zero

.delay:
    pushfq
    cli
    call hw_sync
    popfq
    cmp dword [st_page + MS_STATE], S_XRUN
    je .epipe
    mov rax, [ctl_page + MC_APPL]
    sub rax, [a_hw]
    mov [pbuf], rax
    mov ecx, 8
    jmp .put

.status:
    pushfq
    cli
    call hw_sync
    popfq
    lea rdi, [pbuf]
    mov ecx, ST_SIZE
    xor eax, eax
    rep stosb
    mov eax, [st_page + MS_STATE]
    mov [pbuf + ST_STATE], eax
    mov rax, [a_trig]
    lea rdi, [pbuf + ST_TRIGGER]
    call ms_ts
    lea rdi, [pbuf + ST_TSTAMP]
    call now_ts
    mov rax, [ctl_page + MC_APPL]
    mov [pbuf + ST_APPL], rax
    mov rax, [a_hw]
    mov [pbuf + ST_HW], rax
    mov eax, [st_page + MS_STATE]
    cmp eax, S_RUNNING
    je .sd
    cmp eax, S_DRAINING
    jne .sa
.sd:
    mov rax, [ctl_page + MC_APPL]
    sub rax, [a_hw]
    mov [pbuf + ST_DELAY], rax
.sa:
    call avail
    mov [pbuf + ST_AVAIL], rax
    mov [pbuf + ST_AVAIL_MAX], rax
    mov ecx, ST_SIZE
    jmp .put

.syncptr:
    mov ecx, SP_SIZE
    call .get
    jc .fault
    pushfq
    cli
    test dword [pbuf + SP_FLAGS], SNDRV_PCM_SYNC_PTR_HWSYNC
    jz .sp1
    call hw_sync
.sp1:
    test dword [pbuf + SP_FLAGS], SNDRV_PCM_SYNC_PTR_APPL
    jnz .sp2
    mov rax, [pbuf + SP_C + MC_APPL]    ; il programma dice dove e' arrivato
    mov [ctl_page + MC_APPL], rax
.sp2:
    mov rax, [ctl_page + MC_APPL]
    mov [pbuf + SP_C + MC_APPL], rax
    test dword [pbuf + SP_FLAGS], SNDRV_PCM_SYNC_PTR_AVAIL_MIN
    jnz .sp3
    mov rax, [pbuf + SP_C + MC_AVAIL_MIN]
    mov [ctl_page + MC_AVAIL_MIN], rax
.sp3:
    mov rax, [ctl_page + MC_AVAIL_MIN]
    mov [pbuf + SP_C + MC_AVAIL_MIN], rax
    lea rsi, [st_page]
    lea rdi, [pbuf + SP_S]
    mov ecx, MS_SIZE
    rep movsb
    popfq
    mov ecx, SP_SIZE
    jmp .put

.drain:
    mov eax, [st_page + MS_STATE]
    cmp eax, S_OPEN
    je .badfd
    pushfq
    cli
    call hw_sync
    mov eax, [st_page + MS_STATE]
    cmp eax, S_PREPARED
    jne .dr1
    mov rax, [ctl_page + MC_APPL]
    cmp rax, [a_hw]
    je .drset
    call hw_start
    jmp .dr2
.dr1:
    cmp eax, S_RUNNING
    je .dr2
    cmp eax, S_DRAINING
    je .drw
    call hw_stop                ; XRUN, PAUSED, SETUP: finito
.drset:
    mov dword [st_page + MS_STATE], S_SETUP
    popfq
    jmp .zero
.dr2:                           ; dopo i dati, silenzio: la scheda ci arriva prima di fermarsi
    call avail
    cmp rax, [a_bsize]
    jbe .dr3
    mov rax, [a_bsize]
.dr3:
    mov rsi, rax
    mov rdi, [ctl_page + MC_APPL]
    lea rax, [rdi + rsi]
    mov [a_zend], rax
    call zero_ring
    mov dword [st_page + MS_STATE], S_DRAINING
.drw:
    popfq
.drl:
    cli
    call hw_sync
    cmp dword [st_page + MS_STATE], S_DRAINING
    jne .drok
    call signal_pending
    test rax, rax
    jnz .drint
    mov rdi, timer_chan
    call sleep_on
    jmp .drl
.drok:
    sti
    jmp .zero
.drint:
    sti
    mov rax, -EINTR
    jmp .out

; WRITEI: copia i frame nel buffer quando c'e' posto; parte alla soglia
.writei:
    mov ecx, 24
    call .get
    jc .fault
    push r14
    push r15
    push rbp
    mov r14, [pbuf + XF_BUF]
    mov r15, [pbuf + XF_FRAMES]
    xor ebp, ebp                ; frame scritti
.wl:
    cli
    call hw_sync
    mov eax, [st_page + MS_STATE]
    cmp eax, S_XRUN
    je .wpipe
    cmp eax, S_PREPARED
    jb .wbad
    cmp eax, S_DRAINING
    je .wbad
    cmp rbp, r15
    jae .wend
    call avail
    test rax, rax
    jg .wroom
    cmp dword [st_page + MS_STATE], S_PREPARED
    jne .wwait
    call hw_start               ; buffer pieno e ancora fermo: si parte
.wwait:
    test qword [rbx + F_FLAGS], O_NONBLOCK
    jnz .wagain
    call signal_pending
    test rax, rax
    jnz .wint
    mov rdi, timer_chan
    call sleep_on
    jmp .wl
.wroom:
    mov rcx, r15
    sub rcx, rbp
    cmp rax, rcx
    jbe .w1
    mov rax, rcx
.w1:
    mov r8, rax
    mov rax, [ctl_page + MC_APPL]
    xor edx, edx
    div qword [a_bsize]         ; rdx = posizione nel buffer
    mov rcx, [a_bsize]
    sub rcx, rdx
    cmp r8, rcx
    jbe .w2
    mov r8, rcx
.w2:
    sti
    push r8
    lea rdi, [dsp_bufs + rdx * 4]
    lea rsi, [r14 + rbp * 4]
    lea rdx, [r8 * 4]
    call copy_from_user
    pop r8
    test rax, rax
    jnz .wfault
    cli
    add [ctl_page + MC_APPL], r8
    add rbp, r8
    cmp dword [st_page + MS_STATE], S_PREPARED
    jne .wl
    mov rax, [ctl_page + MC_APPL]
    cmp rax, [a_start]
    jl .wl
    call hw_start
    jmp .wl
.wpipe:
    mov rax, -EPIPE
    jmp .wret
.wbad:
    mov rax, -EBADFD
    jmp .wret
.wagain:
    mov rax, -EAGAIN
    jmp .wret
.wint:
    mov rax, -EINTR
    jmp .wret
.wfault:
    mov rax, -EFAULT
    jmp .wret
.wend:
    xor eax, eax
.wret:
    sti
    test rbp, rbp               ; qualcosa e' passato: niente errore
    jz .wr1
    xor eax, eax
.wr1:
    push rax
    mov [pbuf], rbp
    lea rdi, [r12 + XF_RESULT]
    lea rsi, [pbuf]
    mov edx, 8
    call copy_to_user
    pop rax
    pop rbp
    pop r15
    pop r14
    jmp .out

; pcm_info: pbuf <- struct snd_pcm_info del PCM 0 (riproduzione)
pcm_info:
    lea rdi, [pbuf]
    mov ecx, PI_SIZE
    xor eax, eax
    rep stosb
    lea rsi, [t_name]
    lea rdi, [pbuf + PI_ID]
    call strcpy
    lea rsi, [t_name]
    lea rdi, [pbuf + PI_NAME]
    call strcpy
    lea rsi, [t_subname]
    lea rdi, [pbuf + PI_SUBNAME]
    call strcpy
    mov dword [pbuf + PI_SUBCOUNT], 1
    mov dword [pbuf + PI_SUBAVAIL], 1
    ret

strcpy:
    lodsb
    stosb
    test al, al
    jnz strcpy
    ret

; hw_setup: hp ha un valore per tutto: la scheda si prepara -> eax = 0 o -EINVAL
hw_setup:
    mov ecx, P_RATE
    call ivval
    mov [a_rate], eax
    mov ecx, P_PSIZE
    call ivval
    mov [a_psize], eax
    shl eax, 2
    mov [a_pbytes], eax
    mov ecx, P_PERIODS
    call ivval
    mov [a_periods], eax
    imul eax, [a_psize]
    mov [a_bsize], rax
    cmp rax, RINGMAX / 4
    ja .bad
    mov edi, [a_rate]
    call set_rate
    cmp eax, [a_rate]
    jne .bad
    mov rax, [a_bsize]          ; boundary: buffer * 2^n, come Linux
.b:
    lea rcx, [rax * 2]
    mov rdx, 0x7FFFFFFFFFFFFFFF
    sub rdx, [a_bsize]
    cmp rcx, rdx
    ja .bok
    mov rax, rcx
    jmp .b
.bok:
    mov [a_boundary], rax
    mov qword [a_start], 1
    mov rax, [a_bsize]
    mov [a_stop], rax
    mov eax, [a_psize]
    mov [ctl_page + MC_AVAIL_MIN], rax
    pushfq
    cli
    call hw_stop
    mov qword [a_hw], 0
    mov qword [st_page + MS_HW], 0
    mov qword [ctl_page + MC_APPL], 0
    mov dword [st_page + MS_STATE], S_SETUP
    popfq
    xor eax, eax
    ret
.bad:
    mov eax, -EINVAL
    ret

; pcm_poll: rdi = file -> eax = eventi
pcm_poll:
    pushfq
    cli
    call hw_sync
    popfq
    mov eax, [st_page + MS_STATE]
    cmp eax, S_DRAINING
    je .none
    cmp eax, S_PREPARED
    jb .err
    cmp eax, S_RUNNING
    je .av
    cmp eax, S_PAUSED
    je .av
    cmp eax, S_PREPARED
    jne .err
.av:
    call avail
    cmp rax, [ctl_page + MC_AVAIL_MIN]
    jl .none
    mov eax, POLLOUT | POLLWRNORM
    ret
.err:
    mov eax, POLLOUT | POLLWRNORM | POLLERR
    ret
.none:
    xor eax, eax
    ret

; ============================================================================
;  Il controllo: /dev/snd/controlC0
; ============================================================================
ctl_poll:
    xor eax, eax                ; nessun evento
    ret

; ctl_ioctl: rdi = file, esi = richiesta, rdx = argomento
ctl_ioctl:
    push rbx
    push r12
    push r13
    mov r12, rdx
    cmp esi, SNDRV_CTL_IOCTL_PVERSION
    je .pversion
    cmp esi, SNDRV_CTL_IOCTL_CARD_INFO
    je .cardinfo
    cmp esi, SNDRV_CTL_IOCTL_PCM_NEXT_DEVICE
    je .nextdev
    cmp esi, SNDRV_CTL_IOCTL_PCM_INFO
    je .pcminfo
    cmp esi, SNDRV_CTL_IOCTL_PCM_PREFER_SUBDEVICE
    je .zero
    cmp esi, SNDRV_CTL_IOCTL_SUBSCRIBE_EVENTS
    je .subscribe
    cmp esi, SNDRV_CTL_IOCTL_POWER_STATE
    je .power
    cmp esi, SNDRV_CTL_IOCTL_RAWMIDI_NEXT_DEVICE
    je .none
    cmp esi, SNDRV_CTL_IOCTL_HWDEP_NEXT_DEVICE
    je .none
    cmp esi, SNDRV_CTL_IOCTL_UMP_NEXT_DEVICE
    je .none
    cmp esi, SNDRV_CTL_IOCTL_ELEM_LIST
    je .elist
    cmp esi, SNDRV_CTL_IOCTL_ELEM_INFO
    je .einfo
    cmp esi, SNDRV_CTL_IOCTL_ELEM_READ
    je .eread
    cmp esi, SNDRV_CTL_IOCTL_ELEM_WRITE
    je .ewrite
    cmp esi, SNDRV_CTL_IOCTL_TLV_READ
    je .enxio
    mov rax, -ENOTTY
    jmp .out
.enxio:
    mov rax, -ENXIO
    jmp .out
.enoent:
    mov rax, -ENOENT
    jmp .out
.fault:
    mov rax, -EFAULT
    jmp .out
.zero:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret
.put:                           ; cbuf (ecx byte) -> utente
    mov rdi, r12
    lea rsi, [cbuf]
    mov edx, ecx
    call copy_to_user
    test rax, rax
    jnz .fault
    jmp .zero
.get:
    lea rdi, [cbuf]
    mov rsi, r12
    mov edx, ecx
    call copy_from_user
    test rax, rax
    jnz .getf
    clc
    ret
.getf:
    stc
    ret

.pversion:
    mov dword [cbuf], SNDRV_CTL_VERSION
    mov ecx, 4
    jmp .put
.power:
    mov dword [cbuf], 0         ; D0
    mov ecx, 4
    jmp .put
.none:
    mov dword [cbuf], -1
    mov ecx, 4
    jmp .put
.subscribe:
    mov ecx, 4
    call .get
    jc .fault
    cmp dword [cbuf], 0
    jge .zero
    mov dword [cbuf], 0
    mov ecx, 4
    jmp .put
.nextdev:
    mov ecx, 4
    call .get
    jc .fault
    mov eax, -1
    cmp dword [cbuf], 0
    jge .nd
    xor eax, eax
.nd:
    mov [cbuf], eax
    mov ecx, 4
    jmp .put
.cardinfo:
    lea rdi, [cbuf]
    mov ecx, CC_SIZE
    xor eax, eax
    rep stosb
    lea rsi, [t_cid]
    lea rdi, [cbuf + CC_ID]
    call strcpy
    lea rsi, [t_driver]
    lea rdi, [cbuf + CC_DRIVER]
    call strcpy
    lea rsi, [t_name]
    lea rdi, [cbuf + CC_NAME]
    call strcpy
    lea rsi, [t_long]
    lea rdi, [cbuf + CC_LONGNAME]
    call strcpy
    lea rsi, [t_name]
    lea rdi, [cbuf + CC_MIXERNAME]
    call strcpy
    mov ecx, CC_SIZE
    jmp .put
.pcminfo:
    mov ecx, PI_SIZE
    call .get
    jc .fault
    cmp dword [cbuf + PI_DEVICE], 0
    jne .enxio
    cmp dword [cbuf + PI_STREAM], 0
    jne .enoent
    call pcm_info
    lea rsi, [pbuf]
    lea rdi, [cbuf]
    mov ecx, PI_SIZE
    rep movsb
    mov ecx, PI_SIZE
    jmp .put

.elist:
    mov ecx, EL_SIZE
    call .get
    jc .fault
    mov dword [cbuf + EL_COUNT], MIXN
    mov eax, MIXN
    sub eax, [cbuf + EL_OFFSET]
    jge .el1
    xor eax, eax
.el1:
    cmp eax, [cbuf + EL_SPACE]
    jbe .el2
    mov eax, [cbuf + EL_SPACE]
.el2:
    mov [cbuf + EL_USED], eax
    mov r13d, eax
    xor ebx, ebx
.el3:
    cmp ebx, r13d
    jae .el4
    lea ecx, [rbx + 1]
    add ecx, [cbuf + EL_OFFSET]
    lea rdi, [cbuf + 256]
    call elem_id
    mov rdi, [cbuf + EL_PIDS]
    mov eax, ebx
    shl eax, 6                  ; EI_SIZE
    add rdi, rax
    lea rsi, [cbuf + 256]
    mov edx, EI_SIZE
    call copy_to_user
    test rax, rax
    jnz .fault
    inc ebx
    jmp .el3
.el4:
    mov ecx, EL_SIZE
    jmp .put

.einfo:
    mov ecx, EF_SIZE
    call .get
    jc .fault
    call elem_find
    jc .enoent
    mov ebx, eax
    mov ecx, eax
    lea rdi, [cbuf]
    call elem_id
    lea rdi, [cbuf + EF_TYPE]
    mov ecx, EF_SIZE - EF_TYPE
    xor eax, eax
    rep stosb
    imul eax, ebx, MIXSZ
    lea rsi, [mixer - MIXSZ]
    add rsi, rax
    mov dword [cbuf + EF_ACCESS], 3     ; lettura e scrittura
    mov qword [cbuf + EF_VALUE], 0      ; min
    cmp dword [rsi + 48], 0
    jne .eisw
    mov dword [cbuf + EF_TYPE], 2       ; INTEGER
    mov dword [cbuf + EF_COUNT], 2
    mov qword [cbuf + EF_VALUE + 8], 31 ; max
    jmp .eiput
.eisw:
    mov dword [cbuf + EF_TYPE], 1       ; BOOLEAN
    mov dword [cbuf + EF_COUNT], 1
    mov qword [cbuf + EF_VALUE + 8], 1
.eiput:
    mov ecx, EF_SIZE
    jmp .put

.eread:
    mov ecx, EV_SIZE
    call .get
    jc .fault
    call elem_find
    jc .enoent
    mov ebx, eax
    mov ecx, eax
    lea rdi, [cbuf]
    call elem_id
    lea rdi, [cbuf + EV_VALUE]
    mov ecx, 32
    xor eax, eax
    rep stosb
    imul eax, ebx, MIXSZ
    lea rsi, [mixer - MIXSZ]
    add rsi, rax
    mov edx, [nam_port]
    add edx, [rsi + 44]
    in ax, dx
    movzx eax, ax
    cmp dword [rsi + 48], 0
    jne .ersw
    mov ecx, eax                ; volume = 31 - attenuazione
    shr ecx, 8
    and ecx, 31
    neg ecx
    add ecx, 31
    mov [cbuf + EV_VALUE], rcx
    and eax, 31
    neg eax
    add eax, 31
    mov [cbuf + EV_VALUE + 8], rax
    jmp .erput
.ersw:
    xor ecx, ecx
    test eax, 0x8000
    setz cl
    mov [cbuf + EV_VALUE], rcx
.erput:
    mov ecx, EV_SIZE
    jmp .put

.ewrite:
    mov ecx, EV_SIZE
    call .get
    jc .fault
    call elem_find
    jc .enoent
    imul eax, eax, MIXSZ
    lea rsi, [mixer - MIXSZ]
    add rsi, rax
    mov edx, [nam_port]
    add edx, [rsi + 44]
    in ax, dx
    movzx eax, ax
    cmp dword [rsi + 48], 0
    jne .ewsw
    and eax, 0x8000
    mov rcx, [cbuf + EV_VALUE]
    call vol_att
    shl ecx, 8
    or eax, ecx
    mov rcx, [cbuf + EV_VALUE + 8]
    call vol_att
    or eax, ecx
    jmp .ewout
.ewsw:
    and eax, ~0x8000
    cmp qword [cbuf + EV_VALUE], 0
    jne .ewout
    or eax, 0x8000
.ewout:
    out dx, ax
    jmp .zero

; vol_att: rcx = volume 0..31 -> ecx = attenuazione
vol_att:
    test rcx, rcx
    jns .a
    xor ecx, ecx
.a:
    cmp rcx, 31
    jbe .b
    mov ecx, 31
.b:
    neg ecx
    add ecx, 31
    ret

; elem_id: ecx = numid (1..), rdi = struct snd_ctl_elem_id da riempire
elem_id:
    push rcx
    push rdi
    mov ecx, EI_SIZE
    xor eax, eax
    rep stosb
    pop rdi
    pop rcx
    mov [rdi + EI_NUMID], ecx
    mov dword [rdi + EI_IFACE], 2       ; MIXER
    cmp ecx, MIXN
    ja .r
    imul eax, ecx, MIXSZ
    lea rsi, [mixer - MIXSZ]
    add rsi, rax
    push rdi
    lea rdi, [rdi + EI_NAME]
    mov ecx, 44
    rep movsb
    pop rdi
.r:
    ret

; elem_find: cbuf comincia con un elem_id -> eax = numid, CF se non c'e'
elem_find:
    mov eax, [cbuf + EI_NUMID]
    test eax, eax
    jz .name
    cmp eax, MIXN
    ja .no
    clc
    ret
.name:
    cmp dword [cbuf + EI_IFACE], 2
    jne .no
    mov edx, 1
.n:
    imul eax, edx, MIXSZ
    lea rsi, [mixer - MIXSZ]
    add rsi, rax
    lea rdi, [cbuf + EI_NAME]
    mov ecx, 44
    repe cmpsb
    je .yes
    inc edx
    cmp edx, MIXN
    jbe .n
.no:
    stc
    ret
.yes:
    mov eax, edx
    clc
    ret

; ============================================================================
;  /dev/mixer: il mixer OSS (SOUND_MIXER_*), volume generale e PCM
; ============================================================================
; mixer_ioctl: rdi = file, esi = richiesta, rdx = argomento
mixer_ioctl:
    push r12
    mov r12, rdx
    cmp byte [audio_present], 0
    je .nodev
    mov eax, esi
    cmp eax, 0x80044DFE         ; READ_DEVMASK: volume (0) e pcm (4)
    je .devmask
    cmp eax, 0x80044DFB         ; READ_STEREODEVS
    je .devmask
    cmp eax, 0x80044DFD         ; READ_RECMASK
    je .zero_int
    cmp eax, 0x80044DFF         ; READ_RECSRC
    je .zero_int
    cmp eax, 0x80044DFC         ; READ_CAPS
    je .zero_int
    cmp eax, 0x80044D76         ; OSS_GETVERSION
    je .version
    cmp eax, 0x805C4D65         ; SOUND_MIXER_INFO
    je .info
    cmp eax, 0x80044D00         ; READ_VOLUME
    je .rmaster
    cmp eax, 0x80044D04         ; READ_PCM
    je .rpcm
    cmp eax, 0xC0044D00         ; WRITE_VOLUME
    je .wmaster
    cmp eax, 0xC0044D04         ; WRITE_PCM
    je .wpcm
    and eax, 0xFFFF00FF         ; altri canali: non ci sono
    cmp eax, 0x80044D00
    je .inval
    cmp eax, 0xC0044D00
    je .inval
    mov rax, -ENOTTY
    jmp .out
.nodev:
    mov rax, -19
    jmp .out
.inval:
    mov rax, -EINVAL
    jmp .out
.devmask:
    mov eax, 0x11
    jmp .putint
.zero_int:
    xor eax, eax
    jmp .putint
.version:
    mov eax, 0x030802
    jmp .putint
.info:
    lea rdi, [cbuf]
    mov ecx, 92
    xor eax, eax
    rep stosb
    lea rsi, [t_oss]
    lea rdi, [cbuf]
    call strcpy
    lea rsi, [t_name]
    lea rdi, [cbuf + 16]
    call strcpy
    mov rdi, r12
    lea rsi, [cbuf]
    mov edx, 92
    call copy_to_user
    jmp .done
.rmaster:
    mov edx, NAM_MASTER
    jmp .read
.rpcm:
    mov edx, NAM_PCMOUT
.read:                          ; attenuazione 0..31 -> 0..100 per canale
    add edx, [nam_port]
    in ax, dx
    movzx ecx, ax
    test ecx, 0x8000
    jnz .muted
    mov eax, ecx
    and eax, 31
    call att_pct
    mov r8d, eax
    mov eax, ecx
    shr eax, 8
    and eax, 31
    call att_pct
    shl r8d, 8
    or eax, r8d
    jmp .putint
.muted:
    xor eax, eax
    jmp .putint
.wmaster:
    mov r8d, NAM_MASTER
    jmp .write
.wpcm:
    mov r8d, NAM_PCMOUT
.write:
    lea rdi, [cbuf]
    mov rsi, r12
    mov edx, 4
    push r8
    call copy_from_user
    pop r8
    test rax, rax
    jnz .fault
    mov ecx, [cbuf]
    movzx eax, cl               ; sinistra
    call pct_att
    mov r9d, eax
    movzx eax, ch               ; destra
    call pct_att
    shl r9d, 8
    or eax, r9d
    mov edx, [nam_port]
    add edx, r8d
    out dx, ax
    jmp .rmaster_again
.rmaster_again:                 ; come Linux: risponde con il valore impostato
    mov edx, r8d
    jmp .read
.putint:
    mov [cbuf], eax
    mov rdi, r12
    lea rsi, [cbuf]
    mov edx, 4
    call copy_to_user
.done:
    test rax, rax
    jnz .fault
    xor eax, eax
    jmp .out
.fault:
    mov rax, -EFAULT
.out:
    pop r12
    ret

; att_pct: eax = attenuazione 0..31 -> eax = 0..100
att_pct:
    neg eax
    add eax, 31
    imul eax, 100
    add eax, 15
    xor edx, edx
    push rcx
    mov ecx, 31
    div ecx
    pop rcx
    ret
; pct_att: eax = 0..100 -> eax = attenuazione 0..31
pct_att:
    cmp eax, 100
    jbe .a
    mov eax, 100
.a:
    imul eax, 31
    add eax, 50
    xor edx, edx
    push rcx
    mov ecx, 100
    div ecx
    pop rcx
    neg eax
    add eax, 31
    ret
