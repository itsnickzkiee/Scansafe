# ScanSafe Phase 9 — GBEAA evaluation report
**Run:** 2026-12-05 (Asia/Manila). **Scope:** synthetic placement-policy simulation; not field deployment or live RPC runtime.

## Method
400 independent synthetic scenario/seed combinations (100 each normal, overloaded, accessibility-scarce, fragmented), 1,200 algorithm trials. Each algorithm receives the same 28,571 household requests (149,006 people), in the same order, across all scenarios. All groups are treated as already eligible. Each dataset has 22 synthetic spaces (7 primary, 15 overflow), generated capacities and initial occupancy. See tests/gbeaa-benchmark/README.md and results/datasets.json for exact generation assumptions. The generated inputs are not actual residents or observations. No allocation or production write is performed.
The deployed source fingerprints are in results/results.json. GBEAA prioritizes eligible primary spaces, minimizes residual capacity, prefers non-accessible space on equal residual for ordinary households, then greater existing occupancy, space code and ID. First Fit uses lowest space ID; Best Fit uses global residual, code and ID. Baselines share identical hard constraints (active eligible type, sufficient capacity, accessibility, whole-household placement), but not GBEAA's primary-first preference.

## Aggregate results (pooled counts, not mean trial percentages)
| Metric | First Fit | Best Fit | GBEAA |
|---|---:|---:|---:|
| Households allocated | 21,869 | 21,714 | 21,713 |
| Household success | 76.54% | 76.00% | 76.00% |
| Individuals allocated | 109,369 | 110,789 | 109,379 |
| Individual success | 73.40% | 74.35% | 73.41% |
| Final eligible capacity utilization | 85.47% | 86.34% | 85.47% |
| Accessible households allocated (of 5,960) | 2,417 | 2,110 | 2,263 |
| Accessible household success | 40.55% | 35.40% | 37.97% |
| Assigned households placed in overflow | 36.49% | 58.68% | 36.47% |
| Constraint violations observed | 0 | 0 | 0 |

## Household success by scenario
| Scenario | First Fit | Best Fit | GBEAA |
|---|---:|---:|---:|
| Normal | 98.35% | 96.36% | 98.11% |
| Overloaded | 70.08% | 68.53% | 69.46% |
| Accessibility-scarce | 71.68% | 71.54% | 70.26% |
| Fragmented | 72.80% | 79.36% | 74.99% |

## Local timing
Intel Core i5-6200U, Node v24.19.0, Windows x64. Seven warmed, order-rotated batches of 400 datasets for each algorithm. Median batch runtime: First Fit 31.15 ms; Best Fit 45.32 ms; GBEAA 57.33 ms. Median batch divided by 400: 0.0779 ms, 0.1133 ms, 0.1433 ms per dataset respectively. These are local JS simulation measurements including metrics/copying, not SQL or application latency.

## Interpretation
GBEAA reduced overflow share by 22.21 percentage points compared with global Best Fit and achieved nearly the same overall person success as First Fit. Best Fit accommodated 1,410 more people than GBEAA in this synthetic workload and First Fit accommodated 156 more households. GBEAA's primary-first policy has an explicit trade-off with global packing efficiency. In scarcity conditions, accessibility constraints prevent unsuitable placement but do not guarantee available accessible capacity. GBEAA's accessibility preference applies only after primary tier and residual fit; it is not a reservation of accessible spaces for future demand. Do not claim universal superiority, statistical significance, optimality, population estimates, or clinical/physical safety from these experiments. No hypothesis test or field calibration has been conducted. The counterexample in benchmark.test.cjs demonstrates non-optimality of the greedy policy.

## Testing status
- 9/9 local benchmark unit tests passed; 400 datasets per algorithm produced no observed constraint violations.
- 195/195 existing frontend/service regression tests passed on this run.
- Phase 8 production and debug Android builds passed in preceding run; this phase changed benchmark files only.
- Pending: physical barcode/camera and Android device test, modern registration-to-approval-to-member-arrival browser E2E, partial attendance and release/readmission E2E, concurrent allocation race/stale-token testing on isolated test database, real shelter usability and accessibility validation, independent review of benchmark model against deployed SQL, production SQL RPC latency evaluation. No live data used as test subjects. Actual split reservation, persistent offline synchronization, push/SMS and other earlier deferred functionality remain incomplete.
- Recommended next: isolated staging project seeded with fictional households; verify end-to-end state transitions and concurrency before any field deployment. Do not run write-heavy benchmark on production.

## Reproduction
From tests/gbeaa-benchmark: node --test benchmark.test.cjs; node benchmark.cjs. This reruns and overwrites generated result files in results/; archive the earlier results before rerunning if needed. Timing will vary. CSV raw trial and summary outputs, JSON full inputs and metadata are included.

