"""Phase 14D.3 service boundary. No production database adapter or listener.

Only a trusted server constructs ArrivalService. The browser supplies a bearer
token and the reviewed arrival selection, never actor/space/snapshot/solver data.
"""
import json
import re
import time
import uuid
from urllib.parse import urlsplit
from urllib.request import Request, build_opener, HTTPRedirectHandler, ProxyHandler
from urllib.error import HTTPError, URLError
from .deadline import supervised_solve
from .ilp import VERSION, validate, InvalidSnapshot

MAX_BODY=16384
MAX_TOKEN=8192

class ServiceError(Exception):
    def __init__(self,code,status):
        super().__init__(code)
        self.code,self.status=code,status

class BackendRejected(Exception):
    """Adapter maps definitive database transaction rejections to SQLSTATE only."""
    def __init__(self,sqlstate):
        self.sqlstate=sqlstate

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):
        return None

def canonical_uuid(value):
    if not isinstance(value,str): raise ValueError("Expected UUID")
    parsed=str(uuid.UUID(value))
    if parsed!=value.lower(): raise ValueError("Expected canonical UUID")
    return parsed

def unique_object(pairs):
    obj={}
    for key,value in pairs:
        if key in obj: raise ValueError("Duplicate JSON field")
        obj[key]=value
    return obj

class SupabaseIdentity:
    """Fresh Auth-server user verification; not local JWT decoding."""
    def __init__(self,project_url,publishable_key):
        u=urlsplit(project_url)
        if u.scheme!="https" or not re.fullmatch(r"[a-z0-9-]+\.supabase\.co",u.hostname or "") or u.netloc!=u.hostname or u.path not in ("","/") or u.query or u.fragment:
            raise ValueError("Expected canonical HTTPS Supabase project URL")
        if not isinstance(publishable_key,str) or not publishable_key.startswith("sb_publishable_"):
            raise ValueError("Use a publishable key, not a secret or service-role key")
        self.url=project_url.rstrip("/")+"/auth/v1/user"
        self.key=publishable_key
        self.opener=build_opener(ProxyHandler({}),NoRedirect())
    def verify(self,token,timeout):
        req=Request(self.url,headers={"apikey":self.key,"Authorization":"Bearer "+token,"Accept":"application/json"},method="GET")
        try:
            with self.opener.open(req,timeout=timeout) as res:
                if res.status!=200: raise ServiceError("AUTH_UNAVAILABLE",503)
                raw=res.read(65537)
                if len(raw)>65536: raise ServiceError("AUTH_UNAVAILABLE",503)
                data=json.loads(raw)
        except HTTPError as exc:
            raise ServiceError("UNAUTHORIZED",401) if exc.code in (401,403) else ServiceError("AUTH_UNAVAILABLE",503) from None
        except (URLError,OSError,ValueError):
            raise ServiceError("AUTH_UNAVAILABLE",503) from None
        if not isinstance(data,dict) or data.get("is_anonymous") is True or data.get("deleted_at") or data.get("banned_until"):
            raise ServiceError("UNAUTHORIZED",401)
        try: return canonical_uuid(data.get("id"))
        except (ValueError,AttributeError): raise ServiceError("UNAUTHORIZED",401) from None

def parse_request(body):
    if not isinstance(body,bytes) or not 0<len(body)<=MAX_BODY:
        raise ServiceError("INVALID_REQUEST",400)
    try:
        d=json.loads(body,object_pairs_hook=unique_object)
        if not isinstance(d,dict) or set(d)!={"barcode","reviewToken","personIds"}: raise ValueError()
        b,r,ids=d["barcode"],d["reviewToken"],d["personIds"]
        if not isinstance(b,str) or not 1<=len(b.strip())<=200 or any(ord(c)<32 for c in b): raise ValueError()
        if not isinstance(r,str) or not re.fullmatch(r"[a-f0-9]{32}",r): raise ValueError()
        if not isinstance(ids,list) or not 1<=len(ids)<=50: raise ValueError()
        people=tuple(canonical_uuid(i) for i in ids)
        if len(set(people))!=len(people): raise ValueError()
        return b.strip(),r,people
    except (ValueError,TypeError,AttributeError,RecursionError):
        raise ServiceError("INVALID_REQUEST",400) from None

