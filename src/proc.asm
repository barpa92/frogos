; =============================================================================
;  Frog OS - proc.asm: un /proc minimo, compatibile con quello di Linux
;    /proc/<pid>/{stat,status,cmdline,exe}  per ogni processo (ps, top)
;    /proc/{meminfo,stat,uptime,loadavg,version,mounts} e /proc/self
;  /proc e' una directory normale del VFS: le cartelle dei processi le crea e
;  le toglie lo scheduler. Il contenuto di un file viene generato all'open
;  (una "fotografia" letta poi dal file aperto).
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"

extern ext2_emit_mounts, gui_emit, kbd_layout, keytab_cur, font
global emit_str, emit_dec
extern nic_present, nic_rx_bytes, nic_rx_packets, nic_tx_bytes, nic_tx_packets, nic_tx_drops
extern kmalloc, kfree, inode_new, inode_put, dir_add, dir_remove, mknode_path
extern namei, root_inode, task_list, ticks, proc_pid
extern pmm_usable_frames, pmm_free_frames

; tipi di file di /proc (I_RDEV degli inode con I_DEV = DEV_PROC)
PK_STAT     equ 1
PK_CMDLINE  equ 2
PK_STATUS   equ 3
PK_MEMINFO  equ 4
PK_UPTIME   equ 5
PK_CPUSTAT  equ 6
PK_LOADAVG  equ 7
PK_VERSION  equ 8
PK_MOUNTS   equ 9
PK_NETDEV   equ 10
PK_CPUINFO  equ 11
PK_GUI      equ 12
PK_KBD      equ 13
PK_KEYMAP   equ 14
PK_FONT     equ 15
PK_EXE      equ 16              ; link /proc/<pid>/exe
GEN_SIZE    equ 4096

section .bss
global cpu_user, cpu_sys, cpu_idle
proc_root:  resq 1
cpu_user:   resq 1              ; tick per categoria, contati dal timer
cpu_sys:    resq 1
cpu_idle:   resq 1
namebuf:    resb 24

section .rodata
s_proc:     db "proc", 0
s_stat:     db "stat", 0
s_status:   db "status", 0
s_cmdline:  db "cmdline", 0
s_exe:      db "exe", 0
align 8
globals:    dq g1, PK_MEMINFO, g2, PK_CPUSTAT, g3, PK_UPTIME, g4, PK_LOADAVG
            dq g5, PK_VERSION, g6, PK_MOUNTS, g7, PK_NETDEV, g8, PK_CPUINFO, g9, PK_GUI, g10, PK_KBD, g11, PK_KEYMAP, g12, PK_FONT, 0
g10: db "proc/kbd", 0
g11: db "proc/keymap", 0
g12: db "proc/font", 0
g9: db "proc/gui", 0
g7: db "proc/net/dev", 0
g8: db "proc/cpuinfo", 0
s_procnet:  db "proc/net", 0
t_netdev:   db "Inter-|   Receive                                                |  Transmit", 10
            db " face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed", 10
            db "    lo: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0", 10, 0
t_eth0:     db "  eth0: ", 0
t_z6:       db " 0 0 0 0 0 0 ", 0
t_z1:       db " 0 ", 0
t_z4:       db " 0 0 0 0", 10, 0
t_cpuinfo:  db "processor", 9, ": 0", 10, "vendor_id", 9, ": FrogVirtual", 10
            db "model name", 9, ": CPU x86-64 (Frog OS)", 10, "cpu cores", 9, ": 1", 10
            db "flags", 9, 9, ": fpu sse sse2 syscall nx lm", 10, 10, 0
g1: db "proc/meminfo", 0
g2: db "proc/stat", 0
g3: db "proc/uptime", 0
g4: db "proc/loadavg", 0
g5: db "proc/version", 0
g6: db "proc/mounts", 0
s_self:     db "proc/self", 0
s_selfpath: db "/proc/self", 0

