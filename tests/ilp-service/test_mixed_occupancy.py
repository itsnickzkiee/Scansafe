"""Solver-level mixed occupancy regression, synthetic ledger only.
Does not execute PostgreSQL lifecycle functions or activate split writes.
"""
import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"frontend"))
from engine.ilp import solve

def case(size=3,access=False,reservation=False,split=True):
 rows=[("whole","1","10",2)]
 if split:rows.extend([("split","2","10",2),("split","2","20",1)])
 spaces=[{"id":"10","capacity":6,"reserved":0,"active":True,"accessible":False,"overflow":False},
 {"id":"20","capacity":4,"reserved":0,"active":True,"accessible":True,"overflow":False},
 {"id":"30","capacity":8,"reserved":0,"active":True,"accessible":True,"overflow":True}]
 for s in spaces:s["reserved"]=sum(n for _,_,sid,n in rows if sid==s["id"])
 return {"revision":"mixed-fixture","households":[{"id":"9","size":size,"arrivals":0 if reservation else 1,"accessible":access,"eligible":True,"reserved":0}],"spaces":spaces}

class MixedOccupancy(unittest.TestCase):
 def plan(self,**kw):
  snapshot=case(**kw)
  r=solve(snapshot,reservation_only=kw.get("reservation",False))
  self.assertEqual(r["status"],"OPTIMAL")
  return r,snapshot
 def test_whole_and_split_share_capacity(self):
  r,s=self.plan()
  self.assertEqual([x["reserved"] for x in s["spaces"]],[4,1,0])
  self.assertEqual(r["placements"],[{"household":"9","space":"20"}])
  self.assertEqual(r["reservedAfter"],{"10":4,"20":4,"30":0})
 def test_reservation_only_same_capacity(self):
  r,_=self.plan(reservation=True)
  self.assertEqual(r["placements"],[{"household":"9","space":"20"}])
  self.assertEqual(r["score"][1],0)
 def test_accessibility_and_overflow(self):
  r,_=self.plan(size=4,access=True)
  self.assertEqual(r["placements"],[{"household":"9","space":"30"}])
 def test_no_space_no_partial_placement(self):
  r,s=self.plan(size=9)
  self.assertEqual(r["placements"],[{"household":"9","space":None}])
  self.assertEqual(r["reservedAfter"],{x["id"]:x["reserved"] for x in s["spaces"]})
 def test_release_of_split_slots_changes_plan(self):
  r,_=self.plan(split=False)
  self.assertEqual(r["placements"],[{"household":"9","space":"10"}])
 def test_overbooked_snapshot_rejected(self):
  s=case();s["spaces"][0]["reserved"]=7
  self.assertEqual(solve(s)["status"],"INVALID_INPUT")
 def test_preexisting_reservation_not_reallocated(self):
  s=case();s["households"][0]["reserved"]=1
  self.assertEqual(solve(s)["status"],"INVALID_INPUT")
 def test_inactive_shelter_excluded(self):
  s=case();s["spaces"][1]["active"]=False
  self.assertEqual(solve(s)["placements"],[{"household":"9","space":"30"}])

if __name__=="__main__":unittest.main(verbosity=2)