"""Loopback pages for app/native/ConnectedTest.m. Synthetic content only.

Prints its port and serves until stdin closes. GET /log lists the requests
since the last /log, one per line: path, then "cookie" if one was sent.
/pause and /stuck send their page at once but end it later. /late.png is
missing the first time.
"""
import http.server
import struct
import sys
import threading
import time
import zlib


def png():
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    rows = (b"\0" + b"\xc0\x30\x30" * 16) * 16
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(rows))
        + chunk(b"IEND", b"")
    )


def pdf():
    out = b"%PDF-1.4\n"
    offsets = []
    for number, body in enumerate(
        [
            b"<</Type/Catalog/Pages 2 0 R>>",
            b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
            b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>",
        ],
        1,
    ):
        offsets.append(len(out))
        out += b"%d 0 obj%sendobj\n" % (number, body)
    start = len(out)
    out += b"xref\n0 4\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % o for o in offsets)
    return out + b"trailer<</Size 4/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % start


LOG = []
SEEN = set()
LOCK = threading.Lock()


class Pages(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        headers = {"Content-Type": "text/html; charset=utf-8"}
        status = 200
        if self.path == "/log":
            with LOCK:
                body = "\n".join(LOG).encode()
                LOG.clear()
        else:
            with LOCK:
                LOG.append(self.path + (" cookie" if self.headers.get("Cookie") else ""))
            if self.path == "/late.png" and self.path not in SEEN:
                SEEN.add(self.path)
                status, body = 404, b""
            elif self.path.endswith(".png"):
                headers["Content-Type"] = "image/png"
                body = png()
            elif self.path.startswith("/pdf"):
                headers["Content-Type"] = "application/pdf"
                if self.path == "/pdf/named":
                    headers["Content-Disposition"] = 'inline; filename="Lecture notes.pdf"'
                body = pdf()
            elif self.path == "/untitled.pdf":
                body = b"<!doctype html><p>Not a PDF."
            else:
                name = self.path[1:].split("?")[0]
                headers["Set-Cookie"] = "session=synthetic; Path=/"
                body = (
                    f"<!doctype html><title>{name}</title><link rel=icon href=/{name}.png>"
                    "<a href=/unvisited>Next</a><iframe src=/frame></iframe>"
                    if name != "frame"
                    else "<!doctype html><title>frame</title><link rel=icon href=/frame.png>"
                ).encode()
                body += b"<!--" + b"-" * 2048 + b"-->"  # Long enough to be shown at once.
        self.send_response(status)
        for header, value in headers.items():
            self.send_header(header, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            if self.path in ("/pause", "/stuck"):
                self.wfile.write(body[:-1])
                self.wfile.flush()
                time.sleep(0.6 if self.path == "/pause" else 3)
                body = body[-1:]
            self.wfile.write(body)
        except OSError:
            pass  # The browser left.

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=server.serve_forever, daemon=True).start()
print(server.server_address[1], flush=True)
sys.stdin.read()
