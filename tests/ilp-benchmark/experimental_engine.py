"""ScanSafe Phase 14B: pure, read-only binary integer optimization engine."""
import json
import re
import sys
import time
from ortools.sat.python import cp_model

VERSION = "14C.1"
MAX_HOUSEHOLDS = 200
MAX_SPACES = 100
MAX_CAPACITY = 100000
MAX_INPUT_BYTES = 2_000_000

class InvalidSnapshot(ValueError):
    pass

def require(ok, message):
    if not ok:
        raise InvalidSnapshot(message)

def integer(value, lo, hi):
    return type(value) is int and lo <= value <= hi

def identifier(value):
    return isinstance(value, str) and re.fullmatch(r"[a-z0-9_-]{1,128}", value) is not None

def validate(snapshot):
    require(isinstance(snapshot, dict), "Snapshot must be an object")
    require(set(snapshot) == {"revision", "households", "spaces"}, "Invalid snapshot fields")
    require(identifier(snapshot["revision"]), "Invalid revision")
    households, spaces = snapshot["households"], snapshot["spaces"]
    require(isinstance(households, list) and len(households) <= MAX_HOUSEHOLDS, "Household limit")
    require(isinstance(spaces, list) and len(spaces) <= MAX_SPACES, "Space limit")
    hs, ss = set(), set()
    for s in spaces:
        require(isinstance(s, dict) and set(s) == {"id","capacity","reserved","accessible","overflow","active"}, "Invalid space fields")
        require(identifier(s["id"]) and s["id"] not in ss, "Invalid or duplicate space ID")
        ss.add(s["id"])
        require(integer(s["capacity"],0,MAX_CAPACITY) and integer(s["reserved"],0,s["capacity"]), "Invalid space capacity or reservation")
        require(all(type(s[k]) is bool for k in ("accessible","overflow","active")), "Invalid space flags")
    for h in households:
        fields = {"id","size","arrivals","accessible","eligible","reserved"}
        require(isinstance(h, dict) and fields <= set(h) <= fields | {"allowedSpaces"}, "Invalid household fields")
        require(identifier(h["id"]) and h["id"] not in hs, "Invalid or duplicate household ID")
        hs.add(h["id"])
        require(integer(h["size"],1,MAX_CAPACITY) and integer(h["arrivals"],1,h["size"]), "Invalid household demand or arrivals")
        require(type(h["accessible"]) is bool and h["eligible"] is True and type(h["reserved"]) is int and h["reserved"] == 0, "Household not eligible for a new reservation")
        if "allowedSpaces" in h:
            ids = h["allowedSpaces"]
            require(isinstance(ids,list) and all(identifier(k) and k in ss for k in ids) and len(set(ids)) == len(ids), "Invalid space eligibility list")
    return households, sorted(spaces,key=lambda s:s["id"])

