# Phase 14D.4 - Staging readiness and service admission controls

Status: staging guard implemented and local tests passed. Actual staging connection NOT established. Phase 14D.4 remains open. No production database query or write, migration, network listener, deployment, paid resource or credential change was made.

## Environment discovery
The Supabase connector confirmed the existing ScanSafe project is ACTIVE_HEALTHY and its development branch listing is empty. No separate ScanSafe staging project was identified in the accessible project list. Docker, Podman and the Supabase CLI were not found on the Windows command PATH. This does not prove those programs cannot be installed or are absent elsewhere. Do not reuse unrelated projects or create a potentially billable branch without owner approval. The checked-in supabase directory contains functions but no complete local stack configuration.

Official local development guidance: https://supabase.com/docs/guides/local-development and https://supabase.com/docs/guides/deployment/branching . The changelog markdown endpoint could not be retrieved in this session.

## Implemented
optimizer/staging_guard.py is an opt-in WSGI wrapper, not a server. It rejects the known production project reference and requires matching configured staging identities for the Auth adapter and database adapter. These are configuration checks, not proof of database isolation; an actual adapter must verify its connected destination independently. No real database adapter is supplied.
The wrapper enforces HTTPS scheme (requires a correctly configured trusted TLS proxy), same-origin browser requests, strict body-length bounds and no transfer-encoding header. Process-local admission defaults to two simultaneous requests and a token bucket averaging 30 requests/minute with burst capacity 30. Excess requests return BUSY (503) or RATE_LIMITED (429) with Retry-After and no-store headers. Slots release on errors. These staging defaults are provisional, not an operational shelter policy; tune with load testing. They do not implement a distributed or per-user rate limit and cannot alone mitigate denial of service. No browser or frontend changes.

## Validation
9/9 new staging-guard unit tests passed, including actual thread contention, production-reference rejection, mismatched Auth/database project rejection, HTTP/cross-origin rejection, malformed or oversized body rejection, rate refill, and slot release after exception. The 16/16 existing arrival-service unit tests also passed. Tests use mocked transport/service objects; there was no actual TLS network, Supabase Auth, cloud database or production deployment validation in this phase. The previously validated ILP solver and isolated PostgreSQL transaction candidate remain unchanged.

## Remaining gate
Choose an isolated Supabase staging branch (review billing before creation) or install a compatible local container runtime and CLI for a full local stack. Provision synthetic users/data only. Reconstruct the current application schema without copying real records. Implement and audit the narrowly privileged real DB adapter and session verification; run staging security advisors and authorization/transaction tests. Verify proxy TLS and body-read deadlines, global/per-actor admission, request log redaction, secret management, and outcome reconciliation under load. The service must remain disabled until verified. Phase 14E isolated UI contract work can proceed independently, but live frontend wiring and legacy removal remain blocked.

## Reproduce
Use the existing dedicated ILP Python environment. Run python tests/ilp-service/test_staging_guard.py and python tests/ilp-service/test_service.py. No cloud credentials are necessary.