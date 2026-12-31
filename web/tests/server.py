"""Lokal testserver: python3 tests/server.py [mapp med testfiler]

/            sidan, med samma CSP som i drift
/__test/ui   sidan med ett låtsat mappval (webbläsarens privata lagring), för automatiska prov
"""
import json, os, sys, urllib.parse
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.join(HERE, "..", "site")
FILES = sys.argv[1] if len(sys.argv) > 1 else None
CSP = ("default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'self'; "
       "style-src 'self'; img-src 'self'; base-uri 'self'; form-action 'none'; frame-ancestors 'none'")


class Handler(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, ".mjs": "text/javascript", ".wasm": "application/wasm"}

    def __init__(self, *args):
        super().__init__(*args, directory=SITE)

    def end_headers(self):
        self.send_header("Content-Security-Policy", CSP)
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def reply(self, body, mime):
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urllib.parse.unquote(self.path)
        if path == "/__test/ui":
            html = open(os.path.join(SITE, "index.html"), encoding="utf-8").read()
            html = html.replace("<head>", '<head><base href="/"><script src="/__test/stub.js"></script>', 1)
            return self.reply(html.encode(), "text/html; charset=utf-8")
        if path == "/__test/stub.js":
            return self.reply(open(os.path.join(HERE, "stub.js"), "rb").read(), "text/javascript; charset=utf-8")
        if FILES and path == "/__test/list":
            return self.reply(json.dumps(sorted(os.listdir(FILES))).encode(), "application/json")
        if FILES and path.startswith("/__test/file/"):
            return self.reply(open(os.path.join(FILES, os.path.basename(path)), "rb").read(), "application/octet-stream")
        super().do_GET()


ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
