"""Read-only test mode. No write routes, database credentials or resident data."""
import json,re
from http.server import BaseHTTPRequestHandler
from engine.readonly_preview import evaluate,HOST
from threading import BoundedSemaphore
slots=BoundedSemaphore(2)
class handler(BaseHTTPRequestHandler):
    def log_message(self,*args):return
    def reply(self,status,out):
        raw=json.dumps(out,separators=(",",":")).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("Content-Length",str(len(raw)))
        self.end_headers()
        if self.command!="HEAD":self.wfile.write(raw)
    def do_POST(self):
        if self.path!="/api/ilp-test":return self.reply(404,{"code":"NOT_FOUND"})
        if self.headers.get("Host")!=HOST or self.headers.get("Origin")!="https://"+HOST or self.headers.get("Sec-Fetch-Site")=="cross-site":return self.reply(403,{"code":"ORIGIN_DENIED"})
        n=self.headers.get("Content-Length","")
        if self.headers.get("Transfer-Encoding") or self.headers.get("Content-Encoding") or self.headers.get("Content-Type","").split(";")[0]!="application/json" or not re.fullmatch(r"[0-9]{1,4}",n) or not 1<=int(n)<=1024:return self.reply(400,{"code":"INVALID_TEST_INPUT"})
        if not slots.acquire(False):return self.reply(503,{"code":"BUSY"})
        try:
            body=self.rfile.read(int(n))
            if len(body)!=int(n):return self.reply(400,{"code":"INVALID_TEST_INPUT"})
            self.reply(*evaluate(body,self.headers.get("Authorization")))
        finally:slots.release()
    def reject(self):self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
    do_GET=do_PUT=do_PATCH=do_DELETE=do_HEAD=do_OPTIONS=reject