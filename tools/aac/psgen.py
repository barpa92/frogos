# Rigenera in girino/aacps.asm la parte tra i segni ;@GENERATO e ;@FINE-GENERATO:
# tabelle di rimappatura dei parametri PS (34/20/10 bande), mapval* e hyb_cx srotolata.
# Uso: python3 tools/aac/psgen.py girino/aacps.asm
import struct, sys
out = []
def w(s=""): out.append(s)

c3 = struct.unpack('f', struct.pack('f', 0.33333333))[0]

def maptab(name, ents):
    w(f"{name}: db {len(ents)}")
    for src, d in ents:
        s = list(src) + [255] * (4 - len(src))
        w(f"    db {s[0]}, {s[1]}, {s[2]}, {s[3]}, {d}")

m34_20 = [((0,0,1),3),((1,2,2),3),((3,3,4),3),((4,5,5),3),((6,7),2),((8,9),2),((10,),1),((11,),1),
          ((12,13),2),((14,15),2),((16,),1),((17,),1),((18,),1),((19,),1),((20,21),2),((22,23),2),
          ((24,25),2),((26,27),2),((28,29,30,31),4),((32,33),2)]
m10_20 = [((k >> 1,), 1) for k in range(20)]
m10_20n = m10_20[:10] + [((), 1)]
m20_34 = [((0,),1),((0,1),2),((1,),1),((2,),1),((2,3),2),((3,),1),((4,),1),((4,),1),((5,),1),((5,),1),
          ((6,),1),((7,),1),((8,),1),((8,),1),((9,),1),((9,),1),((10,),1),((11,),1),((12,),1),((13,),1),
          ((14,),1),((14,),1),((15,),1),((15,),1),((16,),1),((16,),1),((17,),1),((17,),1)] + [((18,),1)]*4 + [((19,),1)]*2
m10_34 = [((0,),1)]*3 + [((1,),1)]*3 + [((2,),1)]*4 + [((3,),1)]*2 + [((4,),1)]*4 + [((5,),1)]*2 + \
         [((6,),1)]*2 + [((7,),1)]*4 + [((8,),1)]*4 + [((9,),1)]*6
m10_34n = m10_34[:16] + [((), 1)]
assert len(m34_20) == 20 and len(m20_34) == 34 and len(m10_34) == 34

# ---- mapval: operazioni nell'ordine del C
def mv34_20():
    ops = [('w3a',0,0,1),('w3b',1,1,2),('w3a',2,3,4),('w3b',3,4,5),('a2',4,6,7),('a2',5,8,9),('cp',6,10),('cp',7,11),
           ('a2',8,12,13),('a2',9,14,15),('cp',10,16),('cp',11,17),('cp',12,18),('cp',13,19),('a2',14,20,21),
           ('a2',15,22,23),('a2',16,24,25),('a2',17,26,27),('a4',18,28,29,30,31),('a2',19,32,33)]
    return ops
def mv20_34():
    ops = [('cp',32,19),('cp',33,19)] + [('cp',k,18) for k in (28,29,30,31)] + \
          [('cp',26,17),('cp',27,17),('cp',24,16),('cp',25,16),('cp',22,15),('cp',23,15),('cp',20,14),('cp',21,14),
           ('cp',19,13),('cp',18,12),('cp',17,11),('cp',16,10),('cp',14,9),('cp',15,9),('cp',12,8),('cp',13,8),
           ('cp',11,7),('cp',10,6),('cp',8,5),('cp',9,5),('cp',6,4),('cp',7,4),('cp',5,3),('a2',4,2,3),
           ('cp',3,2),('cp',2,1),('a2',1,0,1)]
    return ops