t_version:  db "Frog version 6.1.0-frog-0.15 (frog@frog) (nasm) #15 Frog OS 0.15", 10, 0
t_mounts:   db "rootfs / rootfs rw 0 0", 10, "proc /proc proc rw 0 0", 10, 0
t_memtotal: db "MemTotal:       ", 0
t_memfree:  db " kB", 10, "MemFree:        ", 0
t_memavail: db " kB", 10, "MemAvailable:   ", 0
t_memrest:  db " kB", 10, "Buffers:               0 kB", 10, "Cached:                0 kB", 10
            db "SwapCached:            0 kB", 10, "SwapTotal:             0 kB", 10
            db "SwapFree:              0 kB", 10, "Shmem:                 0 kB", 10, 0
t_cpu:      db "cpu  ", 0
t_cpu0:     db "cpu0 ", 0
t_btime:    db "btime 0", 10, "processes ", 0
t_running:  db 10, "procs_running ", 0
t_blocked:  db 10, "procs_blocked 0", 10, 0
t_zeros6:   db " 0 0 0 0 0 0", 10, 0
t_load:     db "0.00 0.00 0.00 ", 0
t_name:     db "Name:", 9, 0
t_state:    db 10, "State:", 9, 0
t_tgid:     db 10, "Tgid:", 9, 0
t_pid:      db 10, "Pid:", 9, 0
t_ppid:     db 10, "PPid:", 9, 0
t_ids:      db 10, "Uid:", 9, "0", 9, "0", 9, "0", 9, "0", 10, "Gid:", 9, "0", 9, "0", 9, "0", 9, "0", 10
            db "VmRSS:", 9, 0
t_threads:  db " kB", 10, "Threads:", 9, "1", 10, 0
t_stat_mid: db " 0 -1 4194560 0 0 0 0 ", 0
t_stat_pri: db " 0 0 20 0 1 0 ", 0
t_stat_end: db " 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0", 10, 0
state_chars: db "?RSZ"
state_words: dq 0, w_r, w_s, w_z
w_r: db " (running)", 0
w_s: db " (sleeping)", 0
w_z: db " (zombie)", 0

section .text
global proc_init, proc_add_task, proc_remove_task, proc_generate, proc_self_target

; ----------------------------------------------------------------------------
;  Scrittura nel buffer: rdi = cursore, che avanza
; ----------------------------------------------------------------------------
emit_str:                       ; rsi = stringa
    lodsb
    test al, al
    jz .out
    stosb
    jmp emit_str
.out:
    ret

emit_dec:                       ; rax = numero
    push rbx
    mov rbx, rsp
    sub rsp, 24
    mov rcx, 10
.d:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rbx
    mov [rbx], dl
    test rax, rax
    jnz .d
.c:
    lea rax, [rsp + 24]
    cmp rbx, rax
    jae .done
    mov al, [rbx]
    stosb
    inc rbx
    jmp .c
.done:
    add rsp, 24
    pop rbx
    ret

emit_sp:
    mov al, ' '
    stosb
    ret

; emit_hundredths: rax = tick (centesimi di secondo) -> "S.CC"
emit_hundredths:
    xor edx, edx
    mov ecx, 100
    div rcx
    push rdx
    call emit_dec
    mov al, '.'
    stosb
    pop rax
    cmp eax, 10
    jae .two
    mov byte [rdi], '0'
    inc rdi
.two:
    jmp emit_dec

; ----------------------------------------------------------------------------
proc_init:
    push rbx
    push r12
    mov rdi, s_proc
    mov esi, S_IFDIR | 0o555
    xor edx, edx
    xor ecx, ecx
    call mknode_path
    mov rdi, s_proc
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    mov [proc_root], rax
    mov rdi, s_procnet          ; /proc/net
    mov esi, S_IFDIR | 0o555
    xor edx, edx
    xor ecx, ecx
    call mknode_path
    mov rbx, globals
