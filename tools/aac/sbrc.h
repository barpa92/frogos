/* SBR (HE-AAC, ISO/IEC 14496-3, 4.6.18) e PS (HE-AACv2, 8.6.4) del modello */
#ifndef SBRC_H
#define SBRC_H
#include "aacc.h"
int sbr_extension(Aac *a, AacEl *el, int crc, int cnt);
void sbr_apply(Aac *a, AacEl *el);
void sbr_init(Aac *a);
#endif
