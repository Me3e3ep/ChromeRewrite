"""Loopback HTTPS pages for app/native/ReleaseTest.m. Synthetic content only.

Usage: release_server.py CERTIFICATE KEY
Prints two ports, which are two origins, and serves until stdin closes.
"""
import http.server
import ssl
import sys
import threading
from urllib.parse import parse_qs, urlsplit

PLAIN = "<!doctype html><title>Plain</title><p>Text."


class Pages(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def answer(self, status, body="", location=None):
        self.send_response(status)
        if location:
            self.send_header("Location", location)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body.encode())

    def do_GET(self):
        url = urlsplit(self.path)
        query = {name: values[0] for name, values in parse_qs(url.query).items()}
        if url.path == "/store":
            self.answer(200, "<!doctype html><title>Store</title><script>sessionStorage.draft = 'kept'</script>")
        elif url.path == "/frame":
            self.answer(200, f"<!doctype html><title>Frame</title><iframe src='{query['to']}'></iframe>")
        elif url.path == "/form":
            self.answer(200, f"<!doctype html><title>Form</title><form method=post action='{query['to']}'><input name=a value=b></form>")
        elif url.path == "/hop":
            self.answer(302, location=query["to"])
        else:
            self.answer(200, PLAIN)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        query = parse_qs(urlsplit(self.path).query)
        if "to" in query:
            self.answer(303, location=query["to"][0])
        else:
            self.answer(200, PLAIN)

    def log_message(self, *args):
        pass


def serve(context):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pages)
    server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
print(serve(context), serve(context), flush=True)
sys.stdin.read()
