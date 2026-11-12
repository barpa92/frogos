#!/usr/bin/env python3
"""Genera le mappe dei tasti di Frog da una sola descrizione dei layout:
  src/keytab.inc      tabelle per il kernel (console e /proc/keymap): per ogni
                      layout 4 livelli x 128 scancode, un codice Unicode a tasto
  src/keymap_XX.xkb   la stessa mappa in formato xkb_v1, che il compositore
                      passa ai programmi Wayland (codici = evdev + 8)
Livelli: 1 normale, 2 Maiusc, 3 AltGr, 4 Maiusc+AltGr.
Con --check le mappe xkb vengono verificate con libxkbcommon, se c'e'."""
import sys, ctypes, os

NAMES = {'-':'minus','=':'equal','[':'bracketleft',']':'bracketright',';':'semicolon',
 "'":'apostrophe','`':'grave','\\':'backslash',',':'comma','.':'period','/':'slash',
 '!':'exclam','@':'at','#':'numbersign','$':'dollar','%':'percent','^':'asciicircum',
 '&':'ampersand','*':'asterisk','(':'parenleft',')':'parenright','_':'underscore',
 '+':'plus','{':'braceleft','}':'braceright',':':'colon','"':'quotedbl','~':'asciitilde',
 '|':'bar','<':'less','>':'greater','?':'question',' ':'space',
 'è':'egrave','é':'eacute','ò':'ograve','à':'agrave','ù':'ugrave','ì':'igrave',
 'ç':'ccedilla','°':'degree','§':'section','£':'sterling','€':'EuroSign','¬':'notsign',
 '¹':'onesuperior','²':'twosuperior','³':'threesuperior','¼':'onequarter','½':'onehalf'}
def sym(c): return NAMES.get(c, c)

def rows(spec):
    """spec: lista di (primo scancode, livello1, livello2[, livello3[, livello4]]);
    uno spazio in un livello alto = niente"""
    keys = {}
    for first, *levels in spec:
        for i in range(len(levels[0])):
            k = []
            for lv in levels:
                c = lv[i] if i < len(lv) else ' '
                k.append(c if c != ' ' else None)
            while len(k) < 4: k.append(None)
            keys[first + i] = k
    return keys

LAYOUTS = {
 'us': rows([(2,  "1234567890-=", "!@#$%^&*()_+"),
             (16, "qwertyuiop[]", "QWERTYUIOP{}"),
             (30, "asdfghjkl;'`", 'ASDFGHJKL:"~'),
             (43, "\\zxcvbnm,./", "|ZXCVBNM<>?"),
             (86, "<", ">")]),
 'it': rows([(2,  "1234567890'ì", '!"£$%&/()=?^', "¹²³¼½¬{[]}`~"),
             (16, "qwertyuiopè+", "QWERTYUIOPé*", "  €       []", "          {}"),
             (30, "asdfghjklòàù", "ASDFGHJKLç°§", "         @# "),
             (41, "\\", "|", "¬"),
             (44, "zxcvbnm,.-", "ZXCVBNM;:_"),
             (86, "<", ">")]),
}
LAYOUTS['it'][43] = ['ù', '§', None, None]      # il tasto accanto a Invio
# sulla tastiera italiana lo scancode 41 e' "\ |" e il 40 e' "à °": la riga
# 30.. qui sopra copre 30-41, quindi il 41 va rimesso a posto
LAYOUTS['it'][41] = ['\\', '|', '¬', None]
LAYOUTS['it'][40] = ['à', '°', '#', None]
LAYOUTS['it'][39] = ['ò', 'ç', '@', None]

