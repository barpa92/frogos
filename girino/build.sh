#!/bin/sh
# compila Girino (da girino/)
set -e
mkdir -p ../build/girino
for f in gc ustr image jpeg rt html css layout net http cookie prefetch media vp8 vp9 webm opus silk ui jsval jslex jsparse jseval jslib jsdom jsbig sha256 sha512 bn pk x509 x25519 chacha gcm tls main; do nasm -f elf64 -g -o ../build/girino/$f.o $f.asm; done
ld -o ../build/girino/girino ../build/girino/gc.o ../build/girino/ustr.o ../build/girino/image.o ../build/girino/jpeg.o ../build/girino/rt.o ../build/girino/html.o ../build/girino/css.o ../build/girino/layout.o ../build/girino/net.o ../build/girino/http.o ../build/girino/cookie.o ../build/girino/prefetch.o ../build/girino/media.o ../build/girino/vp8.o ../build/girino/vp9.o ../build/girino/webm.o ../build/girino/opus.o ../build/girino/silk.o ../build/girino/ui.o ../build/girino/jsval.o ../build/girino/jslex.o ../build/girino/jsparse.o ../build/girino/jseval.o ../build/girino/jslib.o ../build/girino/jsdom.o ../build/girino/jsbig.o ../build/girino/sha256.o ../build/girino/sha512.o ../build/girino/bn.o ../build/girino/pk.o ../build/girino/x509.o ../build/girino/x25519.o ../build/girino/chacha.o ../build/girino/gcm.o ../build/girino/tls.o ../build/girino/main.o
