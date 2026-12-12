"""Real loopback HTTP response framing test; never contacts a cloud database."""
import importlib.util,sys,threading,unittest
from pathlib import Path
from http.server import ThreadingHTTPServer
from urllib.request import urlopen
from urllib.error import HTTPError
from unittest.mock import patch
root=Path(__file__).resolve().parents[2]/"frontend"
sys.path.insert(0,str(root))
spec=importlib.util.spec_from_file_location("arrival_http",root/"api"/"ilp-arrival.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
class Test(unittest.TestCase):
 def test_http_response(self):
  with patch.object(m,"handle",return_value=(405,{"ok":False,"code":"METHOD_NOT_ALLOWED"})):
   server=ThreadingHTTPServer(("127.0.0.1",0),m.handler)
   thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
   try:
    with self.assertRaises(HTTPError) as e:
     urlopen("http://127.0.0.1:"+str(server.server_port)+"/v1/ilp/arrival",timeout=5)
    self.assertEqual(e.exception.code,405)
    self.assertEqual(e.exception.headers["Cache-Control"],"no-store")
    self.assertEqual(e.exception.read(),b'{"ok":false,"code":"METHOD_NOT_ALLOWED"}')
    e.exception.close()
   finally:
    server.shutdown();server.server_close();thread.join(5)
if __name__=="__main__":unittest.main(verbosity=2)