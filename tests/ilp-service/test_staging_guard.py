import io,json,sys,threading,unittest
from pathlib import Path
from unittest.mock import Mock
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"optimizer"))
from staging_guard import StagingConfig,make_staging_wsgi,LIVE_SCANSAFE_REF

REF="a"*20
ORIGIN="https://staging.example.invalid"
class Tests(unittest.TestCase):
    def setUp(self):
        self.config=StagingConfig(REF,ORIGIN,1,2)
        self.service=Mock()
        self.service.backend.project_ref=REF
        self.service.identity.url=self.config.project_url+"/auth/v1/user"
        self.service.handle.return_value=(200,{"ok":True})
        self.now=0
        self.app=make_staging_wsgi(self.service,self.config,clock=lambda:self.now)
    def request(self,**changes):
        e={"PATH_INFO":"/v1/ilp/arrival","REQUEST_METHOD":"POST","CONTENT_TYPE":"application/json","CONTENT_LENGTH":"2","wsgi.input":io.BytesIO(b"{}"),"HTTP_AUTHORIZATION":"Bearer fixture-token","wsgi.url_scheme":"https","HTTP_ORIGIN":ORIGIN}
        e.update(changes);headers=[]
        payload=self.app(e,lambda s,h:headers.extend([s,dict(h)]))
        return int(headers[0].split()[0]),json.loads(b"".join(payload)),headers[1]
    def test_live_project_blocked(self):
        with self.assertRaises(ValueError):StagingConfig(LIVE_SCANSAFE_REF,ORIGIN)
    def test_wrong_project_rejected(self):
        self.service.backend.project_ref="b"*20
        with self.assertRaises(ValueError):make_staging_wsgi(self.service,self.config)
    def test_wrong_auth_project_rejected(self):
        self.service.identity.url="https://"+"b"*20+".supabase.co/auth/v1/user"
        with self.assertRaises(ValueError):make_staging_wsgi(self.service,self.config)
    def test_origin_and_config_validation(self):
        for origin in ("http://example.invalid","https://user@example.invalid","https://example.invalid/path","https://example.invalid:443","*"):
            with self.assertRaises(ValueError):StagingConfig(REF,origin)
        with self.assertRaises(ValueError):StagingConfig(REF,ORIGIN,True,30)
    def test_reject_http_and_cross_origin(self):
        self.assertEqual(self.request(**{"wsgi.url_scheme":"http"})[1]["code"],"TLS_REQUIRED")
        self.assertEqual(self.request(HTTP_ORIGIN="https://other.example.invalid")[1]["code"],"ORIGIN_DENIED")
        self.assertEqual(self.request(HTTP_SEC_FETCH_SITE="cross-site")[1]["code"],"ORIGIN_DENIED")
        self.service.handle.assert_not_called()
    def test_invalid_body_before_service(self):
        for n in ("","-1","0","16385","000002","1e2"):
            self.assertEqual(self.request(CONTENT_LENGTH=n)[0],400)
        self.assertEqual(self.request(HTTP_TRANSFER_ENCODING="chunked")[0],400)
        self.service.handle.assert_not_called()
    def test_rate_limit_and_refill(self):
        self.assertEqual(self.request()[0],200)
        self.assertEqual(self.request()[0],200)
        status,r,headers=self.request()
        self.assertEqual((status,r["code"]),(429,"RATE_LIMITED"))
        self.assertEqual(headers["Retry-After"],"30")
        self.assertEqual(headers["Cache-Control"],"no-store")
        self.now=30
        self.assertEqual(self.request()[0],200)
        self.assertEqual(self.service.handle.call_count,3)
    def test_real_thread_contention(self):
        entered=threading.Event();release=threading.Event();results=[]
        def slow(*args):
            entered.set()
            if not release.wait(5):raise RuntimeError("Fixture timed out")
            return 200,{"ok":True}
        self.service.handle.side_effect=slow
        thread=threading.Thread(target=lambda:results.append(self.request()))
        thread.start()
        try:
            self.assertTrue(entered.wait(5))
            status,r,headers=self.request()
            self.assertEqual((status,r["code"]),(503,"BUSY"))
            self.assertEqual(headers["Retry-After"],"1")
        finally:
            release.set();thread.join(5)
        self.assertFalse(thread.is_alive())
        self.assertEqual(results[0][0],200)
        self.assertEqual(self.request()[0],200)
    def test_slots_released_on_exception(self):
        self.service.handle.side_effect=RuntimeError("fixture")
        with self.assertRaises(RuntimeError):self.request()
        self.service.handle.side_effect=None
        self.assertEqual(self.request()[0],200)
if __name__=="__main__":unittest.main(verbosity=2)