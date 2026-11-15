; generato da tools/vp9/vp9gen.py: trasformate inverse 1D di VP9 (specifica 8.7.1)
; rdi = int32 t[N], trasformata sul posto; cambia rax, rcx
vp9_idct4:
    sub rsp, 48
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 16], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 16], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 8], 6270
    imul rcx, [rsp + 24], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 8], 15137
    imul rcx, [rsp + 24], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 24]
    mov [rsp + 8], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 0]
    mov [rsp + 16], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 0]
    mov [rsp + 0], rax
    mov eax, [rsp + 8]
    mov [rdi + 0], eax
    mov eax, [rsp + 16]
    mov [rdi + 4], eax
    mov eax, [rsp + 0]
    mov [rdi + 8], eax
    mov eax, [rsp + 24]
    mov [rdi + 12], eax
    add rsp, 48
    ret

vp9_idct8:
    sub rsp, 80
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    movsxd rax, dword [rdi + 16]
    mov [rsp + 32], rax
    movsxd rax, dword [rdi + 20]
    mov [rsp + 40], rax
    movsxd rax, dword [rdi + 24]
    mov [rsp + 48], rax
    movsxd rax, dword [rdi + 28]
    mov [rsp + 56], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 32], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 32], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    imul rax, [rsp + 16], 6270
    imul rcx, [rsp + 48], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 16], 15137
    imul rcx, [rsp + 48], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 48]
    mov [rsp + 16], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 48]
    mov [rsp + 48], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 0]
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 0]
    mov [rsp + 0], rax
    imul rax, [rsp + 8], 3196
    imul rcx, [rsp + 56], -16069
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    imul rax, [rsp + 8], 16069
    imul rcx, [rsp + 56], 3196
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 13623
    imul rcx, [rsp + 24], -9102
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 40], 9102
    imul rcx, [rsp + 24], 13623
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 8]
    mov [rsp + 40], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 24]
    mov [rsp + 64], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    imul rax, [rsp + 24], 11585
    imul rcx, [rsp + 8], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 24], 11585
    imul rcx, [rsp + 8], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 64]
    mov [rsp + 24], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 64]
    mov [rsp + 64], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 8]
    mov [rsp + 16], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 56]
    mov [rsp + 32], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 40]
    mov [rsp + 0], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov eax, [rsp + 24]
    mov [rdi + 0], eax
    mov eax, [rsp + 16]
    mov [rdi + 4], eax
    mov eax, [rsp + 32]
    mov [rdi + 8], eax
    mov eax, [rsp + 0]
    mov [rdi + 12], eax
    mov eax, [rsp + 40]
    mov [rdi + 16], eax
    mov eax, [rsp + 56]
    mov [rdi + 20], eax
    mov eax, [rsp + 8]
    mov [rdi + 24], eax
    mov eax, [rsp + 64]
    mov [rdi + 28], eax
    add rsp, 80
    ret

