"""Phase 14C pilot: same synthetic inputs, batch ILP vs sequential ILP.
No database connection. No production algorithm changes.
"""
import json
import random
import statistics
import sys
import time
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"optimizer"))
from ilp import solve, VERSION

def h(i,n,a=None,accessible=False):
    return dict(id=f"h{i:03}",size=n,arrivals=n if a is None else a,accessible=accessible,eligible=True,reserved=0)

def s(i,c,r=0,accessible=False,overflow=False):
    return dict(id=f"s{i:03}",capacity=c,reserved=r,accessible=accessible,overflow=overflow,active=True)

def dataset(scenario,seed):
    rng=random.Random(seed)
    count=8 if scenario!="layout-scale" else 12
    if scenario=="packing":
        hs=[h(i,n) for i,n in enumerate([4,4,6,6])]
        ss=[s(0,10),s(1,10)]
    elif scenario=="layout-scale":
        ss=[s(i,rng.randint(12,30),rng.randint(0,8),i%4==0,i>=7) for i in range(22)]
        hs=[]
        for i in range(count):
            n=rng.randint(2,8)
            hs.append(h(i,n,rng.randint(1,n),rng.random()<.25))
    else:
        ss=[s(i,rng.randint(8,14),rng.randint(1,5) if scenario=="scarce" else rng.randint(0,2),i==0,i>=2) for i in range(4)]
        hs=[]
        for i in range(count):
            n=rng.randint(2,7)
            hs.append(h(i,n,rng.randint(1,n),rng.random()<(.45 if scenario=="scarce" else .2)))
    return dict(revision=f"{scenario}-{seed}",households=hs,spaces=ss)

def metrics(snapshot,placements):
    households={h["id"]:h for h in snapshot["households"]}
    spaces={s["id"]:s for s in snapshot["spaces"]}
    assert len(placements)==len(households)
    assert {p["household"] for p in placements}==set(households)
    used={k:s["reserved"] for k,s in spaces.items()}
    score=[0]*5
    reserved=0
    for p in placements:
        if p["space"] is None: continue
        h=households[p["household"]]
        s=spaces[p["space"]]
        assert s["active"] and (not h["accessible"] or s["accessible"])
        assert "allowedSpaces" not in h or s["id"] in h["allowedSpaces"]
        used[s["id"]]+=h["size"]
        assert used[s["id"]]<=s["capacity"]
        score[0]+=int(h["accessible"])
        score[1]+=h["arrivals"]
        score[2]+=1
        score[3]-=h["size"]*int(s["overflow"])
        score[4]-=h["size"]*int(not h["accessible"] and s["accessible"])
        reserved+=h["size"]
    free=sum(s["capacity"]-s["reserved"] for s in spaces.values() if s["active"])
    return dict(score=score,servedArrivals=score[1],servedHouseholds=score[2],accessibleHouseholds=score[0],newReservedSlots=reserved,freeCapacityBefore=free,utilizationOfFreeCapacity=round(reserved/free*100,3) if free else None,overflowSlots=-score[3],eligibleCapacityViolations=0)

def batch(snapshot):
    d=solve(snapshot,3000)
    out=dict(status=d["status"],solveMs=d["solveMs"])
    if d["status"]=="OPTIMAL":
        out["metrics"]=metrics(snapshot,d["placements"])
        assert out["metrics"]["score"]==d["score"]
        out["placements"]=d["placements"]
    return out

def online(snapshot):
    spaces=[dict(s) for s in snapshot["spaces"]]
    placements=[]
    statuses=[]
    elapsed=0
    for h in snapshot["households"]:
        d=solve(dict(revision=snapshot["revision"],households=[h],spaces=spaces),3000)
        statuses.append(d["status"])
        elapsed+=d["solveMs"]
        if d["status"]!="OPTIMAL":
            return dict(status="INCOMPLETE",solveMs=round(elapsed,3),statuses=statuses)
        p=d["placements"][0]
        placements.append(p)
        if p["space"] is not None:
            next(s for s in spaces if s["id"]==p["space"])["reserved"]+=h["size"]
    return dict(status="OPTIMAL_PER_REQUEST",solveMs=round(elapsed,3),statuses=statuses,metrics=metrics(snapshot,placements),placements=placements)

def main():
    trials=[]
    scenarios=[("packing",1402),*[(n,k) for n in ("normal","scarce","layout-scale") for k in range(1402,1406)]]
    for scenario,seed in scenarios:
        snap=dataset(scenario,seed)
        a=batch(snap)
        b=online(snap)
        if "metrics" in a and "metrics" in b:
            assert a["metrics"]["score"]>=b["metrics"]["score"]
        trials.append(dict(scenario=scenario,seed=seed,snapshot=snap,batch=a,online=b))
        print(scenario,seed,a["status"],b["status"],flush=True)
    paired=[t for t in trials if "metrics" in t["batch"] and "metrics" in t["online"]]
    summary=dict(trials=len(trials),paired=len(paired),batchOptimal=sum(t["batch"]["status"]=="OPTIMAL" for t in trials),onlineComplete=sum(t["online"]["status"]=="OPTIMAL_PER_REQUEST" for t in trials))
    for mode in ("batch","online"):
        summary[mode]=dict(arrivals=sum(t[mode]["metrics"]["servedArrivals"] for t in paired),households=sum(t[mode]["metrics"]["servedHouseholds"] for t in paired),accessibleHouseholds=sum(t[mode]["metrics"]["accessibleHouseholds"] for t in paired),reservedSlots=sum(t[mode]["metrics"]["newReservedSlots"] for t in paired),overflowSlots=sum(t[mode]["metrics"]["overflowSlots"] for t in paired),medianScenarioSolveMs=round(statistics.median(t[mode]["solveMs"] for t in paired),3) if paired else None)
    summary["pairedArrivalDemand"]=sum(sum(h["arrivals"] for h in t["snapshot"]["households"]) for t in paired)
    summary["pairedHouseholdDemand"]=sum(len(t["snapshot"]["households"]) for t in paired)
    summary["pairedFreeSlots"]=sum(sum(s["capacity"]-s["reserved"] for s in t["snapshot"]["spaces"]) for t in paired)
    result=dict(engineVersion=VERSION,scope="synthetic pilot, not field or production latency",budgetMsPerSolve=3000,summary=summary,trials=trials)
    (Path(__file__).parent/"results.json").write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(summary,indent=2),flush=True)

if __name__=="__main__":
    main()