# tasti uguali in ogni layout: (evdev, simbolo xkb, carattere per la console o 0)
FIXED = [(1,'Escape',27),(14,'BackSpace',8),(15,'Tab',9),(28,'Return',10),(29,'Control_L',0),
 (42,'Shift_L',0),(54,'Shift_R',0),(55,'KP_Multiply',ord('*')),(56,'Alt_L',0),(57,'space',32),
 (58,'Caps_Lock',0),(69,'Num_Lock',0),(70,'Scroll_Lock',0),(71,'KP_7',ord('7')),(72,'KP_8',ord('8')),
 (73,'KP_9',ord('9')),(74,'KP_Subtract',ord('-')),(75,'KP_4',ord('4')),(76,'KP_5',ord('5')),
 (77,'KP_6',ord('6')),(78,'KP_Add',ord('+')),(79,'KP_1',ord('1')),(80,'KP_2',ord('2')),
 (81,'KP_3',ord('3')),(82,'KP_0',ord('0')),(83,'KP_Decimal',ord('.')),(87,'F11',0),(88,'F12',0),
 (96,'KP_Enter',0),(97,'Control_R',0),(98,'KP_Divide',0),(100,None,0),(102,'Home',0),(103,'Up',0),
 (104,'Prior',0),(105,'Left',0),(106,'Right',0),(107,'End',0),(108,'Down',0),(109,'Next',0),
 (110,'Insert',0),(111,'Delete',0),(125,'Super_L',0),(126,'Super_R',0),(127,'Menu',0)]
FIXED += [(59 + i, 'F%d' % (i + 1), 0) for i in range(10)]

def xkb(name, keys):
    altgr = any(k[2] or k[3] for k in keys.values())
    out = ['xkb_keymap {', 'xkb_keycodes "frog" {', 'minimum = 8;', 'maximum = 255;']
    for k in sorted(set(keys) | {f[0] for f in FIXED}): out.append('<K%d> = %d;' % (k, k + 8))
    out += ['};', 'xkb_types "frog" {',
     'type "ONE_LEVEL" { modifiers = none; map[None] = Level1; level_name[Level1] = "Any"; };',
     'type "TWO_LEVEL" { modifiers = Shift; map[Shift] = Level2; level_name[Level1] = "Base"; level_name[Level2] = "Shift"; };',
     'type "ALPHABETIC" { modifiers = Shift+Lock; map[Shift] = Level2; map[Lock] = Level2; level_name[Level1] = "Base"; level_name[Level2] = "Caps"; };',
     'type "FOUR_LEVEL" { modifiers = Shift+Mod5; map[Shift] = Level2; map[Mod5] = Level3; map[Shift+Mod5] = Level4; '
     'level_name[Level1] = "Base"; level_name[Level2] = "Shift"; level_name[Level3] = "AltGr"; level_name[Level4] = "Shift AltGr"; };',
     'type "FOUR_LEVEL_ALPHABETIC" { modifiers = Shift+Lock+Mod5; map[Shift] = Level2; map[Lock] = Level2; map[Mod5] = Level3; '
     'map[Shift+Mod5] = Level4; map[Lock+Mod5] = Level3; map[Shift+Lock+Mod5] = Level4; '
     'level_name[Level1] = "Base"; level_name[Level2] = "Shift"; level_name[Level3] = "AltGr"; level_name[Level4] = "Shift AltGr"; };',
     '};', 'xkb_compatibility "frog" {', '};', 'xkb_symbols "%s" {' % name]
    for k in sorted(keys):
        a, b, c, d = keys[k]
        alpha = len(a) == 1 and a.isalpha() and b == a.upper()
        if c or d:
            t = "FOUR_LEVEL_ALPHABETIC" if alpha else "FOUR_LEVEL"
            syms = [sym(a), sym(b or a), sym(c or a), sym(d or c or a)]
        else:
            t = "ALPHABETIC" if alpha else "TWO_LEVEL"
            syms = [sym(a), sym(b or a)]
        out.append('key <K%d> { type = "%s", [ %s ] };' % (k, t, ", ".join(syms)))
    for k, s, _ in FIXED:
        if k == 100: s = 'ISO_Level3_Shift' if altgr else 'Alt_R'
        out.append('key <K%d> { type = "ONE_LEVEL", [ %s ] };' % (k, s))
    out += ['modifier_map Shift { <K42>, <K54> };', 'modifier_map Lock { <K58> };',
     'modifier_map Control { <K29>, <K97> };',
     'modifier_map Mod1 { <K56>%s };' % ('' if altgr else ', <K100>'),
     'modifier_map Mod4 { <K125>, <K126> };']
    if altgr: out.append('modifier_map Mod5 { <K100> };')
    out += ['};', '};', '']
    return "\n".join(out), altgr

