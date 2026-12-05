#!/usr/bin/env python3
"""Frog OS - test automatici in QEMU.

Avvia il kernel, invia comandi sulla seriale (IRQ4) e sulla tastiera PS/2
virtuale (IRQ1, tramite il monitor di QEMU), verifica l'output e salva le
schermate VGA in build/.
"""
import difflib, os, re, shutil, socket, subprocess, sys, tempfile, time

QEMU = os.environ.get("QEMU", "qemu-system-x86_64")
KERNEL = "build/frog.bin"
MEM = os.environ.get("MEM", "128M")
INITRD = "build/initramfs.cpio"
MON = "build/monitor.sock"
results = []


TAP = "tapfrog"                 # scheda del PC collegata alla VM (serve root)
HOST_IP, GUEST_IP = "10.0.2.2", "10.0.2.15"
HOST_BB = os.path.expanduser("~/tools/busybox/busybox")


def tap_up():
    """Da' un indirizzo all'interfaccia tap creata da QEMU: il PC diventa
    il vicino di rete di Frog (10.0.2.2), come nella rete "user" di QEMU."""
    for _ in range(50):
        r = subprocess.run([HOST_BB, "ifconfig", TAP, HOST_IP, "netmask", "255.255.255.0", "up"],
                           capture_output=True)
        if r.returncode == 0:
            return True
        time.sleep(0.1)
    return False


