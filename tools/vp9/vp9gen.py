#!/usr/bin/env python3
# vp9gen.py: genera le trasformate inverse 1D di VP9 eseguendo simbolicamente i passi della
# specifica (sezione 8.7.1). Uscita: C (per il modello) o una lista di operazioni.
import sys

cos64_lookup = [16384, 16364, 16305, 16207, 16069, 15893, 15679, 15426,
                15137, 14811, 14449, 14053, 13623, 13160, 12665, 12140,
                11585, 11003, 10394, 9760, 9102, 8423, 7723, 7005,
                6270, 5520, 4756, 3981, 3196, 2404, 1606, 804]
cos64_lookup.append(0)

def cos64(a):
    a2 = a & 127
    if a2 <= 32: return cos64_lookup[a2]
    if a2 <= 64: return -cos64_lookup[64 - a2]
    if a2 <= 96: return -cos64_lookup[a2 - 64]
    return cos64_lookup[128 - a2]

def sin64(a): return cos64(a - 32)

def brev(nb, x):
    t = 0
    for i in range(nb):
        t += ((x >> i) & 1) << (nb - 1 - i)
    return t

class Gen:
    """T e S sono liste di nomi di variabili; ogni operazione crea variabili nuove."""
    def __init__(self, n):
        self.n = n
        self.ops = []          # (dest, espressione) in C
        self.sops = []         # (dest, termini, arrotonda) per l'assembly
        self.k = 0
        self.T = ['in%d' % i for i in range(n)]
        self.S = [None] * n

    def new(self):
        self.k += 1
        return 'v%d' % self.k

    def emit(self, expr):
        d = self.new()
        self.ops.append((d, expr))
        return d

    def op(self, terms, rnd):
        """terms: [(coef, var)]; rnd: arrotonda di 14 bit. Tiene anche l'espressione C."""
        terms = [(c, v) for c, v in terms if c != 0]
        d = self.new()
        e = ' + '.join('%s * %d' % (v, c) if c != 1 else v for c, v in terms) or '0'
        e = e.replace('+ -', '- ')
        self.ops.append((d, 'R14(%s)' % e if rnd else e))
        self.sops.append((d, terms, rnd))
        return d

    def mul(self, v, c):
        if c == 0: return None
        if c == 1: return v
        return '%s * %d' % (v, c)

    def lin(self, a, ca, b, cb):
        # a*ca + b*cb
        terms = []
        if ca: terms.append(('+' if ca > 0 else '-', '%s * %d' % (a, abs(ca))))
        if cb: terms.append(('+' if cb > 0 else '-', '%s * %d' % (b, abs(cb))))
        if not terms: return '0'
        s = ''
        for i, (sg, t) in enumerate(terms):
            if i == 0: s = t if sg == '+' else '-' + t
            else: s += ' %s %s' % (sg, t)
        return s

    def B(self, a, b, angle, fl):
        c, s = cos64(angle), sin64(angle)
        ta, tb = self.T[a], self.T[b]
        x = self.op([(c, ta), (-s, tb)], 1)
        y = self.op([(s, ta), (c, tb)], 1)
        self.T[a], self.T[b] = x, y
        if fl: self.T[a], self.T[b] = self.T[b], self.T[a]

    def H(self, a, b, fl):
        if fl: a, b = b, a
        x, y = self.T[a], self.T[b]
        self.T[a] = self.op([(1, x), (1, y)], 0)
        self.T[b] = self.op([(1, x), (-1, y)], 0)

    def SB(self, a, b, angle, fl):
        c, s = cos64(angle), sin64(angle)
        ta, tb = self.T[a], self.T[b]
        self.S[a] = self.op([(c, ta), (-s, tb)], 0)
        self.S[b] = self.op([(s, ta), (c, tb)], 0)
        if fl: self.S[a], self.S[b] = self.S[b], self.S[a]

    def SH(self, a, b):
        sa, sb = self.S[a], self.S[b]
        self.T[a] = self.op([(1, sa), (1, sb)], 1)
        self.T[b] = self.op([(1, sa), (-1, sb)], 1)

    def neg(self, i):
        self.T[i] = self.op([(-1, self.T[i])], 0)

def idct_perm(g, n):
    c = list(g.T)
    for i in range(1 << n): g.T[i] = c[brev(n, i)]

