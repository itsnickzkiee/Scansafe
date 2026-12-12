"""Reservation service and route tests; mock Auth/DB, actual CP-SAT."""
import json,sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.reservation_service import ReservationService
from engine.production_reservation import handle
from engine.production_arrival import HOST
from engine.ilp import solve
ACTOR="00000000-0000-4000-8000-000000000001"
REQUEST={"groupId":7,"operationId":2,"spaceId":1,"groupSize":5}
BODY=json.dumps(REQUEST).encode()
ENV={"VERCEL_ENV":"production","SCANSAFE_ILP_ACTIVATED":"true"}
HEAD={"Host":HOST,"Origin":"https://"+HOST,"Content-Type":"application/json","Content-Length":str(len(BODY)),"Authorization":"Bearer fixture.token"}
class Identity:
 def verify(self,token,timeout):return ACTOR
class Backend:
 def __init__(self):self.commits=[];self.size=5;self.recorded=0
 def reservation_snapshot(self,*args):
  return {"revision":"fixture","households":[{"id":"7","size":self.size,"arrivals":0,"accessible":False,"eligible":True,"reserved":0}],"spaces":[{"id":"1","capacity":10,"reserved":0,"accessible":False,"overflow":False,"active":True}]}
 def reservation_commit(self,*args):
  self.commits.append(args)
  return {"algorithm":"ILP","purpose":"reservation_only","assigned":True,"group_id":7,"operation_id":2,"space_id":1,"assignment_id":4,"reserved_capacity":5,"recorded_count":self.recorded}
class Limit:
 def acquire(self):return None
 def release(self):pass
class Tests(unittest.TestCase):
 def setUp(self):self.backend=Backend();self.service=ReservationService(Identity(),self.backend,solve)
 def test_zero_arrival_success(self):
  status,d=self.service.handle(HEAD["Authorization"],BODY)
  self.assertEqual(status,200);self.assertEqual(d["recorded_count"],0);self.assertEqual(len(self.backend.commits),1)
 def test_client_injection_and_wrong_size(self):
  for body in [json.dumps(REQUEST|{"actor":ACTOR}).encode(),json.dumps(REQUEST|{"groupSize":4}).encode(),b'{"groupId":7,"groupId":7}']:
   self.assertNotEqual(self.service.handle(HEAD["Authorization"],body)[0],200)
  self.assertEqual(self.backend.commits,[])
 def test_wrong_destination(self):
  status,_=self.service.handle(HEAD["Authorization"],json.dumps(REQUEST|{"spaceId":2}).encode())
  self.assertEqual(status,409);self.assertFalse(self.backend.commits)
 def test_no_false_attendance_receipt(self):
  self.backend.recorded=1
  status,d=self.service.handle(HEAD["Authorization"],BODY)
  self.assertEqual((status,d["code"]),(503,"OUTCOME_UNKNOWN"));self.assertEqual(len(self.backend.commits),1)
 def test_unproven_plan_not_committed(self):
  self.service.solver=lambda *a,**k:{"status":"FEASIBLE"}
  self.assertEqual(self.service.handle(HEAD["Authorization"],BODY)[0],503);self.assertFalse(self.backend.commits)
 def test_route_activation_boundary(self):
  for env,status in [({},503),({"VERCEL_ENV":"preview","SCANSAFE_ILP_ACTIVATED":"true"},503),(ENV,200)]:
   result=handle("POST","/v1/ilp/reservation",HEAD,lambda n:BODY,env,lambda e:self.service,Limit())
   self.assertEqual(result[0],status)
  self.assertEqual(len(self.backend.commits),1)
 def test_cross_origin_and_wrong_route_denied(self):
  self.assertEqual(handle("POST","/v1/ilp/reservation",HEAD|{"Origin":"https://other.vercel.app"},lambda n:BODY,ENV,lambda e:self.service,Limit())[0],403)
  self.assertEqual(handle("POST","/v1/ilp/arrival",HEAD,lambda n:BODY,ENV,lambda e:self.service,Limit())[0],404)
  self.assertFalse(self.backend.commits)
if __name__=="__main__":unittest.main(verbosity=2)