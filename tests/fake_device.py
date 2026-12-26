"""Вхід за кодом без сайту: 1-й код недоступний, 2-й відхилено, 3-й підтверджено. python3 fake_device.py <порт>"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

starts, polls = 0, 0
USER = {"id": "u1", "email": "reader@example.test", "nickname": "Читач"}


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.startswith("/api/users/me"):
            ok = self.headers.get("Authorization") == "JWT token-3"
            return self.reply(200, {"user": USER if ok else None, "exp": int(time.time()) + 30 * 86400})
        self.reply(200, {"docs": [], "totalPages": 1})

    def do_POST(self):
        global starts, polls
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or "{}")
        if self.path == "/api/users/device/start":
            starts, polls = starts + 1, 0
            if starts == 1:
                return self.reply(404, {"message": "Route not found"})
            code = f"0042-000{starts}"
            return self.reply(200, {"device_code": f"secret-{starts}", "user_code": code, "interval": 5, "expires_in": 600,
                                    "verification_uri": "https://wuji.world/link",
                                    "verification_uri_complete": f"https://wuji.world/link?code={code}"})
        if self.path == "/api/users/device/token" and body.get("device_code") == f"secret-{starts}":
            polls += 1
            if polls == 1:
                return self.reply(400, {"error": "authorization_pending"})
            if starts == 2:
                return self.reply(400, {"error": "access_denied"})
            return self.reply(200, {"token": "token-3", "exp": int(time.time()) + 30 * 86400, "user": USER})
        self.reply(400, {"error": "expired_token"})

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
