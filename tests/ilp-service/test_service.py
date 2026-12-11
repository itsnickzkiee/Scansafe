import io,json,sys,unittest
from pathlib import Path
from unittest.mock import Mock,MagicMock
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"optimizer"))
from arrival_service import ArrivalService,BackendRejected,make_wsgi,SupabaseIdentity
from ilp import solve,VERSION

ACTOR="00000000-0000-4000-8000-000000000001"
PERSON="00000000-0000-4000-8000-000000000002"
BODY={"barcode":"fixture","reviewToken":"a"*32,"personIds":[PERSON]}
TOKEN="Bearer fixture-token"
def snapshot():
    return {"revision":"a"*32,"households":[{"id":"1","size":2,"arrivals":1,"accessible":False,"eligible":True,"reserved":0}],"spaces":[{"id":"1","capacity":2,"reserved":0,"accessible":False,"overflow":False,"active":True}]}
class Tests(unittest.TestCase):
    def setUp(self):
        self.identity=Mock();self.identity.verify.return_value=ACTOR
        self.db=Mock();self.db.snapshot.return_value=snapshot()
        self.db.commit.return_value={"algorithm":"ILP","assigned":True,"confirmed":True,"group_id":1,"space_id":1,"reserved_capacity":2,"recorded_count":1}
        self.solver=Mock(side_effect=solve)
        self.service=ArrivalService(self.identity,self.db,self.solver)
    def call(self,body=BODY,token=TOKEN):
        return self.service.handle(token,json.dumps(body).encode())
    def test_confirmed(self):
        status,r=self.call();self.assertEqual(status,200);self.assertEqual(r["reservedSlots"],2);self.assertEqual(r["recordedCount"],1)
        self.assertEqual(self.identity.verify.call_count,2);self.db.commit.assert_called_once()
        self.assertEqual(self.db.commit.call_args.args[:7],(ACTOR,"fixture","a"*32,(PERSON,),"a"*32,"1",VERSION))
    def test_missing_token(self):
        self.assertEqual(self.call(token=None)[0],401);self.db.snapshot.assert_not_called()
    def test_client_cannot_inject_actor_or_space(self):
        for field in ("actor","spaceId","snapshot","algorithm"):
            self.assertEqual(self.call(dict(BODY,**{field:"forged"}))[0],400)
        self.db.snapshot.assert_not_called()
    def test_duplicate_member(self):
        self.assertEqual(self.call(dict(BODY,personIds=[PERSON,PERSON]))[0],400)
    def test_duplicate_json_key(self):
        self.assertEqual(self.service.handle(TOKEN,b'{"barcode":"a","barcode":"b"}')[0],400)
    def test_db_denial(self):
        self.db.snapshot.side_effect=BackendRejected("42501");self.assertEqual(self.call()[0],403);self.db.commit.assert_not_called()
    def test_stale(self):
        self.db.commit.side_effect=BackendRejected("40001");self.assertEqual(self.call()[1]["code"],"STALE_REVIEW");self.db.commit.assert_called_once()
    def test_timeout_no_commit(self):
        self.solver.side_effect=None;self.solver.return_value={"status":"UNKNOWN"};self.assertEqual(self.call()[1]["code"],"OPTIMIZATION_UNAVAILABLE");self.db.commit.assert_not_called()
    def test_tampered_solver(self):
        p=solve(snapshot());p["placements"][0]["space"]="999";self.solver.side_effect=None;self.solver.return_value=p
        self.assertEqual(self.call()[1]["code"],"INVALID_PLAN");self.db.commit.assert_not_called()
    def test_no_space(self):
        self.db.snapshot.return_value["spaces"][0]["capacity"]=1
        self.db.commit.return_value={"algorithm":"ILP","assigned":False,"confirmed":False}
        self.assertEqual(self.call()[1]["code"],"NO_WHOLE_SPACE")
        self.assertIsNone(self.db.commit.call_args.args[5])
    def test_identity_changed(self):
        self.identity.verify.side_effect=[ACTOR,PERSON]
        self.assertEqual(self.call()[0],401);self.db.commit.assert_not_called()
    def test_uncertain_commit_not_retried(self):
        self.db.commit.side_effect=TimeoutError("private details")
        status,r=self.call();self.assertEqual(status,503);self.assertEqual(r["code"],"OUTCOME_UNKNOWN");self.assertTrue(r["rescanRequired"]);self.db.commit.assert_called_once()
        self.assertNotIn("private",json.dumps(r))
    def test_invalid_receipt(self):
        self.db.commit.return_value["recorded_count"]=2
        self.assertEqual(self.call()[1]["code"],"OUTCOME_UNKNOWN")
    def test_wsgi_route_and_no_cache(self):
        body=json.dumps(BODY).encode();headers=[]
        result=make_wsgi(self.service)({"PATH_INFO":"/v1/ilp/arrival","REQUEST_METHOD":"POST","CONTENT_TYPE":"application/json","CONTENT_LENGTH":str(len(body)),"wsgi.input":io.BytesIO(body),"HTTP_AUTHORIZATION":TOKEN},lambda s,h:headers.extend([s,dict(h)]))
        self.assertEqual(headers[0],"200 OK");self.assertEqual(headers[1]["Cache-Control"],"no-store");self.assertTrue(json.loads(b"".join(result))["ok"])
    def test_auth_config(self):
        for url in ("http://test.supabase.co","https://test.supabase.co.evil.example","https://user@test.supabase.co","https://test.supabase.co:443"):
            with self.assertRaises(ValueError): SupabaseIdentity(url,"sb_publishable_fixture")
        with self.assertRaises(ValueError): SupabaseIdentity("https://test.supabase.co","sb_secret_fixture")
        verifier=SupabaseIdentity("https://test.supabase.co","sb_publishable_fixture")
        self.assertEqual(verifier.url,"https://test.supabase.co/auth/v1/user")
    def test_auth_http_identity_ignores_metadata(self):
        verifier=SupabaseIdentity("https://test.supabase.co","sb_publishable_fixture")
        verifier.opener=MagicMock()
        response=verifier.opener.open.return_value.__enter__.return_value
        response.status=200;response.read.return_value=json.dumps({"id":ACTOR,"user_metadata":{"role":"admin","id":PERSON}}).encode()
        self.assertEqual(verifier.verify("fixture-token",1),ACTOR)
        self.assertEqual(verifier.opener.open.call_args.args[0].get_header("Authorization"),"Bearer fixture-token")
if __name__=="__main__":unittest.main(verbosity=2)