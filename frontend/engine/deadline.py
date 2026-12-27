"""Local process supervisor for the pure ILP worker; not an HTTP service."""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

def supervised_solve(snapshot, deadline_ms=3000, *, reservation_only=False):
    started=time.monotonic()
    def fail(status,reason,detail=""):
        # Fixed descriptions and the worker's last error line only; never the snapshot.
        print(("ILP solver rejected: "+str(status)+" | "+reason+" | "+detail).rstrip(" |"),file=sys.stderr,flush=True)
        return dict(status=status,reason=reason,autoCommitEligible=False,
                    elapsedMs=round((time.monotonic()-started)*1000,3))
    if type(deadline_ms) is not int or not 1<=deadline_ms<=30000:
        return fail("INVALID_INPUT","Invalid outer deadline")
    try:
        payload=json.dumps({"snapshot":snapshot,"timeLimitMs":deadline_ms,"reservationOnly":reservation_only},allow_nan=False).encode()
    except (TypeError,ValueError):
        return fail("INVALID_INPUT","Invalid request encoding")
    if len(payload)>2_000_000:
        return fail("INVALID_INPUT","Input too large")
    remaining=deadline_ms/1000-(time.monotonic()-started)
    if remaining<=0:
        return fail("UNKNOWN","Outer deadline exhausted")
    try:
        p=subprocess.run([sys.executable,str(Path(__file__).with_name("ilp.py"))],
                         input=payload,capture_output=True,timeout=remaining,check=False,
                         # The worker is a new interpreter: give it this process's import path.
                         env={**os.environ,"PYTHONPATH":os.pathsep.join(x for x in sys.path if x)})
        d=json.loads(p.stdout)
    except subprocess.TimeoutExpired:
        return fail("UNKNOWN","Worker timed out; no plan accepted")
    except OSError:
        return fail("WORKER_ERROR","Worker unavailable or invalid response")
    except ValueError:
        lines=p.stderr.decode("utf-8","replace").strip().splitlines()
        return fail("WORKER_ERROR","Worker unavailable or invalid response",lines[-1][:200] if lines else "")
    if time.monotonic()-started>=deadline_ms/1000:
        return fail("UNKNOWN","Outer deadline exhausted; no plan accepted")
    if not isinstance(d,dict) or p.returncode not in (0,2):
        return fail("WORKER_ERROR","Unexpected worker response")
    if d.get("status")!="OPTIMAL":
        return fail(d.get("status","WORKER_ERROR"),"Worker did not prove an optimum")
    if p.returncode!=0 or d.get("autoCommitEligible") is not True or not isinstance(snapshot,dict) or d.get("revision")!=snapshot.get("revision"):
        return fail("WORKER_ERROR","Unexpected worker result")
    d["elapsedMs"]=round((time.monotonic()-started)*1000,3)
    return d