"""Authenticated permanent production reservation endpoint; disabled until cutover."""
import json
from http.server import BaseHTTPRequestHandler
from engine.production_reservation import handle

class handler(BaseHTTPRequestHandler):
    def log_message(self,*args):
        # Do not log request headers, tokens, barcode or body.
        return
    def dispatch(self):
        connection=getattr(self,"connection",None)
        if hasattr(connection,"settimeout"): connection.settimeout(3)
        status,data=handle(self.command,self.path,self.headers,self.rfile.read)
        raw=json.dumps(data,separators=(",",":")).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("X-Content-Type-Options","nosniff")
        self.send_header("Content-Length",str(len(raw)))
        self.end_headers()
        if self.command!="HEAD": self.wfile.write(raw)
    do_GET=do_POST=do_PUT=do_PATCH=do_DELETE=do_HEAD=do_OPTIONS=dispatch