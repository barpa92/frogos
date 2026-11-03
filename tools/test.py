#!/usr/bin/env python3
"""Frog OS - test automatici in QEMU.

Avvia il kernel, invia comandi sulla seriale (IRQ4) e sulla tastiera PS/2
virtuale (IRQ1, tramite il monitor di QEMU), verifica l'output e salva le
schermate VGA in build/.
"""
import difflib, os, shutil, socket, subprocess, sys, tempfile, time

QEMU = os.environ.get("QEMU", "qemu-system-x86_64")
KERNEL = "build/frog.bin"
MEM = os.environ.get("MEM", "128M")
INITRD = "build/initramfs.cpio"
MON = "build/monitor.sock"
results = []


class VM:
    def __init__(self, mem=None):
        if os.path.exists(MON):
            os.remove(MON)
        self.p = subprocess.Popen(
            [QEMU, "-kernel", KERNEL, "-initrd", INITRD, "-m", mem or MEM, "-display", "none",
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


def free_used(vm):
    vm.send("free")
    out, _ = vm.read_until("frog# ", 5)
    for line in out.splitlines():
        if line.startswith("Mem (KiB):"):
            return int(line.split()[3])
    return -1


def heap_used(vm):
    vm.send("free")
    out, _ = vm.read_until("frog# ", 5)
    for line in out.splitlines():
        if line.startswith("Heap kernel:"):
            return int(line.split()[2])
    return -1


def run_on_linux(prog, args, stdin):
    r = subprocess.run([prog] + args, executable=f"build/rootfs/bin/{prog}",
                       input=stdin, capture_output=True, timeout=10)
    # il terminale di Frog fa l'eco dell'input: lo aggiungiamo per confrontare
    return r.stdout.decode().replace("chiami? ", "chiami? " + stdin.decode())


def run_on_frog(vm, prog, args, stdin):
    vm.send(" ".join([prog] + args))
    head = ""
    if stdin:
        head, _ = vm.read_until("chiami? ", 10)
        vm.p.stdin.write(stdin.replace(b"\n", b"\r"))
        vm.p.stdin.flush()
    out, _ = vm.read_until("frog# ", 10)
    out = (head + out).replace("\r\n", "\n")
    first = out.find("\n")                  # via l'eco del comando
    return "Come ti chiami? ".join(out[first + 1:].rsplit("frog# ", 1)[0].split("Come ti chiami? "))


def normalize(text):
    """Toglie le righe che devono differire tra i due sistemi."""
    skip = ("Sistema:", "Il mio PID")
    return [l.rstrip() for l in text.strip().splitlines() if not l.startswith(skip)]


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
    cmd(vm, "uname -a", "6.1.0-frog-0.5")
    cmd(vm, "mem", "RAM utilizzabile: 127 MiB")
    heap_boot = heap_used(vm)              # l'albero del filesystem vive nell'heap
    cmd(vm, "memtest", "memtest: OK", 30)
    check("memtest restituisce tutto l'heap", heap_used(vm) == heap_boot,
          f"-> {heap_boot} byte (inode e voci del filesystem) prima e dopo")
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

    # --- programmi Linux nel ring 3 ---
    print("\n--- programmi Linux ---")
    vm = VM()
    vm.read_until("frog# ", 10)
    cmd(vm, "ls /bin", "saluta -> ciao")
    cmd(vm, "ls /dev", "crw-------        0  console")
    cmd(vm, "cat /etc/motd", "Benvenuto su Frog OS!")
    cmd(vm, "cd /etc", "")
    cmd(vm, "pwd", "/etc\r\n")
    cmd(vm, "cd ..", "")
    cmd(vm, "cat /etc/nonesiste", "file o cartella inesistente")

    # filesystem: stesso programma, stesso risultato di Linux
    tmp = os.path.realpath(tempfile.mkdtemp())
    shutil.copy("rootfs/etc/motd", tmp + ".motd")
    linux = subprocess.run(["build/rootfs/bin/fstest", tmp, tmp + ".motd"],
                           capture_output=True, timeout=20).stdout.decode()
    vm.send("fstest /tmp /etc/motd")
    out, _ = vm.read_until("frog# ", 20)
    frog = out.replace("\r\n", "\n").split("\n", 1)[1].rsplit("frog# ", 1)[0]
    righe = len(linux.strip().splitlines())
    check("fstest: output identico a Linux", frog.strip() == linux.strip(),
          f"-> {righe} righe, {linux.count(' ok')} verifiche")
    if frog.strip() != linux.strip():
        for l in difflib.unified_diff(linux.splitlines(), frog.splitlines(), lineterm=""):
            print("   ", l)
    cmd(vm, "cat /etc/motd", "riga aggiunta da fstest")
    heap0 = heap_used(vm)
    for i in range(5):
        vm.send("fstest /tmp")
        vm.read_until("frog# ", 20)
    check("filesystem senza perdite", heap_used(vm) == heap0,
          f"-> heap del kernel {heap0} byte prima e dopo 5 esecuzioni di fstest")
    run_on_frog(vm, "saluta", [], b"x\n")
    vm.send("saluta")
    out, found = vm.read_until("Sono saluta", 10)
    vm.read_until("chiami? ", 10)
    vm.p.stdin.write(b"Rana\r")
    vm.p.stdin.flush()
    vm.read_until("frog# ", 10)
    check("esecuzione tramite link simbolico", found, "-> /bin/saluta -> ciao")
    free0 = free_used(vm)

    # stesso binario, stesso input: l'output deve essere identico a Linux
    for prog, args, stdin in [("hello", [], b""),
                              ("ciao", ["uno", "due"], b"Paolo\n"),
                              ("ciao-pie", ["x"], b"Rana\n")]:
        linux = run_on_linux(prog, args, stdin)
        frog = run_on_frog(vm, prog, args, stdin)
        same = normalize(linux) == normalize(frog)
        check(f"{prog}: output uguale a Linux", same,
              f"-> {len(normalize(frog))} righe confrontate")
        if not same:
            print("   Linux:", normalize(linux))
            print("   Frog: ", normalize(frog))

    vm.p.stdin.write(b"ciao\r")
    vm.p.stdin.flush()
    vm.read_until("chiami? ", 10)
    vm.p.stdin.write(b"\x04")                       # Ctrl-D su riga vuota
    vm.p.stdin.flush()
    out, found = vm.read_until("[ciao: codice di uscita 3]", 10)
    vm.read_until("frog# ", 3)
    check("Ctrl-D = fine file", found, "-> fgets NULL, codice 3")

    vm.p.stdin.write(b"ciao\r")
    vm.p.stdin.flush()
    vm.read_until("chiami? ", 10)
    vm.p.stdin.write(b"\x03")                       # Ctrl-C
    vm.p.stdin.flush()
    out, found = vm.read_until("[ciao: codice di uscita 130]", 10)
    vm.read_until("frog# ", 3)
    check("Ctrl-C = SIGINT", found, "-> codice 130")

    cmd(vm, "segv", "Segmentation fault (RIP=")
    cmd(vm, "echo ancora viva", "ancora viva")

    vm.send("ostile")
    out, _ = vm.read_until("frog# ", 20)
    print(out, end="")
    check("ostile: ogni attacco respinto", out.count(" ok") == 8 and "SBAGLIATO" not in out
          and "codice di uscita 139" in out, f"-> {out.count(' ok')}/8 syscall rifiutate, poi SIGSEGV")
    cmd(vm, "ostile cli", "codice di uscita 139")

    vm.send("strace hello")
    out, _ = vm.read_until("frog# ", 10)
    print(out, end="")
    check("strace", "[strace] write(1, " in out and "[strace] exit(0" in out, "-> write ed exit tracciate")

    for i in range(20):
        run_on_frog(vm, "ciao", [], b"x\n")
    free1 = free_used(vm)
    check("nessuna perdita di memoria", free0 == free1,
          f"-> {free0} KiB usati prima, {free1} dopo 20 esecuzioni")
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