vp9_idct16:
    sub rsp, 144
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    movsxd rax, dword [rdi + 16]
    mov [rsp + 32], rax
    movsxd rax, dword [rdi + 20]
    mov [rsp + 40], rax
    movsxd rax, dword [rdi + 24]
    mov [rsp + 48], rax
    movsxd rax, dword [rdi + 28]
    mov [rsp + 56], rax
    movsxd rax, dword [rdi + 32]
    mov [rsp + 64], rax
    movsxd rax, dword [rdi + 36]
    mov [rsp + 72], rax
    movsxd rax, dword [rdi + 40]
    mov [rsp + 80], rax
    movsxd rax, dword [rdi + 44]
    mov [rsp + 88], rax
    movsxd rax, dword [rdi + 48]
    mov [rsp + 96], rax
    movsxd rax, dword [rdi + 52]
    mov [rsp + 104], rax
    movsxd rax, dword [rdi + 56]
    mov [rsp + 112], rax
    movsxd rax, dword [rdi + 60]
    mov [rsp + 120], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 64], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 128], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 64], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    imul rax, [rsp + 32], 6270
    imul rcx, [rsp + 96], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 32], 15137
    imul rcx, [rsp + 96], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 96]
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 96]
    mov [rsp + 96], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 0]
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 0]
    mov [rsp + 0], rax
    imul rax, [rsp + 16], 3196
    imul rcx, [rsp + 112], -16069
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 128], rax
    imul rax, [rsp + 16], 16069
    imul rcx, [rsp + 112], 3196
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    imul rax, [rsp + 80], 13623
    imul rcx, [rsp + 48], -9102
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 80], 9102
    imul rcx, [rsp + 48], 13623
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 16]
    mov [rsp + 80], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    mov rax, [rsp + 112]
    add rax, [rsp + 48]
    mov [rsp + 128], rax
    mov rax, [rsp + 112]
    sub rax, [rsp + 48]
    mov [rsp + 48], rax
    imul rax, [rsp + 48], 11585
    imul rcx, [rsp + 16], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    imul rax, [rsp + 48], 11585
    imul rcx, [rsp + 16], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 128]
    mov [rsp + 48], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 128]
    mov [rsp + 128], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 16]
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 112]
    mov [rsp + 64], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 112]
    mov [rsp + 112], rax
    mov rax, [rsp + 96]
    add rax, [rsp + 80]
    mov [rsp + 0], rax
    mov rax, [rsp + 96]
    sub rax, [rsp + 80]
    mov [rsp + 80], rax
    imul rax, [rsp + 8], 1606
    imul rcx, [rsp + 120], -16305
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    imul rax, [rsp + 8], 16305
    imul rcx, [rsp + 120], 1606
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    imul rax, [rsp + 72], 12665
    imul rcx, [rsp + 56], -10394
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 72], 10394
    imul rcx, [rsp + 56], 12665
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 7723
    imul rcx, [rsp + 88], -14449
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 72], rax
    imul rax, [rsp + 40], 14449
    imul rcx, [rsp + 88], 7723
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 104], 15679
    imul rcx, [rsp + 24], -4756
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    imul rax, [rsp + 104], 4756
    imul rcx, [rsp + 24], 15679
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 96]
    add rax, [rsp + 8]
    mov [rsp + 104], rax
    mov rax, [rsp + 96]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 40]
    add rax, [rsp + 72]
    mov [rsp + 96], rax
    mov rax, [rsp + 40]
    sub rax, [rsp + 72]
    mov [rsp + 72], rax
    mov rax, [rsp + 24]
    add rax, [rsp + 88]
    mov [rsp + 40], rax
    mov rax, [rsp + 24]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 120]
    add rax, [rsp + 56]
    mov [rsp + 24], rax
    mov rax, [rsp + 120]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    imul rax, [rsp + 56], 6270
    imul rcx, [rsp + 8], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    imul rax, [rsp + 56], 15137
    imul rcx, [rsp + 8], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 72], -15137
    imul rcx, [rsp + 88], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 72], -6270
    imul rcx, [rsp + 88], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    mov rax, [rsp + 104]
    add rax, [rsp + 96]
    mov [rsp + 72], rax
    mov rax, [rsp + 104]
    sub rax, [rsp + 96]
    mov [rsp + 96], rax
    mov rax, [rsp + 24]
    add rax, [rsp + 40]
    mov [rsp + 104], rax
    mov rax, [rsp + 24]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov rax, [rsp + 120]
    add rax, [rsp + 88]
    mov [rsp + 24], rax
    mov rax, [rsp + 120]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 56]
    mov [rsp + 120], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    imul rax, [rsp + 56], 11585
    imul rcx, [rsp + 88], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 56], 11585
    imul rcx, [rsp + 88], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 40], 11585
    imul rcx, [rsp + 96], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 11585
    imul rcx, [rsp + 96], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 104]
    mov [rsp + 40], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 104]
    mov [rsp + 104], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 120]
    mov [rsp + 48], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 120]
    mov [rsp + 120], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 88]
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 96]
    mov [rsp + 64], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 96]
    mov [rsp + 96], rax
    mov rax, [rsp + 80]
    add rax, [rsp + 56]
    mov [rsp + 0], rax
    mov rax, [rsp + 80]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    mov rax, [rsp + 112]
    add rax, [rsp + 8]
    mov [rsp + 80], rax
    mov rax, [rsp + 112]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 24]
    mov [rsp + 112], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 72]
    mov [rsp + 16], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 72]
    mov [rsp + 72], rax
    mov eax, [rsp + 40]
    mov [rdi + 0], eax
    mov eax, [rsp + 48]
    mov [rdi + 4], eax
    mov eax, [rsp + 32]
    mov [rdi + 8], eax
    mov eax, [rsp + 64]
    mov [rdi + 12], eax
    mov eax, [rsp + 0]
    mov [rdi + 16], eax
    mov eax, [rsp + 80]
    mov [rdi + 20], eax
    mov eax, [rsp + 112]
    mov [rdi + 24], eax
    mov eax, [rsp + 16]
    mov [rdi + 28], eax
    mov eax, [rsp + 72]
    mov [rdi + 32], eax
    mov eax, [rsp + 24]
    mov [rdi + 36], eax
    mov eax, [rsp + 8]
    mov [rdi + 40], eax
    mov eax, [rsp + 56]
    mov [rdi + 44], eax
    mov eax, [rsp + 96]
    mov [rdi + 48], eax
    mov eax, [rsp + 88]
    mov [rdi + 52], eax
    mov eax, [rsp + 120]
    mov [rdi + 56], eax
    mov eax, [rsp + 104]
    mov [rdi + 60], eax
    add rsp, 144
    ret

