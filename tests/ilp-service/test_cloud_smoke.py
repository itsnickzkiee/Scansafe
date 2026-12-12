"""Local evidence only: verify staged package source and fixed smoke contract."""
import json
import sys
import threading
import unittest
from pathlib import Path
from http.server import ThreadingHTTPServer
from urllib.request import urlopen, Request
from urllib.error import HTTPError
ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "cloud" / "ilp-staging"
sys.path.insert(0, str(PACKAGE))
from api.health import handler, smoke

class Tests(unittest.TestCase):
    def test_engine_matches(self):
        for name in ("ilp.py", "deadline.py"):
            self.assertEqual((PACKAGE / "engine" / name).read_bytes(),
                             (ROOT / "optimizer" / name).read_bytes())
        self.assertEqual((PACKAGE / "requirements.txt").read_bytes(),
                         (ROOT / "optimizer" / "requirements-lock.txt").read_bytes())
    def test_fixed_case_actual_solver(self):
        status, body = smoke()
        self.assertEqual(status, 200, body)
        self.assertEqual(body["solverCheck"], "passed")
        self.assertFalse(body["databaseConnected"])
        self.assertFalse(body["allocationWritesEnabled"])
    def test_http_contract(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = "http://127.0.0.1:" + str(server.server_port)
        try:
            with urlopen(base + "/api/health", timeout=15) as res:
                self.assertEqual(res.status, 200)
                self.assertEqual(res.headers["Cache-Control"], "no-store")
                self.assertFalse(json.load(res)["allocationWritesEnabled"])
            for req, code in (
                (Request(base + "/api/health", data=b"{}", method="POST"), 405),
                (Request(base + "/api/health?fixture=anything"), 404),
                (Request(base + "/v1/ilp/arrival", data=b"{}", method="POST"), 405)
            ):
                with self.assertRaises(HTTPError) as exc:
                    urlopen(req, timeout=5)
                self.assertEqual(exc.exception.code, code)
                exc.exception.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join(5)

if __name__ == "__main__":
    unittest.main(verbosity=2)