def emit_mv(name, ops):
    w(f"{name}:                         ; rdi = 34 double")
    for o in ops:
        t = o[0]
        if t == 'cp':
            w(f"    movsd xmm0, [rdi+{o[2]*8}]"); w(f"    movsd [rdi+{o[1]*8}], xmm0")
        elif t == 'a2':
            w(f"    movsd xmm0, [rdi+{o[2]*8}]"); w(f"    addsd xmm0, [rdi+{o[3]*8}]")
            w(f"    mulsd xmm0, [p_half]"); w(f"    movsd [rdi+{o[1]*8}], xmm0")
        elif t == 'a4':
            w(f"    movsd xmm0, [rdi+{o[2]*8}]")
            for s in o[3:]: w(f"    addsd xmm0, [rdi+{s*8}]")
            w(f"    mulsd xmm0, [p_quarter]"); w(f"    movsd [rdi+{o[1]*8}], xmm0")
        elif t == 'w3a':
            w(f"    movsd xmm0, [rdi+{o[2]*8}]"); w(f"    mulsd xmm0, [p_two]"); w(f"    addsd xmm0, [rdi+{o[3]*8}]")
            w(f"    mulsd xmm0, [p_third]"); w(f"    movsd [rdi+{o[1]*8}], xmm0")
        elif t == 'w3b':
            w(f"    movsd xmm1, [rdi+{o[3]*8}]"); w(f"    mulsd xmm1, [p_two]")
            w(f"    movsd xmm0, [rdi+{o[2]*8}]"); w(f"    addsd xmm0, xmm1")
            w(f"    mulsd xmm0, [p_third]"); w(f"    movsd [rdi+{o[1]*8}], xmm0")
    w("    ret")

src = open(sys.argv[1]).read()
parts = {}
w("; ---------------------------------------------------------------- generato")
w("section .rodata")
maptab("m34_20f", m34_20); maptab("m34_20n", m34_20[:11])
maptab("m10_20f", m10_20); maptab("m10_20n", m10_20n)
maptab("m20_34f", m20_34); maptab("m20_34n", m20_34[:17])
maptab("m10_34f", m10_34); maptab("m10_34n", m10_34n)
w("align 8")
w(f"p_third:    dq {c3!r}")
w("section .text")
w()
emit_mv("mapval34_20", mv34_20())
w()
emit_mv("mapval20_34", mv20_34())
w()
# hyb_cx
w("; hyb_cx(rdi = uscita, rsi = ingresso, rdx = filtro, rcx = passo in byte, r8d = n)")
w("hyb_cx:")
for j in range(6):
    w(f"    movupd xmm0, [rsi+{16*j}]"); w(f"    movupd xmm1, [rsi+{16*(12-j)}]")
    w(f"    movapd xmm{4+j}, xmm0"); w(f"    addpd xmm{4+j}, xmm1"); w("    subpd xmm0, xmm1")
    w("    shufpd xmm0, xmm0, 1"); w("    xorpd xmm0, [p_sign]"); w(f"    movapd xmm{10+j}, xmm0")
w(".l: movsd xmm0, [rdx+96]"); w("    unpcklpd xmm0, xmm0"); w("    movupd xmm1, [rsi+96]"); w("    mulpd xmm0, xmm1")
for j in range(6):
    w(f"    movsd xmm1, [rdx+{16*j}]"); w("    unpcklpd xmm1, xmm1"); w(f"    mulpd xmm1, xmm{4+j}")
    w(f"    movsd xmm2, [rdx+{16*j+8}]"); w("    unpcklpd xmm2, xmm2"); w(f"    mulpd xmm2, xmm{10+j}")
    w("    addpd xmm1, xmm2"); w("    addpd xmm0, xmm1")
w("    movupd [rdi], xmm0"); w("    add rdi, rcx"); w("    sub rdx, -128"); w("    dec r8d"); w("    jnz .l"); w("    ret")
gen = "\n".join(out) + "\n"
a = src.index(";@GENERATO\n") + len(";@GENERATO\n")
b = src.index(";@FINE-GENERATO\n")
open(sys.argv[1], 'w').write(src[:a] + gen + src[b:])