vp9_idct32:
    sub rsp, 272
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    movsxd rax, dword [rdi + 16]
    mov [rsp + 32], rax
    movsxd rax, dword [rdi + 20]
    mov [rsp + 40], rax
    movsxd rax, dword [rdi + 24]
    mov [rsp + 48], rax
    movsxd rax, dword [rdi + 28]
    mov [rsp + 56], rax
    movsxd rax, dword [rdi + 32]
    mov [rsp + 64], rax
    movsxd rax, dword [rdi + 36]
    mov [rsp + 72], rax
    movsxd rax, dword [rdi + 40]
    mov [rsp + 80], rax
    movsxd rax, dword [rdi + 44]
    mov [rsp + 88], rax
    movsxd rax, dword [rdi + 48]
    mov [rsp + 96], rax
    movsxd rax, dword [rdi + 52]
    mov [rsp + 104], rax
    movsxd rax, dword [rdi + 56]
    mov [rsp + 112], rax
    movsxd rax, dword [rdi + 60]
    mov [rsp + 120], rax
    movsxd rax, dword [rdi + 64]
    mov [rsp + 128], rax
    movsxd rax, dword [rdi + 68]
    mov [rsp + 136], rax
    movsxd rax, dword [rdi + 72]
    mov [rsp + 144], rax
    movsxd rax, dword [rdi + 76]
    mov [rsp + 152], rax
    movsxd rax, dword [rdi + 80]
    mov [rsp + 160], rax
    movsxd rax, dword [rdi + 84]
    mov [rsp + 168], rax
    movsxd rax, dword [rdi + 88]
    mov [rsp + 176], rax
    movsxd rax, dword [rdi + 92]
    mov [rsp + 184], rax
    movsxd rax, dword [rdi + 96]
    mov [rsp + 192], rax
    movsxd rax, dword [rdi + 100]
    mov [rsp + 200], rax
    movsxd rax, dword [rdi + 104]
    mov [rsp + 208], rax
    movsxd rax, dword [rdi + 108]
    mov [rsp + 216], rax
    movsxd rax, dword [rdi + 112]
    mov [rsp + 224], rax
    movsxd rax, dword [rdi + 116]
    mov [rsp + 232], rax
    movsxd rax, dword [rdi + 120]
    mov [rsp + 240], rax
    movsxd rax, dword [rdi + 124]
    mov [rsp + 248], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 128], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 256], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 128], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 128], rax
    imul rax, [rsp + 64], 6270
    imul rcx, [rsp + 192], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 64], 15137
    imul rcx, [rsp + 192], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 192], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 192]
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 192]
    mov [rsp + 192], rax
    mov rax, [rsp + 256]
    add rax, [rsp + 0]
    mov [rsp + 128], rax
    mov rax, [rsp + 256]
    sub rax, [rsp + 0]
    mov [rsp + 0], rax
    imul rax, [rsp + 32], 3196
    imul rcx, [rsp + 224], -16069
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 256], rax
    imul rax, [rsp + 32], 16069
    imul rcx, [rsp + 224], 3196
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 224], rax
    imul rax, [rsp + 160], 13623
    imul rcx, [rsp + 96], -9102
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    imul rax, [rsp + 160], 9102
    imul rcx, [rsp + 96], 13623
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 256]
    add rax, [rsp + 32]
    mov [rsp + 160], rax
    mov rax, [rsp + 256]
    sub rax, [rsp + 32]
    mov [rsp + 32], rax
    mov rax, [rsp + 224]
    add rax, [rsp + 96]
    mov [rsp + 256], rax
    mov rax, [rsp + 224]
    sub rax, [rsp + 96]
    mov [rsp + 96], rax
    imul rax, [rsp + 96], 11585
    imul rcx, [rsp + 32], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 224], rax
    imul rax, [rsp + 96], 11585
    imul rcx, [rsp + 32], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 256]
    mov [rsp + 96], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 256]
    mov [rsp + 256], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 32]
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 32]
    mov [rsp + 32], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 224]
    mov [rsp + 128], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 224]
    mov [rsp + 224], rax
    mov rax, [rsp + 192]
    add rax, [rsp + 160]
    mov [rsp + 0], rax
    mov rax, [rsp + 192]
    sub rax, [rsp + 160]
    mov [rsp + 160], rax
    imul rax, [rsp + 16], 1606
    imul rcx, [rsp + 240], -16305
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 192], rax
    imul rax, [rsp + 16], 16305
    imul rcx, [rsp + 240], 1606
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 240], rax
    imul rax, [rsp + 144], 12665
    imul rcx, [rsp + 112], -10394
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 144], 10394
    imul rcx, [rsp + 112], 12665
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    imul rax, [rsp + 80], 7723
    imul rcx, [rsp + 176], -14449
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 144], rax
    imul rax, [rsp + 80], 14449
    imul rcx, [rsp + 176], 7723
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 176], rax
    imul rax, [rsp + 208], 15679
    imul rcx, [rsp + 48], -4756
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 80], rax
    imul rax, [rsp + 208], 4756
    imul rcx, [rsp + 48], 15679
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 192]
    add rax, [rsp + 16]
    mov [rsp + 208], rax
    mov rax, [rsp + 192]
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    mov rax, [rsp + 80]
    add rax, [rsp + 144]
    mov [rsp + 192], rax
    mov rax, [rsp + 80]
    sub rax, [rsp + 144]
    mov [rsp + 144], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 176]
    mov [rsp + 80], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 176]
    mov [rsp + 176], rax
    mov rax, [rsp + 240]
    add rax, [rsp + 112]
    mov [rsp + 48], rax
    mov rax, [rsp + 240]
    sub rax, [rsp + 112]
    mov [rsp + 112], rax
    imul rax, [rsp + 112], 6270
    imul rcx, [rsp + 16], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 240], rax
    imul rax, [rsp + 112], 15137
    imul rcx, [rsp + 16], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 144], -15137
    imul rcx, [rsp + 176], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    imul rax, [rsp + 144], -6270
    imul rcx, [rsp + 176], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 176], rax
    mov rax, [rsp + 208]
    add rax, [rsp + 192]
    mov [rsp + 144], rax
    mov rax, [rsp + 208]
    sub rax, [rsp + 192]
    mov [rsp + 192], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 80]
    mov [rsp + 208], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 80]
    mov [rsp + 80], rax
    mov rax, [rsp + 240]
    add rax, [rsp + 176]
    mov [rsp + 48], rax
    mov rax, [rsp + 240]
    sub rax, [rsp + 176]
    mov [rsp + 176], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 112]
    mov [rsp + 240], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 112]
    mov [rsp + 112], rax
    imul rax, [rsp + 112], 11585
    imul rcx, [rsp + 176], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 112], 11585
    imul rcx, [rsp + 176], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 176], rax
    imul rax, [rsp + 80], 11585
    imul rcx, [rsp + 192], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    imul rax, [rsp + 80], 11585
    imul rcx, [rsp + 192], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 192], rax
    mov rax, [rsp + 96]
    add rax, [rsp + 208]
    mov [rsp + 80], rax
    mov rax, [rsp + 96]
    sub rax, [rsp + 208]
    mov [rsp + 208], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 240]
    mov [rsp + 96], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 240]
    mov [rsp + 240], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 176]
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 176]
    mov [rsp + 176], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 192]
    mov [rsp + 128], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 192]
    mov [rsp + 192], rax
    mov rax, [rsp + 160]
    add rax, [rsp + 112]
    mov [rsp + 0], rax
    mov rax, [rsp + 160]
    sub rax, [rsp + 112]
    mov [rsp + 112], rax
    mov rax, [rsp + 224]
    add rax, [rsp + 16]
    mov [rsp + 160], rax
    mov rax, [rsp + 224]
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 48]
    mov [rsp + 224], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 48]
    mov [rsp + 48], rax
    mov rax, [rsp + 256]
    add rax, [rsp + 144]
    mov [rsp + 32], rax
    mov rax, [rsp + 256]
    sub rax, [rsp + 144]
    mov [rsp + 144], rax
    imul rax, [rsp + 8], 804
    imul rcx, [rsp + 248], -16364
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 256], rax
    imul rax, [rsp + 8], 16364
    imul rcx, [rsp + 248], 804
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 248], rax
    imul rax, [rsp + 136], 12140
    imul rcx, [rsp + 120], -11003
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 136], 11003
    imul rcx, [rsp + 120], 12140
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    imul rax, [rsp + 72], 7005
    imul rcx, [rsp + 184], -14811
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 136], rax
    imul rax, [rsp + 72], 14811
    imul rcx, [rsp + 184], 7005
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 184], rax
    imul rax, [rsp + 200], 15426
    imul rcx, [rsp + 56], -5520
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 72], rax
    imul rax, [rsp + 200], 5520
    imul rcx, [rsp + 56], 15426
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 3981
    imul rcx, [rsp + 216], -15893
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 200], rax
    imul rax, [rsp + 40], 15893
    imul rcx, [rsp + 216], 3981
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 216], rax
    imul rax, [rsp + 168], 14053
    imul rcx, [rsp + 88], -8423
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    imul rax, [rsp + 168], 8423
    imul rcx, [rsp + 88], 14053
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 104], 9760
    imul rcx, [rsp + 152], -13160
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 168], rax
    imul rax, [rsp + 104], 13160
    imul rcx, [rsp + 152], 9760
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 152], rax
    imul rax, [rsp + 232], 16207
    imul rcx, [rsp + 24], -2404
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 104], rax
    imul rax, [rsp + 232], 2404
    imul rcx, [rsp + 24], 16207
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 256]
    add rax, [rsp + 8]
    mov [rsp + 232], rax
    mov rax, [rsp + 256]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 72]
    add rax, [rsp + 136]
    mov [rsp + 256], rax
    mov rax, [rsp + 72]
    sub rax, [rsp + 136]
    mov [rsp + 136], rax
    mov rax, [rsp + 200]
    add rax, [rsp + 40]
    mov [rsp + 72], rax
    mov rax, [rsp + 200]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov rax, [rsp + 104]
    add rax, [rsp + 168]
    mov [rsp + 200], rax
    mov rax, [rsp + 104]
    sub rax, [rsp + 168]
    mov [rsp + 168], rax
    mov rax, [rsp + 24]
    add rax, [rsp + 152]
    mov [rsp + 104], rax
    mov rax, [rsp + 24]
    sub rax, [rsp + 152]
    mov [rsp + 152], rax
    mov rax, [rsp + 216]
    add rax, [rsp + 88]
    mov [rsp + 24], rax
    mov rax, [rsp + 216]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 184]
    mov [rsp + 216], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 184]
    mov [rsp + 184], rax
    mov rax, [rsp + 248]
    add rax, [rsp + 120]
    mov [rsp + 56], rax
    mov rax, [rsp + 248]
    sub rax, [rsp + 120]
    mov [rsp + 120], rax
    imul rax, [rsp + 120], 3196
    imul rcx, [rsp + 8], -16069
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 248], rax
    imul rax, [rsp + 120], 16069
    imul rcx, [rsp + 8], 3196
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 168], -9102
    imul rcx, [rsp + 152], 13623
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    imul rax, [rsp + 168], -13623
    imul rcx, [rsp + 152], -9102
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 152], rax
    imul rax, [rsp + 88], 13623
    imul rcx, [rsp + 40], -9102
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 168], rax
    imul rax, [rsp + 88], 9102
    imul rcx, [rsp + 40], 13623
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    imul rax, [rsp + 136], -16069
    imul rcx, [rsp + 184], 3196
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 136], -3196
    imul rcx, [rsp + 184], -16069
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 184], rax
    mov rax, [rsp + 232]
    add rax, [rsp + 256]
    mov [rsp + 136], rax
    mov rax, [rsp + 232]
    sub rax, [rsp + 256]
    mov [rsp + 256], rax
    mov rax, [rsp + 200]
    add rax, [rsp + 72]
    mov [rsp + 232], rax
    mov rax, [rsp + 200]
    sub rax, [rsp + 72]
    mov [rsp + 72], rax
    mov rax, [rsp + 104]
    add rax, [rsp + 24]
    mov [rsp + 200], rax
    mov rax, [rsp + 104]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 216]
    mov [rsp + 104], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 216]
    mov [rsp + 216], rax
    mov rax, [rsp + 248]
    add rax, [rsp + 184]
    mov [rsp + 56], rax
    mov rax, [rsp + 248]
    sub rax, [rsp + 184]
    mov [rsp + 184], rax
    mov rax, [rsp + 152]
    add rax, [rsp + 168]
    mov [rsp + 248], rax
    mov rax, [rsp + 152]
    sub rax, [rsp + 168]
    mov [rsp + 168], rax
    mov rax, [rsp + 120]
    add rax, [rsp + 40]
    mov [rsp + 152], rax
    mov rax, [rsp + 120]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 88]
    mov [rsp + 120], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    imul rax, [rsp + 88], 6270
    imul rcx, [rsp + 184], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    imul rax, [rsp + 88], 15137
    imul rcx, [rsp + 184], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 184], rax
    imul rax, [rsp + 168], -15137
    imul rcx, [rsp + 40], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 168], -6270
    imul rcx, [rsp + 40], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    imul rax, [rsp + 216], 6270
    imul rcx, [rsp + 256], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 168], rax
    imul rax, [rsp + 216], 15137
    imul rcx, [rsp + 256], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 256], rax
    imul rax, [rsp + 72], -15137
    imul rcx, [rsp + 24], 6270
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 216], rax
    imul rax, [rsp + 72], -6270
    imul rcx, [rsp + 24], -15137
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 136]
    add rax, [rsp + 232]
    mov [rsp + 72], rax
    mov rax, [rsp + 136]
    sub rax, [rsp + 232]
    mov [rsp + 232], rax
    mov rax, [rsp + 104]
    add rax, [rsp + 200]
    mov [rsp + 136], rax
    mov rax, [rsp + 104]
    sub rax, [rsp + 200]
    mov [rsp + 200], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 248]
    mov [rsp + 104], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 248]
    mov [rsp + 248], rax
    mov rax, [rsp + 120]
    add rax, [rsp + 152]
    mov [rsp + 56], rax
    mov rax, [rsp + 120]
    sub rax, [rsp + 152]
    mov [rsp + 152], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 40]
    mov [rsp + 120], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov rax, [rsp + 184]
    add rax, [rsp + 88]
    mov [rsp + 8], rax
    mov rax, [rsp + 184]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 168]
    add rax, [rsp + 24]
    mov [rsp + 184], rax
    mov rax, [rsp + 168]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    mov rax, [rsp + 256]
    add rax, [rsp + 216]
    mov [rsp + 168], rax
    mov rax, [rsp + 256]
    sub rax, [rsp + 216]
    mov [rsp + 216], rax
    imul rax, [rsp + 216], 11585
    imul rcx, [rsp + 24], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 256], rax
    imul rax, [rsp + 216], 11585
    imul rcx, [rsp + 24], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    imul rax, [rsp + 88], 11585
    imul rcx, [rsp + 40], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 216], rax
    imul rax, [rsp + 88], 11585
    imul rcx, [rsp + 40], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    imul rax, [rsp + 152], 11585
    imul rcx, [rsp + 248], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 152], 11585
    imul rcx, [rsp + 248], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 248], rax
    imul rax, [rsp + 200], 11585
    imul rcx, [rsp + 232], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 152], rax
    imul rax, [rsp + 200], 11585
    imul rcx, [rsp + 232], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 232], rax
    mov rax, [rsp + 80]
    add rax, [rsp + 136]
    mov [rsp + 200], rax
    mov rax, [rsp + 80]
    sub rax, [rsp + 136]
    mov [rsp + 136], rax
    mov rax, [rsp + 96]
    add rax, [rsp + 56]
    mov [rsp + 80], rax
    mov rax, [rsp + 96]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 8]
    mov [rsp + 96], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 168]
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 168]
    mov [rsp + 168], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 24]
    mov [rsp + 128], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    mov rax, [rsp + 160]
    add rax, [rsp + 40]
    mov [rsp + 0], rax
    mov rax, [rsp + 160]
    sub rax, [rsp + 40]
    mov [rsp + 40], rax
    mov rax, [rsp + 224]
    add rax, [rsp + 248]
    mov [rsp + 160], rax
    mov rax, [rsp + 224]
    sub rax, [rsp + 248]
    mov [rsp + 248], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 232]
    mov [rsp + 224], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 232]
    mov [rsp + 232], rax
    mov rax, [rsp + 144]
    add rax, [rsp + 152]
    mov [rsp + 32], rax
    mov rax, [rsp + 144]
    sub rax, [rsp + 152]
    mov [rsp + 152], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 88]
    mov [rsp + 144], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 216]
    mov [rsp + 48], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 216]
    mov [rsp + 216], rax
    mov rax, [rsp + 112]
    add rax, [rsp + 256]
    mov [rsp + 16], rax
    mov rax, [rsp + 112]
    sub rax, [rsp + 256]
    mov [rsp + 256], rax
    mov rax, [rsp + 192]
    add rax, [rsp + 184]
    mov [rsp + 112], rax
    mov rax, [rsp + 192]
    sub rax, [rsp + 184]
    mov [rsp + 184], rax
    mov rax, [rsp + 176]
    add rax, [rsp + 120]
    mov [rsp + 192], rax
    mov rax, [rsp + 176]
    sub rax, [rsp + 120]
    mov [rsp + 120], rax
    mov rax, [rsp + 240]
    add rax, [rsp + 104]
    mov [rsp + 176], rax
    mov rax, [rsp + 240]
    sub rax, [rsp + 104]
    mov [rsp + 104], rax
    mov rax, [rsp + 208]
    add rax, [rsp + 72]
    mov [rsp + 240], rax
    mov rax, [rsp + 208]
    sub rax, [rsp + 72]
    mov [rsp + 72], rax
    mov eax, [rsp + 200]
    mov [rdi + 0], eax
    mov eax, [rsp + 80]
    mov [rdi + 4], eax
    mov eax, [rsp + 96]
    mov [rdi + 8], eax
    mov eax, [rsp + 64]
    mov [rdi + 12], eax
    mov eax, [rsp + 128]
    mov [rdi + 16], eax
    mov eax, [rsp + 0]
    mov [rdi + 20], eax
    mov eax, [rsp + 160]
    mov [rdi + 24], eax
    mov eax, [rsp + 224]
    mov [rdi + 28], eax
    mov eax, [rsp + 32]
    mov [rdi + 32], eax
    mov eax, [rsp + 144]
    mov [rdi + 36], eax
    mov eax, [rsp + 48]
    mov [rdi + 40], eax
    mov eax, [rsp + 16]
    mov [rdi + 44], eax
    mov eax, [rsp + 112]
    mov [rdi + 48], eax
    mov eax, [rsp + 192]
    mov [rdi + 52], eax
    mov eax, [rsp + 176]
    mov [rdi + 56], eax
    mov eax, [rsp + 240]
    mov [rdi + 60], eax
    mov eax, [rsp + 72]
    mov [rdi + 64], eax
    mov eax, [rsp + 104]
    mov [rdi + 68], eax
    mov eax, [rsp + 120]
    mov [rdi + 72], eax
    mov eax, [rsp + 184]
    mov [rdi + 76], eax
    mov eax, [rsp + 256]
    mov [rdi + 80], eax
    mov eax, [rsp + 216]
    mov [rdi + 84], eax
    mov eax, [rsp + 88]
    mov [rdi + 88], eax
    mov eax, [rsp + 152]
    mov [rdi + 92], eax
    mov eax, [rsp + 232]
    mov [rdi + 96], eax
    mov eax, [rsp + 248]
    mov [rdi + 100], eax
    mov eax, [rsp + 40]
    mov [rdi + 104], eax
    mov eax, [rsp + 24]
    mov [rdi + 108], eax
    mov eax, [rsp + 168]
    mov [rdi + 112], eax
    mov eax, [rsp + 8]
    mov [rdi + 116], eax
    mov eax, [rsp + 56]
    mov [rdi + 120], eax
    mov eax, [rsp + 136]
    mov [rdi + 124], eax
    add rsp, 272
    ret

