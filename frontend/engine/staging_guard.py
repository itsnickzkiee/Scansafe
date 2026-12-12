"""Opt-in staging-only WSGI boundary. No listener, credentials or production adapter."""
import json
import re
import threading
import time
from dataclasses import dataclass
from urllib.parse import urlsplit
from .arrival_service import MAX_BODY, make_wsgi, SupabaseIdentity

# Public project identifier, not a credential. This candidate cannot target it.
LIVE_SCANSAFE_REF = "qsqcicxryimijulkcgkq"

def project_ref(value):
    if not isinstance(value,str) or not re.fullmatch(r"[a-z0-9]{20}",value):
        raise ValueError("Expected a Supabase project reference")
    return value

def https_origin(value):
    if not isinstance(value,str): raise ValueError("Expected HTTPS origin")
    p=urlsplit(value)
    if p.scheme!="https" or not p.hostname or p.username or p.password or p.path or p.query or p.fragment or p.netloc!=p.hostname:
        raise ValueError("Expected an exact HTTPS origin, without path or port")
    return value

@dataclass(frozen=True)
class StagingConfig:
    project: str
    frontend_origin: str
    max_inflight: int = 2
    requests_per_minute: int = 30
    def __post_init__(self):
        if project_ref(self.project)==LIVE_SCANSAFE_REF:
            raise ValueError("Live ScanSafe project forbidden by staging guard")
        https_origin(self.frontend_origin)
        if type(self.max_inflight) is not int or not 1<=self.max_inflight<=8:
            raise ValueError("Invalid concurrency limit")
        if type(self.requests_per_minute) is not int or not 1<=self.requests_per_minute<=120:
            raise ValueError("Invalid staging rate limit")
    @property
    def project_url(self):
        return "https://"+self.project+".supabase.co"
    def identity(self,publishable_key):
        return SupabaseIdentity(self.project_url,publishable_key)

class Admission:
    """Process-local bounded admission. No per-user keys or resident data retained."""
    def __init__(self,config,clock=time.monotonic):
        self.slots=threading.BoundedSemaphore(config.max_inflight)
        self.lock=threading.Lock()
        self.clock=clock
        self.capacity=config.requests_per_minute
        self.tokens=float(self.capacity)
        self.last=clock()
    def acquire(self):
        if not self.slots.acquire(blocking=False): return "BUSY"
        with self.lock:
            now=self.clock()
            self.tokens=min(self.capacity,self.tokens+max(0,now-self.last)*self.capacity/60)
            self.last=now
            if self.tokens<1:
                self.slots.release()
                return "RATE_LIMITED"
            self.tokens-=1
        return None
    def release(self):
        self.slots.release()

def make_staging_wsgi(service,config,clock=time.monotonic):
    """For same-origin reverse proxy only; no CORS or public hosting implied.
    A real host must enforce TLS, header/body read deadlines and global limits.
    """
    if not isinstance(config,StagingConfig): raise ValueError("Explicit staging configuration required")
    # Production adapter must attest its independently configured project identity.
    # This contract is an extra misconfiguration check, not authentication.
    if getattr(service.backend,"project_ref",None)!=config.project:
        raise ValueError("Backend staging project mismatch")
    if getattr(service.identity,"url",None)!=config.project_url+"/auth/v1/user":
        raise ValueError("Auth staging project mismatch")
    inner=make_wsgi(service)
    admission=Admission(config,clock)
    def reply(start,status,code):
        payload=json.dumps({"ok":False,"code":code,"rescanRequired":False},separators=(",",":")).encode()
        headers=[("Content-Type","application/json"),("Cache-Control","no-store"),("X-Content-Type-Options","nosniff"),("Content-Length",str(len(payload)))]
        if code=="BUSY": headers.append(("Retry-After","1"))
        if code=="RATE_LIMITED": headers.append(("Retry-After",str(max(1,(60+config.requests_per_minute-1)//config.requests_per_minute))))
        start(status,headers)
        return [payload]
    def app(environ,start_response):
        if environ.get("PATH_INFO")!="/v1/ilp/arrival" or environ.get("REQUEST_METHOD")!="POST":
            return inner(environ,start_response)
        # Trust scheme only when set by a correctly configured trusted proxy.
        if environ.get("wsgi.url_scheme")!="https":
            return reply(start_response,"403 Forbidden","TLS_REQUIRED")
        if environ.get("HTTP_ORIGIN") not in (None,"",config.frontend_origin):
            return reply(start_response,"403 Forbidden","ORIGIN_DENIED")
        if environ.get("HTTP_SEC_FETCH_SITE")=="cross-site":
            return reply(start_response,"403 Forbidden","ORIGIN_DENIED")
        if environ.get("HTTP_TRANSFER_ENCODING"):
            return reply(start_response,"400 Bad Request","INVALID_REQUEST")
        raw=environ.get("CONTENT_LENGTH","")
        if not isinstance(raw,str) or not re.fullmatch(r"[0-9]{1,5}",raw) or not 1<=int(raw)<=MAX_BODY:
            return reply(start_response,"400 Bad Request","INVALID_REQUEST")
        reason=admission.acquire()
        if reason:
            return reply(start_response,"503 Service Unavailable" if reason=="BUSY" else "429 Too Many Requests",reason)
        try:
            # Inner application returns a fully materialized response, not a stream.
            return inner(environ,start_response)
        finally:
            admission.release()
    return app