# Phase 14C extended ILP benchmark and stress results

Scope: 12 synthetic scenarios, 900 household requests and 3,006 actual arriving persons across separate scenarios. Each scenario uses 22 fictional spaces totaling 516 nominal capacity; neither actual shelter capacity nor resident data was verified or used. Tests include 25-200 households, normal demand, overload, fragmentation, accessibility scarcity, inactive/restricted spaces and full capacity.

Engine 14B.1; OR-Tools CP-SAT; shared 3000 ms nominal budget per solve. Batch solves all pending demand together. Sequential uses exactly the same ILP solver, sees one household at a time, and fixes existing reservations. No BFD or GBEAA fallback.

## Results
- Sequential: all 900 requests across all 12 scenarios returned OPTIMAL, including valid unassigned outcomes. Largest observed individual solver time 46 ms (not network or end-to-end latency).
- Batch: 5 OPTIMAL, 4 FEASIBLE (not proven optimal), 3 UNKNOWN. Nonoptimal results withheld all assignment plans.
- All successful returned placements passed independent capacity, eligibility, reservation ledger and metric checks; zero observed constraint violations.
- Nine repeat batch solves: 8 OPTIMAL, 1 UNKNOWN (fragmented 25); repeat optimal placements matched for each repeated dataset.
- Five deadline tests on a 200-household dataset (1, 10, 50, 250, 1000 ms): all UNKNOWN, none returned actionable placements.
- Full capacity: proven all-unassigned outcome, not a solver failure.

## Paired comparison (only five scenarios with proven batch optimum)
512 actual arriving persons, 150 households.
| Metric | Batch | Sequential |
|---|---:|---:|
| Arrivals accommodated | 266 | 249 |
| Households accommodated | 82 | 80 |
| Accessible-needs households accommodated | 24 | 22 |
| New reserved slots | 476 | 467 |
| Overflow reserved slots | 106 | 113 |
| Median total solver ms per paired scenario | 797 | 264 |

These paired results exclude seven batch timeouts/unproven results and must not be generalized to the entire stress workload. A solver's OPTIMAL status is not equivalent to every household being accommodated.

## Performance gate
Stress execution is complete; large-batch performance acceptance is not. A nominal solve budget is not a hard process deadline: e.g., the 1 ms request consumed 516 ms due to model construction; some 3000 ms cases ran to 3016 ms. The service needs bounded preprocessing and an outer deadline. Exact repeated lexicographic tie-breaking is a potential overhead; profile before changing it. Preserve the objective priorities and compare changes against the Phase 14A oracle. For immediate arrivals the observed sequential results are promising but do not establish production latency. No automatic delay to build a batch; no silent acceptance of unproven plans. Review batch size/time policy and obtain staff/LGU priority approval before production cutover.

Reproduce using the Phase 14B Python environment: python tests/ilp-benchmark/stress.py. Detailed synthetic snapshots, results and timing are stored in stress-results.json. No live database, deployment or allocation changes.