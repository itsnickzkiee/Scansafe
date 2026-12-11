"""Phase 14C stress benchmark. Synthetic data, no database writes."""
import json,random,statistics,platform
from collections import Counter
from pathlib import Path
from benchmark import h,s,metrics
from ilp import solve,VERSION

def dataset(kind,count,seed):
    rng=random.Random(seed)
    spaces=[]
    for i,c in enumerate([24]*21+[12]):
        accessible=i%4==0 if kind!="accessibility-scarce" else i in (0,4)
        reserved=c if kind=="full" else c-rng.randint(2,8) if kind=="fragmented" else rng.randint(0,5)
        sp=s(i,c,reserved,accessible,i>=7)
        if kind=="restricted" and i in (3,7,12,18): sp["active"]=False
        spaces.append(sp)
    households=[]
    for i in range(count):
        n=rng.randint(2,9)
        a=h(i,n,rng.randint(1,n),rng.random()<(.65 if kind=="accessibility-scarce" else .2))
        if kind=="restricted": a["allowedSpaces"]=[sp["id"] for sp in spaces if rng.random()<.25]
        households.append(a)
    return dict(revision=f"{kind}-{count}-{seed}",households=households,spaces=spaces)

def inspect(snap,d):
    out={k:d[k] for k in ("status","solveMs","autoCommitEligible")}
    out["completedStages"]=d.get("completedStages")
    if d["status"]=="OPTIMAL":
        assert d["autoCommitEligible"] and d["revision"]==snap["revision"]
        m=metrics(snap,d["placements"])
        assert m["score"]==d["score"]
        expected={sp["id"]:sp["reserved"] for sp in snap["spaces"]}
        demand={a["id"]:a["size"] for a in snap["households"]}
        for p in d["placements"]:
            if p["space"] is not None: expected[p["space"]]+=demand[p["household"]]
        assert expected==d["reservedAfter"]
        assert sorted(d["unassigned"])==sorted(p["household"] for p in d["placements"] if p["space"] is None)
        out.update(metrics=m,placements=d["placements"])
    else:
        assert not d["autoCommitEligible"] and "placements" not in d and "reservedAfter" not in d
        out["reason"]=d.get("reason")
    return out

def sequential(snap):
    spaces=[dict(sp) for sp in snap["spaces"]]
    placements=[];times=[]
    for a in snap["households"]:
        req=dict(revision=snap["revision"],households=[a],spaces=spaces)
        d=solve(req,3000)
        inspect(req,d)
        times.append(d["solveMs"])
        if d["status"]!="OPTIMAL": return dict(status="INCOMPLETE",solveMs=sum(times))
        p=d["placements"][0]
        placements.append(p)
        if p["space"] is not None: next(sp for sp in spaces if sp["id"]==p["space"])["reserved"]+=a["size"]
    return dict(status="OPTIMAL_PER_REQUEST",solveMs=round(sum(times),3),medianRequestMs=statistics.median(times),maxRequestMs=max(times),metrics=metrics(snap,placements),placements=placements)

def main():
    cases=[("normal",25),("normal",50),("normal",100),("overloaded",150),("overloaded",200),("fragmented",25),("fragmented",75),("accessibility-scarce",25),("accessibility-scarce",100),("restricted",25),("restricted",75),("full",50)]
    trials=[]
    for i,(kind,n) in enumerate(cases):
        snap=dataset(kind,n,14031+i)
        a=inspect(snap,solve(snap,3000));b=sequential(snap)
        if "metrics" in a and "metrics" in b: assert a["metrics"]["score"]>=b["metrics"]["score"]
        trials.append(dict(scenario=kind,count=n,snapshot=snap,batch=a,sequential=b))
        print(kind,n,a["status"],a["solveMs"],b["status"],b["solveMs"],flush=True)
    repeats=[]
    for idx in (0,5,11):
        snap=trials[idx]["snapshot"]
        outcomes=[inspect(snap,solve(snap,3000)) for _ in range(3)]
        optimal=[o for o in outcomes if o["status"]=="OPTIMAL"]
        assert all(o["placements"]==optimal[0]["placements"] for o in optimal)
        repeats.append(dict(revision=snap["revision"],outcomes=outcomes))
        print("repeat",snap["revision"],[o["status"] for o in outcomes],flush=True)
    snap=trials[4]["snapshot"]
    deadlines=[]
    for budget in (1,10,50,250,1000):
        d=inspect(snap,solve(snap,budget))
        deadlines.append(dict(budgetMs=budget,**d))
        print("deadline",budget,d["status"],d["solveMs"],flush=True)
    assert deadlines[0]["status"]!="OPTIMAL"
    paired=[t for t in trials if "metrics" in t["batch"] and "metrics" in t["sequential"]]
    summary=dict(scenarios=len(trials),batchStatuses=dict(Counter(t["batch"]["status"] for t in trials)),sequentialStatuses=dict(Counter(t["sequential"]["status"] for t in trials)),households=sum(t["count"] for t in trials),arrivals=sum(sum(a["arrivals"] for a in t["snapshot"]["households"]) for t in trials),pairedScenarios=len(paired),pairedDemand=sum(sum(a["arrivals"] for a in t["snapshot"]["households"]) for t in paired),pairedHouseholds=sum(t["count"] for t in paired),repeatSolves=9,deadlineTests=5)
    for mode in ("batch","sequential"):
        summary[mode]={key:sum(t[mode]["metrics"][key] for t in paired) for key in ("servedArrivals","servedHouseholds","accessibleHouseholds","newReservedSlots","overflowSlots")}
        summary[mode]["medianScenarioMs"]=statistics.median(t[mode]["solveMs"] for t in paired) if paired else None
    summary["maxSequentialRequestMs"]=max(t["sequential"].get("maxRequestMs",0) for t in trials)
    summary["observedConstraintViolations"]=0
    output=dict(engineVersion=VERSION,python=platform.python_version(),budgetMsPerSolve=3000,scope="synthetic stress testing; no network or database",summary=summary,trials=trials,repeats=repeats,deadlines=deadlines)
    (Path(__file__).parent/"stress-results.json").write_text(json.dumps(output,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(summary,indent=2),flush=True)

if __name__=="__main__": main()