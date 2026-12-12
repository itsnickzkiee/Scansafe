"""Mock transport tests; no real credentials or database connection."""
import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.db_readiness import probe, REQUIRED, ROLE, REF, CHECK_SQL

def config():
    return dict(VERCEL_ENV="preview",
        SCANSAFE_ILP_STAGING_PUBLISHABLE_KEY="sb_publishable_fixture_only",
        SCANSAFE_ILP_STAGING_POOLER_HOST="aws-0-ap-northeast-1.pooler.supabase.com",
        SCANSAFE_ILP_STAGING_DB_CA_PEM="-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----",
        SCANSAFE_ILP_STAGING_DB_PASSWORD="fictional-only-"+"x"*32)

class Cursor:
    def __init__(self,row):self.row=row
    def fetchone(self):return self.row

class Conn:
    def __init__(self,row):self.row=row;self.statements=[]
    def __enter__(self):return self
    def __exit__(self,*args):return False
    def execute(self,statement):
        self.statements.append(statement)
        return Cursor(self.row)

class Tests(unittest.TestCase):
    good=(ROLE,ROLE,True,2,True,True,0,0,True)
    def test_missing_config(self):
        e={"VERCEL_ENV":"preview"}
        status,body=probe(e,lambda **kw:self.fail("Unexpected connect"))
        self.assertEqual(status,503)
        self.assertEqual(body["missing"],list(REQUIRED))
        self.assertFalse(body["databaseConnected"])
    def test_production_denied(self):
        e=config();e["VERCEL_ENV"]="production"
        self.assertEqual(probe(e,lambda **kw:self.fail("Unexpected connect"))[0],404)
    def test_tls_and_read_only(self):
        c=Conn(self.good)
        def connect(**kw):
            self.assertEqual(kw["sslmode"],"verify-full")
            self.assertEqual(kw["port"],6543)
            self.assertEqual(kw["user"],ROLE+"."+REF)
            self.assertTrue(Path(kw["sslrootcert"]).is_file())
            self.assertFalse(kw["autocommit"])
            return c
        status,body=probe(config(),connect)
        self.assertEqual(status,200)
        self.assertTrue(body["restrictedRoleVerified"])
        self.assertFalse(body["allocationWritesEnabled"])
        self.assertEqual(c.statements[0],"SET TRANSACTION READ ONLY")
        self.assertEqual(c.statements[-1],CHECK_SQL)
    def test_privilege_mismatch(self):
        for i,bad in ((0,"postgres"),(1,"postgres"),(2,False),(3,3),(4,False),(5,False),(6,1),(7,1),(8,False)):
            with self.subTest(index=i):
                row=list(self.good);row[i]=bad
                status,body=probe(config(),lambda **kw:Conn(tuple(row)))
                self.assertEqual(status,503)
                self.assertEqual(body["code"],"ROLE_PRIVILEGES_NOT_CONFIRMED")
    def test_no_secret_leak(self):
        def connect(**kw):raise RuntimeError(kw["password"])
        status,body=probe(config(),connect)
        self.assertEqual(status,503)
        self.assertNotIn(config()["SCANSAFE_ILP_STAGING_DB_PASSWORD"],str(body))

if __name__=="__main__":unittest.main(verbosity=2)