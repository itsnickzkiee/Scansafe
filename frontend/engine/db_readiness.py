"""Read-only restricted-role connection probe. Never calls an allocation function."""
import os
import tempfile
from pathlib import Path
from .cloud_adapter import CloudBackend, SessionIdentity, REF, ROLE

REQUIRED = ("SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY",
            "SCANSAFE_ILP_STAGING_POOLER_HOST",
            "SCANSAFE_ILP_STAGING_DB_CA_PEM",
            "SCANSAFE_ILP_STAGING_DB_PASSWORD")

CHECK_SQL = """
select current_user, session_user,
 (select rolcanlogin and not (rolsuper or rolcreatedb or rolcreaterole or rolinherit or rolreplication or rolbypassrls)
    from pg_catalog.pg_roles where rolname=current_user),
 (select count(*) from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','scansafe_private')
      and pg_catalog.has_function_privilege(p.oid,'EXECUTE')),
 pg_catalog.has_function_privilege('scansafe_private.ilp_staging_snapshot(uuid,uuid,text,text,uuid[])','EXECUTE'),
 pg_catalog.has_function_privilege('scansafe_private.ilp_staging_commit(uuid,uuid,text,text,uuid[],text,bigint,text)','EXECUTE'),
 (select count(*) from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('public','scansafe_private','auth','storage')
      and case when c.relkind in ('r','p','v','m','f') then
        pg_catalog.has_table_privilege(c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
      else false end),
 (select count(*) from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('public','scansafe_private','auth','storage')
      and case when c.relkind='S' then
        pg_catalog.has_sequence_privilege(c.oid,'USAGE,SELECT,UPDATE')
      else false end),
 pg_catalog.current_setting('transaction_read_only')='on'
"""

def probe(env=None, connect=None):
    e = os.environ if env is None else env
    def result(status, code, **extra):
        return status, dict(service="scansafe-ilp-staging", code=code,
                            databaseConnected=status==200, allocationWritesEnabled=False, **extra)
    if e.get("VERCEL_ENV") != "preview":
        return result(404, "PREVIEW_ONLY")
    missing = [name for name in REQUIRED if not e.get(name)]
    if missing:
        return result(503, "CONFIG_REQUIRED", missing=missing)
    try:
        identity = SessionIdentity(e["SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY"])
        backend = CloudBackend(identity, e, connect)
        with tempfile.TemporaryDirectory(prefix="scansafe-probe-") as directory:
            cert = Path(directory) / "root.crt"
            cert.write_text(backend._ca, encoding="ascii")
            with backend._connect(host=backend._host, port=6543, dbname="postgres",
                user=ROLE+"."+REF, password=backend._password, sslmode="verify-full",
                sslrootcert=str(cert), connect_timeout=4, prepare_threshold=None,
                autocommit=False) as conn:
                conn.execute("SET TRANSACTION READ ONLY")
                conn.execute("SET LOCAL statement_timeout = '3000ms'")
                conn.execute("SET LOCAL lock_timeout = '1000ms'")
                row = conn.execute(CHECK_SQL).fetchone()
                if row != (ROLE, ROLE, True, 2, True, True, 0, 0, True):
                    return result(503, "ROLE_PRIVILEGES_NOT_CONFIRMED")
        return result(200, "DATABASE_READY", tlsMode="verify-full",
                      restrictedRoleVerified=True, readOnly=True)
    except Exception:
        # No raw exception, credentials, connection details, or database rows.
        return result(503, "DATABASE_CONNECTION_NOT_CONFIRMED")