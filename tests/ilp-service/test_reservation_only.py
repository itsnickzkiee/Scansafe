"""Isolated zero-arrival reservation objective; no database or Auth credentials."""
import copy,sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.ilp import solve
from engine.deadline import supervised_solve

def fixture():
 return {"revision":"reservation-only","households":[{"id":"7","size":5,"arrivals":0,"accessible":False,"eligible":True,"reserved":0}],"spaces":[
 {"id":"10","capacity":8,"reserved":0,"accessible":True,"overflow":False,"active":True},
 {"id":"20","capacity":8,"reserved":3,"accessible":False,"overflow":False,"active":True},
 {"id":"30","capacity":50,"reserved":0,"accessible":False,"overflow":True,"active":True}]}

class ReservationOnly(unittest.TestCase):
 def test_arrival_solver_still_rejects_zero(self):
  self.assertEqual(solve(fixture())["status"],"INVALID_INPUT")
 def test_reservation_whole_capacity_and_no_arrival_score(self):
  p=solve(fixture(),reservation_only=True)
  self.assertEqual(p["status"],"OPTIMAL")
  self.assertEqual(p["placements"],[{"household":"7","space":"20"}])
  self.assertEqual(p["reservedAfter"]["20"],8)
  self.assertEqual(p["score"][1],0)
 def test_accessibility_is_hard(self):
  d=fixture();d["households"][0]["accessible"]=True
  self.assertEqual(solve(d,reservation_only=True)["placements"],[{"household":"7","space":"10"}])
 def test_no_space_never_partial_reservation(self):
  d=fixture();d["households"][0]["size"]=51
  p=solve(d,reservation_only=True)
  self.assertEqual(p["placements"],[{"household":"7","space":None}])
  self.assertEqual(p["reservedAfter"]["20"],3)
 def test_multiple_households_and_positive_arrivals_rejected(self):
  d=fixture();d["households"].append({**d["households"][0],"id":"8"})
  self.assertEqual(solve(d,reservation_only=True)["status"],"INVALID_INPUT")
  d=fixture();d["households"][0]["arrivals"]=1
  self.assertEqual(solve(d,reservation_only=True)["status"],"INVALID_INPUT")
 def test_supervised_worker_explicit_contract(self):
  p=supervised_solve(fixture(),3000,reservation_only=True)
  self.assertEqual(p["status"],"OPTIMAL")
  self.assertEqual(p["score"][1],0)
  self.assertEqual(supervised_solve(fixture(),3000)["status"],"INVALID_INPUT")

if __name__=="__main__":unittest.main(verbosity=2)