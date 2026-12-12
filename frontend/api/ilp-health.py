"""Staging-only cloud runtime smoke check. No credentials, database or writes."""
from http.server import BaseHTTPRequestHandler
import json
import os
from engine.deadline import supervised_solve

def smoke():
    if os.environ.get("VERCEL") and os.environ.get("VERCEL_ENV") != "preview":
        return 404, {"ok": False, "code": "PREVIEW_ONLY"}
    snapshot = {
        "revision": "cloud-smoke-fixture",
        "households": [
            {"id": "h1", "size": 5, "arrivals": 3, "accessible": False,
             "eligible": True, "reserved": 0}
        ],
        "spaces": [
            {"id": "small", "capacity": 3, "reserved": 0,
             "accessible": False, "overflow": False, "active": True},
            {"id": "whole", "capacity": 5, "reserved": 0,
             "accessible": False, "overflow": False, "active": True}
        ]
    }
    try:
        result = supervised_solve(snapshot, 10000)
        passed = (result.get("status") == "OPTIMAL"
                  and result.get("version") == "14C.2"
                  and result.get("revision") == snapshot["revision"]
                  and result.get("placements") == [{"household": "h1", "space": "whole"}])
    except Exception:
        passed = False
    return (200 if passed else 503), {
        "service": "scansafe-ilp-staging",
        "mode": "synthetic-runtime-smoke-only",
        "algorithm": "ILP",
        "solverVersion": "14C.2",
        "solverCheck": "passed" if passed else "not-confirmed",
        "databaseConnected": False,
        "allocationWritesEnabled": False
    }

class handler(BaseHTTPRequestHandler):
    def respond(self, status, payload):
        encoded = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(encoded)
    def do_GET(self):
        if self.path.removesuffix("?utm_source=chatgpt.com") not in ("/api/ilp-health", "/api/ilp-health/"):
            return self.respond(404, {"ok": False, "code": "NOT_FOUND"})
        status, payload = smoke()
        self.respond(status, payload)
    def reject(self):
        self.respond(405, {"ok": False, "code": "METHOD_NOT_ALLOWED"})
    do_POST = reject
    do_PUT = reject
    do_PATCH = reject
    do_DELETE = reject
    do_HEAD = reject