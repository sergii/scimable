import json, os, pathlib, socket, subprocess, threading, time, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer
import argparse
parser = argparse.ArgumentParser(description="Run an independent emulator against a disposable installed-gem host")
parser.add_argument("--output", required=True, type=pathlib.Path)
parser.add_argument("--ruby", default="ruby")
parser.add_argument("--gem-home", required=True, type=pathlib.Path)
parser.add_argument("--gem-path", required=True)
parser.add_argument("--binary", required=True, type=pathlib.Path)
args = parser.parse_args()
w = args.output.resolve()
w.mkdir(parents=True, exist_ok=False)
source = pathlib.Path(__file__).resolve().parent
ruby = runtime = args.ruby
env = dict(os.environ, RAILS_ENV='test', GEM_HOME=str(args.gem_home.resolve()), GEM_PATH=args.gem_path,
           SCIMABLE_TEST_PROBE_PATCH='0', SCIMABLE_TEST_OPTIONAL_ACTIVE='0')
for k in ('RUBYLIB','RUBYOPT','BUNDLE_GEMFILE','BUNDLE_BIN_PATH'): env.pop(k,None)
log=open(w/'host.log','w')
host=subprocess.Popen([ruby,str(source/'scim_host.rb')],cwd=w,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log,text=True,bufsize=1)
requests=[]
class Handler(BaseHTTPRequestHandler):
 def handle_request(self):
  try:
   body=self.rfile.read(int(self.headers.get('Content-Length','0'))).decode()
   payload={'url':f'http://127.0.0.1:{self.server.server_port}'+self.path,'method':self.command,'body':body,'headers':dict(self.headers)}
   host.stdin.write(json.dumps(payload)+'\n');host.stdin.flush()
   result=json.loads(host.stdout.readline())
   status=result['status']; resp=result['body'].encode()
   requests.append({'method':self.command,'path':self.path,'status':status,'body':body,'response':result['body']})
   self.send_response(status)
   for k,v in result['headers'].items():
    if k.lower() not in ['content-length','transfer-encoding','connection'] and isinstance(v,str): self.send_header(k,v)
   self.send_header('Content-Length',str(len(resp)));self.end_headers();self.wfile.write(resp)
  except Exception as e: self.send_error(500,str(e))
 do_GET=do_POST=do_PUT=do_PATCH=do_DELETE=handle_request
 def log_message(self,*args): pass
server=HTTPServer(('127.0.0.1',0),Handler)
threading.Thread(target=server.serve_forever,daemon=True).start()
with socket.socket() as s: s.bind(('127.0.0.1',0)); port=s.getsockname()[1]
mock=str(args.binary.resolve())
mlog=open(w/'mock.log','w')
p=subprocess.Popen([mock,'-addr',f'127.0.0.1:{port}','-data',''],cwd=w,stdout=mlog,stderr=mlog)
def request(url,body=None,headers=None):
 r=urllib.request.Request(url,data=json.dumps(body).encode() if body is not None else None,headers={'Content-Type':'application/json',**(headers or {})})
 try:
  with urllib.request.urlopen(r,timeout=30) as resp: return resp.status,resp.read().decode()
 except urllib.error.HTTPError as e: return e.code,e.read().decode()
try:
 for i in range(80):
  try:
   status,body=request(f'http://127.0.0.1:{port}/api/tenants')
   if status==200: break
  except OSError: time.sleep(.2)
 else: raise RuntimeError('emulator readiness failed')
 base=f'http://127.0.0.1:{server.server_port}/identity/scim'
 print('host health',request(f'http://127.0.0.1:{server.server_port}/health'),flush=True)
 for flavor,token in [('okta','a'),('entra','b')]:
  target=f'http://127.0.0.1:{port}/api/tenants/{flavor}/scim-targets'
  status,body=request(target,{'name':'scimable','baseUrl':base,'token':token,'flavor':flavor})
  print(flavor,'register',status,body[:900],flush=True)
  if status not in (200,201): raise RuntimeError(f'{flavor} registration failed: {status}')
  status,body=request(target+'/scimable/conformance',{'flavor':flavor})
  (w/(flavor+'-conformance.json')).write_text(body)
  if status != 200: raise RuntimeError(f'{flavor} conformance HTTP {status}')
  print(flavor,'conformance HTTP',status,body[:10000],flush=True)
finally:
 (w/'http-requests.json').write_text(json.dumps(requests,indent=2))
 server.shutdown();server.server_close();host.terminate();p.terminate();host.wait(timeout=5);p.wait(timeout=5);log.close();mlog.close()