class ArrivalService:
    """Backend must expose snapshot(actor,...,timeout) and commit(actor,...,timeout).
    Adapter must enforce staff role in DB, bounded I/O, parameterized queries,
    transaction-local identity, and return only after commit is confirmed.
    """
    def __init__(self,identity,backend,solver=supervised_solve,budget_seconds=10):
        if not 1<=budget_seconds<=30: raise ValueError("Invalid request budget")
        self.identity,self.backend,self.solver=identity,backend,solver
        self.budget=budget_seconds
    def handle(self,authorization,body):
        deadline=time.monotonic()+self.budget
        committing=False
        def remaining():
            t=deadline-time.monotonic()
            if t<=0: raise ServiceError("OUTCOME_UNKNOWN" if committing else "DEADLINE",503)
            return t
        def error(code,status):
            return status,{"ok":False,"code":code,"rescanRequired":code in ("STALE_REVIEW","OUTCOME_UNKNOWN")}
        try:
            if not isinstance(authorization,str) or not 8<len(authorization)<=MAX_TOKEN or not re.fullmatch(r"Bearer [A-Za-z0-9._~-]+",authorization):
                raise ServiceError("UNAUTHORIZED",401)
            barcode,review,people=parse_request(body)
            actor=canonical_uuid(self.identity.verify(authorization[7:],remaining()))
            snapshot=self.backend.snapshot(actor,barcode,review,people,remaining())
            hs,spaces=validate(snapshot)
            if len(hs)!=1 or hs[0]["arrivals"]!=len(people): raise ServiceError("INVALID_SNAPSHOT",503)
            plan=self.solver(snapshot,min(3000,int(remaining()*1000)))
            remaining()
            if not isinstance(plan,dict) or plan.get("status")!="OPTIMAL" or plan.get("autoCommitEligible") is not True:
                raise ServiceError("OPTIMIZATION_UNAVAILABLE",503)
            if plan.get("version")!=VERSION or plan.get("revision")!=snapshot["revision"]:
                raise ServiceError("INVALID_PLAN",503)
            placements=plan.get("placements")
            if not isinstance(placements,list) or len(placements)!=1 or not isinstance(placements[0],dict) or placements[0].get("household")!=hs[0]["id"] or "space" not in placements[0]:
                raise ServiceError("INVALID_PLAN",503)
            dest=placements[0]["space"]
            # Independent single-household check before sending even a no-space result.
            h=hs[0]
            eligible=[s for s in spaces if s["active"] and s["capacity"]-s["reserved"]>=h["size"] and (not h["accessible"] or s["accessible"]) and ("allowedSpaces" not in h or s["id"] in h["allowedSpaces"])]
            expected=min(eligible,key=lambda s:(s["overflow"],not h["accessible"] and s["accessible"],s["id"]))["id"] if eligible else None
            if dest!=expected: raise ServiceError("INVALID_PLAN",503)
            # Refresh identity before the write. Database separately checks staff authorization.
            if canonical_uuid(self.identity.verify(authorization[7:],remaining()))!=actor:
                raise ServiceError("UNAUTHORIZED",401)
            timeout=remaining()
            committing=True
            result=self.backend.commit(actor,barcode,review,people,snapshot["revision"],dest,VERSION,timeout)
            remaining()
            if not isinstance(result,dict) or result.get("algorithm")!="ILP":
                raise ServiceError("OUTCOME_UNKNOWN",503)
            if dest is None:
                if result.get("assigned") is not False or result.get("confirmed") is not False: raise ServiceError("OUTCOME_UNKNOWN",503)
                return 409,{"ok":False,"code":"NO_WHOLE_SPACE","rescanRequired":False}
            if result.get("assigned") is not True or result.get("confirmed") is not True or str(result.get("group_id"))!=h["id"] or str(result.get("space_id"))!=dest or result.get("recorded_count")!=len(people) or result.get("reserved_capacity")!=h["size"]:
                raise ServiceError("OUTCOME_UNKNOWN",503)
            return 200,{"ok":True,"code":"ARRIVAL_CONFIRMED","algorithm":"ILP","groupId":h["id"],"spaceId":dest,"reservedSlots":h["size"],"recordedCount":len(people),"rescanRequired":True}
        except BackendRejected as exc:
            if exc.sqlstate=="42501": return error("FORBIDDEN",403)
            if exc.sqlstate=="40001": return error("STALE_REVIEW",409)
            if exc.sqlstate in ("22023","23514","P5503"): return error("REVIEW_REQUIRED",409)
            return error("OUTCOME_UNKNOWN" if committing else "BACKEND_UNAVAILABLE",503)
        except ServiceError as exc:
            return error(exc.code,exc.status)
        except Exception:
            # Never disclose raw exceptions, credentials, roster details or retry a write.
            return error("OUTCOME_UNKNOWN" if committing else "BACKEND_UNAVAILABLE",503)

def make_wsgi(service):
    """Mount behind a hardened server after deployment review; not a public listener."""
    def app(environ,start_response):
        if environ.get("PATH_INFO")!="/v1/ilp/arrival":
            status,out=404,{"ok":False,"code":"NOT_FOUND"}
        elif environ.get("REQUEST_METHOD")!="POST":
            status,out=405,{"ok":False,"code":"METHOD_NOT_ALLOWED"}
        elif environ.get("CONTENT_TYPE","").split(";")[0].lower()!="application/json":
            status,out=415,{"ok":False,"code":"UNSUPPORTED_MEDIA_TYPE"}
        else:
            try:
                n=int(environ.get("CONTENT_LENGTH",""))
                if not 1<=n<=MAX_BODY: raise ValueError()
                body=environ["wsgi.input"].read(n)
                if len(body)!=n: raise ValueError()
                status,out=service.handle(environ.get("HTTP_AUTHORIZATION"),body)
            except (ValueError,KeyError,OSError):
                status,out=400,{"ok":False,"code":"INVALID_REQUEST"}
        payload=json.dumps(out,separators=(",",":")).encode()
        reasons={200:"OK",400:"Bad Request",401:"Unauthorized",403:"Forbidden",404:"Not Found",405:"Method Not Allowed",409:"Conflict",415:"Unsupported Media Type",503:"Service Unavailable"}
        start_response(f"{status} {reasons[status]}",[("Content-Type","application/json"),("Cache-Control","no-store"),("X-Content-Type-Options","nosniff"),("Content-Length",str(len(payload)))])
        return [payload]
    return app