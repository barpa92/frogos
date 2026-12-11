#!/usr/bin/env python3
"""Server IMAP4rev1 e SMTP di prova per Libellula (solo per le prove, in locale).
IMAP con TLS implicito (e STARTTLS su una seconda porta), SMTP con TLS implicito e STARTTLS,
AUTH PLAIN/LOGIN. Casella in memoria da casella.py; i messaggi inviati finiscono in DIR/inviati/
e, se il destinatario e' l'utente di prova, anche nella sua INBOX.
Uso: server.py --cert c.pem --key k.pem --dir DIR [--imap P] [--imap-starttls P] [--smtp P] [--smtp-starttls P]"""
import argparse, base64, email, email.utils, os, re, socket, ssl, sys, threading, time, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import casella

LOCK = threading.RLock()
LOG = []

class Box:
    def __init__(self, name, flags=(), uidv=None):
        self.name, self.flags = name, list(flags)
        self.uidv = uidv or (1000 + len(name))
        self.msgs, self.uidnext = [], 1
    def add(self, data, flags=(), idate=None):
        m = {"uid": self.uidnext, "flags": set(flags), "data": data, "idate": idate or time.time()}
        self.uidnext += 1
        self.msgs.append(m)
        return m

BOXES = {}
def mkboxes(molti):
    BOXES.clear()
    for n, f in (("INBOX", ()), ("Inviata", ("\\Sent",)), ("Cestino", ("\\Trash",)), ("Bozze", ("\\Drafts",)),
                 ("Archivio", ("\\HasChildren",)), ("Archivio/2025", ("\\HasNoChildren",)),
                 ("Molti", ()), ("Caff&AOg-", ())):
        BOXES[n] = Box(n, f)
    for d, fl, t in casella.messaggi():
        BOXES["INBOX"].add(d, fl, t)
    for d, fl, t in casella.molti(molti):
        BOXES["Molti"].add(d, fl, t)
    BOXES["Archivio/2025"].add(casella.messaggi()[0][0], {"\\Seen"})

# ---------------------------------------------------------------- stringhe IMAP
def q(s):
    if s is None:
        return b"NIL"
    if isinstance(s, str):
        s = s.encode("utf-8", "surrogateescape")
    if any(c > 126 or c in (13, 10) for c in s) or len(s) > 200:
        return b"{%d}\r\n" % len(s) + s
    return b'"' + s.replace(b"\\", b"\\\\").replace(b'"', b'\\"') + b'"'

def hdrs(data):
    end = data.find(b"\r\n\r\n")
    h = data[:end if end >= 0 else len(data)]
    out = {}
    for line in re.split(rb"\r\n(?![ \t])", h):
        if b":" in line:
            k, v = line.split(b":", 1)
            out.setdefault(k.strip().lower().decode(), re.sub(rb"\r\n[ \t]", b" ", v).strip())
    return out

def addrs(v):
    if not v:
        return b"NIL"
    lst = email.utils.getaddresses([v.decode("latin-1")])
    parts = []
    for name, a in lst:
        if not a:
            continue
        mb, _, host = a.partition("@")
        parts.append(b"(" + q(name.encode("latin-1") if name else None) + b" NIL " + q(mb) + b" " + q(host or None) + b")")
    return b"(" + b"".join(parts) + b")" if parts else b"NIL"

def envelope(data):
    h = hdrs(data)
    g = lambda k: h.get(k)
    frm = addrs(g("from"))
    return (b"(" + q(g("date")) + b" " + q(g("subject")) + b" " + frm + b" " + (addrs(g("sender")) if g("sender") else frm)
            + b" " + (addrs(g("reply-to")) if g("reply-to") else frm) + b" " + addrs(g("to")) + b" " + addrs(g("cc"))
            + b" " + addrs(g("bcc")) + b" " + q(g("in-reply-to")) + b" " + q(g("message-id")) + b")")