class VM:
    def __init__(self, mem=None, append="frogsh", disks=None, net=False, audio=None):
        if os.path.exists(MON):
            os.remove(MON)
        if disks is None:                       # di solito: il disco dei dati
            disks = ["build/disk.img"] if os.path.exists("build/disk.img") else []
        drives = []
        for d in disks:
            drives += ["-drive", f"file={d},if=virtio,format=raw"]
        self.p = subprocess.Popen(
            [QEMU, "-kernel", KERNEL, "-initrd", INITRD, "-m", mem or MEM] + (["-append", append] if append else []) +
            (["-cpu", os.environ["QEMU_CPU"]] if os.environ.get("QEMU_CPU") else []) +
            drives + (["-netdev", f"tap,id=n0,ifname={TAP},script=no,downscript=no",
                       "-device", "virtio-net-pci,netdev=n0"] if net else []) +
            (["-audiodev", f"wav,id=snd0,path={audio}", "-device", "AC97,audiodev=snd0"] if audio else []) + [ "-display", "none",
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

    def monitor_many(self, cmds, gap=0.05):
        """Piu' comandi al monitor uno dietro l'altro (es. un doppio clic)."""
        s = socket.socket(socket.AF_UNIX)
        s.connect(MON)
        time.sleep(0.1)
        s.recv(4096)
        for c in cmds:
            s.sendall(c.encode() + b"\n")
            time.sleep(gap)
        time.sleep(0.1)
        s.close()

    def type_keys(self, text):
        names = {" ": "spc", "-": "minus", "\n": "ret", "/": "slash", ".": "dot", ",": "comma",
                 ":": "shift-semicolon", ";": "semicolon", "=": "equal", "|": "shift-backslash",
                 "_": "shift-minus", ">": "shift-dot", "<": "shift-comma", "'": "apostrophe",
                 "*": "shift-8", "$": "shift-4", "&": "shift-7", "\x1b": "esc", "\t": "tab"}
        for ch in text:
            if ch.isupper():
                self.monitor("sendkey shift-" + ch.lower())
            else:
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


def girino_tests():
    """Girino: motore JavaScript e DOM (senza interfaccia, con --run)."""
    if not os.path.exists("build/rootfs/bin/girino"):
        return
    print("\n--- Girino (JavaScript + DOM) ---")
    vm = VM(append="")
    vm.read_until("~ # ", 60)
    vm.send("girino --run /usr/share/girino/js.html 600; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: il JavaScript della pagina gira", "pronto: 1 voce" in out)
    check("Girino: il DOM modifica l'impaginazione", '"Aggiungi voce"' in out and '"prima voce"' in out)
    check("Girino: i timer scattano", "secondi: 0" in out or "secondi: 1" in out)
    vm.send("girino --run /usr/share/girino/css1.html 400; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: <link rel=stylesheet> caricato e applicato", '#ff0000 256 "rosso"' in out and '#0000ff 256 "blu"' in out)
    vm.send("girino --run /usr/share/girino/async.html 400; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: Promise, async/await, fetch ed XMLHttpRequest", "json 2" in out and "errore Failed to fetch" in out and "xhr 200 12" in out and "true {" in out)
    vm.send("girino --run /usr/share/girino/mod/main.html 400; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: moduli ES (import/export, import(), import.meta, Function)", "math loaded 3.14 function 5" in out and "12.56 8 1 2" in out and "dyn 3.14 6" in out and "\n42" in out)
    vm.send("girino --run /usr/share/girino/keys.html 400; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: tastiera nei campi (testo, textarea, casella, select, form)", "v=abc" in out and "ta=" in out and "chk=true" in out and "sel=y" in out and "q=q=" in out)
    vm.send("girino --run /usr/share/girino/img.html 600; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    check("Girino: immagini PNG e JPEG impaginate (dimensione reale, ridotte, alt)",
          all(re.search(r"IMG \d+ \d+ " + s, out) for s in ("200 150", "100 75", "60 40")) and '"immagine mancante"' in out)
    vm.send("girino --run /usr/share/girino/prova.html 640; echo FAT''TO")
    out, _ = vm.read_until("FATTO", 30)
    m = re.search(r"TESTO \d+ \d+ (\d+) 16 #\w+ \d+ \"vai alla seconda pagina\"", out)
    p = re.search(r"TESTO \d+ \d+ (\d+) 16 #\w+ \d+ \"riga 1\"", out)
    check("Girino: font proporzionale (larghezze dal font del kernel; <pre> a passo fisso)",
          m and int(m[1]) < 23 * 8 and p and int(p[1]) == 6 * 8, f"-> {m and m[1]} px invece di {23 * 8}")
    vm.kill()
    try:
        sys.path.insert(0, "tools")
        import imgtest
        res = imgtest.run_all("build/rootfs/bin/girino")
        bad = [n for n, ok in res if not ok]
        check(f"Girino: decodificatori PNG/JPEG contro PIL ({len(res)} immagini)", not bad, "-> " + (", ".join(bad) or "pixel identici (JPEG entro 3 livelli)"))
    except ImportError:
        print("   [--] decodifica immagini: PIL non disponibile")


def gui_tests():
    """Grafica: il compositore Wayland nel kernel."""
    if os.path.exists("build/rootfs/bin/busybox") and os.path.exists("build/rootfs/bin/wlraw"):
        print("\n--- grafica (compositore Wayland nel kernel) ---")
        from PIL import Image
        vm = VM(append="")
        vm.read_until("~ # ", 60)

        def sh(text, t=20):
            vm.read_until("\x00", 0.2)              # via cio' che e' rimasto indietro
            vm.send(text + "; echo FAT''TO")
            out, _ = vm.read_until("FATTO", t)
            vm.read_until("\x00", 0.1)
            return out.replace("\r\n", "\n")

        def used():
            m = re.search(r"Mem:\s+\d+\s+(\d+)", sh("free"))
            return int(m[1]) if m else -1

        def gui():
            out = sh("cat /proc/gui")
            m = re.search(r"puntatore (\d+) (\d+) (\d+)", out)
            wins = {}
            for w in re.finditer(r"finestra (\d+) (-?\d+) (-?\d+) (\d+) (\d+) ([^\n]*)", out):
                title = w[6]
                wins[title.rstrip(" *")] = (int(w[2]), int(w[3]), int(w[4]), int(w[5]), title.endswith("*"))
            return ((int(m[1]), int(m[2])) if m else None), wins, out

        def move_to(x, y):
            for _ in range(60):
                (px, py), _w, _o = gui()
                if (px, py) == (x, y):
                    return True
                vm.monitor(f"mouse_move {max(-120, min(120, x - px))} {max(-120, min(120, y - py))}")
                time.sleep(0.05)
            return False

        def click(button=1):
            vm.monitor(f"mouse_button {button}")
            time.sleep(0.15)
            vm.monitor("mouse_button 0")
            time.sleep(0.15)

        def shot(name):
            vm.screenshot(name)
            return Image.open(f"build/{name}.png").convert("RGB")

        out = sh("shmtest")
        check("memoria condivisa (memfd, MAP_SHARED)", "SHM OK" in out,
              "-> stesse pagine per due mappature, per padre e figlio, per read e write")
        _p, _w, out = gui()
        used0 = used()
        check("schermo di testo finche' non serve altro", "schermo spento" in out,
              "-> la grafica si accende alla prima connessione Wayland")

        vm.send("wlraw Prova 320 200 &")
        out, _ = vm.read_until("modificatori 0", 20)
        ptr, wins, _o = gui()
        img = shot("gui1")
        x, y, w, h, focus = wins.get("Prova", (0, 0, 0, 0, False))
        ok = (img.size == (1024, 768) and (w, h, focus) == (320, 200, True)
              and "finestra aperta" in out and "mappa di" in out and "tastiera: entra" in out)
        ok = ok and img.getpixel((x + 4, y + 4)) == (255, 0, 0) \
            and img.getpixel((x + w - 4, y + h - 4)) == (0, 0, 255) \
            and img.getpixel((x + 160, y + 100))[0] in range(120, 136) \
            and img.getpixel((x + 150, y - 3)) == (0x2E, 0x7D, 0x32) \
            and img.getpixel((1000, 700))[1] > img.getpixel((1000, 700))[0] + 60
        check("finestra Wayland", ok,
              "-> protocollo a mano sul socket: registry, shm, xdg-shell; pixel giusti sullo schermo")
        cx, cy = wins["Console"][0], wins["Console"][1]
        lit = sum(1 for i in range(0, 200) for j in range(0, 16) if img.getpixel((cx + i, cy + 16 + j))[1] > 200)
        check("la console e' una finestra", wins["Console"][2:4] == (640, 400) and lit > 100
              and img.getpixel((cx + 635, cy + 395)) == (0, 0, 0),
              "-> il testo del kernel disegnato col font della VGA dentro la sua cornice")

        vm.read_until("\x00", 0.3)
        vm.monitor("sendkey a")
        vm.monitor("sendkey shift-b")
        vm.monitor("sendkey up")
        out, _ = vm.read_until("tasto 103 su", 5)
        check("tastiera alla finestra attiva", "tasto 30 giu'" in out and "modificatori 1 blocchi 0" in out
              and "tasto 48 giu'" in out and "tasto 103 giu'" in out,
              "-> codici evdev e modificatori; niente arriva alla shell")

        ok = move_to(x + 50, y + 60)
        out1, _ = vm.read_until("\x00", 0.3)
        vm.read_until("\x00", 0.2)
        click()
        out, _ = vm.read_until("tasto 272 su", 5)
        check("puntatore", ok and "tasto 272 giu'" in out, "-> mouse PS/2: entra, si muove, clic sinistro")

        ok = move_to(x + 100, y - 10)                   # sulla barra del titolo
        vm.monitor("mouse_button 1")
        time.sleep(0.15)
        vm.monitor("mouse_move 100 60")
        time.sleep(0.15)
        vm.monitor("mouse_move 80 40")
        time.sleep(0.15)
        vm.monitor("mouse_button 0")
        time.sleep(0.2)
        _p, wins, _o = gui()
        nx, ny = wins["Prova"][:2]
        img = shot("gui2")
        check("trascinare una finestra", ok and (nx, ny) == (x + 180, y + 100)
              and img.getpixel((nx + 4, ny + 4)) == (255, 0, 0)
              and img.getpixel((x + 4, y + 4)) != (255, 0, 0),
              "-> spostata di 180x100 punti; sotto riappare cio' che c'era")

        vm.send("wlraw Seconda 200 150 &")
        vm.read_until("modificatori 0", 20)
        _p, wins, _o = gui()
        sx, sy = wins["Seconda"][:2]
        ok = wins["Seconda"][4] and not wins["Prova"][4]
        move_to(nx + 300, ny + 190)                     # un punto di Prova non coperto
        click()
        _p, wins, out = gui()
        order = [l for l in out.split("\n") if l.startswith("finestra")]
        check("piu' finestre: ordine e tastiera", ok and wins["Prova"][4] and "Prova" in order[-1],
              "-> un clic porta la finestra in cima e le da' la tastiera")

        move_to(cx + 20, cy + 20)                       # un angolo libero della console
        click()
        vm.read_until("\x00", 0.3)
        vm.type_keys("echo gra-fica\n")
        out, _ = vm.read_until("gra-fica\r\n~ # ", 5)
        _p, wins, _o = gui()
        check("tastiera alla console", wins["Console"][4] and out.count("gra-fica") == 2,
              "-> clic sulla console: i tasti tornano alla shell")

        bx, by, bw, _bh, _f = wins["Prova"]
        move_to(bx + bw - 12, by - 11)                  # il bottone rosso
        vm.read_until("\x00", 0.2)
        click()
        out, _ = vm.read_until("fine (", 5)
        time.sleep(0.3)
        _p, wins, _o = gui()
        ok = "chiusura richiesta" in out and "Prova" not in wins and "Seconda" in wins
        sh("kill %2; sleep 1")                          # l'altra muore di colpo, da sotto la console
        _p, wins, _o = gui()
        check("chiudere una finestra", ok and list(wins) == ["Console"] and wins["Console"][4],
              "-> col bottone (xdg_toplevel.close) o perche' il programma muore: la finestra sparisce")

        # tiling (Super+Alt), riduzione a icona e dock
        def tiled(out):
            return {int(t) for t in re.findall(r"tiling (\d+)", out)}

        def ids(out):
            return {m[2].rstrip(" *"): int(m[1]) for m in re.finditer(r"finestra (\d+) -?\d+ -?\d+ \d+ \d+ ([^\n]*)", out)}
        vm.send("wlraw Uno 300 200 &")
        vm.read_until("modificatori 0", 20)
        vm.send("wlraw Due 300 200 &")
        vm.read_until("modificatori 0", 20)
        _p, wins, _o = gui()
        ux, uy = wins["Uno"][:2]
        move_to(ux + 100, uy - 10)                      # Uno: la finestra attiva
        click()
        vm.monitor("sendkey meta_l-alt")
        time.sleep(0.5)
        _p, wins, out = gui()
        n = ids(out)
        ok1 = wins["Uno"][:2] == (7, 29) and wins["Due"][:2] == (517, 29) \
            and tiled(out) == {n["Uno"], n["Due"]} and wins["Uno"][4]
        vm.send("wlraw Fissa 200 100 f &")
        vm.read_until("modificatori 0", 20)
        vm.send("wlraw Tre 300 200 d &")
        vm.read_until("finestra aperta: Tre", 20)
        time.sleep(0.5)
        _p, wins, out = gui()
        n = ids(out)
        ok2 = tiled(out) == {n["Uno"], n["Due"], n["Tre"]} and wins["Tre"][:2] == (517, 411) \
            and "Fissa" in wins and "Dialogo" in wins
        check("tiling: la finestra attiva e' la master", ok1 and ok2,
              "-> Super+Alt: la master e' quella con la tastiera; chi nasce va in fondo; "
              "dialoghi (set_parent) e misure fisse (min = max) restano flottanti")

        dx, dy, dw = wins["Due"][:3]
        move_to(dx + dw - 32, dy - 11)                  # il bottone "_" di Due
        click()
        time.sleep(0.3)
        _p, wins, out = gui()
        n = ids(out)
        ok1 = re.search(r"ridotta %d\b" % n["Due"], out) and wins["Tre"][:2] == (517, 29) \
            and wins["Uno"][:2] == (7, 29)
        move_to(500, 767)                               # il bordo basso: il dock
        time.sleep(0.3)
        _p, _w, out = gui()
        img = shot("gui-dock")
        ok2 = "dock 1" in out and img.getpixel((512, 713)) == (0x60, 0xA0, 0x60)
        move_to(512, 740)
        click()
        time.sleep(0.3)
        _p, wins, out = gui()
        ok3 = "ridotta" not in out and "dock" not in out and n["Due"] in tiled(out) \
            and wins["Due"][4] and wins["Due"][:2] == (517, 411)
        check("riduzione a icona e dock", ok1 and ok2 and ok3,
              "-> il bottone _ la toglie dallo schermo e dal tiling; il dock compare dal bordo basso; "
              "un clic la rimette al suo posto (in fondo alla disposizione)")

        vm.monitor("sendkey meta_l-ret")                # Due diventa la master
        time.sleep(0.3)
        _p, wins, out = gui()
        ok1 = wins["Due"][:2] == (7, 29) and wins["Uno"][:2] == (517, 29)
        vm.monitor("sendkey esc")                       # Due si chiude: le altre si allargano
        time.sleep(0.5)
        _p, wins, out = gui()
        ok2 = "Due" not in wins and wins["Uno"][:2] == (7, 29) and wins["Tre"][:2] == (517, 29)
        vm.monitor("sendkey meta_l-alt")                # di nuovo: ognuna com'era
        time.sleep(0.3)
        _p, wins, out = gui()
        ok3 = not tiled(out) and wins["Uno"][:2] == (ux, uy)
        sh("killall wlraw; sleep 1")
        _p, wins, out = gui()
        check("Super+Invio, chiusura, di nuovo Super+Alt", ok1 and ok2 and ok3 and list(wins) == ["Console"],
              "-> la finestra attiva diventa la master; chi si chiude lascia il posto alle altre; "
              "Super+Alt rimette tutte com'erano")

        vm.read_until("\x00", 0.3)
        vm.send("wlraw Animata 300 200 a &")
        vm.read_until("modificatori 0", 20)
        t0 = time.time()
        time.sleep(4)
        vm.monitor("sendkey esc")
        out, _ = vm.read_until("quadri)", 5)
        dt = time.time() - t0
        m = re.search(r"fine \((\d+) quadri\)", out)
        fps = int(m[1]) / dt if m else 0
        check("animazione con i frame callback", 35 <= fps <= 52,
              f"-> {fps:.0f} quadri al secondo (il compositore ne offre 50)")

        out = sh("wlbad", 60)
        time.sleep(0.5)
        _p, wins, _o = gui()
        used1 = used()
        check("programmi Wayland scorretti", "WLBAD OK" in out and out.count(" ok\n") == 17
              and list(wins) == ["Console"],
              "-> messaggi rotti, file sbagliati, alluvioni: scollegati, il kernel resta in piedi")
        check("niente memoria persa dalla grafica", abs(used1 - used0) <= 64,
              f"-> {used0} kB prima, {used1} kB dopo tutte le finestre")
        vm.kill()

        # un programma collegato alle vere libwayland-client e libxkbcommon (glibc)
        if os.path.exists("build/alpine.img") and os.path.exists("build/dyn/wlpaint"):
            shutil.copy("build/alpine.img", "build/test-alpine.img")
            vm = VM(mem="256M", append="root=/dev/vda", disks=["build/test-alpine.img"])
            try:
                vm.read_until(":~# ", 60)
                vm.send("/opt/host/bin/wlpaint &")
                out, _ = vm.read_until("configurata", 60)
                check("libwayland-client e libxkbcommon vere", "collegato con libwayland" in out
                      and "accettata da xkbcommon" in out,
                      "-> le librerie di Debian, non ricompilate, parlano col compositore del kernel")
                vm.read_until("\x00", 0.5)
                for k in ("a", "shift-a", "shift-1", "ret"):
                    vm.monitor("sendkey " + k)
                out, _ = vm.read_until("Return", 5)
                check("mappa dei tasti (xkb)", "tasto: a [a]" in out and "tasto: A [A]" in out
                      and "tasto: exclam [!]" in out,
                      "-> xkbcommon traduce i tasti con la mappa fornita dal kernel")

                def gui2():
                    vm.read_until("\x00", 0.2)
                    vm.send("cat /proc/gui; echo FAT''TO")
                    o, _ = vm.read_until("FATTO", 10)
                    vm.read_until("\x00", 0.1)
                    m = re.search(r"puntatore (\d+) (\d+)", o)
                    w = re.search(r"finestra \d+ (-?\d+) (-?\d+) (\d+) (\d+) Disegno", o)
                    return (int(m[1]), int(m[2])), tuple(int(v) for v in w.groups()) if w else None
                (px, py), (x, y, w, h) = gui2()
                for tx, ty in ((x + 100, y + 100),):
                    for _ in range(60):
                        (px, py), _w = gui2()
                        if (px, py) == (tx, ty):
                            break
                        vm.monitor(f"mouse_move {max(-120, min(120, tx - px))} {max(-120, min(120, ty - py))}")
                        time.sleep(0.05)
                vm.monitor("mouse_button 1")
                time.sleep(0.2)
                for _ in range(4):
                    vm.monitor("mouse_move 40 20")
                    time.sleep(0.1)
                vm.monitor("mouse_button 0")
                time.sleep(0.5)
                vm.screenshot("gui3")
                img = Image.open("build/gui3.png").convert("RGB")
                ink = sum(1 for i in range(0, 160, 4)
                          if img.getpixel((x + 100 + i, y + 100 + i // 2)) == (0x1B, 0x5E, 0x20))
                vm.read_until("\x00", 0.2)
                vm.monitor("mouse_button 2")            # tasto destro
                time.sleep(0.15)
                vm.monitor("mouse_button 0")
                out, _ = vm.read_until("colore 1", 5)
                vm.monitor("sendkey esc")
                out2, _ = vm.read_until("errore 0", 5)
                m = re.search(r"fine: (\d+) quadri, (\d+) buffer restituiti", out2)
                check("disegnare col mouse (due buffer che si alternano)",
                      ink >= 36 and "colore 1" in out and m and int(m[1]) >= 3 and int(m[2]) >= 2,
                      f"-> tratto sullo schermo; {m[1] if m else '?'} quadri, {m[2] if m else '?'} wl_buffer.release")
            finally:
                vm.kill()
                os.remove("build/test-alpine.img")


def audio_tests():
    """ALSA nativo (/dev/snd) e OSS (/dev/dsp, /dev/mixer), registrando la scheda in un WAV."""
    if not os.path.exists("build/rootfs/bin/sndtest"):
        return
    print("\n--- audio: ALSA e OSS ---")
    wav = "build/test-audio.wav"
    vm = VM(append="", audio=wav)
    try:
        vm.read_until("~ # ", 60)
        vm.send("sndtest; echo FAT''TO")
        out, _ = vm.read_until("FATTO", 60)
        check("ALSA senza alsa-lib (ioctl, mmap, mixer)", "sndtest: tutto ok" in out,
              "-> " + ("; ".join(l for l in out.splitlines() if l.startswith("ERRORE")) or "tutti i passi ok"))
        vm.send("ls /proc/asound; cat /proc/asound/cards; echo FAT''TO")
        out, _ = vm.read_until("FATTO", 10)
        check("/proc/asound", "FrogAC97 - Frog AC97" in out and "pcm" in out, "-> cards, pcm, devices, version")
        vm.send("tono; echo FAT''TO")
        out, _ = vm.read_until("FATTO", 30)
    finally:
        vm.kill()
    time.sleep(0.5)
    import struct
    d = open(wav, "rb").read()[44:] if os.path.exists(wav) else b""
    n = len(d) // 4
    smp = struct.unpack("<%dh" % (n * 2), d[:n * 4])[0::2]
    loud = sum(1 for x in smp if abs(x) > 1000)
    check("la scheda ha suonato (ALSA poi OSS)", loud > 44100 * 0.5, f"-> {n / 44100:.2f} s registrati, {loud} campioni forti")


def sys_tests():
    """Socket Unix, pseudo-terminali, epoll, tastiera italiana, terminale grafico."""
    if not os.path.exists("build/rootfs/bin/unixtest"):
        return
    print("\n--- socket Unix, pty, epoll, tastiera italiana, terminale ---")
    def host(prog):
        return subprocess.run(["build/rootfs/bin/" + prog], capture_output=True, text=True, timeout=60).stdout
    ref_unix, ref_epoll = host("unixtest"), host("epolltest")
    vm = VM(append="")
    try:
        vm.read_until("~ # ", 60)

        def sh(text, t=30):
            vm.read_until("\x00", 0.2)
            vm.send(text + "; echo FAT''TO")
            out, _ = vm.read_until("FATTO", t)
            vm.read_until("\x00", 0.1)
            out = out.replace("\r\n", "\n")
            return out[out.index("\n") + 1:] if "\n" in out else out

        def gui():
            out = sh("cat /proc/gui")
            m = re.search(r"puntatore (\d+) (\d+)", out)
            wins = {}
            for w in re.finditer(r"finestra (\d+) (-?\d+) (-?\d+) (\d+) (\d+) ([^\n]*)", out):
                wins[w[6].rstrip(" *")] = (int(w[2]), int(w[3]), int(w[4]), int(w[5]), w[6].endswith("*"))
            return ((int(m[1]), int(m[2])) if m else (0, 0)), wins

        def move_to(x, y):
            for _ in range(60):
                (px, py), _w = gui()
                if (px, py) == (x, y):
                    return True
                vm.monitor(f"mouse_move {max(-120, min(120, x - px))} {max(-120, min(120, y - py))}")
                time.sleep(0.05)
            return False

        out = sh("unixtest")
        check("socket Unix tra processi", out.replace("FAT", "").startswith(ref_unix.rstrip("\n")) and "UNIX OK" in out,
              "-> stream, messaggi, socketpair, nomi, file in viaggio: righe uguali a Linux")
        out = sh("epolltest")
        check("epoll ed eventfd", out.startswith(ref_epoll.rstrip("\n")) and "EPOLL OK" in out,
              "-> righe uguali a Linux")
        out = sh("ptytest", 60)
        check("pseudo-terminali", "PTY OK" in out and out.count(" ok\n") == 14,
              "-> una shell in /dev/pts/0: eco, Ctrl-C, Ctrl-D, modo raw, dimensioni, /dev/tty")

        # tastiera italiana: i nomi dei tasti sono quelli (americani) di QEMU
        sh("kbd it")
        vm.send("cat > /tmp/k.txt")
        time.sleep(0.3)
        for k in ["semicolon", "apostrophe", "bracket_left", "shift-bracket_left", "alt_r-semicolon",
                  "alt_r-apostrophe", "minus", "shift-2", "alt_r-e", "shift-7", "less", "shift-less",
                  "grave_accent", "shift-grave_accent", "alt_r-bracket_left", "shift-alt_r-bracket_left", "ret", "ctrl-d"]:
            vm.monitor("sendkey " + k)
        vm.read_until("~ # ", 5)
        out = sh("od -An -tx1 /tmp/k.txt | tr -d ' \\n'; kbd")
        want = "òàèé@#'\"€/<>\\|[{\n".encode().hex()
        check("tastiera italiana sulla console", want in out and "it" in out,
              "-> lettere accentate, AltGr (@ # € [ {), in UTF-8")
        vm.send("wlraw Tasti 200 100 &")
        vm.read_until("modificatori 0", 20)
        vm.read_until("\x00", 0.3)
        vm.monitor("sendkey alt_r-e")
        out, _ = vm.read_until("tasto 18 su", 5)
        check("tastiera italiana per i programmi grafici", "modificatori 128" in out and "tasto 18 giu'" in out,
              "-> AltGr e' il modificatore del terzo livello nella mappa xkb italiana")
        vm.monitor("sendkey esc")
        vm.read_until("fine (", 5)
        sh("kbd us")

        # frogterm: una shell in una finestra
        vm.send("frogterm &")
        for _ in range(20):
            _p, wins = gui()
            if "Terminale" in wins:
                break
            time.sleep(0.5)
        time.sleep(1)
        vm.type_keys("echo dal-terminale > /tmp/ft; tty > /tmp/tt; stty size > /tmp/sz\n")
        time.sleep(1)
        out = sh("cat /tmp/ft /tmp/tt /tmp/sz")
        check("terminale grafico (frogterm)", "dal-terminale\n/dev/pts/0\n25 80\n" in out,
              "-> la shell gira in un pty dentro una finestra Wayland")
        x, y, w, h, _f = wins["Terminale"]
        move_to(x + w + 1, y + h + 1)                   # l'angolo della cornice
        vm.monitor("mouse_button 1")
        time.sleep(0.2)
        vm.monitor("mouse_move 40 48")
        time.sleep(0.3)
        vm.monitor("mouse_move 40 48")
        time.sleep(0.3)
        vm.monitor("mouse_button 0")
        time.sleep(0.8)
        _p, wins = gui()
        vm.type_keys("stty size > /tmp/sz\n")
        time.sleep(0.8)
        out = sh("cat /tmp/sz")
        check("ridimensionare una finestra", wins["Terminale"][2:4] == (720, 496) and "31 90" in out,
              "-> trascinando l'angolo: 720x496 punti, la shell vede 31 righe per 90 colonne")
        x, y, w, h, _f = wins["Terminale"]
        move_to(x + 100, y - 10)
        vm.monitor_many(["mouse_button 1", "mouse_button 0", "mouse_button 1", "mouse_button 0"])
        time.sleep(1)
        _p, wins = gui()
        vm.type_keys("stty size > /tmp/sz\n")
        time.sleep(0.8)
        out = sh("cat /tmp/sz")
        ok = wins["Terminale"][:4] == (3, 25, 1016, 736) and "46 127" in out
        vm.screenshot("term")
        move_to(200, 12)                                # ora la barra del titolo e' in cima allo schermo
        vm.monitor_many(["mouse_button 1", "mouse_button 0", "mouse_button 1", "mouse_button 0"])
        time.sleep(1)
        _p, wins = gui()
        check("massimizzare con un doppio clic", ok and wins["Terminale"][:4] == (x, y, 720, 496),
              "-> a tutto schermo (46x127 caratteri) e ritorno")
        vm.type_keys("exit\n")
        time.sleep(1)
        _p, wins = gui()
        check("il terminale si chiude con la shell", "Terminale" not in wins, "-> exit: la finestra sparisce")
    finally:
        vm.kill()


def desktop_tests():
    """Programmi GTK 3 e SDL 2 veri (librerie del PC, non ricompilate)."""
    if not (os.path.exists("build/desktop.img") and os.path.exists("build/dyn/gtkdemo")):
        return
    print("\n--- scrivania: GTK 3 e SDL 2 veri ---")
    shutil.copy("build/desktop.img", "build/test-desktop.img")
    vm = VM(mem="1G", append="root=/dev/vda", disks=["build/test-desktop.img"])
    try:
        vm.read_until(":~# ", 120)

        def gui():
            vm.read_until("\x00", 0.2)
            vm.send("cat /proc/gui; echo FAT''TO")
            out, _ = vm.read_until("FATTO", 10)
            vm.read_until("\x00", 0.1)
            m = re.search(r"puntatore (\d+) (\d+)", out)
            wins = [(w[6].rstrip(" *"), int(w[2]), int(w[3]), int(w[4]), int(w[5]))
                    for w in re.finditer(r"finestra (\d+) (-?\d+) (-?\d+) (\d+) (\d+) ([^\r\n]*)", out)]
            return ((int(m[1]), int(m[2])) if m else (0, 0)), wins

        def move_to(x, y):
            for _ in range(60):
                (px, py), _w = gui()
                if (px, py) == (x, y):
                    return True
                vm.monitor(f"mouse_move {max(-120, min(120, x - px))} {max(-120, min(120, y - py))}")
                time.sleep(0.05)
            return False

        def click():
            vm.monitor("mouse_button 1")
            time.sleep(0.15)
            vm.monitor("mouse_button 0")
            time.sleep(0.3)

        def wait_window(title, n=1, t=120):
            for _ in range(t):
                _p, wins = gui()
                found = [w for w in wins if w[0] == title]
                if len(found) >= n:
                    return found
                time.sleep(1)
            return []

        t0 = time.time()
        vm.send("/opt/host/bin/gtkdemo 2>/dev/null &")
        out, ok = vm.read_until("finestra mostrata", 120)
        dt = time.time() - t0
        win = wait_window("GTK su Frog")
        check("un programma GTK 3 vero", ok and win and win[0][3:] == (360, 220),
              f"-> libgtk-3 di Ubuntu, non ricompilata: finestra in {dt:.0f} s")
        _t, x, y, w, h = win[0]
        time.sleep(1)
        vm.read_until("\x00", 0.3)
        vm.type_keys("rana")
        out, _ = vm.read_until('testo "rana"', 10)
        vm.monitor("sendkey ctrl-a")                    # copia: servira' piu' avanti
        vm.monitor("sendkey ctrl-c")
        move_to(x + 180, y + h - 18)                    # il bottone
        click()
        out2, _ = vm.read_until('Clic numero 1: "rana"', 10)
        check("GTK: tastiera e bottoni", 'testo "rana"' in out and "Clic numero 1" in out2,
              "-> testo scritto nella casella, clic sul bottone")
        move_to(x + 180, y + 162)                       # la lista a tendina: un popup
        click()
        time.sleep(1)
        _p, wins = gui()
        popup = [v for v in wins if v[0] == ""]
        vm.screenshot("gtk")
        move_to(x + 60, y + 202)
        click()
        out, _ = vm.read_until("scelta rospo", 10)
        _p, wins2 = gui()
        check("GTK: lista a tendina (xdg_popup)", len(popup) == 1 and popup[0][3] == 360 and "scelta rospo" in out
              and len(wins2) == 2,
              "-> il popup compare sotto la casella, si sceglie una voce, sparisce")
        # copia in questa finestra, incolla in un'altra
        vm.read_until("\x00", 0.3)
        vm.send("/opt/host/bin/gtkdemo 2>/dev/null | while read l; do echo \"B $l\"; done &")
        vm.read_until("B gtk: finestra mostrata", 120)
        wait_window("GTK su Frog", 2)
        time.sleep(1.5)
        vm.monitor("sendkey ctrl-v")
        out, _ = vm.read_until('B gtk: testo "rana"', 15)
        check("copia-incolla tra due programmi", 'B gtk: testo "rana"' in out,
              "-> Ctrl-C in una finestra GTK, Ctrl-V nell'altra (wl_data_device)")
        _p, wins = gui()
        b = [v for v in wins if v[0] == "GTK su Frog"][-1]
        move_to(b[1] + 15, b[2] + 12)                   # menu File -> Esci, nella seconda
        click()
        time.sleep(1)
        move_to(b[1] + 25, b[2] + 45)
        click()
        out, _ = vm.read_until("B gtk: esco", 10)
        time.sleep(1)
        _p, wins = gui()
        check("GTK: menu", "B gtk: esco" in out and len([v for v in wins if v[0] == "GTK su Frog"]) == 1,
              "-> File, Esci: il programma termina")
        vm.send("kill %1; sleep 1")
        time.sleep(2)

        if os.path.exists("build/dyn/sdldemo") and os.popen("ls build/desktop-root/usr/lib/x86_64-linux-gnu/ | grep -c gallium").read().strip() != "0":
            vm.read_until("\x00", 0.3)
            t0 = time.time()
            vm.send("SDL_VIDEODRIVER=wayland /opt/host/bin/sdldemo 2>/dev/null &")
            out, ok = vm.read_until("superficie 320x240", 240)
            dt = time.time() - t0
            win = wait_window("SDL su Frog")
            time.sleep(3)
            vm.read_until("\x00", 0.3)
            vm.monitor("sendkey a")
            out1, _ = vm.read_until("sdl: tasto A", 10)
            if win:
                move_to(win[0][1] + 100, win[0][2] + 100)
                click()
            out2, _ = vm.read_until("sdl: clic 1 a 100,100", 10)
            vm.screenshot("sdl")
            from PIL import Image
            img = Image.open("build/sdl.png").convert("RGB")
            px = img.getpixel((win[0][1] + 95, win[0][2] + 95)) if win else (0, 0, 0)
            vm.monitor("sendkey esc")
            out3, _ = vm.read_until("quadri in", 15)
            check("un programma SDL 2 vero", ok and "wayland" in out and "tasto A" in out1 and "clic 1 a 100,100" in out2
                  and px == (255, 255, 255) and "sdl: fine" in out3,
                  f"-> libSDL2 di Ubuntu con OpenGL ES di Mesa (llvmpipe): finestra in {dt:.0f} s, tasti e mouse")
    finally:
        vm.kill()
        os.remove("build/test-desktop.img")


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
    cmd(vm, "uname -a", "6.1.0-frog-0.15")
    cmd(vm, "mem", "RAM utilizzabile: 127 MiB")
    heap_boot = heap_used(vm)              # l'albero del filesystem vive nell'heap
    cmd(vm, "memtest", "memtest: OK", 30)
    check("memtest restituisce tutto l'heap", heap_used(vm) == heap_boot,
          f"-> {heap_boot} byte (inode e voci del filesystem) prima e dopo")
    cmd(vm, "cpu", "Protezioni: W^X (anche nel kernel) NX")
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
    check("strace", "] write(1, " in out and "] exit(0" in out, "-> write ed exit tracciate")

    for i in range(20):
        run_on_frog(vm, "ciao", [], b"x\n")
    free1 = free_used(vm)
    check("nessuna perdita di memoria", free0 == free1,
          f"-> {free0} KiB usati prima, {free1} dopo 20 esecuzioni")
    vm.kill()

    # --- BusyBox: processi, pipe, segnali ---
    if os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- BusyBox sh ---")
        vm = VM()
        vm.read_until("frog# ", 10)
        heap0 = heap_used(vm)
        vm.send("sh")
        out, found = vm.read_until("~ # ", 10)
        check("BusyBox sh si avvia", found, "-> prompt '~ # '")
        script = [
            "echo ciao rana | tr a-z A-Z | rev",
            "seq 1 300 | sort -rn | head -3",
            "x=$(echo dentro); echo \"sostituzione: $x\"",
            "for i in 1 2 3; do echo giro $i; done",
            "f() { echo \"funzione con $# argomenti: $*\"; }; f a b c",
            "case frog in f*) echo inizia con f;; *) echo no;; esac",
            "echo $((6 * 7)) $((1 << 10))",
            "printf 'a:1\\nb:2\\nc:3\\n' | cut -d: -f2 | sort -r | tr '\\n' ' '; echo",
            "seq 1 5 | awk '{s+=$1} END {print \"somma:\", s}'",
            "echo uno due tre | sed 's/due/DUE/'",
            "(exit 3); echo codice $?",
            "true && echo e || echo o; false || echo oppure",
            "echo $(echo $(echo annidata))",
        ]
        frog_out, linux_out = [], []
        for line in script:
            vm.send(line)
            out, _ = vm.read_until("~ # ", 15)
            frog_out += out.replace("\r\n", "\n").split("\n")[1:-1]
            r = subprocess.run(["build/rootfs/bin/busybox", "sh", "-c", line],
                               capture_output=True, timeout=10)
            linux_out += r.stdout.decode().rstrip("\n").split("\n")
        same = frog_out == linux_out
        check("sh: output identico a Linux", same, f"-> {len(script)} comandi, {len(linux_out)} righe")
        if not same:
            for l in difflib.unified_diff(linux_out, frog_out, lineterm=""):
                print("   ", l)

        vm.send("yes rana | head -3 | wc -l")
        out, _ = vm.read_until("~ # ", 10)
        check("yes | head: SIGPIPE ferma yes", "3\r\n" in out, "-> la pipeline termina")

        t0 = time.time()
        vm.send("sleep 30")
        time.sleep(1)
        vm.p.stdin.write(b"\x03")
        vm.p.stdin.flush()
        vm.read_until("~ # ", 10)
        dt = time.time() - t0
        vm.send("echo codice $?")
        out, _ = vm.read_until("~ # ", 5)
        check("Ctrl-C ferma il comando, non la shell", "codice 130" in out and dt < 5,
              f"-> sleep interrotto dopo {dt:.1f} s, $? = 130")

        vm.send("(sleep 1; echo in background) & echo subito; wait; echo finito")
        out, found = vm.read_until("\r\nfinito\r\n", 10)
        vm.read_until("~ # ", 5)
        righe = [r.strip() for r in out.split("\r\n")]   # righe intere, non l'eco
        ordine = found and "subito" in righe and "in background" in righe and \
            righe.index("subito") < righe.index("in background")
        if not ordine:
            print("   ", repr(out))
        check("job in background e wait (SIGCHLD)", ordine,
              "-> 'subito', poi 'in background', poi 'finito'")

        vm.send("i=0; while [ $i -lt 100 ]; do i=$((i+1)); /bin/true; done; echo fatti $i")
        out, found = vm.read_until("fatti 100", 60)
        vm.read_until("~ # ", 5)
        check("100 processi in sequenza", found, "-> fork + exec + wait")
        vm.send("exit 7")
        out, found = vm.read_until("[sh: codice di uscita 7]", 10)
        vm.read_until("frog# ", 5)
        check("exit della shell", found, "-> codice 7 alla shell del kernel")
        vm.send("sh")                   # toglie la cronologia salvata da sh
        vm.read_until("~ # ", 10)       # (/.ash_history, un file vero)
        vm.send("rm -f /.ash_history; exec true")
        vm.read_until("frog# ", 10)
        heap1 = heap_used(vm)
        check("processi senza perdite", heap1 == heap0,
              f"-> heap del kernel {heap0} byte prima e {heap1} dopo ~130 processi")
        vm.kill()

    # --- memoria: copy-on-write, W^X, mprotect; ora reale ---
    print("\n--- protezione della memoria e ora ---")
    vm = VM()
    vm.read_until("frog# ", 10)
    linux = subprocess.run(["build/rootfs/bin/memprot"], capture_output=True, timeout=20).stdout.decode()
    vm.send("memprot")
    out, _ = vm.read_until("frog# ", 30)
    frog = "\n".join(l for l in out.replace("\r\n", "\n").split("\n")[1:-1]
                     if not l.startswith("memprot: Segmentation fault"))
    check("memprot: identico a Linux", frog.strip() == linux.strip(),
          f"-> {linux.count(' ok')} ok e {linux.count('SIGSEGV')} SIGSEGV attesi (COW, W^X, mprotect)")
    if frog.strip() != linux.strip():
        for l in difflib.unified_diff(linux.splitlines(), frog.splitlines(), lineterm=""):
            print("   ", l)
    used0 = free_used(vm)
    vm.send("memprot")
    vm.read_until("frog# ", 30)
    check("copy-on-write senza perdite", free_used(vm) == used0, f"-> {used0} KiB prima e dopo")
    if os.path.exists("build/rootfs/bin/busybox"):
        vm.send("busybox date -u +%s")
        out, _ = vm.read_until("frog# ", 10)
        try:
            t = int(out.split("\r\n")[1])
        except (ValueError, IndexError):
            t = 0
        check("ora reale (RTC)", abs(t - time.time()) < 120, f"-> {t} contro {int(time.time())} dell'host")
    vm.kill()

    # --- avvio normale: /sbin/init (BusyBox) come processo 1, /proc ---
    if os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- avvio con init ---")
        vm = VM(append=None)
        out, found = vm.read_until("~ # ", 30)
        check("init esegue rcS e apre la shell", found and "Benvenuto su Frog OS!" in out,
              "-> /etc/inittab, /etc/init.d/rcS, poi sh")

        def sh(cmd, t=15):
            vm.send(cmd)
            out, _ = vm.read_until("~ # ", t)
            return out.replace("\r\n", "\n")
        out = sh("ps")
        check("ps legge /proc", "    1 root" in out and "/sbin/init" in out and " ps" in out,
              "-> init e' il processo 1")
        out = sh("cat /proc/meminfo | head -2")
        check("/proc/meminfo", "MemTotal:" in out and "MemFree:" in out, "-> memoria vera")
        out = sh("top -bn1 | head -4")
        check("top", "CPU:" in out and "idle" in out and "Load average" in out, "-> /proc/stat e /proc/<pid>/stat")
        out = sh("readlink /proc/self; echo $$")
        righe = out.split("\n")
        check("/proc/self", len(righe) > 2 and righe[1].isdigit() and righe[1] != righe[2],
              f"-> self = {righe[1] if len(righe) > 1 else '?'} (readlink), shell = {righe[2] if len(righe) > 2 else '?'}")
        out = sh("exit")
        check("init riapre la shell (respawn)", out.endswith("~ # "), "-> nuova shell dopo exit")
        vm.send("poweroff")
        try:
            vm.p.wait(15)
            out, _ = vm.read_until("zzz", 1)
            check("poweroff", "Requesting system poweroff" in out, "-> init chiude tutto e QEMU si spegne")
        except subprocess.TimeoutExpired:
            check("poweroff", False, "-> QEMU non si e' spento")
            vm.kill()

    # --- disco virtio-blk ed ext2 ---
    if shutil.which("mke2fs") and os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- disco virtio-blk ed ext2 ---")
        import hashlib
        if os.path.exists("build/disk.img"):
            os.remove("build/disk.img")             # immagine nuova a ogni prova
        subprocess.run(["make", "-s", "build/disk.img"], check=True,
                       stdout=subprocess.DEVNULL)
        md5_file = hashlib.md5(open("build/diskroot/dati.bin", "rb").read()).hexdigest()
        md5_fs = hashlib.md5(open("build/disk.img", "rb").read(4 << 20)).hexdigest()

        def boot():
            vm = VM(append=None)
            vm.read_until("~ # ", 30)
            return vm

        def sh(vm, cmd, t=30):
            vm.send(cmd)
            out, _ = vm.read_until("~ # ", t)
            return out.replace("\r\n", "\n")

        def host(*cmd):
            r = subprocess.run(list(cmd), capture_output=True, text=True)
            return r.returncode, r.stdout + r.stderr

        def fsck(name):
            rc, out = host("e2fsck", "-fn", "build/disk.img")
            check(name, rc == 0, "-> e2fsck -fn sul PC: nessun errore" if rc == 0
                  else "\n" + out)

        vm = boot()
        out = sh(vm, "ls -l /dev/vda")
        check("/dev/vda", "brw-rw----" in out and "254," in out, "-> dispositivo a blocchi trovato sul bus PCI")
        out = sh(vm, "head -c 4194304 /dev/vda | md5sum")
        check("lettura grezza di /dev/vda", md5_fs in out, "-> md5 dei primi 4 MiB come sul PC")
        out = sh(vm, "mkdir -p /mnt; mount -t ext2 /dev/vda /mnt && echo montato; ls /mnt")
        check("mount ext2", "montato" in out and "leggimi.txt" in out and "lost+found" in out,
              "-> albero del disco sotto /mnt")
        out = sh(vm, "cat /mnt/collegamento; md5sum /mnt/dati.bin")
        check("ext2: link e blocchi indiretti", "gracidare" in out and md5_file in out,
              f"-> md5 di dati.bin (300 KiB) = {md5_file[:12]}... come sul PC")
        out = sh(vm, "mount -t ext4 /dev/vdb /mnt; echo codice $?")
        check("mount di un disco inesistente", "codice 0" not in out, "-> errore, nessun panico")
        out = sh(vm, "grep vda /proc/mounts; df /mnt | tail -1")
        used0 = out.split("\n")[-2].split()[2] if "/dev/vda" in out else "?"
        check("/proc/mounts e df", "/dev/vda /mnt ext2 rw" in out and " 4096 " in out,
              f"-> statfs vero: 4096 blocchi, {used0} usati")

        # scritture: file, cartelle, link simbolici e fisici, rename, cancellazioni
        sh(vm, "echo ciao rana > /mnt/nuovo.txt; mkdir -p /mnt/cartella/sotto; "
               "cp /mnt/dati.bin /mnt/cartella/copia.bin; ln -s documenti /mnt/doc; "
               "ln /mnt/nuovo.txt /mnt/fisico; rm /mnt/leggimi.txt; "
               "mv /mnt/cartella/sotto /mnt/spostata; sed -i s/rana/RANA/ /mnt/documenti/appunti.txt")
        out = sh(vm, "cat /mnt/nuovo.txt /mnt/doc/appunti.txt; md5sum /mnt/cartella/copia.bin; "
                     "stat -c '%h %n' /mnt/fisico /mnt; ls /mnt")
        check("ext2: scrittura", "ciao rana" in out and "RANA" in out and md5_file in out
              and "2 /mnt/fisico" in out and "leggimi" not in out and "spostata" in out,
              "-> file, cartelle, link, mv, rm, sed -i")
        out = sh(vm, "cp /bin/hello /mnt/ciao && /mnt/ciao")
        check("programma eseguito dal disco", "Ciao da un ELF" in out, "-> execve legge l'ELF dai blocchi")
        out = sh(vm, "dd if=/dev/zero of=/mnt/pieno bs=4096 count=2000 2>&1 | head -1; rm /mnt/pieno; "
                     "df /mnt | tail -1")
        check("disco pieno", "No space left on device" in out, "-> ENOSPC, poi lo spazio torna libero")
        out = sh(vm, "cd /mnt/spostata; umount /mnt; cd /; umount /mnt && echo smontato; ls /mnt | wc -l")
        check("umount", "busy" in out and "smontato" in out and "\n0\n" in out,
              "-> EBUSY con una cartella in uso, poi smontato")
        vm.kill()

        fsck("ext2 coerente dopo le scritture")
        rc, out = host("debugfs", "-R", "cat /nuovo.txt", "build/disk.img")
        rc2, out2 = host("sh", "-c", "debugfs -R 'dump /cartella/copia.bin /dev/stdout' build/disk.img 2>/dev/null | md5sum")
        check("il PC legge cio' che Frog ha scritto", "ciao rana" in out and md5_file in out2,
              "-> debugfs: nuovo.txt e copia.bin giusti")

        vm = boot()
        out = sh(vm, "mkdir -p /mnt; mount -o ro -t ext2 /dev/vda /mnt; cat /mnt/fisico; "
                     "touch /mnt/x; grep vda /proc/mounts")
        check("persistenza e sola lettura", "ciao rana" in out and "Read-only file system" in out
              and "ext2 ro" in out, "-> i file ci sono ancora; con -o ro EROFS")
        out = sh(vm, "mount -o remount,rw /mnt && seq 1 2000 > /mnt/numeri && sleep 2; echo fatto")
        vm.kill()                                   # spento di colpo, senza umount
        fsck("ext2 coerente dopo uno spegnimento brusco")
        rc, out = host("debugfs", "-R", "cat /numeri", "build/disk.img")
        check("scrittura in background", "\n1999\n2000\n" in out,
              "-> i metadati arrivano sul disco da soli quando la CPU e' libera")

        vm = boot()
        sh(vm, "mkdir -p /tmp/salva; echo prova di persistenza > /tmp/salva/nota; seq 1 500 > /tmp/salva/n")
        sh(vm, "tar -cf - -C /tmp salva | dd of=/dev/vda bs=512 seek=12288 2>/dev/null")
        vm.kill()
        vm = boot()
        out = sh(vm, "dd if=/dev/vda bs=512 skip=12288 count=64 2>/dev/null | tar -xf - -C /tmp; "
                     "cat /tmp/salva/nota; tail -1 /tmp/salva/n")
        check("dispositivo grezzo dopo il riavvio", "prova di persistenza" in out and "\n500\n" in out,
              "-> tar scritto su /dev/vda e riletto in un nuovo avvio")
        vm.kill()

        # --- ext4: extent, 64bit, flex_bg, metadata_csum, htree ---
        print("\n--- ext4 ---")
        src4 = "build/ext4root"
        shutil.rmtree(src4, ignore_errors=True)
        os.makedirs(src4 + "/molti")
        shutil.copy("build/diskroot/dati.bin", src4)
        with open(src4 + "/sparso.bin", "wb") as f:     # 40 pezzi: albero di extent a due livelli
            for i in range(40):
                f.seek(i * 65536)
                f.write(bytes([65 + i % 26]) * 4096)
        md5_sp = hashlib.md5(open(src4 + "/sparso.bin", "rb").read()).hexdigest()
        for i in range(300):
            open(src4 + "/molti/f%03d" % i, "w").write("numero %d\n" % i)
        img4 = "build/ext4.img"
        if os.path.exists(img4):
            os.remove(img4)
        rc, out = host("mkfs.ext4", "-q", "-b", "1024", "-d", src4, img4, "32M")
        host("e2fsck", "-fyD", img4)                    # le cartelle grandi prendono l'indice htree
        vm = VM(append=None, disks=[img4])
        vm.read_until("~ # ", 30)
        out = sh(vm, "mkdir -p /mnt; mount -t ext4 /dev/vda /mnt && grep vda /proc/mounts; "
                     "md5sum /mnt/dati.bin /mnt/sparso.bin; cat /mnt/molti/f299; ls /mnt/molti | wc -l")
        check("ext4: lettura", "/dev/vda /mnt ext4 rw" in out and md5_file in out and md5_sp in out
              and "numero 299" in out and "\n300\n" in out,
              "-> extent (anche a due livelli), cartella con htree")
        sh(vm, "cd /mnt; cp dati.bin copia.bin; echo ciao > molti/nuovo; rm molti/f1*; mkdir -p a/b; "
               "mv a/b c; i=0; while [ $i -lt 200 ]; do echo x | dd of=buchi bs=1024 seek=$((i*2)) "
               "conv=notrunc 2>/dev/null; i=$((i+1)); done; truncate -s 100000 buchi; rm sparso.bin; cd /", 300)
        out = sh(vm, "md5sum /mnt/copia.bin; ls /mnt/molti | wc -l; ls -l /mnt/buchi; "
                     "dd if=/dev/zero of=/mnt/pieno bs=65536 2>&1 | head -1; rm /mnt/pieno; "
                     "umount /mnt && echo smontato", 120)
        check("ext4: scrittura", md5_file in out and "\n201\n" in out and " 100000 " in out
              and "No space left on device" in out and "smontato" in out,
              "-> copia, htree modificato, 200 extent con divisione delle foglie, ENOSPC")
        vm.kill()
        rc, out = host("e2fsck", "-fn", img4)
        check("ext4 coerente dopo le scritture", rc == 0, "-> e2fsck -fn: checksum e contatori giusti"
              if rc == 0 else "\n" + out)

    # --- interrupt del disco e buffer cache ---
    if os.path.exists("build/disk.img") and os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- interrupt del disco e buffer cache ---")
        import re
        vm = VM()
        vm.read_until("frog# ", 30)
        def k(c, t=30):
            vm.send(c)
            out, _ = vm.read_until("frog# ", t)
            return out.replace("\r\n", "\n")
        def stats():
            m = re.search(r"interrupt: (\d+)  attese con il processo addormentato: (\d+).*?"
                          r"(\d+) blocchi.*?letti dal disco: (\d+)", k("disco"), re.S)
            return tuple(int(x) for x in m.groups()) if m else (0, 0, 0, 0)
        k("busybox mkdir /mnt")
        k("busybox mount -t ext2 /dev/vda /mnt")
        k("busybox md5sum /mnt/dati.bin")
        irq, sleeps, blocks, miss1 = stats()
        check("I/O con l'interrupt del disco", irq > 0 and sleeps > 0,
              f"-> {irq} interrupt, il processo dorme invece di girare a vuoto")
        k("busybox md5sum /mnt/dati.bin")
        _, _, _, miss2 = stats()
        check("buffer cache", blocks >= 300 and miss2 == miss1,
              f"-> {blocks} blocchi in cache; la seconda lettura di dati.bin non tocca il disco")
        vm.kill()

    # --- radice su disco e piu' dischi ---
    if shutil.which("mke2fs") and os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- radice su disco e piu' dischi ---")
        import hashlib
        subprocess.run(["sh", "tools/mkrootdisk.sh", "build/test-root.img"], check=True)
        subprocess.run(["sh", "tools/mkdisk.sh", "build/test-disk1.img"], check=True)
        subprocess.run(["sh", "tools/mkdisk.sh", "build/test-disk2.img"], check=True)
        disks = ["build/test-root.img", "build/test-disk1.img", "build/test-disk2.img"]
        md5_bb = hashlib.md5(open("build/rootfs/bin/busybox", "rb").read()).hexdigest()

        def boot_root():
            vm = VM(append="root=/dev/vda", disks=disks)
            out, _ = vm.read_until("~ # ", 40)
            return vm, out.replace("\r\n", "\n")

        def sh(vm, cmd, t=40):
            vm.send(cmd)
            out, _ = vm.read_until("~ # ", t)
            return out.replace("\r\n", "\n")

        def fsck_all(name):
            bad = [d for d in disks
                   if subprocess.run(["e2fsck", "-fn", d], capture_output=True).returncode != 0]
            check(name, not bad, "-> e2fsck -fn pulito su tutti e tre i dischi" if not bad
                  else f"-> errori su {bad}")

        vm, out = boot_root()
        check("avvio dal disco", "radice su /dev/vda" in out and "Radice: /dev/vda" in out
              and "Dati: /dev/vdb montato su /mnt" in out,
              "-> init, rcS e BusyBox letti dall'ext2 di vda; vdb montato da fstab")
        out = sh(vm, "grep vd /proc/mounts; df / /mnt | tail -2; stat -c '%d' / /mnt /dev")
        check("tre dischi, due montati", "/dev/vda / ext2 rw" in out and "/dev/vdb /mnt ext2 rw" in out
              and "65024" in out and "65040" in out and "\n1\n" in out,
              "-> /dev/vda su /, /dev/vdb su /mnt; /dev resta in RAM")
        out = sh(vm, "echo resta sul disco > /root/nota; cp /bin/busybox /root/bb2; md5sum /root/bb2; "
                     "ln /root/nota /mnt/x; mv /root/nota /mnt/nota && cp /mnt/nota /root/nota; "
                     "rmdir /dev; mv /proc /p; umount /")
        check("regole tra dischi", md5_bb in out and "Invalid cross-device link" in out
              and out.count("Device or resource busy") >= 3,
              "-> EXDEV per ln, mv copia; /dev, /proc e / non si toccano")
        out = sh(vm, "mount -t ext2 /dev/vdc /mnt/documenti && echo vdc > /mnt/documenti/terzo; "
                     "grep vdc /proc/mounts; umount /mnt; cd /mnt/documenti; umount /mnt/documenti; "
                     "cd /; umount /mnt/documenti && cat /mnt/documenti/appunti.txt | head -1")
        check("mount annidati", "/dev/vdc /mnt/documenti ext2" in out and out.count("busy") >= 2
              and "Appunti della rana" in out,
              "-> vdc dentro vdb; EBUSY finche' e' in uso, poi torna la cartella di sotto")
        vm.send("poweroff")
        for _ in range(150):                        # BusyBox init: TERM, KILL, poi spegne
            if vm.p.poll() is not None:
                break
            time.sleep(0.1)
        vm.kill()
        clean = [d for d in disks[:2] if "Filesystem state:         clean" in
                 subprocess.run(["dumpe2fs", "-h", d], capture_output=True, text=True).stdout]
        check("spegnimento pulito", len(clean) == 2,
              "-> dopo poweroff vda e vdb risultano \"clean\"")
        fsck_all("tre dischi coerenti")
        rc = subprocess.run(["debugfs", "-R", "cat /terzo", "build/test-disk2.img"],
                            capture_output=True, text=True)
        check("ogni file sul suo disco", "vdc" in rc.stdout, "-> debugfs: /terzo sta su vdc")

        vm, out = boot_root()
        out = sh(vm, "cat /root/nota /mnt/nota; md5sum /root/bb2")
        check("radice persistente", out.count("resta sul disco") == 2 and md5_bb in out,
              "-> dopo il riavvio i file su / e su /mnt ci sono ancora")
        vm.kill()
        for d in disks:
            os.remove(d)

    # --- Alpine Linux: programmi dinamici, thread, pacchetti, utenti ---
    if os.path.exists("build/alpine.img"):
        print("\n--- Alpine Linux sul kernel Frog ---")
        shutil.copy("build/alpine.img", "build/test-alpine.img")

        def ash(vm, cmd, t=60):
            vm.send(cmd)
            out, _ = vm.read_until(":~# ", t)
            return out.replace("\r\n", "\n")

        vm = VM(append="root=/dev/vda", disks=["build/test-alpine.img"])
        out, _ = vm.read_until(":~# ", 40)
        check("avvio di Alpine", "Alpine Linux v3" in out and "sul kernel Frog" in out,
              "-> init e sh sono il BusyBox dinamico di Alpine (musl + ld-musl)")
        out = ash(vm, "cat /etc/alpine-release; apk --version; apk info | wc -l")
        check("programmi dinamici di Alpine", "apk-tools 2." in out and "\n16\n" in out,
              "-> apk con libapk, libcrypto, libssl e zlib; 16 pacchetti installati")
        out = ash(vm, "apk add --allow-untrusted /root/frog-saluto-1.0-r0.apk 2>&1 | tail -2; "
                      "saluto; cat /etc/frog-saluto.conf")
        ok1 = "Cra cra!" in out and "frog-saluto installato il" in out and "17 packages" in out
        out = ash(vm, "apk del frog-saluto 2>&1 | tail -1; saluto; ls /usr/share/frog")
        check("apk add / apk del", ok1 and "16 packages" in out and "saluto: not found" in out,
              "-> pacchetto .apk installato (con script post-install) e poi rimosso")
        linux = subprocess.run(["build/dyn/threads-dyn"], capture_output=True, text=True,
                               timeout=20).stdout
        out = ash(vm, "/opt/host/bin/threads-dyn")
        frog = out[out.index("processo e thread"):out.rindex("fine") + 5] if "fine" in out else out
        check("thread POSIX (glibc, dinamico)", frog.strip() == linux.strip(),
              "-> mutex, condizioni, join, TLS, attese a tempo: output identico a Linux")
        out = ash(vm, "/opt/host/bin/bash -c 'a=(x y z); echo bash ${BASH_VERSION%%.*} ${#a[@]} $((6*7))'; "
                      "/opt/host/bin/perl -e 'printf \"perl %.3f %s\\n\", sqrt(2), join \"\", sort qw(c a b)' 2>/dev/null")
        check("bash e perl del PC (glibc)", "bash 5 3 42" in out and "perl 1.414 abc" in out,
              "-> binari di Ubuntu con ld-linux e libc.so.6, non ricompilati")
        out = ash(vm, "adduser -D rana; su rana -c 'id -un; touch /etc/x; cat /etc/shadow; "
                      "echo mio > /tmp/r; stat -c %U /tmp/r'")
        check("utenti e permessi", "rana\n" in out and out.count("Permission denied") == 2
              and out.strip().endswith("rana\nfrog:~#"),
              "-> adduser, su, setuid; un utente normale non tocca /etc")
        vm.send("poweroff")
        for _ in range(150):
            if vm.p.poll() is not None:
                break
            time.sleep(0.1)
        vm.kill()
        rc = subprocess.run(["e2fsck", "-fn", "build/test-alpine.img"], capture_output=True)
        check("disco di Alpine coerente", rc.returncode == 0, "-> e2fsck -fn pulito dopo poweroff")
        os.remove("build/test-alpine.img")

    # --- rete: virtio-net, ARP, IP, ICMP, UDP, TCP, socket ---
    if os.path.exists("/dev/net/tun") and os.geteuid() == 0 and os.path.exists("build/rootfs/bin/busybox"):
        print("\n--- rete (il PC e' il vicino 10.0.2.2, via tap) ---")
        import hashlib, threading, urllib.request
        www = "build/www"
        shutil.rmtree(www, ignore_errors=True)
        os.makedirs(www)
        open(f"{www}/ciao.txt", "w").write("ciao dalla rete\n")
        big = os.urandom(3_000_000)
        open(f"{www}/grande.bin", "wb").write(big)
        huge = os.urandom(20_000_000)
        open(f"{www}/enorme.bin", "wb").write(huge)
        md5_big, md5_huge = hashlib.md5(big).hexdigest(), hashlib.md5(huge).hexdigest()
        subprocess.run([sys.executable, "tools/mkrepo.py", f"{www}/repo",
                        "build/alpine-extra/root/frog-saluto-1.0-r0.apk"], check=True)

        def fetch(url, t=60):
            try:
                return urllib.request.urlopen(url, timeout=t).read()
            except Exception as e:
                return str(e).encode()

        vm = VM(append=None, net=True)
        tap = tap_up()
        peer = subprocess.Popen([sys.executable, "tools/netpeer.py", HOST_IP, www])
        try:
            vm.read_until("~ # ", 30)

            def sh(cmd, t=60):
                vm.send(cmd)
                out, _ = vm.read_until("~ # ", t)
                return out.replace("\r\n", "\n")
            out = sh("ifconfig eth0")
            check("scheda virtio-net", tap and "HWaddr 52:54:00" in out and "inet addr:10.0.2.15" in out
                  and "UP BROADCAST RUNNING" in out, "-> eth0 con MAC e indirizzo; ifconfig usa gli ioctl di Linux")
            out = sh("ping -c 3 10.0.2.2 | tail -2; ping -c 2 127.0.0.1 | tail -2")
            check("ping (ARP, ICMP, loopback)", "3 packets received" in out and "2 packets received" in out,
                  "-> socket RAW e alarm(): 3 risposte dal PC, 2 da 127.0.0.1")
            r = subprocess.run([HOST_BB, "ping", "-c", "3", "-W", "2", GUEST_IP], capture_output=True, text=True)
            check("il PC fa ping a Frog", "3 packets received" in r.stdout, "-> Frog risponde ad ARP ed echo")
            out = sh("wget -q -O - http://10.0.2.2:8000/ciao.txt; "
                     "wget -q -O - http://10.0.2.2:8000/grande.bin | md5sum")
            check("TCP: wget dal PC", "ciao dalla rete" in out and md5_big in out,
                  "-> 3 MB via HTTP, md5 identico")
            out = sh("echo nameserver 10.0.2.2 > /etc/resolv.conf; nslookup rana.test 2>&1; "
                     "echo eco via udp | nc -u -w 1 10.0.2.2 7")
            check("UDP: DNS ed eco", "Name:\trana.test\nAddress: 10.0.2.2\n" in out and "\neco via udp\n" in out,
                  "-> nslookup risolve un nome, nc -u riceve l'eco")
            out = sh("wget -O /dev/null http://10.0.2.2:81/ 2>&1 | tail -1")
            check("connessione rifiutata", "Connection refused" in out, "-> il RST diventa ECONNREFUSED")
            out = sh("mkdir /www; echo pagina servita da Frog > /www/index.html; "
                     "dd if=/dev/urandom of=/www/f bs=1024 count=2000 2>/dev/null; md5sum /www/f; "
                     "httpd -p 80 -h /www; wget -q -O - http://127.0.0.1/")
            got = fetch("http://10.0.2.15/f")
            check("Frog come server", fetch("http://10.0.2.15/") == b"pagina servita da Frog\n"
                  and hashlib.md5(got).hexdigest() in out and out.count("pagina servita da Frog") == 1 + 1,
                  "-> listen/accept: httpd serve 2 MB al PC, e a se stesso via loopback")
            import re
            def used_kib(text):
                m = re.search(r"Mem:\s+\d+\s+(\d+)", text)
                return int(m.group(1)) if m else -1
            sh("wget -q -O /dev/null http://10.0.2.2:8000/ciao.txt")
            used0 = used_kib(sh("sleep 2; free | sed -n 2p"))
            out = sh("i=0; while [ $i -lt 120 ]; do wget -q -O /dev/null http://10.0.2.2:8000/ciao.txt "
                     "|| echo ERRORE; i=$((i+1)); done; sleep 2; free | sed -n 2p", 120)
            leak = used_kib(out) - used0 if used0 >= 0 and used_kib(out) >= 0 else 99999
            note = ""
            if 300 <= leak < 99999:
                # un salto una tantum (l'heap del kernel cresce a scatti e non si
                # restringe) non e' una perdita: una perdita si ripete a ogni giro
                used1 = used_kib(out)
                out2 = sh("i=0; while [ $i -lt 120 ]; do wget -q -O /dev/null http://10.0.2.2:8000/ciao.txt "
                          "|| echo ERRORE; i=$((i+1)); done; sleep 2; free | sed -n 2p", 120)
                note = f" (scatto dell'heap di {leak} KiB al primo giro)"
                leak = used_kib(out2) - used1 if used_kib(out2) >= 0 else 99999
                out += out2
            check("120 connessioni di fila", "\nERRORE" not in out and leak < 300,
                  f"-> nessun errore; memoria usata {leak:+d} KiB{note}")
            # il cavo si stacca due volte a meta' di un download e di un upload
            vm.send("wget -q -O - http://10.0.2.2:8000/enorme.bin | md5sum")
            time.sleep(0.8)
            for _ in range(2):
                vm.monitor("set_link n0 off")
                time.sleep(1.0)
                vm.monitor("set_link n0 on")
                time.sleep(1.2)
            out, _ = vm.read_until("~ # ", 120)
            check("ritrasmissioni in ricezione", md5_huge in out,
                  "-> 20 MB giusti col cavo staccato due volte durante il download")
            out = sh("dd if=/dev/urandom of=/www/g bs=1024 count=15000 2>/dev/null; md5sum /www/g")
            res = {}
            th = threading.Thread(target=lambda: res.update(d=fetch("http://10.0.2.15/g", 100)))
            th.start()
            time.sleep(0.3)
            for _ in range(2):
                vm.monitor("set_link n0 off")
                time.sleep(1.0)
                vm.monitor("set_link n0 on")
                time.sleep(1.2)
            th.join(110)
            check("ritrasmissioni in spedizione", hashlib.md5(res.get("d", b"")).hexdigest() in out,
                  "-> 15 MB giusti verso il PC col cavo staccato due volte")
        finally:
            vm.kill()

        if os.path.exists("build/alpine.img"):
            shutil.copy("build/alpine.img", "build/test-alpine.img")
            vm = VM(append="root=/dev/vda", disks=["build/test-alpine.img"], net=True)
            tap_up()
            try:
                out, _ = vm.read_until(":~# ", 40)

                def ash(cmd, t=90):
                    vm.send(cmd)
                    o, _ = vm.read_until(":~# ", t)
                    return o.replace("\r\n", "\n")
                ok0 = "Rete: eth0 10.0.2.15" in out
                out = ash("echo nameserver 10.0.2.2 > /etc/resolv.conf; "
                          "wget -q -O - http://stagno.test:8000/ciao.txt; "
                          "/opt/host/bin/bash -c 'exec 3<>/dev/tcp/10.0.2.2/8000; "
                          "printf \"GET /ciao.txt HTTP/1.0\\r\\n\\r\\n\" >&3; tail -1 <&3'")
                check("Alpine in rete", ok0 and out.count("ciao dalla rete") == 2,
                      "-> wget (musl) risolve il nome via DNS; bash (glibc) usa /dev/tcp")
                out = ash("apk add --allow-untrusted -X http://pacchetti.test:8000/repo frog-saluto 2>&1 "
                          "| grep -v dl-cdn; saluto")
                check("apk add da un repository HTTP", "fetch http://pacchetti.test:8000/repo/x86_64/APKINDEX.tar.gz" in out
                      and "Installing frog-saluto" in out and "Cra cra!" in out,
                      "-> indice e pacchetto scaricati dalla rete, installati ed eseguiti")
            finally:
                vm.kill()
                os.remove("build/test-alpine.img")
        peer.kill()

    gui_tests()
    sys_tests()
    audio_tests()
    desktop_tests()
    girino_tests()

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
    if sys.argv[1:] and sys.argv[1] in ("gui", "sys", "desktop", "girino", "audio"):   # una sola parte: python3 tools/test.py gui
        {"girino": girino_tests, "gui": gui_tests, "sys": sys_tests, "desktop": desktop_tests, "audio": audio_tests}[sys.argv[1]]()
        print(f"\nRISULTATO: {sum(results)}/{len(results)} test passati")
        sys.exit(0 if all(results) else 1)
    sys.exit(main())