vp9_iadst4:
    sub rsp, 80
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    imul rax, [rsp + 0], 5283
    mov [rsp + 32], rax
    imul rax, [rsp + 0], 9929
    mov [rsp + 40], rax
    imul rax, [rsp + 8], 13377
    mov [rsp + 8], rax
    imul rax, [rsp + 16], 15212
    mov [rsp + 48], rax
    imul rax, [rsp + 16], 5283
    mov [rsp + 56], rax
    imul rax, [rsp + 24], 9929
    mov [rsp + 64], rax
    imul rax, [rsp + 24], 15212
    mov [rsp + 72], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 16]
    add rax, [rsp + 24]
    mov [rsp + 24], rax
    imul rax, [rsp + 24], 13377
    mov [rsp + 24], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 48]
    add rax, [rsp + 64]
    mov [rsp + 64], rax
    mov rax, [rsp + 40]
    sub rax, [rsp + 56]
    sub rax, [rsp + 72]
    mov [rsp + 72], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 8]
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    mov rax, [rsp + 72]
    add rax, [rsp + 8]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 72]
    sub rax, [rsp + 8]
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    mov eax, [rsp + 56]
    mov [rdi + 0], eax
    mov eax, [rsp + 40]
    mov [rdi + 4], eax
    mov eax, [rsp + 24]
    mov [rdi + 8], eax
    mov eax, [rsp + 8]
    mov [rdi + 12], eax
    add rsp, 80
    ret

