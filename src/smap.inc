; =============================================================================
;  Frog OS - smap.inc: STAC/CLAC solo se la CPU ha SMAP (altrimenti sono #UD)
;  Con SMAP il kernel non puo' toccare le pagine utente se RFLAGS.AC = 0:
;  lo si accende solo per la durata di una copia autorizzata.
; =============================================================================
extern cpu_smap
%macro STAC 0
    cmp byte [cpu_smap], 0
    je %%skip
    stac
%%skip:
%endmacro
%macro CLAC 0
    cmp byte [cpu_smap], 0
    je %%skip
    clac
%%skip:
%endmacro
