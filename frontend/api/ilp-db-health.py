"""Protected preview readiness endpoint: fixed read-only check."""
import json
from http.server import BaseHTTPRequestHandler
from engine.db_readiness import probe

class handler(BaseHTTPRequestHandler):
    def reply(self,status,data):
        raw=json.dumps(data,separators=(",",":")).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("X-Content-Type-Options","nosniff")
        self.send_header("Content-Length",str(len(raw)))
        self.end_headers()
        if self.command!="HEAD":
            self.wfile.write(raw)
    def do_GET(self):
        if self.path.removesuffix("?utm_source=chatgpt.com") not in ("/api/ilp-db-health","/api/ilp-db-health/"):
            return self.reply(404,{"code":"NOT_FOUND"})
        self.reply(*probe())
    def reject(self):
        self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
    do_POST=do_PUT=do_PATCH=do_DELETE=do_HEAD=reject