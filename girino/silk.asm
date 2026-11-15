; =============================================================================
;  Girino - silk.asm: parte SILK di Opus (RFC 6716 sezione 4.2) e occultamento delle perdite
;
;  PROVVISORIO: SILK (il codec del parlato, usato dai pacchetti SILK e ibridi) non e' ancora
;  tradotto: qui c'e' un segnaposto che restituisce silenzio con la durata giusta, cosi' i
;  flussi solo CELT (la musica, l'audio di YouTube ad alta qualita') funzionano gia'.
;  celt_decode_lost e' semplificato: il fotogramma perso diventa silenzio.
; =============================================================================
bits 64
default rel

section .text
global silk_Get_Decoder_Size, silk_InitDecoder, silk_Decode, celt_decode_lost

SILK_STATE_SIZE equ 8600        ; come il riferimento: lo spazio resta riservato

; silk_Get_Decoder_Size(int *size) -> 0
silk_Get_Decoder_Size:
    mov dword [rdi], SILK_STATE_SIZE
    xor eax, eax
    ret

; silk_InitDecoder(state) -> 0
silk_InitDecoder:
    xor eax, eax
    ret

; silk_Decode(state, control, lost, first, dec, out, nOut): silenzio per un pezzo da 10 o 20 ms
; (il controllo e' silk_DecControlStruct: +8 frequenza d'uscita, +16 durata del pacchetto in ms)
silk_Decode:
    mov r10, [rsp + 8]          ; nSamplesOut
    mov eax, [rsi + 16]         ; payloadSize_ms
    cmp eax, 20
    jbe .d
    mov eax, 20                 ; i pacchetti lunghi si danno a pezzi di 20 ms
.d:
    imul eax, [rsi + 8]
    xor edx, edx
    mov ecx, 1000
    div ecx                     ; campioni per canale
    mov [r10], eax
    imul eax, [rsi]             ; per i canali d'uscita
    mov ecx, eax
    mov rdi, r9
    xor eax, eax
    rep stosw
    xor eax, eax
    ret

; celt_decode_lost(st, pcm, N, LM): fotogramma perso -> silenzio
celt_decode_lost:
    mov eax, [rdi + 12]         ; canali
    imul edx, eax
    mov ecx, edx
    mov r8, rdi
    mov rdi, rsi
    xor eax, eax
    rep stosd
    inc dword [r8 + 48]         ; loss_count
    ret
