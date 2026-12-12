"""Boundary tests; no real database credentials or network."""
import json,sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.preview_arrival import handle, ALIAS, BRANCH
BODY=json.dumps({"barcode":"SYNTHETIC","reviewToken":"0"*32,"personIds":["00000000-0000-4000-8000-000000000001"]}).encode()
ENV={"VERCEL_ENV":"preview","VERCEL_GIT_COMMIT_REF":BRANCH,"VERCEL_URL":"scansafe-evacuation-system-test-rominick.vercel.app"}
HEADERS={"Host":ALIAS,"Origin":"https://"+ALIAS,"Content-Type":"application/json","Content-Length":str(len(BODY)),"Authorization":"Bearer fixture.token"}
class Limit:
    def __init__(self,denied=None):self.denied=denied;self.released=0
    def acquire(self):return self.denied
    def release(self):self.released+=1
class Service:
    def __init__(self,calls):self.calls=calls
    def handle(self,auth,body):
        self.calls.append((auth,body));return 200,{"ok":True}
class Tests(unittest.TestCase):
    def run_case(self,method="POST",path="/v1/ilp/arrival",headers=None,env=None,body=BODY,denied=None):
        calls=[];limit=Limit(denied)
        def factory(e):return Service(calls)
        status,out=handle(method,path,HEADERS if headers is None else headers,lambda n:body,ENV if env is None else env,factory,limit)
        return status,out,calls,limit.released
    def test_valid_boundary(self):
        for path in ("/v1/ilp/arrival","/api/ilp-arrival"):
            s,o,c,r=self.run_case(path=path);self.assertEqual((s,c,r),(200,[(HEADERS["Authorization"],BODY)],1))
    def test_wrong_environment(self):
        for e in ({**ENV,"VERCEL_ENV":"production"},{**ENV,"VERCEL_GIT_COMMIT_REF":"main"},{**ENV,"VERCEL_URL":"other.vercel.app"}):
            self.assertEqual(self.run_case(env=e)[0],404)
    def test_no_get_or_query(self):
        self.assertEqual(self.run_case(method="GET")[0],405)
        self.assertEqual(self.run_case(path="/v1/ilp/arrival?anything=1")[0],404)
    def test_cross_origin(self):
        for h in ({"Origin":"https://evil.example"},{"Host":"other.example"},{"Sec-Fetch-Site":"cross-site"}):
            self.assertEqual(self.run_case(headers={**HEADERS,**h})[0],403)
    def test_missing_token(self):
        h={**HEADERS,"Authorization":""};self.assertEqual(self.run_case(headers=h)[0],401)
    def test_invalid_body_headers(self):
        for h,status in (({"Content-Type":"text/plain"},415),({"Content-Length":"99999"},400),({"Transfer-Encoding":"chunked"},400),({"Content-Encoding":"gzip"},400)):
            self.assertEqual(self.run_case(headers={**HEADERS,**h})[0],status)
    def test_extra_actor_denied(self):
        b=json.dumps({**json.loads(BODY),"actor":"fixture"}).encode()
        s,o,c,r=self.run_case(headers={**HEADERS,"Content-Length":str(len(b))},body=b)
        self.assertEqual((s,c,r),(400,[],1))
    def test_admission_rejection(self):
        for reason,status in (("BUSY",503),("RATE_LIMITED",429)):
            self.assertEqual(self.run_case(denied=reason)[0],status)
    def test_no_service_on_truncated_body(self):
        s,o,c,r=self.run_case(body=b"{}");self.assertEqual((s,c,r),(400,[],1))
if __name__=="__main__":unittest.main(verbosity=2)