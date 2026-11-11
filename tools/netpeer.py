#!/usr/bin/env python3
"""Servizi di prova sul PC per la rete di Frog (usati da tools/test.py):
   - HTTP sulla porta 8000 (una cartella di file)
   - DNS sulla porta 53: risponde 10.0.2.2 a qualunque nome che finisce per
     ".test", NXDOMAIN al resto
   - eco UDP sulla porta 7
Uso: netpeer.py <indirizzo> <cartella>"""
import http.server, socketserver, socket, struct, sys, threading, functools


def dns_server(addr):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((addr, 53))
    while True:
        q, peer = s.recvfrom(1500)
        if len(q) < 12:
            continue
        i, labels = 12, []
        while i < len(q) and q[i]:
            labels.append(q[i + 1:i + 1 + q[i]].decode("ascii", "replace"))
            i += 1 + q[i]
        end = i + 5
        qtype = struct.unpack(">H", q[i + 1:i + 3])[0] if end <= len(q) else 0
        name = ".".join(labels).lower()
        known = name.endswith(".test")
        ans = b""
        if known and qtype == 1:
            ans = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(addr)
        flags = 0x8580 if known else 0x8583
        hdr = q[:2] + struct.pack(">HHHHH", flags, 1, 1 if ans else 0, 0, 0)
        s.sendto(hdr + q[12:end] + ans, peer)


def udp_echo(addr):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((addr, 7))
    while True:
        d, peer = s.recvfrom(65535)
        s.sendto(d, peer)


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    addr, root = sys.argv[1], sys.argv[2]
    threading.Thread(target=dns_server, args=(addr,), daemon=True).start()
    threading.Thread(target=udp_echo, args=(addr,), daemon=True).start()
    Server((addr, 8000), functools.partial(Quiet, directory=root)).serve_forever()