def idct(g, n):
    n0, n1, n2 = 1 << n, 1 << (n - 1), 1 << (n - 2)
    n3 = 1 << (n - 3) if n >= 3 else 0
    if n == 2: g.B(0, 1, 16, 1)
    else: idct(g, n - 1)
    for i in range(n2): g.B(n1 + i, n0 - 1 - i, 32 - brev(5, n1 + i), 0)
    if n >= 3:
        for i in range(n3):
            for j in range(2): g.H(n1 + 4 * i + 2 * j, n1 + 1 + 4 * i + 2 * j, j)
    if n == 5:
        for i in range(2):
            for j in range(2): g.B(n0 - n + 3 - n2 * j - 4 * i, n1 + n - 4 + n2 * j + 4 * i, 28 - 16 * i + 56 * j, 1)
        for i in range(2):
            for j in range(4): g.H(n1 + n3 * j + i, n1 + n2 - 5 + n3 * j - i, j & 1)
    if n >= 4:
        for i in range(1 + (n == 5)):
            for j in range(2): g.B(n0 - n + 2 - i - n2 * j, n1 + n - 3 + i + n2 * j, 24 + 48 * j, 1)
        for i in range(2 * n - 6):
            for j in range(2): g.H(n1 + n2 * j + i, n1 + n2 - 1 + n2 * j - i, j & 1)
    if n >= 3:
        for i in range(n3): g.B(n0 - n3 - 1 - i, n1 + n3 + i, 16, 1)
    for i in range(n1): g.H(i, n0 - 1 - i, 0)

def adst_in_perm(g, n):
    c = list(g.T); n0, n1 = 1 << n, 1 << (n - 1)
    for i in range(n1):
        g.T[2 * i] = c[n0 - 1 - 2 * i]
        g.T[2 * i + 1] = c[2 * i]

def adst_out_perm(g, n):
    c = list(g.T)
    if n == 4:
        for a in range(2):
            for b in range(2):
                for cc in range(2):
                    for d in range(2):
                        g.T[8 * a + 4 * b + 2 * cc + d] = c[8 * (d ^ cc) + 4 * (cc ^ b) + 2 * (b ^ a) + a]
    else:
        for a in range(2):
            for b in range(2):
                for cc in range(2):
                    g.T[4 * a + 2 * b + cc] = c[4 * (cc ^ b) + 2 * (b ^ a) + a]

def adst4(g):
    T = g.T
    s0 = g.op([(5283, T[0])], 0); s1 = g.op([(9929, T[0])], 0)
    s2 = g.op([(13377, T[1])], 0); s3 = g.op([(15212, T[2])], 0)
    s4 = g.op([(5283, T[2])], 0); s5 = g.op([(9929, T[3])], 0)
    s6 = g.op([(15212, T[3])], 0)
    v = g.op([(1, T[0]), (-1, T[2]), (1, T[3])], 0)
    s7 = g.op([(13377, v)], 0)
    x0 = g.op([(1, s0), (1, s3), (1, s5)], 0); x1 = g.op([(1, s1), (-1, s4), (-1, s6)], 0)
    o0 = g.op([(1, x0), (1, s2)], 1); o1 = g.op([(1, x1), (1, s2)], 1)
    o2 = g.op([(1, s7)], 1); o3 = g.op([(1, x0), (1, x1), (-1, s2)], 1)
    g.T[0:4] = [o0, o1, o2, o3]

def adst8(g):
    adst_in_perm(g, 3)
    for i in range(4): g.SB(2 * i, 1 + 2 * i, 30 - 8 * i, 1)
    for i in range(4): g.SH(i, 4 + i)
    for i in range(2): g.SB(4 + 3 * i, 5 + i, 24 - 16 * i, 1)
    for i in range(2): g.SH(4 + i, 6 + i)
    for i in range(2): g.H(i, 2 + i, 0)
    for i in range(2): g.B(2 + 4 * i, 3 + 4 * i, 16, 1)
    adst_out_perm(g, 3)
    for i in range(4): g.neg(1 + 2 * i)

def adst16(g):
    adst_in_perm(g, 4)
    for i in range(8): g.SB(2 * i, 1 + 2 * i, 31 - 4 * i, 1)
    for i in range(8): g.SH(i, 8 + i)
    for i in range(4): g.SB(8 + 2 * i, 9 + 2 * i, 28 - 16 * i, 1)
    for i in range(4): g.SH(8 + i, 12 + i)
    for i in range(4): g.H(i, 4 + i, 0)
    for i in range(2):
        for j in range(2): g.SB(4 + 8 * i + 3 * j, 5 + 8 * i + j, 24 - 16 * j, 1)
    for i in range(2):
        for j in range(2): g.SH(4 + 8 * j + i, 6 + 8 * j + i)
    for i in range(2):
        for j in range(2): g.H(8 * j + i, 2 + 8 * j + i, 0)
    for i in range(2):
        for j in range(2): g.B(2 + 4 * j + 8 * i, 3 + 4 * j + 8 * i, 48 + 64 * (i ^ j), 0)
    adst_out_perm(g, 4)
    for i in range(2):
        for j in range(2): g.neg(1 + 12 * j + 2 * i)