def solve(snapshot, time_limit_ms=3000):
    """All stages share a wall-clock budget. Nonoptimal outcomes return no commit plan."""
    started = time.monotonic()
    def result(status, **extra):
        return {"version":VERSION,"revision":snapshot.get("revision") if isinstance(snapshot,dict) and identifier(snapshot.get("revision")) else None,
                "status":status,"autoCommitEligible":status=="OPTIMAL","solveMs":round((time.monotonic()-started)*1000,3),**extra}
    try:
        require(integer(time_limit_ms,1,30000), "Invalid solve time limit")
        h,s = validate(snapshot)
    except InvalidSnapshot as exc:
        return result("INVALID_INPUT",reason=str(exc))
    deadline = started + time_limit_ms/1000
    model = cp_model.CpModel()
    rows = [[] for _ in h]
    columns = [[] for _ in s]
    u = [model.new_bool_var(f"u{i}") for i in range(len(h))]
    for i,a in enumerate(h):
        if time.monotonic() >= deadline:
            return result("UNKNOWN",completedStages=0,reason="Time budget exhausted during model construction")
        allowed = set(a["allowedSpaces"]) if "allowedSpaces" in a else None
        for j,b in enumerate(s):
            if b["active"] and b["capacity"]-b["reserved"] >= a["size"] and (not a["accessible"] or b["accessible"]) and (allowed is None or b["id"] in allowed):
                v = model.new_bool_var(f"x{i}_{j}")
                rows[i].append((j,v))
                columns[j].append((i,v))
        model.add(sum(v for j,v in rows[i])+u[i]==1)
    for j,b in enumerate(s):
        if time.monotonic() >= deadline:
            return result("UNKNOWN",completedStages=0,reason="Time budget exhausted during model construction")
        model.add(sum(h[i]["size"]*v for i,v in columns[j])<=b["capacity"]-b["reserved"])
    objectives = [
        sum(int(a["accessible"])*(1-u[i]) for i,a in enumerate(h)),
        sum(a["arrivals"]*(1-u[i]) for i,a in enumerate(h)),
        sum(1-v for v in u),
        -sum(h[i]["size"]*int(s[j]["overflow"])*v for i,row in enumerate(rows) for j,v in row),
        -sum(h[i]["size"]*int(not h[i]["accessible"] and s[j]["accessible"])*v for i,row in enumerate(rows) for j,v in row),
    ]
    upper = [sum(int(a["accessible"]) for a in h),sum(a["arrivals"] for a in h),len(h),0,0]
    # Exact lexicographic queue tie-breaking: pack up to three bounded digits per
    # objective. Each digit is a rank 0..len(s), so base len(s)+1 dominates all
    # later digits. Three digits keeps coefficients small even at MAX_SPACES.
    base=len(s)+1
    ties=[-(sum(j*v for j,v in row)+len(s)*u[i]) for i,row in enumerate(rows)]
    chunks=[ties[i:i+3] for i in range(0,len(ties),3)]
    packed=[sum(expr*base**(len(chunk)-1-k) for k,expr in enumerate(chunk)) for chunk in chunks]
    stages=objectives+packed
    bounds=upper+[0]*len(packed)
    solver=cp_model.CpSolver()
    solver.parameters.num_search_workers=1
    solver.parameters.random_seed=0
    values=[]
    solved=False
    calls=0
    variables=u+[v for row in rows for j,v in row]
    for stage,expr in enumerate(stages):
        remaining=deadline-time.monotonic()
        if remaining<=0:
            return result("UNKNOWN",completedStages=stage,solverCalls=calls,reason="Time budget exhausted")
        if type(expr) is int:
            values.append(expr)
            continue
        # An incumbent that attains a valid universal upper bound is already
        # optimal for this stage. Fix it without restarting the solver.
        if solved and solver.value(expr)==bounds[stage]:
            value=bounds[stage]
        else:
            if solved:
                model.clear_hints()
                for v in variables:
                    model.add_hint(v,solver.value(v))
            remaining=deadline-time.monotonic()
            if remaining<=0:
                return result("UNKNOWN",completedStages=stage,solverCalls=calls,reason="Time budget exhausted")
            model.maximize(expr)
            solver.parameters.max_time_in_seconds=remaining
            calls+=1
            status=solver.solve(model)
            if status!=cp_model.OPTIMAL:
                return result(solver.status_name(status),completedStages=stage,solverCalls=calls,reason="Full lexicographic optimum not proven")
            solved=True
            value=solver.value(expr)
        values.append(value)
        model.add(expr==value)
    if not solved:
        remaining=deadline-time.monotonic()
        if remaining<=0:
            return result("UNKNOWN",reason="Time budget exhausted")
        solver.parameters.max_time_in_seconds=remaining
        calls+=1
        status=solver.solve(model)
        if status!=cp_model.OPTIMAL:
            return result(solver.status_name(status),solverCalls=calls,reason="No proven optimum")
    placements=[]
    for i,a in enumerate(h):
        chosen=next((s[j]["id"] for j,v in rows[i] if solver.value(v)),None)
        placements.append({"household":a["id"],"space":chosen})
    # Independent postcondition check: all constraints and reported metrics.
    by_id={b["id"]:b for b in s}
    used={b["id"]:b["reserved"] for b in s}
    score=[0]*5
    unassigned=[]
    for a,p in zip(h,placements):
        if p["space"] is None:
            unassigned.append(a["id"])
            continue
        b=by_id[p["space"]]
        if not b["active"] or (a["accessible"] and not b["accessible"]) or ("allowedSpaces" in a and b["id"] not in a["allowedSpaces"]):
            return result("MODEL_INVALID",reason="Independent eligibility validation failed")
        used[b["id"]]+=a["size"]
        if used[b["id"]]>b["capacity"]:
            return result("MODEL_INVALID",reason="Independent capacity validation failed")
        score[0]+=int(a["accessible"])
        score[1]+=a["arrivals"]
        score[2]+=1
        score[3]-=a["size"]*int(b["overflow"])
        score[4]-=a["size"]*int(not a["accessible"] and b["accessible"])
    if score!=values[:5]:
        return result("MODEL_INVALID",reason="Objective validation failed")
    if time.monotonic()>deadline:
        return result("UNKNOWN",reason="Time budget exhausted before final validation")
    return result("OPTIMAL",score=score,placements=placements,unassigned=unassigned,
                  reservedAfter=used,completedStages=len(stages),solverCalls=calls)

def main():
    try:
        raw=sys.stdin.buffer.read(MAX_INPUT_BYTES+1)
        if len(raw)>MAX_INPUT_BYTES:
            raise InvalidSnapshot("Input too large")
        envelope=json.loads(raw)
        if not isinstance(envelope,dict) or not {"snapshot"} <= set(envelope) <= {"snapshot","timeLimitMs"}:
            raise InvalidSnapshot("Invalid request envelope")
        output=solve(envelope["snapshot"],envelope.get("timeLimitMs",3000))
    except (InvalidSnapshot,ValueError,UnicodeError) as exc:
        output={"version":VERSION,"status":"INVALID_INPUT","autoCommitEligible":False,"reason":str(exc)}
    print(json.dumps(output,separators=(",",":")))
    return 0 if output["status"]=="OPTIMAL" else 2

if __name__=="__main__":
    sys.exit(main())