# Phase 14B / 14C - ILP engine and pilot evaluation

## Engine
optimizer/ilp.py implements Phase 14A's binary linear model with OR-Tools CP-SAT 9.15.6755, Python 3.12.10, exact sequential lexicographic objectives, queue-order tie breaks, a shared default 3000 ms solve budget, independent capacity and eligibility validation, and no database writes. Nonoptimal/invalid results carry no actionable plan. The autoCommitEligible field means proven model optimum only; it does not authorize a transaction. The future backend must validate permissions, operation, current snapshot, selected attendance, existing reservation and idempotency under transaction locks. No split, transfer, release or readmission behavior has been changed. Objective priority is still proposed, not LGU-approved.

Installation in a dedicated Windows virtual environment succeeded; pip check reported no broken requirements. requirements-lock.txt records the tested Windows environment. Actual solver regression suite: 14/14 test groups passed (including 20 seeded oracle comparisons, invalid requests and forced deadline). Tests spawn separate Python processes; their wall time is not allocation latency.

## Phase 14C pilot
13 synthetic scenarios: one packing counterexample and four seeds each for normal, scarce and 22-space layout-scale. Both modes receive identical demand and initial reservations. Batch has the complete eligible pending set; sequential ILP sees one confirmed household at a time and fixes previous allocations. Each solve has the same 3000 ms budget; total per-scenario times differ in number of solves. No real resident records, production RPCs or network latency. Both modes use ILP, not BFD or GBEAA.

| Metric | Batch ILP | Sequential ILP |
|---|---:|---:|
| Completed scenarios | 13/13 | 13/13 |
| Actual arriving people accommodated (of 335) | 317 | 292 |
| Households accommodated (of 116) | 110 | 104 |
| Accessibility-needs households accommodated | 25 | 21 |
| New reserved slots (of 1858 aggregate free slots) | 511 | 479 |
| Overflow reserved slots | 104 | 78 |
| Median scenario solve time (ms, sum per request for sequential) | 62 | 94 |
| Observed hard constraint violations | 0 | 0 |

Each batch objective vector was at least as good lexicographically as the corresponding sequential plan. Coverage can improve at the expense of overflow usage, and lower-priority objectives need not individually improve. Timing is a local pilot only. Larger stress tests, repeated timing runs, policy acceptance, operational queue/latency assessment and isolated integration remain necessary. These results are not evidence of universal superiority or field readiness. Existing production GBEAA is untouched. Phase 14B local engine validation is complete; Phase 14C pilot is complete, full benchmark/stress validation remains pending.

## Reproduce
From repository root, use a Python 3.12 virtual environment and install optimizer/requirements.txt or the tested Windows lock. Set SCANSAFE_ILP_PYTHON to the virtual environment python executable for node --test tests/ilp-engine/engine.test.cjs. Run that Python executable with tests/ilp-benchmark/benchmark.py to regenerate results.json. The JSON includes synthetic inputs, per-trial allocations, metrics and statuses. No production credentials are needed.