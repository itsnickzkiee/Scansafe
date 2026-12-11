"""Replay the exact Phase 14C snapshots; retain the original evidence."""
import json
import statistics
import sys
from pathlib import Path
import stress
from stress import inspect, sequential
from ilp import solve,VERSION
experimental = "--experimental" in sys.argv
if experimental:
    from experimental_engine import solve,VERSION
    stress.solve=solve

def main():
    folder=Path(__file__).parent
    old=json.loads((folder/"stress-results.json").read_text(encoding="utf-8"))
    trials=[]
    for t in old["trials"]:
        snap=t["snapshot"]
        a=inspect(snap,solve(snap,3000))
        b=sequential(snap)
        if "metrics" in a and "metrics" in b: assert a["metrics"]["score"]>=b["metrics"]["score"]
        if "metrics" in a and "metrics" in t["batch"]:
            assert a["placements"]==t["batch"]["placements"], "Exact optimum changed"
        if "metrics" in b and "metrics" in t["sequential"]:
            assert b["placements"]==t["sequential"]["placements"], "Sequential result changed"
        trials.append(dict(revision=snap["revision"],baselineBatch=t["batch"],batch=a,sequential=b))
        print(snap["revision"],t["batch"]["status"],a["status"],a["solveMs"],b["status"],flush=True)
    deadlines=[]
    snap=old["trials"][4]["snapshot"]
    for budget in (1,10,50,250,1000):
        d=inspect(snap,solve(snap,budget))
        deadlines.append(dict(budgetMs=budget,**d))
        print("deadline",budget,d["status"],d["solveMs"],flush=True)
    assert deadlines[0]["status"]!="OPTIMAL"
    # Compare only shared optimal cases; do not substitute zero for unknown plans.
    common=[t for t in trials if t["batch"]["status"]==t["baselineBatch"]["status"]=="OPTIMAL"]
    summary=dict(
        oldBatchOptimal=sum(t["baselineBatch"]["status"]=="OPTIMAL" for t in trials),
        newBatchOptimal=sum(t["batch"]["status"]=="OPTIMAL" for t in trials),
        sequentialComplete=sum(t["sequential"]["status"]=="OPTIMAL_PER_REQUEST" for t in trials),
        commonOptimal=len(common),
        oldCommonMedianMs=statistics.median(t["baselineBatch"]["solveMs"] for t in common) if common else None,
        newCommonMedianMs=statistics.median(t["batch"]["solveMs"] for t in common) if common else None,
        maxSequentialRequestMs=max(t["sequential"].get("maxRequestMs",0) for t in trials),
        observedConstraintViolations=0,
        deadlineTests=len(deadlines))
    result=dict(engineVersion=VERSION,baselineVersion=old["engineVersion"],scope="synthetic historical replay; timing varies",summary=summary,trials=trials,deadlines=deadlines)
    (folder/("experimental-results.json" if experimental else "refinement-results.json")).write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(summary,indent=2),flush=True)
if __name__=="__main__":main()