def build(kind, n):
    g = Gen(1 << n)
    if kind == 'idct':
        idct_perm(g, n); idct(g, n)
    else:
        {2: adst4, 3: adst8, 4: adst16}[n](g)
    return g

def c_func(kind, n):
    g = build(kind, n)
    N = 1 << n
    out = ['static void %s%d(int32_t *t)' % (kind, N), '{']
    out.append('    int64_t ' + ', '.join('in%d = t[%d]' % (i, i) for i in range(N)) + ';')
    for d, e in g.ops:
        out.append('    int64_t %s = %s;' % (d, e))
    for i in range(N):
        out.append('    t[%d] = (int32_t)%s;' % (i, g.T[i]))
    out.append('}')
    return '\n'.join(out)

def asm_func(kind, n):
    """funzione NASM: rdi = int32 t[N] (in/out). Temporanei a 64 bit sullo stack."""
    g = build(kind, n)
    N = 1 << n
    name = 'vp9_%s%d' % (kind, N)
    last = {}
    for k, (d, terms, rnd) in enumerate(g.sops):
        for _, v in terms: last[v] = k
    outs = set(g.T)
    for v in outs: last[v] = 1 << 30
    slot = {}
    free = []
    nslots = [0]
    def alloc(v):
        if free: slot[v] = free.pop()
        else:
            slot[v] = nslots[0]; nslots[0] += 1
    L = []
    for i in range(N):
        v = 'in%d' % i
        if v not in last: continue
        alloc(v)
        L.append('    movsxd rax, dword [rdi + %d]' % (4 * i))
        L.append('    mov [rsp + %d], rax' % (8 * slot[v]))
    for k, (d, terms, rnd) in enumerate(g.sops):
        first = True
        for c, v in terms:
            m = '[rsp + %d]' % (8 * slot[v])
            if c == 1:
                L.append('    %s rax, %s' % ('mov' if first else 'add', m))
            elif c == -1:
                if first:
                    L.append('    xor eax, eax'); L.append('    sub rax, %s' % m)
                else: L.append('    sub rax, %s' % m)
            else:
                if first: L.append('    imul rax, %s, %d' % (m, c))
                else:
                    L.append('    imul rcx, %s, %d' % (m, c)); L.append('    add rax, rcx')
            first = False
        if rnd:
            L.append('    add rax, 8192'); L.append('    sar rax, 14')
        for _, v in terms:
            if last.get(v) == k and v in slot:
                free.append(slot.pop(v))
        alloc(d)
        L.append('    mov [rsp + %d], rax' % (8 * slot[d]))
    for i in range(N):
        L.append('    mov eax, [rsp + %d]' % (8 * slot[g.T[i]]))
        L.append('    mov [rdi + %d], eax' % (4 * i))
    fr = (8 * nslots[0] + 15) & ~15
    head = ['%s:' % name, '    sub rsp, %d' % fr]
    return '\n'.join(head + L + ['    add rsp, %d' % fr, '    ret']) + '\n'

if __name__ == '__main__' and len(sys.argv) > 1 and sys.argv[1] == 'asm':
    print('; generato da tools/vp9/vp9gen.py: trasformate inverse 1D di VP9 (specifica 8.7.1)')
    print('; rdi = int32 t[N], trasformata sul posto; cambia rax, rcx')
    for kind, n in [('idct', 2), ('idct', 3), ('idct', 4), ('idct', 5), ('iadst', 2), ('iadst', 3), ('iadst', 4)]:
        print(asm_func(kind, n))
elif __name__ == '__main__':
    print('/* generato da vp9gen.py: trasformate inverse 1D di VP9 (specifica 8.7.1) */')
    print('#define R14(x) (((x) + 8192) >> 14)')
    for kind, n in [('idct', 2), ('idct', 3), ('idct', 4), ('idct', 5), ('iadst', 2), ('iadst', 3), ('iadst', 4)]:
        print(c_func(kind if kind == 'idct' else 'iadst', n))
