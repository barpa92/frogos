#!/usr/bin/env python3
"""Frog OS - test automatici in QEMU.

Avvia il kernel, invia comandi sulla seriale (IRQ4) e sulla tastiera PS/2
virtuale (IRQ1, tramite il monitor di QEMU), verifica l'output e salva le
schermate VGA in build/.
"""
import os, socket, subprocess, sys, time

QEMU = os.environ.get("QEMU", "qemu-system-x86_64")
KERNEL = "build/frog.bin"
MEM = os.environ.get("MEM", "128M")
MON = "build/monitor.sock"
results = []


class VM:
    def __init__(self, mem=None):
        if os.path.exists(MON):
            os.remove(MON)
        self.p = subprocess.Popen(
            [QEMU, "-kernel", KERNEL, "-m", mem or MEM, "-display", "none",
             "-serial", "stdio", "-monitor", f"unix:{MON},server,nowait",
             "-no-reboot"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT)
        os.set_blocking(self.p.stdout.fileno(), False)
        self.buf = ""

    def read_until(self, needle, timeout=5.0):
        end = time.time() + timeout
        while time.time() < end:
            try:
                chunk = self.p.stdout.read()
            except BlockingIOError:
                chunk = None
            if chunk:
                self.buf += chunk.decode(errors="replace")
                i = self.buf.find(needle)
                if i >= 0:
                    out = self.buf[: i + len(needle)]
                    self.buf = self.buf[i + len(needle):]
                    return out, True
            else:
                time.sleep(0.02)
        out, self.buf = self.buf, ""
        return out, False

    def send(self, text):
        self.p.stdin.write(text.encode() + b"\r")
        self.p.stdin.flush()

    def monitor(self, cmd):
        s = socket.socket(socket.AF_UNIX)
        s.connect(MON)
        time.sleep(0.1)
        s.recv(4096)
        s.sendall(cmd.encode() + b"\n")
        time.sleep(0.15)
        s.close()

    def type_keys(self, text):
        names = {" ": "spc", "-": "minus", "\n": "ret"}
        for ch in text:
            self.monitor("sendkey " + names.get(ch, ch))

    def screenshot(self, name):
        try:
            self.monitor(f"screendump build/{name}.ppm")
            time.sleep(0.4)
            from PIL import Image
            Image.open(f"build/{name}.ppm").save(f"build/{name}.png")
        except Exception as e:
            print("schermata non disponibile:", e)

    def vga_rows(self):
        """Legge la memoria video testuale: lista di 25 righe [(char, attr)]."""
        s = socket.socket(socket.AF_UNIX)
        s.connect(MON)
        time.sleep(0.1)
        s.recv(4096)
        for row in range(25):
            s.sendall(f"xp /80hx {0xb8000 + row * 160}\n".encode())
        time.sleep(0.8)
        s.settimeout(0.5)
        data = b""
        try:
            while True:
                d = s.recv(65536)
                if not d:
                    break
                data += d
        except OSError:
            pass
        s.close()
        cells = []
        for line in data.decode(errors="replace").splitlines():
            if line.startswith("00000000000b8"):
                cells += [int(x, 16) for x in line.split(":")[1].split()]
        return [[(c & 0xFF, c >> 8) for c in cells[r * 80:(r + 1) * 80]]
                for r in range(25)]

    def kill(self):
        self.p.kill()
        self.p.wait()


def check(name, ok, detail=""):
    results.append(ok)
    print(f"   [{'OK' if ok else 'FALLITO'}] {name} {detail}")


def cmd(vm, text, expect, timeout=5):
    vm.send(text)
    out, found = vm.read_until(expect, timeout)
    rest, _ = vm.read_until("frog# ", 3)
    print(out + rest, end="")
    check(repr(text), found, f"-> atteso {expect!r}")


def main():
    # --- avvio 1: shell, timer, interrupt, eccezioni ---
    vm = VM()
    out, found = vm.read_until("frog# ", 10)
    print(out, end="")
    check("avvio", found, "-> prompt comparso")
    if not found:
        vm.kill()
        return 1

    cmd(vm, "help", "crash")
    cmd(vm, "echo ciao rana", "ciao rana")
    cmd(vm, "uname -a", "0.3.0")
    cmd(vm, "mem", "RAM utilizzabile: 127 MiB")
    cmd(vm, "free", "Heap kernel: 0 byte in uso, 0 KiB mappati")
    cmd(vm, "memtest", "memtest: OK", 30)
    cmd(vm, "free", "Heap kernel: 0 byte in uso, 0 KiB mappati")
    cmd(vm, "cpu", "Produttore")
    cmd(vm, "pippo", "comando non trovato: pippo")
    cmd(vm, "uptime", "tick del timer")
    cmd(vm, "sleep", "uso: sleep")

    t0 = time.time()
    vm.send("sleep 2")
    out, _ = vm.read_until("frog# ", 6)
    dt = time.time() - t0
    print(out, end="")
    check("'sleep 2' (timer PIT)", 1.7 < dt < 3.0, f"-> durata reale {dt:.2f} s")

    for i in range(10):   # riempie lo schermo per far scorrere il panico
        cmd(vm, f"echo riga {i}", f"riga {i}")
    cmd(vm, "int3", "ancora viva")

    # tastiera PS/2 vera: passa da IRQ1 invece che dalla seriale
    vm.type_keys("echo tastiera ok\n")
    out, found = vm.read_until("tastiera ok\r\n", 5)
    rest, _ = vm.read_until("frog# ", 3)
    print(out + rest, end="")
    check("tastiera PS/2 (IRQ1)", found, "-> 'echo tastiera ok' digitato")
    vm.screenshot("screen")

    vm.send("crash")
    out, found = vm.read_until("CR2=0x0000000040000000", 5)
    rest, _ = vm.read_until("stagno", 3)
    print(out + rest)
    check("'crash' -> panico con dump", found, "-> #PF con CR2 corretto")
    vm.screenshot("panic")
    rows = vm.vga_rows()
    regs = [r for r in rows if "".join(chr(c) for c, _ in r).startswith(("RAX=", "RDX=", "ERR="))]
    red_bg = [r for r in regs if any(a >> 4 == 4 for _, a in r)]
    check("dump registri leggibile", len(regs) == 3 and not red_bg,
          f"-> {len(regs)} righe di registri trovate, {len(red_bg)} con sfondo rosso")
    vm.kill()

    # --- piu' RAM: mappa diretta oltre 1 GiB (e oltre 4 GiB con FROG_BIGMEM=1) ---
    sizes = [("2G", 2047)]
    if os.environ.get("FROG_BIGMEM"):
        sizes.append(("5G", 5119))
    for mem, mib in sizes:
        vm = VM(mem)
        vm.read_until("frog# ", 10)
        print(f"\n--- avvio con -m {mem} ---")
        cmd(vm, "mem", f"RAM utilizzabile: {mib} MiB")
        cmd(vm, "memtest", "memtest: OK", 120)
        vm.kill()

    # --- spegnimento ---
    vm = VM()
    vm.read_until("frog# ", 10)
    vm.send("halt")
    try:
        vm.p.wait(5)
        check("'halt'", True, "-> QEMU spento")
    except subprocess.TimeoutExpired:
        check("'halt'", False, "-> QEMU non si e' spento")
        vm.kill()

    ok = all(results)
    print(f"\nRISULTATO: {sum(results)}/{len(results)} test passati")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
