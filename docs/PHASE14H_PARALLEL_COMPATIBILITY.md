# Parallel ILP compatibility preparation (14H.4 / 14H.6)

Production remains on its existing allocation writer. No live database writes or activation occurred.

## Recommendation compatibility
Added tests/schema-parity-validation/phase14h-ilp-review-candidate.sql, an owner-only private read-only advisory function candidate. It uses the reconciled reservation ledger, active operation, active shelter, verified roster and accessibility eligibility. The exact single-household objective is equivalent to solver 14C.2 (whole placement feasibility, primary before overflow, preserve accessible capacity for households requiring it, deterministic lexical space ID). It returns the existing recommendation fields plus explicit method/version metadata; no writes and no claim that a Python solver is invoked by SQL. It is not deployed or called by the frontend yet.

Read-only production SQL evaluated 100 fictional cases (household sizes 1–50, accessibility required/not required) against actual capacity values. The existing Python CP-SAT solver independently returned the same optimal destination or no-space result in all 100 cases: 60 feasible, 40 infeasible. This validates the objective ordering, not the unexecuted candidate function's full authorization/eligibility path. No real resident identity or allocation record was changed.

## Coordinated remaining paths
- Scanner first arrival: existing ILP API path; verify actual signed-in transaction once authorized credential is configured.
- Admin Accommodation panel: existing assign(auto) invokes assign_group_gbeaa independently of scanner. Replace automatic path only after preserving explicit approval, attendance semantics, operation and audit invariants. Manual override recommendation stale check must use the same advisory objective.
- Split proposal: use reconciled whole-space feasibility gate; preserve explicit family review and adult/same-shelter rules. No split write support asserted; production ILP arrival currently rejects mixed split occupancy.
- Readmission: preserve released history and 12-hour cooldown, and require validated ILP assignment/attendance transaction rather than old scanner base; avoid inferred arrivals.
- Old clients: do not retire legacy RPCs until new paths validated and stale clients handled. Keep historical GBEAA audit labels accurate.

Secure production login is still blocked; the earlier credential provisioning attempt did not execute. The authorized owner/developer needs to configure the production restricted connection using account controls. Do not send secrets in chat. Do not activate either flag or revoke the legacy writer before verified cutover readiness.