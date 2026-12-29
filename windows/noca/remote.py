"""Optional local API: off by default, loopback only, random token, Host checked, browser origins refused."""
import hmac
import json
import secrets
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Remote:
    def __init__(self, run, state_dir):
        """run(text) -> reply string, or None when busy."""
        self.run, self.file, self.server = run, Path(state_dir) / "remote.json", None

    def start(self):
        self.stop()
        token = secrets.token_hex(32)
        run = self.run

        class Handler(BaseHTTPRequestHandler):
            timeout = 15

            def log_message(self, *args):
                pass

            def reply(self, code, body):
                data = json.dumps(body).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def refused(self):
                port = self.server.server_address[1]
                if self.headers.get("Host") not in (f"127.0.0.1:{port}", f"localhost:{port}") or "Origin" in self.headers:
                    self.reply(403, {"error": "forbidden"})
                elif not hmac.compare_digest(self.headers.get("Authorization", "").encode("latin-1", "replace"), f"Bearer {token}".encode()):
                    self.reply(401, {"error": "bad token"})
                else:
                    return False
                return True

            def do_GET(self):
                if not self.refused():
                    self.reply(200, {"ok": True}) if self.path == "/status" else self.reply(404, {"error": "not found"})

            def do_POST(self):
                if self.refused():
                    return
                try:
                    size = int(self.headers.get("Content-Length", ""))
                    if self.path != "/run" or not 0 < size <= 65536:
                        raise ValueError
                    text = json.loads(self.rfile.read(size))["text"].strip()
                    if not 0 < len(text) < 2000:
                        raise ValueError
                except (ValueError, KeyError, TypeError, AttributeError):
                    return self.reply(400, {"error": 'POST /run with {"text": "..."}'})
                out = run(text)
                if out is None:
                    return self.reply(409, {"error": "NOCA is busy"})
                self.reply(200, {"status": "done", "replies": [out]})

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        # Published only after the port is ours. %LOCALAPPDATA% is readable by this user account only.
        self.file.parent.mkdir(parents=True, exist_ok=True)
        self.file.write_text(json.dumps({"port": self.server.server_address[1], "token": token}), "utf-8")
        self.file.chmod(0o600)

    def stop(self):
        self.file.unlink(missing_ok=True)
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.server = None
