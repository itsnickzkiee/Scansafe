"""Protected preview fixed Auth probe; no caller credentials or DB operations."""
import json
import os
from http.server import BaseHTTPRequestHandler
from urllib.request import Request, build_opener, ProxyHandler
from engine.arrival_service import NoRedirect, SupabaseIdentity, ServiceError
from engine.cloud_adapter import ORIGIN

def probe():
    if os.environ.get("VERCEL_ENV") != "preview":
        return 404, {"ok": False, "code": "PREVIEW_ONLY"}
    try:
        key = os.environ.get("SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY")
        identity = SupabaseIdentity(ORIGIN, key)
        opener = build_opener(ProxyHandler({}), NoRedirect())
        req = Request(ORIGIN + "/auth/v1/settings", headers={"apikey": key, "Accept": "application/json"})
        with opener.open(req, timeout=4) as res:
            if res.status != 200 or len(res.read(65537)) > 65536:
                raise ValueError()
        try:
            identity.verify("invalid.synthetic.token", 4)
        except ServiceError as exc:
            if exc.code != "UNAUTHORIZED":
                raise
        else:
            raise ValueError("Invalid token accepted")
        return 200, {"service": "scansafe-ilp-staging", "authConnectivity": "passed", "invalidTokenRejected": True, "databaseAdapterImport": "passed", "databaseConnected": False, "allocationWritesEnabled": False}
    except Exception:
        return 503, {"service": "scansafe-ilp-staging", "authConnectivity": "not-confirmed", "databaseConnected": False, "allocationWritesEnabled": False}

class handler(BaseHTTPRequestHandler):
    def reply(self, status, data):
        raw = json.dumps(data, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(raw)
    def do_GET(self):
        if self.path.removesuffix("?utm_source=chatgpt.com") not in ("/api/ilp-auth-health", "/api/ilp-auth-health/"):
            return self.reply(404, {"ok": False, "code": "NOT_FOUND"})
        self.reply(*probe())
    def reject(self):
        self.reply(405, {"ok": False, "code": "METHOD_NOT_ALLOWED"})
    do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = reject