def bstruct(part):
    if part.is_multipart():
        return b"(" + b"".join(bstruct(p) for p in part.get_payload()) + b" " + q(part.get_content_subtype().upper()) + b")"
    mt, st = part.get_content_maintype(), part.get_content_subtype()
    params = part.get_params()[1:] if part.get_params() else []
    ps = b"(" + b" ".join(q(k) + b" " + q(v if isinstance(v, str) else str(v)) for k, v in params) + b")" if params else b"NIL"
    payload = part.get_payload(decode=False)
    size = len(payload.encode("latin-1", "replace") if isinstance(payload, str) else b"")
    cte = (part.get("Content-Transfer-Encoding") or "7bit").upper()
    s = b"(" + q(mt.upper()) + b" " + q(st.upper()) + b" " + ps + b" " + q(part.get("Content-ID")) + b" NIL " + q(cte) + b" %d" % size
    if mt == "text":
        s += b" %d" % payload.count("\n") if isinstance(payload, str) else b" 0"
    disp = part.get_content_disposition()
    s += b" NIL " + (b"(" + q(disp.upper()) + (b" (\"FILENAME\" " + q(part.get_filename()) + b")" if part.get_filename() else b" NIL") + b")" if disp else b"NIL")
    return s + b")"

def idate(t):
    return time.strftime("%d-%b-%Y %H:%M:%S +0000", time.gmtime(t))

# ---------------------------------------------------------------- insiemi di numeri
def seqset(s, mx):
    out = set()
    for p in s.split(","):
        if ":" in p:
            a, b = p.split(":")
            a = mx if a == "*" else int(a)
            b = mx if b == "*" else int(b)
            if a > b:
                a, b = b, a
            out.update(range(a, b + 1))
        else:
            out.add(mx if p == "*" else int(p))
    return out

# ---------------------------------------------------------------- argomenti
def tokens(b):
    """atomi, stringhe e liste dagli argomenti di un comando (letterali gia' in linea)."""
    i, out, stack = 0, [], []
    cur = out
    while i < len(b):
        c = b[i:i+1]
        if c == b" ":
            i += 1
        elif c == b"(":
            stack.append(cur); n = []; cur.append(n); cur = n; i += 1
        elif c == b")":
            cur = stack.pop(); i += 1
        elif c == b'"':
            j, s = i + 1, bytearray()
            while b[j:j+1] != b'"':
                if b[j:j+1] == b"\\":
                    j += 1
                s += b[j:j+1]; j += 1
            cur.append(bytes(s)); i = j + 1
        elif c == b"{":
            j = b.index(b"}", i)
            n = int(b[i+1:j].rstrip(b"+"))
            cur.append(b[j+3:j+3+n]); i = j + 3 + n
        else:
            j = i
            depth = 0
            while j < len(b) and (depth or b[j:j+1] not in (b" ", b")", b"(")):
                if b[j:j+1] == b"[": depth += 1
                if b[j:j+1] == b"]": depth -= 1
                j += 1
            cur.append(b[i:j]); i = j
    return out

