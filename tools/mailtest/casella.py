"""Casella di prova per Libellula: messaggi veri di varia forma, generati col modulo email.
Ogni messaggio e' (bytes, flags, internaldate)."""
import email.policy, email.utils, time
from email.message import EmailMessage
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from email.mime.image import MIMEImage
from email.mime.application import MIMEApplication
from email.header import Header

UTENTE = "prova@frog.test"
PASSWORD = "segreta"

# PNG 8x8 rosso (per le immagini in linea)
def png(colore=(200, 30, 30), lato=8):
    import zlib, struct
    raw = b"".join(b"\0" + bytes(colore) * lato for _ in range(lato))
    def ch(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return (b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", lato, lato, 8, 2, 0, 0, 0))
            + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b""))

def data(n):
    return email.utils.formatdate(1765000000 + n * 3600, localtime=False)

def base(m, n, da, a, ogg):
    m["From"] = da
    m["To"] = a
    m["Subject"] = ogg
    m["Date"] = data(n)
    m["Message-ID"] = "<msg%d@frog.test>" % n
    return m

def messaggi():
    out = []
    # 1. testo semplice ASCII
    m = EmailMessage()
    base(m, 1, "Mario Rossi <mario@esempio.it>", UTENTE, "Ciao dal test")
    m.set_content("Ciao,\nquesto e' un messaggio di prova.\n\nVisita https://frog.test/pagina per i dettagli.\n\nMario\n")
    out.append(m)
    # 2. UTF-8 quoted-printable, oggetto con parole codificate
    m = EmailMessage()
    base(m, 2, "=?UTF-8?Q?Jos=C3=A9_Garc=C3=ADa?= <jose@esempio.es>", UTENTE, "")
    del m["Subject"]
    m["Subject"] = "Perché così? Caffè ☕ e più"
    m.set_content("Città, perché, così: àèéìòù ÀÈÉ ñ ç ß €\nRiga lunga " + "parola " * 30 + "\n", cte="quoted-printable")
    out.append(m)
    # 3. ISO-8859-1 8bit
    raw = ("From: =?ISO-8859-1?Q?Fran=E7ois?= <francois@esempio.fr>\r\nTo: %s\r\n"
           "Subject: =?iso-8859-1?b?Q2Fm6SBlIGNy6G1l?=\r\nDate: %s\r\nMessage-ID: <msg3@frog.test>\r\n"
           "MIME-Version: 1.0\r\nContent-Type: text/plain; charset=ISO-8859-1\r\n"
           "Content-Transfer-Encoding: 8bit\r\n\r\nCaf\xe9 cr\xe8me br\xfbl\xe9e, \xe0 bient\xf4t.\r\n" % (UTENTE, data(3)))
    out.append(raw.encode("latin-1"))
    # 4. Windows-1252 con virgolette tipografiche ed euro
    raw = ("From: Negozio <shop@esempio.it>\r\nTo: %s\r\nSubject: Offerta da 10 \x80\r\n"
           "Date: %s\r\nMessage-ID: <msg4@frog.test>\r\nMIME-Version: 1.0\r\n"
           "Content-Type: text/plain; charset=windows-1252\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n"
           "=93Prezzo=94 speciale: 10 =80 =96 solo oggi=85\r\n" % (UTENTE, data(4)))
    out.append(raw.encode("latin-1"))
    # 5. format=flowed
    raw = ("From: Anna <anna@esempio.it>\r\nTo: %s\r\nSubject: Testo flowed\r\nDate: %s\r\n"
           "Message-ID: <msg5@frog.test>\r\nMIME-Version: 1.0\r\n"
           "Content-Type: text/plain; charset=UTF-8; format=flowed; delsp=no\r\n\r\n"
           "Questa riga e' spezzata dal programma \r\nche l'ha scritta ma va \r\nunita.\r\n\r\n"
           "> citazione che \r\n> continua\r\n\r\n -- \r\nAnna\r\n" % (UTENTE, data(5)))
    out.append(raw.encode())
    # 6. multipart/alternative testo + HTML
    m = EmailMessage()
    base(m, 6, "Newsletter <news@esempio.com>", UTENTE, "Notizie della settimana")
    m.set_content("Versione testo delle notizie.\n")
    m.add_alternative("<html><head><style>h1{color:#2e7d32}</style></head><body><h1>Notizie</h1>"
                      "<p>Versione <b>HTML</b> con un <a href='https://frog.test/link'>collegamento</a>.</p>"
                      "<p><img src='http://tracker.esempio.com/pixel.png' width=20 height=20 alt='px'></p>"
                      "<script>document.title='MALE'</script></body></html>", subtype="html")
    out.append(m)
    # 7. multipart/mixed con allegato PDF e immagine
    m = EmailMessage()
    base(m, 7, "Ufficio <ufficio@esempio.it>", UTENTE, "Fattura con allegati")
    m.set_content("In allegato la fattura e la foto.\n")
    m.add_attachment(b"%PDF-1.4\n% finto pdf di prova\n" + b"x" * 3000, maintype="application", subtype="pdf",
                     filename="fattura n. 12.pdf")
    m.add_attachment(png((30, 120, 200), 16), maintype="image", subtype="png", filename="foto.png")
    m.add_attachment("Résumé in UTF-8\n".encode(), maintype="text", subtype="plain", filename="riassunto è.txt")
    out.append(m)
    # 8. multipart/related: HTML con immagine cid
    m = EmailMessage()
    base(m, 8, "Grafica <grafica@esempio.it>", UTENTE, "Immagine in linea")
    m.set_content("Testo alternativo.\n")
    m.add_alternative("<html><body><p>Ecco il logo:</p><img src=\"cid:logo123@frog\" width=32 height=32>"
                      "<p>Fine.</p></body></html>", subtype="html")
    m.get_payload()[1].add_related(png((20, 160, 60), 32), maintype="image", subtype="png", cid="<logo123@frog>")
    out.append(m)
    # 9. base64 text/plain
    m = MIMEText("Testo in base64 con accenti: è à ù.\n", "plain", "utf-8")
    base(m, 9, "Base Sessantaquattro <b64@esempio.it>", UTENTE, "Codifica base64")
    out.append(m)
    # 10. solo HTML, utf-8, con entita'
    m = EmailMessage()
    base(m, 10, '"Rossi, Luca" <luca@esempio.it>', UTENTE + ", altro@esempio.it", "Solo HTML")
    m["Cc"] = "Terzo <terzo@esempio.it>"
    m.set_content("<p>Ciao &amp; benvenuto, <i>caf&egrave;</i>.</p><ul><li>uno</li><li>due</li></ul>", subtype="html")
    out.append(m)
    # 11. oggetto lungo piegato su piu' righe
    m = EmailMessage()
    base(m, 11, "Lungo <lungo@esempio.it>", UTENTE,
         "Un oggetto molto lungo che il programma di posta piega su piu' righe perche' supera i settantotto caratteri")
    m.set_content("Corpo.\n")
    out.append(m)
    # 12. risposta con In-Reply-To/References
    m = EmailMessage()
    base(m, 12, "Mario Rossi <mario@esempio.it>", UTENTE, "Re: Ciao dal test")
    m["In-Reply-To"] = "<msg1@frog.test>"
    m["References"] = "<msg1@frog.test>"
    m["Reply-To"] = "Mario (ufficio) <mario.ufficio@esempio.it>"
    m.set_content("> Ciao,\n> questo e' un messaggio di prova.\n\nRispondo sotto.\n")
    out.append(m)
    res = []
    for i, x in enumerate(out):
        b = x if isinstance(x, bytes) else x.as_bytes(policy=email.policy.SMTP)
        res.append([b, {"\\Seen"} if i % 3 == 0 else set(), 1765000000 + (i + 1) * 3600])
    return res

def molti(n=1500):
    res = []
    for i in range(n):
        m = EmailMessage()
        base(m, 100 + i, "Robot %d <robot%d@esempio.it>" % (i % 7, i % 7), UTENTE, "Messaggio numero %d" % (i + 1))
        m.set_content("Messaggio automatico %d.\n" % (i + 1))
        res.append([m.as_bytes(policy=email.policy.SMTP), {"\\Seen"} if i < n - 20 else set(),
                    1765000000 + i * 60])
    return res