vp9_iadst8:
    sub rsp, 80
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    movsxd rax, dword [rdi + 16]
    mov [rsp + 32], rax
    movsxd rax, dword [rdi + 20]
    mov [rsp + 40], rax
    movsxd rax, dword [rdi + 24]
    mov [rsp + 48], rax
    movsxd rax, dword [rdi + 28]
    mov [rsp + 56], rax
    imul rax, [rsp + 56], 1606
    imul rcx, [rsp + 0], -16305
    add rax, rcx
    mov [rsp + 64], rax
    imul rax, [rsp + 56], 16305
    imul rcx, [rsp + 0], 1606
    add rax, rcx
    mov [rsp + 0], rax
    imul rax, [rsp + 40], 7723
    imul rcx, [rsp + 16], -14449
    add rax, rcx
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 14449
    imul rcx, [rsp + 16], 7723
    add rax, rcx
    mov [rsp + 16], rax
    imul rax, [rsp + 24], 12665
    imul rcx, [rsp + 32], -10394
    add rax, rcx
    mov [rsp + 40], rax
    imul rax, [rsp + 24], 10394
    imul rcx, [rsp + 32], 12665
    add rax, rcx
    mov [rsp + 32], rax
    imul rax, [rsp + 8], 15679
    imul rcx, [rsp + 48], -4756
    add rax, rcx
    mov [rsp + 24], rax
    imul rax, [rsp + 8], 4756
    imul rcx, [rsp + 48], 15679
    add rax, rcx
    mov [rsp + 48], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 32]
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 32]
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 48]
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 48]
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    imul rax, [rsp + 32], 6270
    imul rcx, [rsp + 40], -15137
    add rax, rcx
    mov [rsp + 56], rax
    imul rax, [rsp + 32], 15137
    imul rcx, [rsp + 40], 6270
    add rax, rcx
    mov [rsp + 40], rax
    imul rax, [rsp + 24], 15137
    imul rcx, [rsp + 48], -6270
    add rax, rcx
    mov [rsp + 32], rax
    imul rax, [rsp + 24], 6270
    imul rcx, [rsp + 48], 15137
    add rax, rcx
    mov [rsp + 48], rax
    mov rax, [rsp + 40]
    add rax, [rsp + 32]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 40]
    sub rax, [rsp + 32]
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 48]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 48]
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 64]
    mov [rsp + 56], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 64]
    mov [rsp + 64], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 16]
    mov [rsp + 8], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    imul rax, [rsp + 64], 11585
    imul rcx, [rsp + 16], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 64], 11585
    imul rcx, [rsp + 16], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    imul rax, [rsp + 32], 11585
    imul rcx, [rsp + 48], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    imul rax, [rsp + 32], 11585
    imul rcx, [rsp + 48], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    xor eax, eax
    sub rax, [rsp + 24]
    mov [rsp + 24], rax
    xor eax, eax
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    xor eax, eax
    sub rax, [rsp + 64]
    mov [rsp + 64], rax
    xor eax, eax
    sub rax, [rsp + 8]
    mov [rsp + 8], rax
    mov eax, [rsp + 56]
    mov [rdi + 0], eax
    mov eax, [rsp + 24]
    mov [rdi + 4], eax
    mov eax, [rsp + 48]
    mov [rdi + 8], eax
    mov eax, [rsp + 16]
    mov [rdi + 12], eax
    mov eax, [rsp + 0]
    mov [rdi + 16], eax
    mov eax, [rsp + 64]
    mov [rdi + 20], eax
    mov eax, [rsp + 40]
    mov [rdi + 24], eax
    mov eax, [rsp + 8]
    mov [rdi + 28], eax
    add rsp, 80
    ret

