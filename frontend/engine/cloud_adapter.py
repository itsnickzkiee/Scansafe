"""Restricted production PostgreSQL adapter; explicitly gated until coordinated cutover."""
import base64
import json
import math
import os
import re
import tempfile
import time
import uuid
from pathlib import Path

import psycopg
from .arrival_service import SupabaseIdentity, ServiceError, BackendRejected, canonical_uuid, ArrivalService, unique_object

REF = "qsqcicxryimijulkcgkq"
ORIGIN = "https://" + REF + ".supabase.co"
ROLE = "scansafe_ilp_service"

class SessionIdentity(SupabaseIdentity):
    """One instance per request; bind session only after actual Auth verifies the same token."""
    def __init__(self, key):
        super().__init__(ORIGIN, key)
        self.session = None
        self.actor = None

    def verify(self, token, timeout):
        actor = super().verify(token, timeout)
        try:
            parts = token.split(".")
            if len(parts) != 3 or len(parts[1]) > 8192 or not re.fullmatch(r"[A-Za-z0-9_-]+", parts[1]):
                raise ValueError()
            payload = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)), object_pairs_hook=unique_object)
            if not isinstance(payload, dict) or payload.get("iss") != ORIGIN + "/auth/v1" or payload.get("role") != "authenticated" or payload.get("aud") != "authenticated":
                raise ValueError()
            if canonical_uuid(payload.get("sub")) != actor or type(payload.get("exp")) is not int or payload["exp"] <= time.time():
                raise ValueError()
            session = canonical_uuid(payload.get("session_id"))
            if self.actor is not None and (self.actor != actor or self.session != session):
                raise ValueError()
        except (ValueError, TypeError, AttributeError, UnicodeError, RecursionError):
            raise ServiceError("UNAUTHORIZED", 401) from None
        self.actor, self.session = actor, session
        return actor

class CloudBackend:
    project_ref = REF
    def __init__(self, identity, env=None, connect=None):
        e = os.environ if env is None else env
        if e.get("VERCEL_ENV") != "production" or e.get("SCANSAFE_ILP_ACTIVATED") != "true":
            raise ValueError("Production activation required")
        if any(k.startswith("PG") for k in e):
            raise ValueError("Ambient libpq configuration not allowed")
        host = e.get("SCANSAFE_ILP_PRODUCTION_POOLER_HOST", "")
        if not re.fullmatch(r"aws-[0-9]+-ap-northeast-1\.pooler\.supabase\.com", host):
            raise ValueError("Expected Tokyo Supabase pooler host from production dashboard")
        password = e.get("SCANSAFE_ILP_PRODUCTION_DB_PASSWORD", "")
        ca = e.get("SCANSAFE_ILP_PRODUCTION_DB_CA_PEM", "")
        if len(password) < 32 or len(password) > 256 or not (ca.startswith("-----BEGIN CERTIFICATE-----") and ca.rstrip().endswith("-----END CERTIFICATE-----") and len(ca) < 32768):
            raise ValueError("Restricted production credential and trusted CA required")
        if getattr(identity, "url", None) != ORIGIN + "/auth/v1/user":
            raise ValueError("Production identity mismatch")
        self.identity = identity
        self._host, self._password, self._ca = host, password, ca
        self._connect = connect or psycopg.connect

    def _call(self, actor, args, statement, timeout):
        if actor != self.identity.actor or not self.identity.session:
            raise BackendRejected("42501")
        if not isinstance(timeout, (float, int)) or not math.isfinite(timeout) or timeout < 2:
            raise TimeoutError("Request budget exhausted")
        started = time.monotonic()
        with tempfile.TemporaryDirectory(prefix="scansafe-ca-") as directory:
            cert = Path(directory) / "root.crt"
            cert.write_text(self._ca, encoding="ascii")
            try:
                with self._connect(host=self._host, port=6543, dbname="postgres",
                    user=ROLE + "." + REF, password=self._password, sslmode="verify-full",
                    sslrootcert=str(cert), connect_timeout=min(3, int(timeout)),
                    prepare_threshold=None, autocommit=False) as conn:
                    remaining = timeout - (time.monotonic() - started)
                    if remaining <= 0:
                        raise TimeoutError("Request budget exhausted")
                    conn.execute("select pg_catalog.set_config('statement_timeout', %s, true), pg_catalog.set_config('lock_timeout', %s, true)", (str(max(1, int(remaining * 1000))) + "ms", str(max(1, min(1500, int(remaining * 1000)))) + "ms"))
                    if conn.execute("select current_user").fetchone() != (ROLE,):
                        raise BackendRejected("42501")
                    row = conn.execute(statement, (uuid.UUID(actor), uuid.UUID(self.identity.session), *args)).fetchone()
                    if row is None or not isinstance(row[0], dict):
                        raise ValueError("Invalid bridge receipt")
                    result = row[0]
                return result
            except psycopg.Error as exc:
                code = exc.sqlstate
                if code in {"42501", "40001", "22023", "23514", "P5503"}:
                    raise BackendRejected(code) from None
                raise RuntimeError("Production database unavailable or outcome unknown") from None

    def snapshot(self, actor, barcode, review, people, timeout):
        return self._call(actor, (barcode, review, [uuid.UUID(p) for p in people]),
            "select scansafe_private.ilp_service_snapshot(%s::uuid,%s::uuid,%s::text,%s::text,%s::uuid[])", timeout)

    def commit(self, actor, barcode, review, people, revision, dest, version, timeout):
        return self._call(actor, (barcode, review, [uuid.UUID(p) for p in people], revision, None if dest is None else int(dest), version),
            "select scansafe_private.ilp_service_commit(%s::uuid,%s::uuid,%s::text,%s::text,%s::uuid[],%s::text,%s::bigint,%s::text)", timeout)

    def reservation_snapshot(self,actor,group,op,reviewed,timeout):
        return self._call(actor,(group,op,reviewed),
            "select scansafe_private.ilp_service_reservation_snapshot(%s::uuid,%s::uuid,%s::bigint,%s::bigint,%s::bigint)",timeout)

    def reservation_commit(self,actor,group,op,reviewed,revision,dest,version,timeout):
        return self._call(actor,(group,op,reviewed,revision,dest,version),
            "select scansafe_private.ilp_service_reservation_commit(%s::uuid,%s::uuid,%s::bigint,%s::bigint,%s::bigint,%s::text,%s::bigint,%s::text)",timeout)

def make_request_service(env=None):
    e = os.environ if env is None else env
    identity = SessionIdentity(e.get("SCANSAFE_ILP_PRODUCTION_PUBLISHABLE_KEY"))
    backend = CloudBackend(identity, e)
    return ArrivalService(identity, backend)
def make_reservation_service(env=None):
    from .reservation_service import ReservationService
    e=os.environ if env is None else env
    identity=SessionIdentity(e.get("SCANSAFE_ILP_PRODUCTION_PUBLISHABLE_KEY"))
    return ReservationService(identity,CloudBackend(identity,e))