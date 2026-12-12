"""Reservation-only service. Explicit review, zero attendance, no fallback."""
import json
import re
import time
from .arrival_service import MAX_BODY, MAX_TOKEN, ServiceError, BackendRejected, canonical_uuid, unique_object
from .ilp import VERSION, validate
from .deadline import supervised_solve

def positive_id(x):
    return type(x) is int and 0<x<=9007199254740991

def parse_reservation(body):
    try:
        if not isinstance(body,bytes) or not 0<len(body)<=MAX_BODY:raise ValueError()
        d=json.loads(body,object_pairs_hook=unique_object)
        if not isinstance(d,dict) or set(d)!={"groupId","operationId","spaceId","groupSize"}:raise ValueError()
        if not all(positive_id(d[k]) for k in d) or d["groupSize"]>100000:raise ValueError()
        return d["groupId"],d["operationId"],d["spaceId"],d["groupSize"]
    except (ValueError,TypeError,RecursionError):
        raise ServiceError("INVALID_REQUEST",400) from None

class ReservationService:
    def __init__(self,identity,backend,solver=supervised_solve,budget_seconds=10):
        self.identity,self.backend,self.solver=identity,backend,solver
        self.budget=budget_seconds
    def handle(self,authorization,body):
        deadline=time.monotonic()+self.budget
        committing=False
        def remaining():
            t=deadline-time.monotonic()
            if t<=0:raise ServiceError("OUTCOME_UNKNOWN" if committing else "DEADLINE",503)
            return t
        def error(code,status):
            return status,{"ok":False,"code":code,"refreshRequired":True}
        try:
            if not isinstance(authorization,str) or not 8<len(authorization)<=MAX_TOKEN or not re.fullmatch(r"Bearer [A-Za-z0-9._~-]+",authorization):raise ServiceError("UNAUTHORIZED",401)
            group,op,reviewed,size=parse_reservation(body)
            actor=canonical_uuid(self.identity.verify(authorization[7:],remaining()))
            snap=self.backend.reservation_snapshot(actor,group,op,reviewed,remaining())
            hs,spaces=validate(snap,reservation_only=True)
            if len(hs)!=1 or hs[0]["id"]!=str(group) or hs[0]["size"]!=size:raise ServiceError("STALE_REVIEW",409)
            h=hs[0]
            feasible=[s for s in spaces if s["active"] and s["capacity"]-s["reserved"]>=size and (not h["accessible"] or s["accessible"]) and ("allowedSpaces" not in h or s["id"] in h["allowedSpaces"])]
            expected=min(feasible,key=lambda s:(s["overflow"],not h["accessible"] and s["accessible"],s["id"]))["id"] if feasible else None
            if expected!=str(reviewed):raise ServiceError("STALE_REVIEW",409)
            plan=self.solver(snap,min(3000,int(remaining()*1000)),reservation_only=True)
            remaining()
            if not isinstance(plan,dict) or plan.get("status")!="OPTIMAL" or plan.get("autoCommitEligible") is not True:raise ServiceError("OPTIMIZATION_UNAVAILABLE",503)
            if plan.get("version")!=VERSION or plan.get("revision")!=snap["revision"] or plan.get("placements")!=[{"household":str(group),"space":expected}]:raise ServiceError("INVALID_PLAN",503)
            if canonical_uuid(self.identity.verify(authorization[7:],remaining()))!=actor:raise ServiceError("UNAUTHORIZED",401)
            timeout=remaining()
            committing=True
            d=self.backend.reservation_commit(actor,group,op,reviewed,snap["revision"],reviewed,VERSION,timeout)
            remaining()
            if not isinstance(d,dict) or d.get("algorithm")!="ILP" or d.get("purpose")!="reservation_only" or d.get("assigned") is not True or d.get("group_id")!=group or d.get("operation_id")!=op or d.get("space_id")!=reviewed or d.get("reserved_capacity")!=size or type(d.get("recorded_count")) is not int or d["recorded_count"]!=0 or not positive_id(d.get("assignment_id")):raise ServiceError("OUTCOME_UNKNOWN",503)
            return 200,{"ok":True,"code":"RESERVATION_CONFIRMED","algorithm":"ILP","group_id":group,"operation_id":op,"space_id":reviewed,"assignment_id":d["assignment_id"],"reserved_capacity":size,"recorded_count":0,"assigned":True,"purpose":"reservation_only"}
        except BackendRejected as exc:
            if exc.sqlstate=="42501":return error("FORBIDDEN",403)
            if exc.sqlstate=="40001":return error("STALE_REVIEW",409)
            if exc.sqlstate in ("22023","23514","P5503"):return error("REVIEW_REQUIRED",409)
            return error("OUTCOME_UNKNOWN" if committing else "BACKEND_UNAVAILABLE",503)
        except ServiceError as exc:return error(exc.code,exc.status)
        except Exception:return error("OUTCOME_UNKNOWN" if committing else "BACKEND_UNAVAILABLE",503)