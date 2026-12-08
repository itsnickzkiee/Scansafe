import unittest
from datetime import datetime,timezone
from textbee_readiness import assess
NOW=datetime(2026,12,8,6,tzinfo=timezone.utc)
GOOD={"enabled":True,"heartbeatEnabled":True,"heartbeatIntervalMinutes":30,"lastHeartbeat":"2026-12-08T05:50:00Z","networkInfo":{"networkType":"wifi"},"simInfo":{"sims":[{"serviceState":"IN_SERVICE"}]}}
class ReadinessTest(unittest.TestCase):
    def test_healthy(self):
        self.assertEqual(assess(GOOD,NOW)["readiness"],"HEALTH_FIELDS_OK")
    def test_stale(self):
        self.assertEqual(assess({**GOOD,"lastHeartbeat":"2026-12-08T04:00:00Z"},NOW)["readiness"],"REVIEW_REQUIRED")
    def test_future(self):
        self.assertEqual(assess({**GOOD,"lastHeartbeat":"2026-12-08T07:00:00Z"},NOW)["readiness"],"REVIEW_REQUIRED")
    def test_disabled(self):
        self.assertEqual(assess({**GOOD,"enabled":False},NOW)["readiness"],"REVIEW_REQUIRED")
    def test_sim(self):
        self.assertEqual(assess({**GOOD,"simInfo":{"sims":[]}},NOW)["readiness"],"REVIEW_REQUIRED")
    def test_network(self):
        self.assertEqual(assess({**GOOD,"networkInfo":{"networkType":"none"}},NOW)["readiness"],"REVIEW_REQUIRED")
    def test_missing(self):
        self.assertEqual(assess({},NOW)["readiness"],"REVIEW_REQUIRED")
if __name__=="__main__": unittest.main(verbosity=2)
