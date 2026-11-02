#!/usr/bin/env python3
"""Frog OS - test automatico in QEMU.

Avvia il kernel, invia comandi sulla porta seriale, verifica l'output atteso
e salva una schermata del display VGA (build/screen.png).
"""
import os, socket, subprocess, sys, time

QEMU = os.environ.get("QEMU", "qemu-system-x86_64")
KERNEL = "build/frog.elf"
MON = "build/monitor.sock"

TESTS = [
    ("help",         "Comandi disponibili"),
    ("echo ciao rana", "ciao rana"),
    ("uname -a",     "x86_64"),
    ("mem",          "MiB"),
    ("cpu",          "Produttore"),
    ("pippo",        "comando non trovato: pippo"),
]


def read_until(proc, needle, timeout=5.0):
    buf = b""
    end = time.time() + timeout
    os.set_blocking(proc.stdout.fileno(), False)
    while time.time() < end:
        try:
            chunk = proc.stdout.read()
        except BlockingIOError:
            chunk = None
        if chunk:
            buf += chunk
            if needle.encode() in buf:
                return buf.decode(errors="replace"), True
        else:
            time.sleep(0.05)
    return buf.decode(errors="replace"), False


def monitor(cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(MON)
    s.recv(4096)
    s.sendall(cmd.encode() + b"\n")
    time.sleep(0.5)
    s.close()


def main():
    if os.path.exists(MON):
        os.remove(MON)
    proc = subprocess.Popen(
        [QEMU, "-kernel", KERNEL, "-m", "128M", "-display", "none",
         "-serial", "stdio", "-monitor", f"unix:{MON},server,nowait",
         "-no-reboot"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    ok = True
    out, found = read_until(proc, "frog# ", 10)
    print(out)
    if not found:
        print("FALLITO: il prompt non e' comparso")
        proc.kill()
        return 1
    for cmd, expect in TESTS:
        proc.stdin.write(cmd.encode() + b"\r")
        proc.stdin.flush()
        out, found = read_until(proc, expect, 5)
        out2, _ = read_until(proc, "frog# ", 3)
        print(out + out2, end="")
        print(f"\n   [{'OK' if found else 'FALLITO'}] {cmd!r} -> atteso {expect!r}")
        ok &= found
    # schermata VGA
    try:
        monitor("screendump build/screen.ppm")
        time.sleep(0.5)
        from PIL import Image
        Image.open("build/screen.ppm").save("build/screen.png")
        print("schermata salvata in build/screen.png")
    except Exception as e:
        print("schermata non disponibile:", e)
    proc.stdin.write(b"halt\r")
    proc.stdin.flush()
    try:
        proc.wait(5)
        print("halt: QEMU si e' spento correttamente")
    except subprocess.TimeoutExpired:
        print("halt: QEMU non si e' spento, lo termino")
        proc.kill()
        ok = False
    print("\nRISULTATO:", "TUTTI I TEST PASSATI" if ok else "CI SONO ERRORI")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
