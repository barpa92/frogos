#!/usr/bin/env python3
"""Genera src/keymap.xkb: la mappa dei tasti (formato xkb_v1) che il compositore
passa ai programmi Wayland. Layout US, come la console del kernel; codici =
evdev + 8. E' volutamente minima (un paio di KiB): i modificatori li calcola il
kernel e li comunica con wl_keyboard.modifiers.
Con --check la verifica con libxkbcommon, se c'e'."""
import sys, ctypes

NAMES = {'-':'minus','=':'equal','[':'bracketleft',']':'bracketright',';':'semicolon',
 "'":'apostrophe','`':'grave','\\':'backslash',',':'comma','.':'period','/':'slash',
 '!':'exclam','@':'at','#':'numbersign','$':'dollar','%':'percent','^':'asciicircum',
 '&':'ampersand','*':'asterisk','(':'parenleft',')':'parenright','_':'underscore',
 '+':'plus','{':'braceleft','}':'braceright',':':'colon','"':'quotedbl','~':'asciitilde',
 '|':'bar','<':'less','>':'greater','?':'question'}
def sym(c): return NAMES.get(c, c)

keys = {}                                   # evdev -> (livello 1, livello 2 | None)
def row(first, plain, shift):
    for i, (a, b) in enumerate(zip(plain, shift)):
        keys[first + i] = (sym(a), sym(b))
row(2,  "1234567890-=", "!@#$%^&*()_+")
row(16, "qwertyuiop[]", "QWERTYUIOP{}")
row(30, "asdfghjkl;'`", 'ASDFGHJKL:"~')
row(43, "\\zxcvbnm,./", "|ZXCVBNM<>?")
single = {1:'Escape',14:'BackSpace',15:'Tab',28:'Return',29:'Control_L',42:'Shift_L',
 54:'Shift_R',55:'KP_Multiply',56:'Alt_L',57:'space',58:'Caps_Lock',69:'Num_Lock',
 70:'Scroll_Lock',71:'KP_7',72:'KP_8',73:'KP_9',74:'KP_Subtract',75:'KP_4',76:'KP_5',
 77:'KP_6',78:'KP_Add',79:'KP_1',80:'KP_2',81:'KP_3',82:'KP_0',83:'KP_Decimal',
 87:'F11',88:'F12',96:'KP_Enter',97:'Control_R',98:'KP_Divide',100:'Alt_R',102:'Home',
 103:'Up',104:'Prior',105:'Left',106:'Right',107:'End',108:'Down',109:'Next',
 110:'Insert',111:'Delete',125:'Super_L',126:'Super_R',127:'Menu'}
for i in range(10): single[59 + i] = 'F%d' % (i + 1)
for k, v in single.items(): keys[k] = (v, None)

out = ['xkb_keymap {', 'xkb_keycodes "frog" {', 'minimum = 8;', 'maximum = 255;']
for k in sorted(keys): out.append('<K%d> = %d;' % (k, k + 8))
out += ['};', 'xkb_types "frog" {',
 'type "ONE_LEVEL" { modifiers = none; map[None] = Level1; level_name[Level1] = "Any"; };',
 'type "TWO_LEVEL" { modifiers = Shift; map[Shift] = Level2; level_name[Level1] = "Base"; level_name[Level2] = "Shift"; };',
 'type "ALPHABETIC" { modifiers = Shift+Lock; map[Shift] = Level2; map[Lock] = Level2; level_name[Level1] = "Base"; level_name[Level2] = "Caps"; };',
 '};', 'xkb_compatibility "frog" {', '};', 'xkb_symbols "frog" {']
for k in sorted(keys):
    a, b = keys[k]
    if b is None: out.append('key <K%d> { type = "ONE_LEVEL", [ %s ] };' % (k, a))
    else:
        t = "ALPHABETIC" if len(a) == 1 and a.isalpha() else "TWO_LEVEL"
        out.append('key <K%d> { type = "%s", [ %s, %s ] };' % (k, t, a, b))
out += ['modifier_map Shift { <K42>, <K54> };', 'modifier_map Lock { <K58> };',
 'modifier_map Control { <K29>, <K97> };', 'modifier_map Mod1 { <K56>, <K100> };',
 'modifier_map Mod4 { <K125>, <K126> };', '};', '};', '']
text = "\n".join(out)
open(sys.argv[1], "w").write(text)
print(len(text), "byte")

if "--check" in sys.argv:
    x = ctypes.CDLL("libxkbcommon.so.0")
    for f in ("xkb_context_new", "xkb_keymap_new_from_string", "xkb_state_new"):
        getattr(x, f).restype = ctypes.c_void_p
    ctx = x.xkb_context_new(1)
    km = x.xkb_keymap_new_from_string(ctypes.c_void_p(ctx), text.encode(), 1, 0)
    assert km, "libxkbcommon rifiuta la mappa"
    st = x.xkb_state_new(ctypes.c_void_p(km))
    def s(code, mods=0, locked=0):
        x.xkb_state_update_mask(ctypes.c_void_p(st), mods, 0, locked, 0, 0, 0)
        return x.xkb_state_key_get_one_sym(ctypes.c_void_p(st), code + 8)
    assert s(30) == ord('a') and s(30, 1) == ord('A') and s(30, 0, 2) == ord('A')
    assert s(2) == ord('1') and s(2, 1) == ord('!') and s(2, 0, 2) == ord('1')
    assert s(28) == 0xff0d and s(103) == 0xff52 and s(57) == 0x20
    print("libxkbcommon: mappa valida")