.g:
    mov r12, [rbx]
    test r12, r12
    jz .self
    mov rdi, r12
    mov esi, S_IFREG | 0o444
    xor edx, edx
    xor ecx, ecx
    call mknode_path
    mov rdi, r12
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    mov qword [rax + I_DEV], DEV_PROC
    mov rcx, [rbx + 8]
    mov [rax + I_RDEV], rcx
    add rbx, 16
    jmp .g
.self:                          ; link "self": la destinazione cambia per processo
    mov rdi, s_self
    mov esi, S_IFLNK | 0o777
    mov rdx, s_proc             ; dati provvisori, riscritti a ogni uso
    mov ecx, 1
    call mknode_path
    mov rdi, s_self
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    mov qword [rax + I_DEV], DEV_PROC
    mov rbx, rax
    mov edi, 24
    call kmalloc
    test rax, rax
    jz .out
    mov rdi, [rbx + I_DATA]     ; via il buffer provvisorio
    mov [rbx + I_DATA], rax
    mov qword [rbx + I_CAP], 24
    call kfree
.out:
    pop r12
    pop rbx
    ret

; proc_self_target: rdi = link di /proc -> riscrive la destinazione:
; "<pid>" per /proc/self, il percorso del programma per /proc/<pid>/exe
proc_self_target:
    cmp qword [rdi + I_RDEV], PK_EXE
    je .exe
    push rdi
    mov rdx, rdi
    mov rdi, [rdx + I_DATA]
    mov rax, [proc_pid]
    call emit_dec
    mov byte [rdi], 0
    pop rdx
    sub rdi, [rdx + I_DATA]
    mov [rdx + I_SIZE], rdi
    ret
.exe:                           ; vuoto (-> ENOENT) se il processo non c'e' piu'
    mov rdx, rdi
    mov rdi, [rdx + I_DATA]
    mov rcx, [rdx + I_PARENT]
    test rcx, rcx
    jz .end
    mov rcx, [rcx + T_LEADER]
    test rcx, rcx
    jz .end
    lea rsi, [rcx + T_EXE]
    call emit_str
.end:
    mov byte [rdi], 0
    sub rdi, [rdx + I_DATA]
    mov [rdx + I_SIZE], rdi
    ret

; ----------------------------------------------------------------------------
; proc_add_task: rdi = task -> crea /proc/<pid> con stat, status, cmdline
proc_add_task:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rax, [proc_root]
    test rax, rax
    jz .out
    mov edi, S_IFDIR | 0o555
    call inode_new
    test rax, rax
    jz .out
    mov r12, rax
    mov rax, [proc_root]
    mov [r12 + I_PARENT], rax
    mov rdi, namebuf
    mov rax, [rbx + T_PID]
    call emit_dec
    mov rdx, rdi
    sub rdx, namebuf
    mov rdi, [proc_root]
    mov rsi, namebuf
    mov rcx, r12
    call dir_add
    test rax, rax
    jnz .free_dir
    mov [rbx + T_PROCDIR], r12
%macro PFILE 2
    mov edi, S_IFREG | 0o444
    call inode_new
    test rax, rax
    jz .out
    mov qword [rax + I_DEV], DEV_PROC
    mov qword [rax + I_RDEV], %2
    mov [rax + I_PARENT], rbx   ; il task di cui parla il file
    mov rdi, r12
    mov rsi, %1
    mov edx, %1 %+ _len
    mov rcx, rax
    call dir_add
%endmacro
    PFILE s_stat, PK_STAT
    PFILE s_status, PK_STATUS
    PFILE s_cmdline, PK_CMDLINE
    mov edi, S_IFLNK | 0o777    ; exe: link generato a ogni uso
    call inode_new
    test rax, rax
    jz .out
    mov r13, rax
    mov qword [r13 + I_DEV], DEV_PROC
    mov qword [r13 + I_RDEV], PK_EXE
    mov [r13 + I_PARENT], rbx
    mov edi, 256
    call kmalloc
    test rax, rax
    jz .noexe
    mov [r13 + I_DATA], rax
    mov qword [r13 + I_CAP], 256
    mov rdi, r12
    mov rsi, s_exe
    mov edx, 3
    mov rcx, r13
    call dir_add
    jmp .out
