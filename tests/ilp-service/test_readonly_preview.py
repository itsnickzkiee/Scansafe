import json,sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.readonly_preview import evaluate,BASE
UID="00000000-0000-4000-8000-000000000001"
ENV={"VERCEL_ENV":"production","VITE_SUPABASE_URL":BASE,"VITE_SUPABASE_ANON_KEY":"sb_publishable_fixture_only"}
def body(**kw):return json.dumps(dict(mode="fictional",size=5,arrivals=3,accessible=False)|kw).encode()
class Tests(unittest.TestCase):
 def api(self,role="admin",consistent=True):
  def call(path,key,token,data=None):
   if path=="/auth/v1/user":return {"id":UID}
   if path.endswith("get_my_profile"):return [{"id":UID,"role":role}]
   if path.endswith("get_scansafe_reservation_snapshot"):return {"viewer_id":UID,"consistent":consistent,"active_operation_count":1,"operation_id":1,"split_reserved":0,"reserved_slots":0,"spaces":[dict(space_id=1,shelter_id=1,space_code="S1",space_type="hallway",status="available",is_primary=True,accessible=False,capacity=3,current_occupancy=0,reserved_slots=0,whole_slots=0,split_slots=0,mismatch=False),dict(space_id=2,shelter_id=1,space_code="S2",space_type="hallway",status="available",is_primary=True,accessible=True,capacity=5,current_occupancy=0,reserved_slots=0,whole_slots=0,split_slots=0,mismatch=False)]}
   if path.startswith("/rest/v1/shelters?"):return [{"shelter_id":1,"status":"active"}]
   raise AssertionError("Unexpected API request")
  return call
 def test_actual_solver(self):
  status,out=evaluate(body(),"Bearer fixture",ENV,self.api())
  self.assertEqual(status,200,out);self.assertEqual(out["space"],"Test space B");self.assertEqual(out["slotsWouldReserve"],5);self.assertEqual(out["arrivalsWouldRecord"],3);self.assertFalse(out["writesEnabled"])
 def test_live_mock(self):
  status,out=evaluate(body(mode="live"),"Bearer fixture",ENV,self.api())
  self.assertEqual(status,200,out);self.assertEqual(out["space"],"S2")
 def test_no_space(self):
  status,out=evaluate(body(size=6),"Bearer fixture",ENV,self.api());self.assertEqual(status,200,out);self.assertIsNone(out["space"]);self.assertEqual(out["slotsWouldReserve"],0)
 def test_nonadmin(self):
  self.assertEqual(evaluate(body(),"Bearer fixture",ENV,self.api("staff"))[0],403)
  self.assertEqual(evaluate(body(),"Bearer fixture",ENV,self.api("evacuee"))[0],403)
 def test_bad_input(self):
  for b in (body(size=2),body(accessible="true"),body(actor=UID),body(size=51)):
   self.assertEqual(evaluate(b,"Bearer fixture",ENV,self.api())[0],400)
 def test_no_auth_or_wrong_env(self):
  self.assertEqual(evaluate(body(),None,ENV,self.api())[0],401)
  self.assertEqual(evaluate(body(),"Bearer fixture",ENV|{"VERCEL_ENV":"preview"},self.api())[0],404)
 def test_unreconciled(self):
  self.assertEqual(evaluate(body(mode="live"),"Bearer fixture",ENV,self.api(consistent=False))[0],409)
 def test_nonoptimal(self):
  self.assertEqual(evaluate(body(),"Bearer fixture",ENV,self.api(),lambda *_:{"status":"UNKNOWN"})[0],503)
if __name__=="__main__":unittest.main(verbosity=2)