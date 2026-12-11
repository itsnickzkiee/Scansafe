# Phase 14C.1 - ILP performance refinement and deadline supervision

## Decision
Use development engine 14C.2 for the next isolated, sequential integration phase.
Keep batch allocation experimental. No production backend, frontend, active GBEAA or resident records were modified.
The 3-second nominal solver budget is retained. No heuristic allocation or unproven solution fallback is introduced.

## Engine changes
- Build sparse row and column adjacency lists rather than repeatedly scanning every eligible variable.
- Check the deadline during model construction and before every objective.
- Skip a solver restart only when the existing feasible incumbent reaches a mathematically valid universal upper bound. Keep the original five ordered objectives and exact queue/space-ID tie break.
- Independently verify placement capacity, eligibility, reservation counts and objective scores; expose solver call counts.
- Add a local subprocess deadline supervisor that discards timed-out/late/unproven results. Process startup and OS cleanup can exceed a requested wall time; this is not a hard real-time guarantee or deployed service.

The experimental 14C.1 approach (packed tie objectives and warm-start hints) is archived under tests/ilp-benchmark, not the default engine. It yielded only 4/12 proven batch optima in its replay, versus 5/12 in the original run.

## Exact same 12 synthetic stress snapshots

| Metric | Baseline 14B.1 | Refined 14C.2 |
|---|---:|---:|
| Proven batch optima | 5/12 | 5/12 |
| Sequential scenarios completed | 12/12 | 12/12 |
| Individual optimal sequential requests | 900/900 | 900/900 |
| Median batch solver ms, same five optimal cases | 797 | 578 |
| Max observed sequential request ms | 46 | 47 |
| Observed constraint violations in returned plans | 0 | 0 |
| 1 ms large-instance deadline test, observed elapsed ms | 516 | 16 |

The median comparison is 27.5% lower in this replay, not a statistically controlled speedup. Timing varies by load; the baseline is historical, not an interleaved rerun. All five shared optimal batch placements and all 900 sequential outcomes matched the archived reference exactly. Four batch cases still returned FEASIBLE and three UNKNOWN; none returned actionable plans. No claim of general batch performance improvement or production latency is justified.

Final engine validation: 33 exact oracle comparisons (including 20 seeded synthetic instances), seven invalid snapshots and one forced-deadline case passed in the in-process regression; four deadline supervisor tests passed. The experimental engine separately passed the prior 14 test groups. Five additional stress deadlines returned UNKNOWN without placement plans. The smallest deadline requests may still exceed their nominal elapsed budget; the supervisor rejects late results, and later integration requires service-level timeouts and transactional validation.

## Reproduce
Use the dedicated Python environment from Phase 14B. Run tests/ilp-benchmark/refinement.py to regenerate the default replay; pass --experimental to reproduce the archived experimental variant. Historical baseline remains in stress-results.json. Run tests/ilp-benchmark/deadline_test.py and node --test tests/ilp-engine/refinement.test.cjs with SCANSAFE_ILP_PYTHON set to the environment executable. Results are synthetic; reruns may alter observed timings and time-limited statuses.

## Remaining gates
Proceed only to isolated backend integration for the immediate single-household workflow. The live transaction must revalidate active operation, staff confirmation, snapshot, accessibility, capacity, existing reservations, concurrency and idempotency. No artificial delay to collect batches. Do not remove production GBEAA until end-to-end validation and deployment review; the target algorithm remains ILP only. Full-batch planning is not approved for automatic live use, and a policy review is still required.