"""Admin-only hypothetical allocation; no database writes or real household inputs."""
import base64,json,re,os,time,uuid
from urllib.request import Request,build_opener,ProxyHandler,HTTPRedirectHandler
from urllib.error import HTTPError
from .deadline import supervised_solve
from .ilp import VERSION,validate
BASE="https://qsqcicxryimijulkcgkq.supabase.co"
HOST="scansafe-evacuation-system.vercel.app"

class Rejected(Exception):
    def __init__(self,status,code):self.status,self.code=status,code
class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None
def unique(pairs):
    out={}
    for k,v in pairs:
        if k in out:raise ValueError()
        out[k]=v
    return out
def public_key(key):
    if not isinstance(key,str):return False
    if re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+",key):return True
    try:
        p=key.split(".")
        if len(p)!=3:return False
        v=json.loads(base64.urlsafe_b64decode(p[1]+"="*(-len(p[1])%4)))
        return v.get("role")=="anon" and v.get("ref")=="qsqcicxryimijulkcgkq"
    except Exception:return False
def read_api(path,key,token,body=None):
    # Only the following fixed Auth/REST read calls are reachable.
    allowed={"/auth/v1/user","/rest/v1/rpc/get_my_profile","/rest/v1/rpc/get_scansafe_reservation_snapshot","/rest/v1/shelters?select=shelter_id,status&limit=101"}
    if path not in allowed:raise ValueError()
    req=Request(BASE+path,data=None if body is None else b"{}",headers={"apikey":key,"Authorization":"Bearer "+token,"Accept":"application/json","Content-Type":"application/json"},method="GET" if body is None else "POST")
    try:
        with build_opener(ProxyHandler({}),NoRedirect()).open(req,timeout=3) as res:
            raw=res.read(262145)
            if res.status!=200 or len(raw)>262144:raise ValueError()
            return json.loads(raw,object_pairs_hook=unique)
    except HTTPError as exc:
        raise Rejected(401 if exc.code==401 else 403 if exc.code==403 else 503,"AUTH_OR_READ_UNAVAILABLE") from None
def actor(api,key,token):
    u=api("/auth/v1/user",key,token)
    uid=u.get("id") if isinstance(u,dict) else None
    if not uid or str(uuid.UUID(uid))!=uid or u.get("is_anonymous") or u.get("deleted_at") or u.get("banned_until"):raise Rejected(401,"UNAUTHORIZED")
    p=api("/rest/v1/rpc/get_my_profile",key,token,{})
    if not isinstance(p,list) or len(p)!=1 or p[0].get("id")!=uid or p[0].get("role")!="admin":raise Rejected(403,"ADMIN_REQUIRED")
    return uid
def live_spaces(api,key,token,uid):
    r=api("/rest/v1/rpc/get_scansafe_reservation_snapshot",key,token,{})
    if not isinstance(r,dict) or r.get("viewer_id")!=uid or r.get("consistent") is not True or r.get("active_operation_count")!=1 or type(r.get("operation_id")) is not int or r.get("operation_id")<=0 or r.get("split_reserved")!=0:raise Rejected(409,"NO_RECONCILED_ACTIVE_OPERATION")
    rows=r.get("spaces")
    if not isinstance(rows,list) or len(rows)>100:raise Rejected(409,"CAPACITY_SNAPSHOT_UNAVAILABLE")
    shelters=api("/rest/v1/shelters?select=shelter_id,status&limit=101",key,token)
    if not isinstance(shelters,list) or len(shelters)>100:raise Rejected(409,"CAPACITY_SNAPSHOT_UNAVAILABLE")
    active={x["shelter_id"] for x in shelters if x["status"]=="active"}
    spaces=[];names={}
    for s in rows:
        if s.get("mismatch") is not False or s.get("current_occupancy")!=s.get("reserved_slots") or s.get("split_slots")!=0 or s.get("whole_slots")!=s.get("reserved_slots"):raise Rejected(409,"CAPACITY_SNAPSHOT_UNAVAILABLE")
        if type(s.get("space_id")) is not int or s["space_id"]<=0 or type(s.get("is_primary")) is not bool:raise ValueError()
        ident=str(s["space_id"])
        suitable=s.get("status")!="inactive" and s.get("shelter_id") in active and ((s["is_primary"] and s.get("space_type") in ("hallway","corridor","other")) or (not s["is_primary"] and s.get("space_type")=="overflow_room"))
        spaces.append(dict(id=ident,capacity=s["capacity"],reserved=s["reserved_slots"],accessible=s["accessible"],overflow=not s["is_primary"],active=suitable))
        names[ident]=str(s.get("space_code",ident))[:100]
    if sum(s["reserved"] for s in spaces)!=r.get("reserved_slots"):raise ValueError()
    return spaces,names