vp9_iadst16:
    sub rsp, 144
    movsxd rax, dword [rdi + 0]
    mov [rsp + 0], rax
    movsxd rax, dword [rdi + 4]
    mov [rsp + 8], rax
    movsxd rax, dword [rdi + 8]
    mov [rsp + 16], rax
    movsxd rax, dword [rdi + 12]
    mov [rsp + 24], rax
    movsxd rax, dword [rdi + 16]
    mov [rsp + 32], rax
    movsxd rax, dword [rdi + 20]
    mov [rsp + 40], rax
    movsxd rax, dword [rdi + 24]
    mov [rsp + 48], rax
    movsxd rax, dword [rdi + 28]
    mov [rsp + 56], rax
    movsxd rax, dword [rdi + 32]
    mov [rsp + 64], rax
    movsxd rax, dword [rdi + 36]
    mov [rsp + 72], rax
    movsxd rax, dword [rdi + 40]
    mov [rsp + 80], rax
    movsxd rax, dword [rdi + 44]
    mov [rsp + 88], rax
    movsxd rax, dword [rdi + 48]
    mov [rsp + 96], rax
    movsxd rax, dword [rdi + 52]
    mov [rsp + 104], rax
    movsxd rax, dword [rdi + 56]
    mov [rsp + 112], rax
    movsxd rax, dword [rdi + 60]
    mov [rsp + 120], rax
    imul rax, [rsp + 120], 804
    imul rcx, [rsp + 0], -16364
    add rax, rcx
    mov [rsp + 128], rax
    imul rax, [rsp + 120], 16364
    imul rcx, [rsp + 0], 804
    add rax, rcx
    mov [rsp + 0], rax
    imul rax, [rsp + 104], 3981
    imul rcx, [rsp + 16], -15893
    add rax, rcx
    mov [rsp + 120], rax
    imul rax, [rsp + 104], 15893
    imul rcx, [rsp + 16], 3981
    add rax, rcx
    mov [rsp + 16], rax
    imul rax, [rsp + 88], 7005
    imul rcx, [rsp + 32], -14811
    add rax, rcx
    mov [rsp + 104], rax
    imul rax, [rsp + 88], 14811
    imul rcx, [rsp + 32], 7005
    add rax, rcx
    mov [rsp + 32], rax
    imul rax, [rsp + 72], 9760
    imul rcx, [rsp + 48], -13160
    add rax, rcx
    mov [rsp + 88], rax
    imul rax, [rsp + 72], 13160
    imul rcx, [rsp + 48], 9760
    add rax, rcx
    mov [rsp + 48], rax
    imul rax, [rsp + 56], 12140
    imul rcx, [rsp + 64], -11003
    add rax, rcx
    mov [rsp + 72], rax
    imul rax, [rsp + 56], 11003
    imul rcx, [rsp + 64], 12140
    add rax, rcx
    mov [rsp + 64], rax
    imul rax, [rsp + 40], 14053
    imul rcx, [rsp + 80], -8423
    add rax, rcx
    mov [rsp + 56], rax
    imul rax, [rsp + 40], 8423
    imul rcx, [rsp + 80], 14053
    add rax, rcx
    mov [rsp + 80], rax
    imul rax, [rsp + 24], 15426
    imul rcx, [rsp + 96], -5520
    add rax, rcx
    mov [rsp + 40], rax
    imul rax, [rsp + 24], 5520
    imul rcx, [rsp + 96], 15426
    add rax, rcx
    mov [rsp + 96], rax
    imul rax, [rsp + 8], 16207
    imul rcx, [rsp + 112], -2404
    add rax, rcx
    mov [rsp + 24], rax
    imul rax, [rsp + 8], 2404
    imul rcx, [rsp + 112], 16207
    add rax, rcx
    mov [rsp + 112], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 64]
    add rax, 8192
    sar rax, 14
    mov [rsp + 8], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 64]
    add rax, 8192
    sar rax, 14
    mov [rsp + 64], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 72]
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 72]
    add rax, 8192
    sar rax, 14
    mov [rsp + 72], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 80]
    add rax, 8192
    sar rax, 14
    mov [rsp + 128], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 80]
    add rax, 8192
    sar rax, 14
    mov [rsp + 80], rax
    mov rax, [rsp + 120]
    add rax, [rsp + 56]
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    mov rax, [rsp + 120]
    sub rax, [rsp + 56]
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 96]
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 96]
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 104]
    add rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    mov rax, [rsp + 104]
    sub rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 112]
    add rax, 8192
    sar rax, 14
    mov [rsp + 104], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 112]
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    mov rax, [rsp + 88]
    add rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 48], rax
    mov rax, [rsp + 88]
    sub rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    imul rax, [rsp + 64], 3196
    imul rcx, [rsp + 72], -16069
    add rax, rcx
    mov [rsp + 88], rax
    imul rax, [rsp + 64], 16069
    imul rcx, [rsp + 72], 3196
    add rax, rcx
    mov [rsp + 72], rax
    imul rax, [rsp + 80], 13623
    imul rcx, [rsp + 56], -9102
    add rax, rcx
    mov [rsp + 64], rax
    imul rax, [rsp + 80], 9102
    imul rcx, [rsp + 56], 13623
    add rax, rcx
    mov [rsp + 56], rax
    imul rax, [rsp + 96], 16069
    imul rcx, [rsp + 40], 3196
    add rax, rcx
    mov [rsp + 80], rax
    imul rax, [rsp + 96], -3196
    imul rcx, [rsp + 40], 16069
    add rax, rcx
    mov [rsp + 40], rax
    imul rax, [rsp + 112], 9102
    imul rcx, [rsp + 24], 13623
    add rax, rcx
    mov [rsp + 96], rax
    imul rax, [rsp + 112], -13623
    imul rcx, [rsp + 24], 9102
    add rax, rcx
    mov [rsp + 24], rax
    mov rax, [rsp + 72]
    add rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 112], rax
    mov rax, [rsp + 72]
    sub rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 88]
    add rax, [rsp + 80]
    add rax, 8192
    sar rax, 14
    mov [rsp + 72], rax
    mov rax, [rsp + 88]
    sub rax, [rsp + 80]
    add rax, 8192
    sar rax, 14
    mov [rsp + 80], rax
    mov rax, [rsp + 56]
    add rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    mov rax, [rsp + 56]
    sub rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 96]
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 96]
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 120]
    mov [rsp + 64], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 120]
    mov [rsp + 120], rax
    mov rax, [rsp + 0]
    add rax, [rsp + 32]
    mov [rsp + 8], rax
    mov rax, [rsp + 0]
    sub rax, [rsp + 32]
    mov [rsp + 32], rax
    mov rax, [rsp + 128]
    add rax, [rsp + 104]
    mov [rsp + 0], rax
    mov rax, [rsp + 128]
    sub rax, [rsp + 104]
    mov [rsp + 104], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 48]
    mov [rsp + 128], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 48]
    mov [rsp + 48], rax
    imul rax, [rsp + 120], 6270
    imul rcx, [rsp + 32], -15137
    add rax, rcx
    mov [rsp + 16], rax
    imul rax, [rsp + 120], 15137
    imul rcx, [rsp + 32], 6270
    add rax, rcx
    mov [rsp + 32], rax
    imul rax, [rsp + 48], 15137
    imul rcx, [rsp + 104], -6270
    add rax, rcx
    mov [rsp + 120], rax
    imul rax, [rsp + 48], 6270
    imul rcx, [rsp + 104], 15137
    add rax, rcx
    mov [rsp + 104], rax
    imul rax, [rsp + 40], 6270
    imul rcx, [rsp + 80], -15137
    add rax, rcx
    mov [rsp + 48], rax
    imul rax, [rsp + 40], 15137
    imul rcx, [rsp + 80], 6270
    add rax, rcx
    mov [rsp + 80], rax
    imul rax, [rsp + 96], 15137
    imul rcx, [rsp + 24], -6270
    add rax, rcx
    mov [rsp + 40], rax
    imul rax, [rsp + 96], 6270
    imul rcx, [rsp + 24], 15137
    add rax, rcx
    mov [rsp + 24], rax
    mov rax, [rsp + 32]
    add rax, [rsp + 120]
    add rax, 8192
    sar rax, 14
    mov [rsp + 96], rax
    mov rax, [rsp + 32]
    sub rax, [rsp + 120]
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    mov rax, [rsp + 80]
    add rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 32], rax
    mov rax, [rsp + 80]
    sub rax, [rsp + 40]
    add rax, 8192
    sar rax, 14
    mov [rsp + 40], rax
    mov rax, [rsp + 16]
    add rax, [rsp + 104]
    add rax, 8192
    sar rax, 14
    mov [rsp + 80], rax
    mov rax, [rsp + 16]
    sub rax, [rsp + 104]
    add rax, 8192
    sar rax, 14
    mov [rsp + 104], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 16], rax
    mov rax, [rsp + 48]
    sub rax, [rsp + 24]
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    mov rax, [rsp + 64]
    add rax, [rsp + 0]
    mov [rsp + 48], rax
    mov rax, [rsp + 64]
    sub rax, [rsp + 0]
    mov [rsp + 0], rax
    mov rax, [rsp + 112]
    add rax, [rsp + 88]
    mov [rsp + 64], rax
    mov rax, [rsp + 112]
    sub rax, [rsp + 88]
    mov [rsp + 88], rax
    mov rax, [rsp + 8]
    add rax, [rsp + 128]
    mov [rsp + 112], rax
    mov rax, [rsp + 8]
    sub rax, [rsp + 128]
    mov [rsp + 128], rax
    mov rax, [rsp + 72]
    add rax, [rsp + 56]
    mov [rsp + 8], rax
    mov rax, [rsp + 72]
    sub rax, [rsp + 56]
    mov [rsp + 56], rax
    imul rax, [rsp + 0], -11585
    imul rcx, [rsp + 128], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 72], rax
    imul rax, [rsp + 0], 11585
    imul rcx, [rsp + 128], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 128], rax
    imul rax, [rsp + 120], 11585
    imul rcx, [rsp + 104], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 0], rax
    imul rax, [rsp + 120], -11585
    imul rcx, [rsp + 104], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 104], rax
    imul rax, [rsp + 88], 11585
    imul rcx, [rsp + 56], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 120], rax
    imul rax, [rsp + 88], -11585
    imul rcx, [rsp + 56], 11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 56], rax
    imul rax, [rsp + 40], -11585
    imul rcx, [rsp + 24], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 88], rax
    imul rax, [rsp + 40], 11585
    imul rcx, [rsp + 24], -11585
    add rax, rcx
    add rax, 8192
    sar rax, 14
    mov [rsp + 24], rax
    xor eax, eax
    sub rax, [rsp + 64]
    mov [rsp + 64], rax
    xor eax, eax
    sub rax, [rsp + 16]
    mov [rsp + 16], rax
    xor eax, eax
    sub rax, [rsp + 96]
    mov [rsp + 96], rax
    xor eax, eax
    sub rax, [rsp + 112]
    mov [rsp + 112], rax
    mov eax, [rsp + 48]
    mov [rdi + 0], eax
    mov eax, [rsp + 64]
    mov [rdi + 4], eax
    mov eax, [rsp + 32]
    mov [rdi + 8], eax
    mov eax, [rsp + 96]
    mov [rdi + 12], eax
    mov eax, [rsp + 0]
    mov [rdi + 16], eax
    mov eax, [rsp + 88]
    mov [rdi + 20], eax
    mov eax, [rsp + 120]
    mov [rdi + 24], eax
    mov eax, [rsp + 72]
    mov [rdi + 28], eax
    mov eax, [rsp + 128]
    mov [rdi + 32], eax
    mov eax, [rsp + 56]
    mov [rdi + 36], eax
    mov eax, [rsp + 24]
    mov [rdi + 40], eax
    mov eax, [rsp + 104]
    mov [rdi + 44], eax
    mov eax, [rsp + 80]
    mov [rdi + 48], eax
    mov eax, [rsp + 16]
    mov [rdi + 52], eax
    mov eax, [rsp + 8]
    mov [rdi + 56], eax
    mov eax, [rsp + 112]
    mov [rdi + 60], eax
    add rsp, 144
    ret

