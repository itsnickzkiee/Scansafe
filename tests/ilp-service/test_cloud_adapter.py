"""Unit checks with fake Auth/DB boundaries; no actual credentials or network."""
import base64
import json
import sys
import time
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "frontend"))
from engine.cloud_adapter import CloudBackend, SessionIdentity, make_request_service, REF, ROLE, ORIGIN
from engine.arrival_service import SupabaseIdentity, BackendRejected, ServiceError

ACTOR = "00000000-0000-4000-8000-000000000001"
SESSION = "00000000-0000-4000-8000-000000000002"
PERSON = "00000000-0000-4000-8000-000000000003"
KEY = "sb_publishable_test_only"
def token(**updates):
    p = dict(iss=ORIGIN+"/auth/v1", role="authenticated", aud="authenticated", sub=ACTOR, session_id=SESSION, exp=int(time.time())+60)
    p.update(updates)
    return "fixture."+base64.urlsafe_b64encode(json.dumps(p).encode()).decode().rstrip("=")+".fixture"

def config(**updates):
    e = dict(VERCEL_ENV="preview", SCANSAFE_ILP_STAGING_POOLER_HOST="aws-0-ap-northeast-1.pooler.supabase.com", SCANSAFE_ILP_STAGING_DB_PASSWORD="fixture-only-"+"x"*32, SCANSAFE_ILP_STAGING_DB_CA_PEM="-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----", SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY=KEY)
    e.update(updates)
    return e

class Cursor:
    def __init__(self, row): self.row=row
    def fetchone(self): return self.row

class Connection:
    def __init__(self, role=ROLE, receipt=None, commit_error=False):
        self.role=role
        self.receipt={"fixture":True} if receipt is None else receipt
        self.commit_error=commit_error
        self.calls=[]
        self.completed=False
    def __enter__(self): return self
    def __exit__(self, typ, value, trace):
        if typ is None:
            if self.commit_error: raise OSError("simulated connection loss during commit")
            self.completed=True
    def execute(self, sql, params=None):
        self.calls.append((sql,params))
        return Cursor((self.role,)) if sql=="select current_user" else Cursor((self.receipt,))

class Tests(unittest.TestCase):
    def identity(self):
        i=SessionIdentity(KEY)
        with patch.object(SupabaseIdentity,"verify",return_value=ACTOR):
            self.assertEqual(i.verify(token(),3),ACTOR)
        return i
    def test_auth_must_succeed_before_binding(self):
        i=SessionIdentity(KEY)
        with patch.object(SupabaseIdentity,"verify",side_effect=ServiceError("UNAUTHORIZED",401)):
            with self.assertRaises(ServiceError): i.verify(token(),3)
        self.assertIsNone(i.actor)
        self.assertIsNone(i.session)
    def test_claims_checked_after_auth(self):
        for bad in (dict(iss="https://other.supabase.co/auth/v1"),dict(role="service_role"),dict(aud="anon"),dict(sub=PERSON),dict(session_id=None),dict(exp=0),dict(exp=True)):
            with self.subTest(bad=bad):
                i=SessionIdentity(KEY)
                with patch.object(SupabaseIdentity,"verify",return_value=ACTOR):
                    with self.assertRaises(ServiceError): i.verify(token(**bad),3)
                self.assertIsNone(i.session)
    def test_session_cannot_change(self):
        i=self.identity()
        with patch.object(SupabaseIdentity,"verify",return_value=ACTOR):
            self.assertEqual(i.verify(token(),3),ACTOR)
            with self.assertRaises(ServiceError): i.verify(token(session_id=PERSON),3)
    def test_config_fails_closed(self):
        i=self.identity()
        for e in (config(VERCEL_ENV="production"),config(SCANSAFE_ILP_STAGING_POOLER_HOST="db.qsqcicxryimijulkcgkq.supabase.co"),config(SCANSAFE_ILP_STAGING_DB_PASSWORD=""),config(SCANSAFE_ILP_STAGING_DB_CA_PEM=""),config(PGHOSTADDR="127.0.0.1"),{}):
            with self.subTest(keys=list(e)):
                with self.assertRaises(ValueError): CloudBackend(i,e)
    def test_parameterized_snapshot_and_commit(self):
        i=self.identity()
        for action in ("snapshot","commit"):
            conn=Connection()
            def connect(**kw):
                self.assertEqual(kw["user"],ROLE+"."+REF)
                self.assertEqual(kw["port"],6543)
                self.assertEqual(kw["sslmode"],"verify-full")
                self.assertIsNone(kw["prepare_threshold"])
                self.assertFalse(kw["autocommit"])
                self.assertTrue(Path(kw["sslrootcert"]).is_file())
                return conn
            b=CloudBackend(i,config(),connect)
            barcode="synthetic'barcode"
            result=b.snapshot(ACTOR,barcode,"0"*32,[PERSON],4) if action=="snapshot" else b.commit(ACTOR,barcode,"0"*32,[PERSON],"fixture","7","14C.2",4)
            self.assertEqual(result,{"fixture":True})
            self.assertTrue(conn.completed)
            sql,args=conn.calls[-1]
            self.assertIn("ilp_staging_"+action,sql)
            self.assertNotIn(barcode,sql)
            self.assertEqual(args[:3],(uuid.UUID(ACTOR),uuid.UUID(SESSION),barcode))
            self.assertEqual(args[4],[uuid.UUID(PERSON)])
    def test_unverified_actor_blocks_connection(self):
        i=SessionIdentity(KEY)
        b=CloudBackend(i,config(),lambda **kw:self.fail("Unexpected connection"))
        with self.assertRaises(BackendRejected): b.snapshot(ACTOR,"x","0"*32,[PERSON],4)
    def test_wrong_db_role_blocks_bridge(self):
        conn=Connection(role="postgres")
        b=CloudBackend(self.identity(),config(),lambda **kw:conn)
        with self.assertRaises(BackendRejected): b.snapshot(ACTOR,"x","0"*32,[PERSON],4)
        self.assertEqual(len(conn.calls),2)
        self.assertFalse(conn.completed)
    def test_no_retry_on_uncertain_commit(self):
        conn=Connection(commit_error=True)
        calls=[]
        def connect(**kw): calls.append(True); return conn
        b=CloudBackend(self.identity(),config(),connect)
        with self.assertRaises(OSError): b.commit(ACTOR,"x","0"*32,[PERSON],"fixture","7","14C.2",4)
        self.assertEqual(len(calls),1)
        self.assertFalse(conn.completed)
    def test_service_requires_credential_configuration(self):
        with self.assertRaises(ValueError): make_request_service({"VERCEL_ENV":"preview","SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY":KEY})
        svc=make_request_service(config())
        self.assertEqual(svc.backend.project_ref,REF)
        self.assertIs(svc.backend.identity,svc.identity)

if __name__=="__main__": unittest.main(verbosity=2)