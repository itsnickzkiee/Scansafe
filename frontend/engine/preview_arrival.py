"""Protected, synthetic staging arrival route; never deployed on main."""
import os
import re
from .arrival_service import MAX_BODY, MAX_TOKEN, parse_request, ServiceError
from .cloud_adapter import REF, make_request_service
from .staging_guard import Admission, StagingConfig

BRANCH = "ilp-cloud-preview"
ALIAS = "scansafe-evacuation-system-git-ilp-cloud-preview-rominick.vercel.app"
PATHS = ("/api/ilp-arrival", "/v1/ilp/arrival")
ADMISSION = Admission(StagingConfig(REF, "https://"+ALIAS, max_inflight=2, requests_per_minute=12))

def allowed_hosts(env):
    if env.get("VERCEL_ENV") != "preview" or env.get("VERCEL_GIT_COMMIT_REF") != BRANCH:
        return set()
    host = env.get("VERCEL_URL", "")
    if not re.fullmatch(r"scansafe-evacuation-system-[a-z0-9]+-rominick\.vercel\.app", host):
        return set()
    return {ALIAS, host}

def handle(method, path, headers, read_body, env=None, factory=make_request_service, admission=ADMISSION, *, paths=PATHS, parser=parse_request):
    e = os.environ if env is None else env
    def error(status, code):
        return status, {"ok":False,"code":code,"rescanRequired":False}
    hosts = allowed_hosts(e)
    if not hosts:
        return error(404,"PREVIEW_ONLY")
    if path not in paths:
        return error(404,"NOT_FOUND")
    if method != "POST":
        return error(405,"METHOD_NOT_ALLOWED")
    host = headers.get("Host","")
    if host not in hosts or headers.get("Origin") not in (None, "", "https://"+host) or headers.get("Sec-Fetch-Site") == "cross-site":
        return error(403,"ORIGIN_DENIED")
    if headers.get("Transfer-Encoding") or headers.get("Content-Encoding"):
        return error(400,"INVALID_REQUEST")
    if headers.get("Content-Type","").split(";")[0].strip().lower() != "application/json":
        return error(415,"UNSUPPORTED_MEDIA_TYPE")
    raw = headers.get("Content-Length","")
    if not re.fullmatch(r"[0-9]{1,5}",raw) or not 1<=int(raw)<=MAX_BODY:
        return error(400,"INVALID_REQUEST")
    auth = headers.get("Authorization","")
    if not 8<len(auth)<=MAX_TOKEN or not re.fullmatch(r"Bearer [A-Za-z0-9._~-]+",auth):
        return error(401,"UNAUTHORIZED")
    denied = admission.acquire()
    if denied:
        return error(429 if denied=="RATE_LIMITED" else 503,denied)
    try:
        body=read_body(int(raw))
        if len(body)!=int(raw):
            return error(400,"INVALID_REQUEST")
        parser(body)
        # Each invocation gets independent Auth/session identity.
        return factory(e).handle(auth,body)
    except ServiceError as exc:
        return error(exc.status,exc.code)
    except (ValueError,OSError):
        return error(503,"STAGING_UNAVAILABLE")
    except Exception:
        return error(503,"OUTCOME_UNKNOWN")
    finally:
        admission.release()