"""Unauthenticated browser smoke checks; local static builds only."""
from pathlib import Path
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os, subprocess, tempfile, threading, functools
root = Path(__file__).resolve().parents[1]
edge = Path(os.environ.get('ProgramFiles', r'C:\Program Files')) / 'Google/Chrome/Application/chrome.exe'
if not edge.exists():
    raise SystemExit('Edge not found')
class Handler(SimpleHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        if self.path.split('?')[0] in ('/', '/index.html'):
            page=Path(self.directory,'index.html').read_text(encoding='utf-8')
            hook='<script>addEventListener("error",e=>{document.documentElement.setAttribute("data-smoke-error",String(e.message||"resource load failure").slice(0,200))},true);addEventListener("unhandledrejection",e=>{document.documentElement.setAttribute("data-smoke-error",String(e.reason?.message||"Promise rejection").slice(0,200))})</script>'
            data=page.replace('<head>','<head>'+hook).encode('utf-8')
            self.send_response(200)
            self.send_header('Content-Type','text/html; charset=utf-8')
            self.send_header('Content-Length',str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        else: super().do_GET()
for name in ('dist','dist-android'):
    handler=functools.partial(Handler,directory=str(root/name))
    server=ThreadingHTTPServer(('127.0.0.1',0),handler)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        for route,label,width,height in [('/', 'Login to ScanSafe', 1280,800),('/#/register','Create evacuee account',390,844),('/#/app/settings','Login to ScanSafe',390,844),('/#/evacuee','Login to ScanSafe',390,844)]:
            with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
                cmd=[str(edge),'--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--disable-background-networking','--proxy-server=http://127.0.0.1:9','--proxy-bypass-list=127.0.0.1','--user-data-dir='+profile,'--window-size=%d,%d'%(width,height),'--virtual-time-budget=8000','--dump-dom',f'http://127.0.0.1:{server.server_port}{route}']
                result=subprocess.run(cmd,capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=35)
                if result.returncode!=0 or label not in result.stdout or 'Unable to open this module' in result.stdout:
                    print('DOM length:',len(result.stdout),'DOM tail:',result.stdout[-1200:],'stderr tail:',result.stderr[-1200:],flush=True); raise RuntimeError(f'{name} {route}: expected page not rendered; exit {result.returncode}')
                print(f'PASS {name} {route} {width}x{height}',flush=True)
    finally:
        server.shutdown()
        server.server_close()
print('8 public browser smoke checks passed.')



