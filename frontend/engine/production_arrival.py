"""Permanent production route, inaccessible until coordinated server activation."""
import os
import re
import sys
import threading
import time
from .arrival_service import MAX_BODY, MAX_TOKEN, parse_request, ServiceError
from .cloud_adapter import make_request_service

HOST = "scansafe-evacuation-system.vercel.app"
PATHS = ("/api/ilp-arrival", "/v1/ilp/arrival")

class Admission:
    def __init__(self):
        self.slots=threading.BoundedSemaphore(2)
        self.lock=threading.Lock()
        self.tokens=12.0
        self.last=time.monotonic()
    def acquire(self):
        if not self.slots.acquire(False): return "BUSY"
        with self.lock:
            now=time.monotonic()
            self.tokens=min(12.0,self.tokens+max(0,now-self.last)*0.2)
            self.last=now
            if self.tokens<1:
                self.slots.release()
                return "RATE_LIMITED"
            self.tokens-=1
        return None
    def release(self):self.slots.release()

ADMISSION=Admission()

def handle(method,path,headers,read_body,env=None,factory=make_request_service,admission=ADMISSION,*,paths=PATHS,parser=parse_request):
    e=os.environ if env is None else env
    def error(status,code,rescan=False):
        return status,{"ok":False,"code":code,"rescanRequired":rescan}
    if e.get("VERCEL_ENV")!="production" or e.get("SCANSAFE_ILP_ACTIVATED")!="true":
        return error(503,"BACKEND_UNAVAILABLE")
    if path not in paths:return error(404,"NOT_FOUND")
    if method!="POST":return error(405,"METHOD_NOT_ALLOWED")
    if headers.get("Host")!=HOST or headers.get("Origin")!="https://"+HOST or headers.get("Sec-Fetch-Site")=="cross-site":
        return error(403,"ORIGIN_DENIED")
    if headers.get("Transfer-Encoding") or headers.get("Content-Encoding"):
        return error(400,"INVALID_REQUEST")
    if headers.get("Content-Type","").split(";")[0].strip().lower()!="application/json":
        return error(415,"UNSUPPORTED_MEDIA_TYPE")
    n=headers.get("Content-Length","")
    if not re.fullmatch(r"[0-9]{1,5}",n) or not 1<=int(n)<=MAX_BODY:
        return error(400,"INVALID_REQUEST")
    auth=headers.get("Authorization","")
    if not 8<len(auth)<=MAX_TOKEN or not re.fullmatch(r"Bearer [A-Za-z0-9._~-]+",auth):
        return error(401,"UNAUTHORIZED")
    denied=admission.acquire()
    if denied:return error(429 if denied=="RATE_LIMITED" else 503,denied)
    try:
        body=read_body(int(n))
        if len(body)!=int(n):return error(400,"INVALID_REQUEST")
        parser(body)
        try:service=factory(e)
        except ValueError as exc:
            # Setup errors are fixed descriptions; they never include configured values.
            print("ILP setup rejected: "+str(exc),file=sys.stderr,flush=True)
            return error(503,"SERVER_CONFIG")
        return service.handle(auth,body)
    except ServiceError as exc:
        return error(exc.status,exc.code)
    except Exception:
        return error(503,"OUTCOME_UNKNOWN",True)
    finally:admission.release()