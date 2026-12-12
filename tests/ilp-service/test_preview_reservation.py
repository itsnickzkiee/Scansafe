import sys,json,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'frontend'))
from engine.preview_reservation import handle
from engine.preview_arrival import ALIAS
from engine.reservation_service import ReservationService
from engine.arrival_service import BackendRejected
from engine.ilp import solve
ENV={'VERCEL_ENV':'preview','VERCEL_GIT_COMMIT_REF':'ilp-cloud-preview','VERCEL_URL':'scansafe-evacuation-system-test-rominick.vercel.app'}
REQUEST={'groupId':1,'operationId':1,'spaceId':1,'groupSize':5}
class Limit:
    def acquire(self):return None
    def release(self):pass
class Identity:
    def verify(self,*args):return '00000000-0000-4000-8000-000000000001'
class Backend:
    def __init__(self):self.commits=0;self.reject=None
    def reservation_snapshot(self,*args):
        if self.reject:raise BackendRejected(self.reject)
        return {'revision':'fixture','households':[{'id':'1','size':5,'arrivals':0,'accessible':False,'eligible':True,'reserved':0}],'spaces':[{'id':'1','capacity':5,'reserved':0,'accessible':False,'overflow':False,'active':True}]}
    def reservation_commit(self,*args):
        self.commits+=1
        return {'algorithm':'ILP','purpose':'reservation_only','assigned':True,'group_id':1,'operation_id':1,'space_id':1,'assignment_id':2,'reserved_capacity':5,'recorded_count':0}
class Tests(unittest.TestCase):
    def setUp(self):self.backend=Backend();self.service=ReservationService(Identity(),self.backend,solve)
    def call(self,request=REQUEST,env=ENV,extra=None):
        body=json.dumps(request).encode()
        headers={'Host':ALIAS,'Origin':'https://'+ALIAS,'Authorization':'Bearer fixture.token','Content-Type':'application/json','Content-Length':str(len(body))}
        headers.update(extra or {})
        return handle('POST','/v1/ilp/reservation',headers,lambda n:body,env,lambda e:self.service,Limit())
    def test_zero_arrivals(self):
        status,d=self.call()
        self.assertEqual(status,200);self.assertEqual(d['recorded_count'],0);self.assertEqual(self.backend.commits,1)
    def test_wrong_fixture(self):
        self.assertEqual(self.call(REQUEST|{'groupId':2})[0],403);self.assertEqual(self.backend.commits,0)
    def test_production_denied(self):
        self.assertEqual(self.call(env=ENV|{'VERCEL_ENV':'production'})[0],404);self.assertEqual(self.backend.commits,0)
    def test_cross_site_denied(self):
        self.assertEqual(self.call(extra={'Origin':'https://other.example'})[0],403)
    def test_missing_auth(self):
        self.assertEqual(self.call(extra={'Authorization':''})[0],401)
    def test_existing_reservation_rejection(self):
        self.backend.reject='40001'
        self.assertEqual(self.call()[0],409);self.assertEqual(self.backend.commits,0)
    def test_unauthorized(self):
        self.backend.reject='42501'
        self.assertEqual(self.call()[0],403);self.assertEqual(self.backend.commits,0)
if __name__=='__main__':unittest.main()