def check(text, tests):
    x = ctypes.CDLL("libxkbcommon.so.0")
    for f in ("xkb_context_new", "xkb_keymap_new_from_string", "xkb_state_new"):
        getattr(x, f).restype = ctypes.c_void_p
    ctx = x.xkb_context_new(1)
    km = x.xkb_keymap_new_from_string(ctypes.c_void_p(ctx), text.encode(), 1, 0)
    assert km, "libxkbcommon rifiuta la mappa"
    st = x.xkb_state_new(ctypes.c_void_p(km))
    buf = ctypes.create_string_buffer(16)
    for code, mods, locked, want in tests:
        x.xkb_state_update_mask(ctypes.c_void_p(st), mods, 0, locked, 0, 0, 0)
        x.xkb_state_key_get_utf8(ctypes.c_void_p(st), code + 8, buf, 16)
        assert buf.value.decode() == want, (code, mods, locked, buf.value.decode(), want)

src = sys.argv[1]
inc = ["; generato da tools/mkkeymap.py: non modificare a mano",
       "; per ogni layout: 4 livelli (normale, Maiusc, AltGr, Maiusc+AltGr) x 128 scancode,",
       "; un codice Unicode per tasto (0 = niente)", "KEYTAB_SIZE equ 4 * 128 * 2", ""]
for n, (name, keys) in enumerate(LAYOUTS.items()):
    text, altgr = xkb(name, keys)
    open(os.path.join(src, "keymap_%s.xkb" % name), "w").write(text)
    inc.append("keytab_%s:" % name)
    for lv in range(4):
        row = [0] * 128
        for k, s, ch in FIXED:
            if ch: row[k] = ch
        for k, v in keys.items():
            c = v[lv] if v[lv] else (None if lv >= 2 else v[0])
            if c: row[k] = ord(c)
        for i in range(0, 128, 16):
            inc.append("    dw " + ", ".join("0x%04X" % c for c in row[i:i + 16]))
    inc.append("KBD_ALTGR_%s equ %d" % (name.upper(), 1 if altgr else 0))
    inc.append("")
    print(name, len(text), "byte")
    if "--check" in sys.argv:
        if name == 'us':
            check(text, [(30,0,0,'a'),(30,1,0,'A'),(30,0,2,'A'),(2,1,0,'!'),(2,0,2,'1'),(26,1,0,'{')])
        else:
            check(text, [(30,0,0,'a'),(30,1,0,'A'),(26,0,0,'è'),(26,1,0,'é'),(26,0x80,0,'['),
                         (26,0x81,0,'{'),(18,0x80,0,'€'),(39,0x80,0,'@'),(40,0x80,0,'#'),(39,1,0,'ç'),
                         (43,0,0,'ù'),(41,0,0,'\\'),(41,1,0,'|'),(12,0,0,"'"),(12,1,0,'?'),(13,0,0,'ì'),
                         (86,0,0,'<'),(86,1,0,'>'),(53,0,0,'-'),(53,1,0,'_'),(8,1,0,'/'),(30,0,2,'A'),
                         (18,0x80,2,'€'),(3,1,0,'"'),(4,1,0,'£')])
        print("  libxkbcommon: mappa valida, tasti giusti")
open(os.path.join(src, "keytab.inc"), "w").write("\n".join(inc))
