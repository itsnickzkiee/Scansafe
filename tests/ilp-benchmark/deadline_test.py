import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"optimizer"))
from deadline import supervised_solve
class DeadlineTests(unittest.TestCase):
    def test_timeout_has_no_plan(self):
        result=supervised_solve({"revision":"test","households":[],"spaces":[]},1)
        self.assertEqual(result["status"],"UNKNOWN")
        self.assertFalse(result["autoCommitEligible"])
        self.assertNotIn("placements",result)
    def test_invalid_deadline(self):
        self.assertEqual(supervised_solve({},False)["status"],"INVALID_INPUT")
    def test_valid_worker(self):
        result=supervised_solve({"revision":"test","households":[],"spaces":[]},10000)
        self.assertEqual(result["status"],"OPTIMAL",result)
        self.assertEqual(result["placements"],[])
    def test_invalid_snapshot(self):
        result=supervised_solve({"revision":"test","households":[]},10000)
        self.assertEqual(result["status"],"INVALID_INPUT",result)
        self.assertNotIn("placements",result)
if __name__=="__main__":unittest.main()