.noexe:
    mov rdi, r13
    call kfree
    jmp .out
.free_dir:
    mov rdi, r12
    call kfree
.out:
    pop r13
    pop r12
    pop rbx
    ret
s_stat_len equ 4
s_status_len equ 6
s_cmdline_len equ 7

; proc_remove_task: rdi = task che sta per essere liberato
proc_remove_task:
    push rbx
    push r12
    mov rbx, [rdi + T_PROCDIR]
    test rbx, rbx
    jz .out
.child:
    mov rsi, [rbx + I_CHILDREN]
    test rsi, rsi
    jz .self
    mov rax, [rsi + D_INODE]
    mov qword [rax + I_PARENT], 0       ; il task sparisce: niente piu' dati
    mov rdi, rbx
    call dir_remove
    mov rdi, rax
    call inode_put
    jmp .child
.self:
    mov rdi, [proc_root]
    mov rsi, [rdi + I_CHILDREN]
.find:
    test rsi, rsi
    jz .out
    cmp [rsi + D_INODE], rbx
    je .found
    mov rsi, [rsi + D_NEXT]
    jmp .find
.found:
    call dir_remove
    mov rdi, rax
    call inode_put
.out:
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; count_pages: rdi = PML4 (fisico) -> rax = pagine utente presenti
count_pages:
    xor eax, eax
    test rdi, rdi
    jz .out
    push rbx
    push r12
    push r13
    push r14
    mov rbx, HHDM
    mov r14, 0x000FFFFFFFFFF000
    add rdi, rbx                ; PML4 virtuale
    xor r8d, r8d                ; contatore
    xor ecx, ecx
.l4:
    mov r9, [rdi + rcx*8]
    test r9b, 1
    jz .n4
    and r9, r14
    add r9, rbx
    xor edx, edx
.l3:
    mov r10, [r9 + rdx*8]
    test r10b, 1
    jz .n3
    and r10, r14
    add r10, rbx
    xor r12d, r12d
.l2:
    mov r11, [r10 + r12*8]
    test r11b, 1
    jz .n2
    and r11, r14
    add r11, rbx
    xor r13d, r13d
.l1:
    test byte [r11 + r13*8], 1
    jz .n1
    inc r8
.n1:
    inc r13d
    cmp r13d, 512
    jne .l1
.n2:
    inc r12d
    cmp r12d, 512
    jne .l2
.n3:
    inc edx
    cmp edx, 512
    jne .l3
.n4:
    inc ecx
    cmp ecx, 256
    jne .l4
    mov rax, r8
    pop r14
    pop r13
    pop r12
    pop rbx
.out:
    ret

; ----------------------------------------------------------------------------
; proc_generate: rdi = file appena aperto su /proc -> F_DATA/F_LEN
proc_generate:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov edi, GEN_SIZE
    call kmalloc
    test rax, rax
    jz .out
    mov [rbx + F_DATA], rax
    mov rdi, rax
    mov rcx, [rbx + F_INODE]
    mov r12, [rcx + I_PARENT]   ; task (solo per i file dei processi)
    mov rax, [rcx + I_RDEV]
    cmp eax, PK_MEMINFO
    je .meminfo
    cmp eax, PK_UPTIME
    je .uptime
    cmp eax, PK_CPUSTAT
    je .cpustat
    cmp eax, PK_LOADAVG
    je .loadavg
    cmp eax, PK_VERSION
    je .version
    cmp eax, PK_MOUNTS
    je .mounts
    cmp eax, PK_NETDEV
    je .netdev
    cmp eax, PK_CPUINFO
    je .cpuinfo
    cmp eax, PK_GUI
    je .gui
    cmp eax, PK_KBD
    je .kbd
    cmp eax, PK_KEYMAP
    je .keymap
    cmp eax, PK_FONT
    je .font
    test r12, r12               ; processo gia' raccolto: file vuoto
    jz .done
    cmp eax, PK_STAT
    je .stat
    cmp eax, PK_STATUS
    je .status
    cmp eax, PK_CMDLINE
    je .cmdline
    jmp .done