class Imap:
    def __init__(self, conn, starttls_ctx=None, ctx=None):
        self.c, self.f = conn, conn.makefile("rb")
        self.ctx, self.plain = ctx, starttls_ctx is not None
        self.auth, self.box, self.seen_n = False, None, 0
    def w(self, b):
        self.c.sendall(b if isinstance(b, bytes) else b.encode())
    def readcmd(self):
        line = self.f.readline()
        if not line:
            return None
        buf = line
        while True:
            m = re.search(rb"\{(\d+)(\+?)\}\r\n$", buf)
            if not m:
                break
            if not m.group(2):
                self.w("+ Pronto\r\n")
            buf += self.f.read(int(m.group(1)))
            buf += self.f.readline()
        return buf.rstrip(b"\r\n")
    def caps(self):
        c = "IMAP4rev1 LITERAL+ IDLE UIDPLUS MOVE SPECIAL-USE ENABLE"
        if self.plain:
            c += " STARTTLS LOGINDISABLED"
        elif not self.auth:
            c += " AUTH=PLAIN"
        return c
    def run(self):
        self.w("* OK [CAPABILITY %s] Server di prova pronto\r\n" % self.caps())
        while True:
            try:
                line = self.readcmd()
            except (OSError, ValueError):
                return
            if line is None:
                return
            LOG.append(b"C: " + line[:200])
            tag, _, rest = line.partition(b" ")
            cmd, _, args = rest.partition(b" ")
            cmd = cmd.upper().decode()
            uid = False
            if cmd == "UID":
                uid = True
                cmd, _, args = args.partition(b" ")
                cmd = cmd.upper().decode()
            try:
                r = getattr(self, "c_" + cmd.lower(), None)
                if r is None:
                    self.w(tag + b" BAD comando sconosciuto\r\n")
                    continue
                res = r(tag, args, uid) if cmd in ("FETCH", "STORE", "COPY", "MOVE", "SEARCH", "EXPUNGE") else r(tag, args)
                if res == "esci":
                    return
            except Exception as e:
                import traceback; traceback.print_exc()
                self.w(tag + b" BAD errore: " + str(e).encode() + b"\r\n")
    def need(self, tag, sel=False):
        if not self.auth:
            self.w(tag + b" NO prima LOGIN\r\n"); return False
        if sel and self.box is None:
            self.w(tag + b" NO nessuna cartella\r\n"); return False
        return True
    def c_capability(self, tag, a):
        self.w("* CAPABILITY %s\r\n" % self.caps()); self.w(tag + b" OK CAPABILITY fatto\r\n")
    def c_noop(self, tag, a):
        self.updates(); self.w(tag + b" OK NOOP fatto\r\n")
    def c_logout(self, tag, a):
        self.w("* BYE arrivederci\r\n"); self.w(tag + b" OK LOGOUT fatto\r\n"); return "esci"
    def c_starttls(self, tag, a):
        if not self.plain:
            self.w(tag + b" BAD gia' cifrato\r\n"); return
        self.w(tag + b" OK inizia il TLS\r\n")
        self.c = self.ctx.wrap_socket(self.c, server_side=True)
        self.f = self.c.makefile("rb"); self.plain = False
    def okuser(self, u, p):
        return u == casella.UTENTE.encode() and p == casella.PASSWORD.encode()
    def c_login(self, tag, a):
        if self.plain:
            self.w(tag + b" NO [PRIVACYREQUIRED] prima STARTTLS\r\n"); return
        t = tokens(a)
        if len(t) == 2 and self.okuser(t[0], t[1]):
            self.auth = True; self.w(tag + b" OK [CAPABILITY %s] benvenuto\r\n" % self.caps().encode())
        else:
            self.w(tag + b" NO [AUTHENTICATIONFAILED] Credenziali non valide\r\n")
    def c_authenticate(self, tag, a):
        t = a.split(b" ")
        if t[0].upper() != b"PLAIN":
            self.w(tag + b" NO meccanismo non supportato\r\n"); return
        if len(t) > 1:
            resp = t[1]
        else:
            self.w("+ \r\n"); resp = self.f.readline().strip()
        try:
            _, u, p = base64.b64decode(resp).split(b"\0")
        except Exception:
            self.w(tag + b" BAD base64\r\n"); return
        if self.okuser(u, p):
            self.auth = True; self.w(tag + b" OK [CAPABILITY %s] benvenuto\r\n" % self.caps().encode())
        else:
            self.w(tag + b" NO [AUTHENTICATIONFAILED] Credenziali non valide\r\n")
    def c_enable(self, tag, a):
        self.w(tag + b" OK fatto\r\n")
    def c_list(self, tag, a):
        if not self.need(tag): return
        t = tokens(a)
        pat = t[1].decode() if len(t) > 1 else "*"
        rx = "^" + re.escape(pat).replace(r"\*", ".*").replace("%", "[^/]*") + "$"
        with LOCK:
            for n, b in BOXES.items():
                if re.match(rx, n):
                    self.w(b"* LIST (" + " ".join(b.flags).encode() + b') "/" ' + q(n) + b"\r\n")
        self.w(tag + b" OK LIST fatto\r\n")
    c_lsub = c_list
    def c_status(self, tag, a):
        if not self.need(tag): return
        t = tokens(a)
        b = BOXES.get(t[0].decode())
        if not b:
            self.w(tag + b" NO cartella inesistente\r\n"); return
        uns = sum(1 for m in b.msgs if "\\Seen" not in m["flags"])
        self.w(b"* STATUS " + q(b.name) + b" (MESSAGES %d UNSEEN %d UIDNEXT %d UIDVALIDITY %d)\r\n" % (len(b.msgs), uns, b.uidnext, b.uidv))
        self.w(tag + b" OK STATUS fatto\r\n")
    def c_select(self, tag, a, ro=False):
        if not self.need(tag): return
        n = tokens(a)[0].decode()
        if n.upper() == "INBOX": n = "INBOX"
        b = BOXES.get(n)
        if not b:
            self.box = None; self.w(tag + b" NO cartella inesistente\r\n"); return
        self.box = b
        with LOCK:
            self.seen_n = len(b.msgs)
            uns = [i + 1 for i, m in enumerate(b.msgs) if "\\Seen" not in m["flags"]]
            self.w("* %d EXISTS\r\n* 0 RECENT\r\n" % len(b.msgs))
            self.w("* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n")
            if uns: self.w("* OK [UNSEEN %d] primo non letto\r\n" % uns[0])
            self.w("* OK [UIDVALIDITY %d] UID validi\r\n* OK [UIDNEXT %d] prossimo UID\r\n" % (b.uidv, b.uidnext))
        self.w(tag + (b" OK [READ-ONLY] fatto\r\n" if ro else b" OK [READ-WRITE] SELECT fatto\r\n"))
    def c_examine(self, tag, a):
        self.c_select(tag, a, True)
    def c_close(self, tag, a):
        self.box = None; self.w(tag + b" OK fatto\r\n")
    def updates(self):
        if self.box is None: return
        with LOCK:
            n = len(self.box.msgs)
            if n != self.seen_n:
                self.w("* %d EXISTS\r\n" % n); self.seen_n = n
    def sel(self, s, uid):
        b = self.box
        if uid:
            mx = b.msgs[-1]["uid"] if b.msgs else 0
            us = seqset(s, mx)
            return [(i + 1, m) for i, m in enumerate(b.msgs) if m["uid"] in us]
        ss = seqset(s, len(b.msgs))
        return [(i + 1, m) for i, m in enumerate(b.msgs) if i + 1 in ss]
    def c_fetch(self, tag, a, uid):
        if not self.need(tag, True): return
        s, _, items = a.partition(b" ")
        its = re.findall(rb"BODY(?:\.PEEK)?\[[^\]]*\](?:<\d+\.\d+>)?|RFC822\.SIZE|RFC822\.HEADER|RFC822|[A-Z0-9.]+", items.upper())
        exp = []
        for i in its:
            if i == b"ALL": exp += [b"FLAGS", b"INTERNALDATE", b"RFC822.SIZE", b"ENVELOPE"]
            elif i == b"FAST": exp += [b"FLAGS", b"INTERNALDATE", b"RFC822.SIZE"]
            elif i == b"FULL": exp += [b"FLAGS", b"INTERNALDATE", b"RFC822.SIZE", b"ENVELOPE", b"BODY"]
            else: exp.append(i)
        if uid and b"UID" not in exp: exp.insert(0, b"UID")
        with LOCK:
            for n, m in self.sel(s.decode(), uid):
                out = []
                for it in exp:
                    d = m["data"]
                    if it == b"UID": out.append(b"UID %d" % m["uid"])
                    elif it == b"FLAGS": out.append(b"FLAGS (" + " ".join(sorted(m["flags"])).encode() + b")")
                    elif it == b"INTERNALDATE": out.append(b'INTERNALDATE "' + idate(m["idate"]).encode() + b'"')
                    elif it == b"RFC822.SIZE": out.append(b"RFC822.SIZE %d" % len(d))
                    elif it == b"ENVELOPE": out.append(b"ENVELOPE " + envelope(d))
                    elif it in (b"BODYSTRUCTURE", b"BODY"):
                        out.append(it + b" " + bstruct(email.message_from_bytes(d)))
                    elif it.startswith(b"BODY"):
                        sec = it[it.index(b"[") + 1:it.index(b"]")]
                        if sec == b"":
                            val = d
                        elif sec == b"HEADER":
                            val = d[:d.find(b"\r\n\r\n") + 4]
                        elif sec == b"TEXT":
                            val = d[d.find(b"\r\n\r\n") + 4:]
                        else:
                            val = d[:d.find(b"\r\n\r\n") + 4]
                        if not it.startswith(b"BODY.PEEK"):
                            m["flags"].add("\\Seen")
                        out.append(b"BODY[" + sec + b"] {%d}\r\n" % len(val) + val)
                    elif it == b"RFC822":
                        out.append(b"RFC822 {%d}\r\n" % len(d) + d)
                self.w(b"* %d FETCH (" % n + b" ".join(out) + b")\r\n")
        self.w(tag + b" OK FETCH fatto\r\n")
    def c_store(self, tag, a, uid):
        if not self.need(tag, True): return
        s, op, fl = a.split(b" ", 2)
        fl = set(x.decode() for x in tokens(fl)[0]) if fl.startswith(b"(") else set(x.decode() for x in fl.split())
        op = op.upper()
        with LOCK:
            for n, m in self.sel(s.decode(), uid):
                if op.startswith(b"+"): m["flags"] |= fl
                elif op.startswith(b"-"): m["flags"] -= fl
                else: m["flags"] = set(fl)
                if not op.endswith(b".SILENT"):
                    self.w(b"* %d FETCH (" % n + (b"UID %d " % m["uid"] if uid else b"") + b"FLAGS (" + " ".join(sorted(m["flags"])).encode() + b"))\r\n")
        self.w(tag + b" OK STORE fatto\r\n")
    def c_copy(self, tag, a, uid, move=False):
        if not self.need(tag, True): return
        s, _, dst = a.partition(b" ")
        dn = tokens(dst)[0].decode()
        d = BOXES.get(dn)
        if not d:
            self.w(tag + b" NO [TRYCREATE] cartella inesistente\r\n"); return
        with LOCK:
            sel = self.sel(s.decode(), uid)
            src, new = [], []
            for n, m in sel:
                nm = d.add(m["data"], m["flags"] - {"\\Deleted"}, m["idate"])
                src.append(str(m["uid"])); new.append(str(nm["uid"]))
            code = b"[COPYUID %d %s %s]" % (d.uidv, ",".join(src).encode(), ",".join(new).encode())
            if move:
                self.w(b"* OK " + code + b"\r\n")
                for n, m in sorted(sel, key=lambda x: -x[0]):
                    self.box.msgs.remove(m); self.w("* %d EXPUNGE\r\n" % n)
                self.seen_n = len(self.box.msgs)
                self.w(tag + b" OK MOVE fatto\r\n")
            else:
                self.w(tag + b" OK " + code + b" COPY fatto\r\n")
    def c_move(self, tag, a, uid):
        self.c_copy(tag, a, uid, True)
    def c_expunge(self, tag, a, uid):
        if not self.need(tag, True): return
        with LOCK:
            b = self.box
            only = self.sel(a.decode(), True) if uid else None
            for i in range(len(b.msgs) - 1, -1, -1):
                m = b.msgs[i]
                if "\\Deleted" in m["flags"] and (only is None or any(x[1] is m for x in only)):
                    del b.msgs[i]; self.w("* %d EXPUNGE\r\n" % (i + 1))
            self.seen_n = len(b.msgs)
        self.w(tag + b" OK EXPUNGE fatto\r\n")
    def match(self, k, n, m):
        key = k.pop(0)
        K = key.upper() if isinstance(key, bytes) else key
        d = m["data"]
        txt = lambda: email.message_from_bytes(d)
        def has(h, s):
            v = hdrs(d).get(h, b"")
            dec = str(email.header.make_header(email.header.decode_header(v.decode("latin-1"))))
            return s.decode("utf-8").lower() in dec.lower()
        if K == b"ALL": return True
        if K == b"UNSEEN": return "\\Seen" not in m["flags"]
        if K == b"SEEN": return "\\Seen" in m["flags"]
        if K == b"FLAGGED": return "\\Flagged" in m["flags"]
        if K == b"DELETED": return "\\Deleted" in m["flags"]
        if K == b"SUBJECT": return has("subject", k.pop(0))
        if K == b"FROM": return has("from", k.pop(0))
        if K == b"TO": return has("to", k.pop(0))
        if K in (b"TEXT", b"BODY"):
            s = k.pop(0).decode("utf-8").lower()
            msg = txt()
            body = ""
            for p in msg.walk():
                if p.get_content_maintype() == "text":
                    try: body += p.get_content()
                    except Exception: pass
            hd = " ".join(str(email.header.make_header(email.header.decode_header(v))) for v in (msg.get("subject", ""), msg.get("from", "")))
            return s in body.lower() or (K == b"TEXT" and s in hd.lower())
        if K == b"OR":
            a = self.match(k, n, m); b = self.match(k, n, m); return a or b
        if K == b"NOT": return not self.match(k, n, m)
        if K == b"UID": return m["uid"] in seqset(k.pop(0).decode(), self.box.msgs[-1]["uid"] if self.box.msgs else 0)
        if isinstance(key, list):
            kk = list(key); r = True
            while kk: r = self.match(kk, n, m) and r
            return r
        return n in seqset(key.decode(), len(self.box.msgs))
    def c_search(self, tag, a, uid):
        if not self.need(tag, True): return
        t = tokens(a)
        if t and t[0].upper() == b"CHARSET": t = t[2:]
        res = []
        with LOCK:
            for i, m in enumerate(self.box.msgs):
                k = list(t); ok = True
                while k: ok = self.match(k, i + 1, m) and ok
                if ok: res.append(m["uid"] if uid else i + 1)
        self.w(b"* SEARCH" + b"".join(b" %d" % x for x in res) + b"\r\n")
        self.w(tag + b" OK SEARCH fatto\r\n")
    def c_append(self, tag, a):
        if not self.need(tag): return
        t = tokens(a)
        b = BOXES.get(t[0].decode())
        if not b:
            self.w(tag + b" NO [TRYCREATE] cartella inesistente\r\n"); return
        fl = set(x.decode() for x in t[1]) if len(t) > 2 and isinstance(t[1], list) else set()
        with LOCK:
            m = b.add(t[-1], fl)
        LOG.append(b"APPEND " + t[0])
        self.w(tag + b" OK [APPENDUID %d %d] APPEND fatto\r\n" % (b.uidv, m["uid"]))
    def c_idle(self, tag, a):
        if not self.need(tag): return
        self.w("+ in attesa\r\n")
        self.c.settimeout(0.5)
        try:
            while True:
                self.updates()
                try:
                    l = self.f.readline()
                except (socket.timeout, TimeoutError, ssl.SSLError, OSError):
                    continue
                if not l or l.strip().upper() == b"DONE":
                    break
        finally:
            self.c.settimeout(None)
        self.w(tag + b" OK IDLE finito\r\n")

