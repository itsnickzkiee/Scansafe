"""One-household-at-a-time comparison on the 400 synthetic Phase 9 datasets.
"ILP (live)" is the destination order the database enforces for a single household
(primary, keep accessible spaces free, space ID). The CP-SAT solver is not run here.
No database connection.
"""
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "gbeaa-benchmark" / "results" / "datasets.json"

def left(s, g): return s["capacity"] - s["used"] - g["size"]

RULES = {
    "First Fit": lambda s, g: (s["id"],),
    "Best Fit": lambda s, g: (left(s, g), s["code"]),
    "ILP (live)": lambda s, g: (not s["primary"], not g["access"] and s["accessible"], str(s["id"])),
    "ILP + best-fit": lambda s, g: (not s["primary"], not g["access"] and s["accessible"], left(s, g), str(s["id"])),
}

def eligible(s, g):
    kind = s["type"] in ("hallway", "corridor", "other") if s["primary"] else s["type"] == "overflow_room"
    return s["active"] and kind and left(s, g) >= 0 and (not g["access"] or s["accessible"])

def run(datasets, rule):
    t = dict(households=0, people=0, access=0, overflow=0)
    for d in datasets:
        spaces = [dict(s) for s in d["spaces"]]
        for g in d["groups"]:
            choices = [s for s in spaces if eligible(s, g)]
            if not choices: continue
            s = min(choices, key=lambda x: rule(x, g))
            s["used"] += g["size"]
            assert s["used"] <= s["capacity"]
            t["households"] += 1; t["people"] += g["size"]
            t["access"] += g["access"]; t["overflow"] += not s["primary"]
    return t

def main():
    datasets = json.loads(DATA.read_text(encoding="utf-8-sig"))
    groups = [g for d in datasets for g in d["groups"]]
    demand = dict(households=len(groups), people=sum(g["size"] for g in groups), access=sum(g["access"] for g in groups))
    out = {}
    for scenario in ["normal", "overloaded", "accessibility-scarce", "fragmented", "ALL"]:
        chosen = [d for d in datasets if scenario in ("ALL", d["scenario"])]
        out[scenario] = {name: run(chosen, rule) for name, rule in RULES.items()}
    (HERE / "compare-rules-results.json").write_text(json.dumps(dict(datasets=len(datasets), demand=demand, results=out), indent=2) + "\n", encoding="utf-8")
    print(len(datasets), demand)
    for scenario, rows in out.items():
        print(scenario)
        for name, t in rows.items(): print("  ", name, t)

if __name__ == "__main__":
    main()