.version:
    mov rsi, t_version
    call emit_str
    jmp .done
.cpuinfo:
    mov rsi, t_cpuinfo
    call emit_str
    jmp .done
.netdev:                        ; contatori della scheda, nel formato di Linux
    mov rsi, t_netdev
    call emit_str
    cmp qword [nic_present], 0
    je .done
    mov rsi, t_eth0
    call emit_str
    mov rax, [nic_rx_bytes]
    call emit_dec
    call emit_sp
    mov rax, [nic_rx_packets]
    call emit_dec
    mov rsi, t_z6
    call emit_str
    mov rax, [nic_tx_bytes]
    call emit_dec
    call emit_sp
    mov rax, [nic_tx_packets]
    call emit_dec
    mov rsi, t_z1
    call emit_str
    mov rax, [nic_tx_drops]
    call emit_dec
    mov rsi, t_z4
    call emit_str
    jmp .done
.kbd:                           ; layout della tastiera
    mov eax, 'us' | (10 << 16)
    cmp dword [kbd_layout], 0
    je .kbd1
    mov eax, 'it' | (10 << 16)
.kbd1:
    stosd
    dec rdi
    jmp .done
.keymap:                        ; le tabelle del layout (4 livelli x 128 tasti, Unicode)
    mov rsi, [keytab_cur]
    mov ecx, 1024 / 8
    rep movsq
    jmp .done
.font:                          ; il font 8x16 del kernel (256 caratteri, CP437)
    mov rsi, font
    mov ecx, 4096 / 8
    rep movsq
    jmp .done
.gui:                           ; schermo, puntatore e finestre del compositore
    pushfq
    cli
    call gui_emit
    popfq
    jmp .done
.mounts:
    mov rsi, t_mounts
    call emit_str
    call ext2_emit_mounts       ; i dischi montati
    jmp .done
.meminfo:
    mov rsi, t_memtotal
    call emit_str
    mov rax, [pmm_usable_frames]
    shl rax, 2
    call emit_dec
    mov rsi, t_memfree
    call emit_str
    mov rax, [pmm_free_frames]
    shl rax, 2
    call emit_dec
    mov rsi, t_memavail
    call emit_str
    mov rax, [pmm_free_frames]
    shl rax, 2
    call emit_dec
    mov rsi, t_memrest
    call emit_str
    jmp .done
.uptime:
    mov rax, [ticks]
    call emit_hundredths
    call emit_sp
    mov rax, [cpu_idle]
    call emit_hundredths
    mov al, 10
    stosb
    jmp .done
.cpustat:
    mov rsi, t_cpu
    call emit_str
    call emit_cpu_line
    mov rsi, t_cpu0
    call emit_str
    call emit_cpu_line
    mov rsi, t_btime
    call emit_str
    call count_tasks
    mov rax, rdx
    call emit_dec
    mov rsi, t_running
    call emit_str
    call count_tasks
    mov rax, r8
    call emit_dec
    mov rsi, t_blocked
    call emit_str
    jmp .done
.loadavg:
    mov rsi, t_load
    call emit_str
    call count_tasks
    push rdx
    mov rax, r8
    call emit_dec
    mov al, '/'
    stosb
    pop rax
    call emit_dec
    call emit_sp
    mov rax, [proc_pid]
    call emit_dec
    mov al, 10
    stosb
    jmp .done