# ---------------------------------------------------------------- SMTP
class Smtp:
    def __init__(self, conn, ctx, plain, outdir):
        self.c, self.f, self.ctx, self.plain, self.out = conn, conn.makefile("rb"), ctx, plain, outdir
        self.auth, self.frm, self.rcpt = False, None, []
    def w(self, s):
        self.c.sendall(s.encode() + b"\r\n")
    def rl(self):
        l = self.f.readline()
        if not l: raise EOFError
        LOG.append(b"S: " + l.rstrip()[:200])
        return l.rstrip(b"\r\n")
    def run(self):
        self.w("220 smtp.frog.test ESMTP di prova")
        while True:
            try:
                l = self.rl()
            except (EOFError, OSError, ValueError):
                return
            cmd = l[:4].upper().decode(errors="replace")
            arg = l[5:]
            if cmd in ("EHLO", "HELO"):
                ext = ["250-smtp.frog.test ciao", "250-8BITMIME", "250-SIZE 10000000", "250-PIPELINING"]
                if self.plain: ext.append("250-STARTTLS")
                else: ext.append("250-AUTH PLAIN LOGIN")
                ext.append("250 SMTPUTF8")
                for e in ext: self.w(e)
            elif cmd == "STAR" and self.plain:
                self.w("220 pronto per il TLS")
                self.c = self.ctx.wrap_socket(self.c, server_side=True)
                self.f = self.c.makefile("rb"); self.plain = False
            elif cmd == "AUTH":
                p = arg.split(b" ")
                if self.plain:
                    self.w("530 prima STARTTLS"); continue
                if p[0].upper() == b"PLAIN":
                    if len(p) > 1: r = p[1]
                    else: self.w("334 "); r = self.rl()
                    try: _, u, pw = base64.b64decode(r).split(b"\0")
                    except Exception: self.w("501 base64"); continue
                elif p[0].upper() == b"LOGIN":
                    self.w("334 VXNlcm5hbWU6"); u = base64.b64decode(self.rl())
                    self.w("334 UGFzc3dvcmQ6"); pw = base64.b64decode(self.rl())
                else:
                    self.w("504 meccanismo sconosciuto"); continue
                if u == casella.UTENTE.encode() and pw == casella.PASSWORD.encode():
                    self.auth = True; self.w("235 2.7.0 autenticato")
                else:
                    self.w("535 5.7.8 Credenziali non valide")
            elif cmd == "MAIL":
                if not self.auth: self.w("530 5.7.0 serve l'autenticazione"); continue
                self.frm = re.search(rb"<([^>]*)>", arg).group(1).decode(); self.rcpt = []
                self.w("250 mittente ok")
            elif cmd == "RCPT":
                if self.frm is None: self.w("503 prima MAIL"); continue
                self.rcpt.append(re.search(rb"<([^>]*)>", arg).group(1).decode()); self.w("250 destinatario ok")
            elif cmd == "DATA":
                if not self.rcpt: self.w("503 nessun destinatario"); continue
                self.w("354 scrivi, finisci con .")
                lines = []
                while True:
                    x = self.f.readline()
                    if x in (b".\r\n", b".\n", b""): break
                    if x.startswith(b".."): x = x[1:]
                    lines.append(x)
                data = b"".join(lines)
                os.makedirs(self.out, exist_ok=True)
                n = len([f for f in os.listdir(self.out) if f.endswith(".eml")]) + 1
                with open(os.path.join(self.out, "inviato-%d.eml" % n), "wb") as fh: fh.write(data)
                with open(os.path.join(self.out, "inviato-%d.json" % n), "w") as fh:
                    json.dump({"from": self.frm, "rcpt": self.rcpt}, fh)
                if casella.UTENTE in self.rcpt:
                    with LOCK: BOXES["INBOX"].add(data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
                self.w("250 2.0.0 accettato come %d" % n); self.frm = None
            elif cmd == "RSET":
                self.frm, self.rcpt = None, []; self.w("250 ok")
            elif cmd == "NOOP":
                self.w("250 ok")
            elif cmd == "QUIT":
                self.w("221 ciao"); return
            else:
                self.w("502 comando sconosciuto")

def serve(port, handler):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", port)); s.listen(16)
    def loop():
        while True:
            c, _ = s.accept()
            def one(c=c):
                try: handler(c)
                except Exception as e: print("errore:", e, file=sys.stderr)
                finally:
                    try: c.close()
                    except Exception: pass
            threading.Thread(target=one, daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cert", required=True); ap.add_argument("--key", required=True)
    ap.add_argument("--dir", required=True)
    ap.add_argument("--imap", type=int, default=9930); ap.add_argument("--imap-starttls", type=int, default=10143)
    ap.add_argument("--smtp", type=int, default=4650); ap.add_argument("--smtp-starttls", type=int, default=10587)
    ap.add_argument("--molti", type=int, default=1500)
    ap.add_argument("--tls12", action="store_true", help="solo TLS 1.2")
    o = ap.parse_args()
    mkboxes(o.molti)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(o.cert, o.key)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    if o.tls12: ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    else: ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    serve(o.imap, lambda c: Imap(ctx.wrap_socket(c, server_side=True)).run())
    serve(o.imap_starttls, lambda c: Imap(c, starttls_ctx=ctx, ctx=ctx).run())
    serve(o.smtp, lambda c: Smtp(ctx.wrap_socket(c, server_side=True), ctx, False, os.path.join(o.dir, "inviati")).run())
    serve(o.smtp_starttls, lambda c: Smtp(c, ctx, True, os.path.join(o.dir, "inviati")).run())
    print("pronto", flush=True)
    try:
        while True:
            time.sleep(1)
            with open(os.path.join(o.dir, "log.txt"), "wb") as fh:
                fh.write(b"\n".join(LOG[-2000:]))
    except KeyboardInterrupt:
        pass

if __name__ == "__main__":
    main()