def evaluate(body,auth,env=None,api=read_api,solver=supervised_solve):
    e=os.environ if env is None else env
    if e.get("VERCEL_ENV")!="production" or e.get("VITE_SUPABASE_URL","").rstrip("/")!=BASE:return 404,{"code":"PREVIEW_DISABLED"}
    key=e.get("VITE_SUPABASE_ANON_KEY")
    if not public_key(key):return 503,{"code":"CONFIG_UNAVAILABLE"}
    if not isinstance(auth,str) or not 8<len(auth)<=8192 or not re.fullmatch(r"Bearer [A-Za-z0-9._~-]+",auth):return 401,{"code":"UNAUTHORIZED"}
    try:
        d=json.loads(body,object_pairs_hook=unique)
        if set(d)!={"mode","size","arrivals","accessible"} or d["mode"] not in ("fictional","live") or type(d["size"]) is not int or not 1<=d["size"]<=50 or type(d["arrivals"]) is not int or not 1<=d["arrivals"]<=d["size"] or type(d["accessible"]) is not bool:raise ValueError()
    except Exception:return 400,{"code":"INVALID_TEST_INPUT"}
    try:
        uid=actor(api,key,auth[7:])
        if d["mode"]=="live":spaces,names=live_spaces(api,key,auth[7:],uid)
        else:
            spaces=[dict(id="small",capacity=3,reserved=0,accessible=False,overflow=False,active=True),dict(id="whole",capacity=5,reserved=0,accessible=True,overflow=False,active=True)]
            names={"small":"Test space A","whole":"Test space B"}
        snapshot=dict(revision="readonly-preview",households=[dict(id="fictional",size=d["size"],arrivals=d["arrivals"],accessible=d["accessible"],eligible=True,reserved=0)],spaces=spaces)
        validate(snapshot)
        plan=solver(snapshot,5000)
        if plan.get("status")!="OPTIMAL" or plan.get("version")!=VERSION or plan.get("revision")!=snapshot["revision"]:raise Rejected(503,"OPTIMIZATION_UNAVAILABLE")
        h=snapshot["households"][0]
        eligible=[s for s in spaces if s["active"] and s["capacity"]-s["reserved"]>=h["size"] and (not h["accessible"] or s["accessible"])]
        expected=min(eligible,key=lambda s:(s["overflow"],not h["accessible"] and s["accessible"],s["id"])) if eligible else None
        dest=expected["id"] if expected else None
        if plan.get("placements")!=[{"household":"fictional","space":dest}]:raise Rejected(503,"PLAN_NOT_CONFIRMED")
        return 200,dict(code="TEST_COMPLETE",algorithm="ILP",version=VERSION,mode=d["mode"],hypothetical=True,writesEnabled=False,space=names[dest] if dest else None,slotsWouldReserve=d["size"] if dest else 0,arrivalsWouldRecord=d["arrivals"] if dest else 0,spacesEvaluated=len(spaces))
    except Rejected as exc:return exc.status,{"code":exc.code}
    except Exception:return 503,{"code":"PREVIEW_UNAVAILABLE"}