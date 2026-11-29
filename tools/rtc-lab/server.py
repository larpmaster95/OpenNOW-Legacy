#!/usr/bin/env python3
"""Local synthetic media test. No NVIDIA requests, account data, or screen capture."""
import argparse, ipaddress, json, secrets, threading, webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

class LabState:
    def __init__(self):
        self.lock = threading.Lock()
        self.code = secrets.token_hex(8)
        self.offer = self.answer = None
    def access(self, method, path, code, data=None):
        if not secrets.compare_digest(code, self.code): return 403, {"error":"Wrong pairing code"}
        with self.lock:
            if method == "POST" and path == "/offer":
                if not valid_sdp(data, "offer"): return 400, {"error":"Invalid offer"}
                self.offer, self.answer = data, None
                return 200, {"ok":True}
            if method == "POST" and path == "/answer":
                if self.offer is None or not valid_sdp(data, "answer"): return 400, {"error":"Invalid answer or no active offer"}
                if self.answer is not None: return 409, {"error":"Already paired; restart the test"}
                self.answer = data
                return 200, {"ok":True}
            if method == "GET" and path in ("/offer", "/answer"):
                result = self.offer if path == "/offer" else self.answer
                return (200, result) if result is not None else (404, {"error":"Not ready"})
            if method == "POST" and path == "/reset":
                self.offer = self.answer = None
                return 200, {"ok":True}
            return 404, {"error":"Not found"}

def valid_sdp(data, kind):
    return isinstance(data, dict) and data.get("type") == kind and isinstance(data.get("sdp"), str) and 0 < len(data["sdp"]) <= 200000 and data["sdp"].startswith("v=0")

def local_address(value):
    try:
        a = ipaddress.IPv4Address(value)
        return a.is_loopback or any(a in ipaddress.IPv4Network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))
    except ValueError: return False

def handler(state):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args): pass  # never log pairing codes or SDP
        def reply(self, code, data, mime="application/json"):
            raw = json.dumps(data).encode() if mime == "application/json" else data.encode()
            self.send_response(code); self.send_header("Content-Type",mime); self.send_header("Content-Length",str(len(raw))); self.send_header("Cache-Control","no-store"); self.send_header("X-Content-Type-Options","nosniff"); self.send_header("Referrer-Policy","no-referrer"); self.end_headers(); self.wfile.write(raw)
        def dispatch(self, method):
            if not local_address(self.client_address[0]): return self.reply(403,{"error":"Private network only"})
            path = urlsplit(self.path).path
            if path == "/" and method == "GET":
                # Only PC loopback can retrieve the page and pairing code.
                if not ipaddress.IPv4Address(self.client_address[0]).is_loopback or self.headers.get("Host") not in (f"127.0.0.1:{self.server.server_port}", f"localhost:{self.server.server_port}"): return self.reply(403,{"error":"Open the loopback page on the PC"})
                return self.reply(200, Path(__file__).with_name("index.html").read_text().replace("__PAIR_CODE__",state.code),"text/html; charset=utf-8")
            code = self.headers.get("X-Lab-Code", "")
            if not secrets.compare_digest(code,state.code): return self.reply(403,{"error":"Wrong pairing code"})
            data = None
            if method == "POST":
                try:
                    size=int(self.headers.get("Content-Length","0"))
                    if not 0 <= size <= 240000: return self.reply(413,{"error":"Request too large"})
                    data=json.loads(self.rfile.read(size)) if size else None
                except (ValueError, UnicodeError): return self.reply(400,{"error":"Invalid JSON"})
            status,result=state.access(method,path,code,data)
            self.reply(status,result)
        def do_GET(self): self.dispatch("GET")
        def do_POST(self): self.dispatch("POST")
    return Handler

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--port",type=int,default=8765); p.add_argument("--no-browser",action="store_true"); args=p.parse_args()
    state=LabState(); server=ThreadingHTTPServer(("0.0.0.0",args.port),handler(state))
    url=f"http://127.0.0.1:{server.server_port}/"; print(f"Open {url} on the PC. Pairing code: {state.code}\nUse your PC's private IPv4 address on the iPad. Do not port-forward this test server.",flush=True)
    if not args.no_browser: webbrowser.open(url)
    try: server.serve_forever()
    except KeyboardInterrupt: pass
    finally: server.server_close()
if __name__ == "__main__": main()
