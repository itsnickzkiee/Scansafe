# Phase 14A — Integer Linear Programming accommodation model
Status: design and small-instance verification only. GBEAA remains active in production until a tested ILP cutover. BFD is not selected. No live database, schema, resident, attendance or reservation changes.

## Existing system contract
The current suitability logic derives accessibility from verified roster and needs; unresolved roster reconciliation blocks allocation. Eligible destinations are active primary hallway/corridor/other spaces or active non-primary overflow rooms. Use the reconciled reservation ledger, not actual present count, to compute free capacity. Historical schema-parity documentation records 22 spaces and 516 recorded slots, not current or physically certified capacity. Current capacity and authorization must be fetched at execution. Existing reservations are fixed; late arrivals and re-entry use existing slots. A released household must satisfy existing readmission gates. Split allocation remains outside this first model and follows the existing authorized exception workflow.

## Indices and parameters
H = eligible unassigned households with confirmed physical arrival selections; J = eligible accommodation spaces in the same active operation.
n_i = verified full household size (integer > 0).
a_i = actual selected first arrivals (integer 1..n_i); never count absent members as present.
C_j = approved capacity, R_j = reconciled reserved slots, b_j = C_j - R_j >= 0.
q_i = 1 if the household requires accessibility, 0 otherwise.
e_j = 1 if space is accessible; o_j = 1 if space is overflow.
f_ij = 1 only if household-space pair is authorized, suitable, and individually fits; otherwise 0.
Eligibility also includes active operation, approved registration, roster reconciliation, active destination and no conflicting reservation. Existing assigned households are not optimizer decision variables.

## Binary ILP variables and constraints
x_ij in {0,1}: assign entire household i to space j.
u_i in {0,1}: household i is unassigned in this solve.
For every i: sum_j x_ij + u_i = 1.
For every j: sum_i n_i*x_ij <= b_j.
For every i,j: x_ij <= f_ij; x_ij <= 1-q_i*(1-e_j).
No fractional or split allocation. No capacity violation, no unauthorized placement, no duplicate reservation. All-unassigned is feasible if input is valid; this is an unmet-demand outcome, not solver infeasibility. Invalid or unreconciled input is rejected before solving.

## Proposed lexicographic objectives (policy review before rollout)
Solve each level, then fix its optimum with an equality before proceeding:
1. Maximize sum_i q_i*(1-u_i): accessible-needs households served.
2. Maximize sum_i a_i*(1-u_i): physically arriving people served.
3. Maximize sum_i (1-u_i): households served.
4. Minimize sum_ij n_i*o_j*x_ij: overflow slots used.
5. Minimize sum_ij n_i*(1-q_i)*e_j*x_ij: accessible slots used by households without accessibility requirements.
6. Resolve remaining ties using documented queue order, then stable space ID. Do not use protected attributes beyond verified suitability and approved priority requirements.
These are proposed priorities, not approved LGU policy. Primary preference is a soft objective after coverage rather than the current strict primary-first ranking. This can place a household in overflow to accommodate more people; review explicitly before cutover. Reserved capacity utilization is a reported metric, not an incentive to reserve beds for people who have not arrived. Do not claim global optimality if any higher-priority solve is merely feasible or timed out.

## Immediate scan versus batch
Immediate: H contains only the explicitly confirmed unassigned household. Solve without delaying emergency assistance. For a single household the model reduces to a feasible assignment choice; no promise of improved utilization.
Batch (future authorized workflow): H consists of physically arrived, staff-confirmed, pending unassigned households at a common snapshot. Never auto-check-in unconfirmed or absent members. Existing placements stay fixed. No artificial delay solely to accumulate a batch.
If a household is already reserved: do not run a new allocation; record eligible member arrivals under existing guarded workflow.
If no whole-space placement, return an explicit unassigned/exception result; no fake successful check-in or reservation. Staff must provide immediate assistance and use authorized exception paths.

## Solver and integration contract (Phase 14B onward)
Use a real binary integer solver. Google OR-Tools CP-SAT is recommended for all-integer models; this is a solver for the ILP formulation, not a second allocation heuristic. MPSolver/SCIP is another valid implementation. Pin dependencies and test. Enforce time budget across all objective stages. Distinguish OPTIMAL, FEASIBLE (not proven), INFEASIBLE, UNKNOWN and invalid model. Initially only return proven optimal results for automatic allocation; other outcomes require explicit review. Do not fall back to GBEAA or BFD after cutover.
Optimizer input is an authorized minimal snapshot (opaque household/space identifiers, demand, confirmed arrival count, eligibility, remaining slots, revision); no names or credentials. Output includes selected space per household, unmet demand, status, objective vector, version, input revision and solve time. Server must independently revalidate permission, operation, roster, attendance selection, reservation revision, accessibility, capacity and idempotency under existing locks in a transaction. Stale plans fail closed and are re-solved from current data. Existing confirmed assignments are never automatically moved. Multi-household commit requires atomic conflict validation or explicit per-household re-planning; no partially applied plan reported as successful.

## Acceptance and evaluation
Small-instance oracle tests under tests/ilp-formulation validate the formulation only. They are deliberately bounded exhaustive enumeration, not production solver or a performance benchmark. Phase 14B must implement the actual solver and compare its objective vector against the oracle on synthetic cases. Phase 14C measures person and household coverage, reserved utilization versus actual presence, accessible coverage, overflow use, latency, optimality status and zero hard-constraint violations. Keep data identical and distinguish batch planning from online sequential decisions. Historical GBEAA results are a research baseline only; not an active method in the target system. Do not modify or erase historical audit records. Subsequent isolated schema-parity tests must cover concurrent scans, stale tokens, late arrivals, releases, readmission, transfers, split exception, RLS, and notifications before production cutover.

References:
- https://developers.google.com/optimization/pack/multiple_knapsack
- https://developers.google.com/optimization/mip/mip_example
- Existing project: docs/PHASE3F_VERIFIED_SUITABILITY.sql; docs/PHASE10D7E_SCHEMA_PARITY_BASELINE.md; docs/PHASE10D_FINAL_HANDOFF.md; frontend/src/services/scannerAllocation.ts.