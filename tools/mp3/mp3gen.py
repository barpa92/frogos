#!/usr/bin/env python3
"""Genera girino/mp3tab.inc: le tabelle del Layer III prese da minimp3.h (CC0).

  python3 tools/mp3/mp3gen.py > girino/mp3tab.inc

I float passano da un piccolo programma C: cosi' i bit sono quelli che il
compilatore da' ai letterali di minimp3 (stessi risultati del riferimento).
"""
import os, re, subprocess, sys, tempfile
D = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(D, "minimp3.h")).read()

# nome in minimp3 -> (nome NASM, tipo)
TABS = [
    ("halfrate", "mp3_halfrate", "u8"), ("g_hz", "mp3_g_hz", "u32"),
    ("g_scf_long", "mp3_scf_long", "u8"), ("g_scf_short", "mp3_scf_short", "u8"),
    ("g_scf_mixed", "mp3_scf_mixed", "u8"), ("g_expfrac", "mp3_expfrac", "f32"),
    ("g_scf_partitions", "mp3_scf_partitions", "u8"), ("g_scfc_decode", "mp3_scfc_decode", "u8"),
    ("g_mod", "mp3_mod", "u8"), ("g_preamp", "mp3_preamp", "u8"), ("g_pow43", "mp3_pow43", "f32"),
    ("tabs", "mp3_tabs", "i16"), ("tab32", "mp3_tab32", "u8"), ("tab33", "mp3_tab33", "u8"),
    ("tabindex", "mp3_tabindex", "i16"), ("g_linbits", "mp3_linbits", "u8"), ("g_pan", "mp3_pan", "f32"),
    ("g_aa", "mp3_aa", "f32"), ("g_twid9", "mp3_twid9", "f32"), ("g_twid3", "mp3_twid3", "f32"),
    ("g_mdct_window", "mp3_mdct_window", "f32"), ("g_sec", "mp3_sec", "f32"), ("g_win", "mp3_win", "f32"),
]

def decl(name):
    """la dichiarazione intera (tipo, dimensioni, valori), presa alla lettera"""
    m = re.search(r"(?:static\s+)?const\s+(\w+)\s+" + name + r"\s*((?:\[[^\]]*\])+)\s*=\s*\{", src)
    if not m: sys.exit("manca " + name)
    i, depth = m.end() - 1, 0
    for j in range(i, len(src)):
        if src[j] == "{": depth += 1
        elif src[j] == "}":
            depth -= 1
            if depth == 0: break
    return m.group(1), m.group(2), src[i:j + 1]

out = ["; generato da tools/mp3/mp3gen.py dalle tabelle di minimp3 (CC0, github.com/lieff/minimp3): non modificare",
       "section .rodata", "align 16"]
cprog = ["#include <stdio.h>", "#include <string.h>", "#include <stdint.h>", "int main(void){unsigned u; int i;"]
for cname, nname, ty in TABS:
    ctype, dims, vals = decl(cname)
    cprog.append("{static const %s a%s = %s;" % (ctype, dims, vals))
    cprog.append("const %s *p = (const void *)a; int n = sizeof a / sizeof *p;" % ctype)
    cprog.append('printf("%s:\\n");' % nname)
    if ty == "f32":
        cprog.append('for (i = 0; i < n; i++) { memcpy(&u, &p[i], 4); printf("    dd 0x%08X\\n", u); }')
    else:
        d, f = {"u8": ("db", "%u"), "i16": ("dw", "%d"), "u32": ("dd", "%u")}[ty]
        cprog.append('for (i = 0; i < n; i++) printf("%%s%s%%s", i %% 16 ? "," : "    %s ", (%s)p[i], (i %% 16 == 15 || i == n - 1) ? "\\n" : "");' % (f, d, "int" if ty == "i16" else "unsigned"))
    cprog.append('printf("align 16\\n");}')
cprog.append("return 0;}")
with tempfile.TemporaryDirectory() as t:
    open(os.path.join(t, "g.c"), "w").write("\n".join(cprog))
    subprocess.check_call(["gcc", "-o", os.path.join(t, "g"), os.path.join(t, "g.c")])
    print("\n".join(out))
    sys.stdout.flush()
    subprocess.check_call([os.path.join(t, "g")])