.stat:                          ; pid (comm) S ppid pgid sid ... (come Linux)
    mov rax, [r12 + T_PID]
    call emit_dec
    mov al, ' '
    stosb
    mov al, '('
    stosb
    lea rsi, [r12 + T_NAME]
    call emit_str
    mov al, ')'
    stosb
    call emit_sp
    call emit_state
    call emit_sp
    call emit_ppid
    call emit_sp
    mov rax, [r12 + T_PGID]
    call emit_dec
    call emit_sp
    mov rax, [r12 + T_SID]
    call emit_dec
    mov rsi, t_stat_mid         ; tty, tpgid, flags, page fault
    call emit_str
    mov rax, [r12 + T_UTIME]
    call emit_dec
    call emit_sp
    mov rax, [r12 + T_STIME]
    call emit_dec
    mov rsi, t_stat_pri         ; cutime cstime priority nice threads itreal
    call emit_str
    mov rax, [r12 + T_START]
    call emit_dec
    call emit_sp
    push rdi
    mov rdi, [r12 + T_CR3]
    call count_pages
    pop rdi
    mov r13, rax
    shl rax, 12
    call emit_dec               ; vsize (byte)
    call emit_sp
    mov rax, r13
    call emit_dec               ; rss (pagine)
    mov rsi, t_stat_end
    call emit_str
    jmp .done
.status:
    mov rsi, t_name
    call emit_str
    lea rsi, [r12 + T_NAME]
    call emit_str
    mov rsi, t_state
    call emit_str
    call emit_state
    mov eax, [r12 + T_STATE]
    and eax, 3
    mov rsi, [state_words + rax*8]
    test rsi, rsi
    jz .st1
    call emit_str
.st1:
    mov rsi, t_tgid
    call emit_str
    mov rax, [r12 + T_PID]
    call emit_dec
    mov rsi, t_pid
    call emit_str
    mov rax, [r12 + T_PID]
    call emit_dec
    mov rsi, t_ppid
    call emit_str
    call emit_ppid
    mov rsi, t_ids
    call emit_str
    push rdi
    mov rdi, [r12 + T_CR3]
    call count_pages
    pop rdi
    shl rax, 2
    call emit_dec
    mov rsi, t_threads
    call emit_str
    jmp .done
.cmdline:
    lea rsi, [r12 + T_CMDLINE]
    mov rcx, [r12 + T_CMDLEN]
    rep movsb

.done:
    mov rax, rdi
    sub rax, [rbx + F_DATA]
    mov [rbx + F_LEN], rax
.out:
    pop r13
    pop r12
    pop rbx
    ret

emit_state:                     ; r12 = task
    mov eax, [r12 + T_STATE]
    and eax, 3
    mov al, [state_chars + rax]
    stosb
    ret

emit_ppid:
    mov rax, [r12 + T_PARENT]
    test rax, rax
    jz .z
    mov rax, [rax + T_PID]
.z:
    jmp emit_dec

; emit_cpu_line: "user nice system idle 0 0 0 0 0 0\n" in tick
emit_cpu_line:
    mov rax, [cpu_user]
    call emit_dec
    mov rsi, t_nice
    call emit_str
    mov rax, [cpu_sys]
    call emit_dec
    call emit_sp
    mov rax, [cpu_idle]
    call emit_dec
    mov rsi, t_zeros6
    jmp emit_str

; count_tasks -> rdx = processi (escluso il task 0), r8 = pronti
count_tasks:
    xor edx, edx
    xor r8d, r8d
    mov rax, [task_list]
.t:
    test rax, rax
    jz .out
    cmp qword [rax + T_PID], 0
    je .n
    inc rdx
    cmp dword [rax + T_STATE], TS_READY
    jne .n
    inc r8
.n:
    mov rax, [rax + T_NEXT]
    jmp .t
.out:
    ret

section .rodata
t_nice: db " 0 ", 0
