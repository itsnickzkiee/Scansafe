"""Production activation boundary tests. No actual credentials or DB writes."""
import sys,json,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.production_arrival import handle,HOST
from engine.cloud_adapter import REF,ROLE,CloudBackend,SessionIdentity
BODY=json.dumps({"barcode":"FIXTURE","reviewToken":"a"*32,"personIds":["00000000-0000-4000-8000-000000000001"]}).encode()
ENV={"VERCEL_ENV":"production","SCANSAFE_ILP_ACTIVATED":"true"}
HEADERS={"Host":HOST,"Origin":"https://"+HOST,"Content-Type":"application/json","Content-Length":str(len(BODY)),"Authorization":"Bearer fixture.token"}
class Limit:
 def acquire(self):return None
 def release(self):pass
class Tests(unittest.TestCase):
 def run_case(self,env,headers=HEADERS,method="POST",path="/v1/ilp/arrival"):
  calls=[]
  class Service:
   def handle(self,auth,body):calls.append((auth,body));return 200,{"ok":True}
  result=handle(method,path,headers,lambda n:BODY,env,lambda e:Service(),Limit())
  return result[0],calls
 def test_disabled_and_preview_never_dispatch(self):
  for env in ({},{"VERCEL_ENV":"production"},{"VERCEL_ENV":"preview","SCANSAFE_ILP_ACTIVATED":"true"}):
   self.assertEqual(self.run_case(env),(503,[]))
 def test_enabled_dispatches_once(self):
  self.assertEqual(self.run_case(ENV),(200,[(HEADERS["Authorization"],BODY)]))
 def test_host_origin_method_and_auth(self):
  for h in ({"Host":"other.vercel.app"},{"Origin":"https://other.vercel.app"},{"Sec-Fetch-Site":"cross-site"}):
   self.assertEqual(self.run_case(ENV,HEADERS|h),(403,[]))
  self.assertEqual(self.run_case(ENV,HEADERS|{"Authorization":""}),(401,[]))
  self.assertEqual(self.run_case(ENV,method="GET"),(405,[]))
 def test_no_ambient_or_staging_credentials(self):
  self.assertEqual(REF,"qsqcicxryimijulkcgkq")
  self.assertEqual(ROLE,"scansafe_ilp_service")
  identity=SessionIdentity("sb_publishable_fixture_only")
  for env in ({},ENV,ENV|{"PGHOST":"other"},ENV|{"SCANSAFE_ILP_STAGING_DB_PASSWORD":"x"*64}):
   with self.assertRaises(ValueError):CloudBackend(identity,env,lambda **kw:self.fail("Unexpected connection"))
if __name__=="__main__":unittest.main(verbosity=2)