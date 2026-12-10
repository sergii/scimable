import collections, http.client, json, os, pathlib, subprocess, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import quote
import socket, time, urllib.request, urllib.error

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
log = (w/'entra-host.log').open('w')
host = subprocess.Popen([runtime,str(source/'scim_host.rb')], cwd=w, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, text=True,bufsize=1)
trace=[]
class Handler(BaseHTTPRequestHandler):
 def handle_request(self):
  body=self.rfile.read(int(self.headers.get('Content-Length','0'))).decode()
  req={'url':f'http://127.0.0.1:{self.server.server_port}'+self.path,'method':self.command,'body':body,'headers':dict(self.headers)}
  host.stdin.write(json.dumps(req)+'\n');host.stdin.flush()
  result=json.loads(host.stdout.readline());response=result['body'].encode()
  trace.append({'method':self.command,'path':self.path,'status':result['status'],'body':body,'response':result['body']})
  self.send_response(result['status'])
  for k,v in result['headers'].items():
   if k.lower() not in ('content-length','transfer-encoding','connection') and isinstance(v,str): self.send_header(k,v)
  self.send_header('Content-Length',str(len(response)));self.end_headers();self.wfile.write(response)
 do_GET=do_POST=do_PUT=do_PATCH=do_DELETE=do_OPTIONS=do_HEAD=handle_request
 def log_message(self,*args): pass
server=HTTPServer(('127.0.0.1',0),Handler)
threading.Thread(target=server.serve_forever,daemon=True).start()

with socket.socket() as sock:
 sock.bind(('127.0.0.1',0)); port=sock.getsockname()[1]
origin=f'http://127.0.0.1:{port}'
base=f'http://127.0.0.1:{server.server_port}/identity/scim'
log2=(w/'entra-process.log').open('w')
emu=subprocess.Popen([str(args.binary.resolve())],cwd=w,env=dict(os.environ,HOST='127.0.0.1',PORT=str(port),ORIGIN_MODE='compat',TLS_ENABLED='false',ENTRA_DATA_DIR='',SEED_ON_START='true'),stdout=log2,stderr=log2)
results=[]
def req(url, method='GET', body=None, token=None):
 r=urllib.request.Request(url,method=method,data=json.dumps(body).encode() if body is not None else None,headers={'Content-Type':'application/json',**({'Authorization':'Bearer '+token} if token else {})})
 try:
  with urllib.request.urlopen(r,timeout=20) as resp: status, raw=resp.status,resp.read()
 except urllib.error.HTTPError as exc: status,raw=exc.code,exc.read()
 try: value=json.loads(raw) if raw else {}
 except ValueError: value={'raw':raw.decode(errors='replace')}
 return status,value
def check(name, passed, details=None):
 results.append({'name':name,'passed':bool(passed),'details':details}); print('PASS' if passed else 'FAIL',name, json.dumps(details)[:800],flush=True)
try:
 for i in range(80):
  if emu.poll() is not None: raise RuntimeError('emulator exited')
  try:
   status,health=req(origin+'/health')
   if status==200: break
  except OSError: time.sleep(.2)
 else: raise RuntimeError('emulator readiness failed')
 check('emulator health',status==200,health)
 status,src=req(origin+'/scim/v2/Users',token='scim-secret-token')
 source={u['userName']:u for u in src.get('Resources',[]) if u.get('active') is not False}
 check('seeded enabled users available',status==200 and bool(source),list(source))
 status,value=req(origin+'/admin/api/scim/target','POST',{'endpoint':base,'token':'a'})
 check('target registration',status==200,status)
 status,full=req(origin+'/admin/api/scim/sync','POST',{'mode':'full'})
 check('full sync executed without errors',status==200 and full.get('created',0)>0 and not full.get('errors'),full)
 status,rows=req(base+'/Users',token='a'); target={u['userName']:u for u in rows.get('Resources',[])}
 check('enabled directory users match target',status==200 and set(target)==set(source),{'expected':sorted(source),'actual':sorted(target)})
 check('externalId correlation',bool(source) and all(target.get(name,{}).get('externalId')==u['id'] for name,u in source.items()))
 status,srcg=req(origin+'/scim/v2/Groups',token='scim-secret-token')
 status2,tgtg=req(base+'/Groups',token='a')
 check('group names synchronized',status==status2==200 and bool(srcg.get('Resources')) and {g['displayName'] for g in srcg['Resources']}=={g['displayName'] for g in tgtg.get('Resources',[])},{'source':len(srcg.get('Resources',[])),'target':len(tgtg.get('Resources',[]))})
 if source:
  upn=next(iter(source)); sid=source[upn]['id']
  status,update=req(origin+'/admin/api/users/'+sid,'PATCH',{'displayName':'Updated Synthetic User'})
  check('source user update',status==200,status)
  status,delta=req(origin+'/admin/api/scim/sync','POST',{'mode':'incremental'})
  status2,rows=req(base+'/Users',token='a'); current=next((u for u in rows.get('Resources',[]) if u['userName']==upn),{})
  check('incremental update keeps SCIM id and updates name',status==status2==200 and current.get('id')==target.get(upn,{}).get('id') and current.get('displayName')=='Updated Synthetic User',{'sync':delta,'displayName':current.get('displayName')})
  status,update=req(origin+'/admin/api/users/'+sid,'PATCH',{'accountEnabled':False})
  check('source user disabled',status==200,status)
  status,delta=req(origin+'/admin/api/scim/sync','POST',{'mode':'incremental'})
  status2,rows=req(base+'/Users',token='a'); current=next((u for u in rows.get('Resources',[]) if u['userName']==upn),{})
  check('incremental deactivation',status==status2==200 and bool(current) and current.get('active') is False,{'sync':delta,'active':current.get('active')})
 status,trail=req(origin+'/admin/api/scim/log')
 # The upstream log may contain the synthetic bearer; only retain response actions.
 actions=sorted({e.get('action','') for e in trail.get('value',[])})
 check('provisioning trail records probes and creates',status==200 and {'probe','create'}.issubset(actions),actions)
 print('SUMMARY',sum(r['passed'] for r in results),'/',len(results),flush=True)
finally:
 (w/'entra-results.json').write_text(json.dumps(results,indent=2));(w/'entra-http-trace.json').write_text(json.dumps(trace,indent=2))
 server.shutdown();server.server_close();host.terminate();emu.terminate();host.wait(timeout=5);emu.wait(timeout=5);log.close();log2.close()
