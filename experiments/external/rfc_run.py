from contextlib import nullcontext
import argparse
import collections, http.client, json, os, pathlib, subprocess, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import quote
from scim2_client.engines.wsgi import WSGISCIMClient
from scim2_tester import iter_check_server
from scim2_tester_fixtures import valid_group_members

parser = argparse.ArgumentParser(description="Run pinned RFC tester against a disposable installed-gem host")
parser.add_argument("--mode", choices=("raw", "adapted"), required=True)
parser.add_argument("--output", type=pathlib.Path, required=True)
parser.add_argument("--ruby", default="ruby")
parser.add_argument("--probe-patch", action="store_true", help="Diagnostic only: advertise PATCH in the disposable host")
parser.add_argument("--generic", action="store_true", help="Route the disposable host through generic filter and PATCH adapters")
parser.add_argument("--optional-active", action="store_true", help="Opt-in host contract with unassigned active; missing status never grants access")
parser.add_argument("--gem-home", required=True, type=pathlib.Path)
parser.add_argument("--gem-path", required=True)
args = parser.parse_args()
w = args.output.resolve()
w.mkdir(parents=True, exist_ok=False)
source = pathlib.Path(__file__).resolve().parent
runtime = args.ruby
env = dict(os.environ, RAILS_ENV='test', GEM_HOME=str(args.gem_home.resolve()), GEM_PATH=args.gem_path)
env['SCIMABLE_TEST_GENERIC'] = '1' if args.generic else '0'
env['SCIMABLE_TEST_PROBE_PATCH'] = '1' if args.probe_patch or args.generic else '0'
env['SCIMABLE_TEST_OPTIONAL_ACTIVE'] = '1' if args.optional_active else '0'
for key in ('RUBYLIB','RUBYOPT','BUNDLE_GEMFILE','BUNDLE_BIN_PATH'): env.pop(key,None)
log = (w/'rfc-host.log').open('w')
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
# The official WSGI client prepares the requests; this adapter forwards them
# unmodified to the loopback HTTP bridge (no redirects or external network).
def forward(environ,start_response):
 path=quote(environ['PATH_INFO'].encode('latin-1'),safe='/:@!$&\'()*+,;=-._~')
 if environ['QUERY_STRING']: path += '?'+environ['QUERY_STRING']
 headers={k[5:].replace('_','-'):v for k,v in environ.items() if k.startswith('HTTP_')}
 for k in ('CONTENT_TYPE','CONTENT_LENGTH'):
  if k in environ: headers[k.replace('_','-')]=environ[k]
 body=environ['wsgi.input'].read()
 conn=http.client.HTTPConnection('127.0.0.1',server.server_port,timeout=15)
 try:
  conn.request(environ['REQUEST_METHOD'],path,body=body,headers=headers)
  resp=conn.getresponse(); data=resp.read(); start_response(f'{resp.status} {resp.reason}',resp.getheaders());return [data]
 finally: conn.close()

def generic_filter_probes():
 # Independent tester 0.6.6 did not issue any filter requests in the observed
 # runs. These first-party HTTP checks are deliberately separate evidence.
 from urllib.parse import urlencode
 import uuid
 prefix = "generic-probe-" + uuid.uuid4().hex
 reports = []
 def call(method, path, payload=None, token="a"):
  conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=15)
  try:
   conn.request(method, "/identity/scim" + path,
    body=json.dumps(payload).encode() if payload is not None else None,
    headers={"Authorization": "Bearer " + token, "Content-Type": "application/scim+json"})
   response = conn.getresponse()
   body = response.read()
   return response.status, json.loads(body) if body else None
  finally:
   conn.close()
 def check(name, condition):
  reports.append({"id": name, "passed": bool(condition)})
  if not condition:
   raise AssertionError(name)
 user_ids = []
 group_id = None
 foreign_ids = []
 try:
  for suffix, active in (("A", True), ("B", False)):
   status, row = call("POST", "/Users", {"schemas": ["urn:ietf:params:scim:schemas:core:2.0:User"],
     "userName": prefix + suffix, "active": active})
   check("create-user-" + suffix, status == 201 and isinstance(row, dict) and bool(row.get("id")))
   user_ids.append(row["id"])
  status, row = call("POST", "/Groups", {"schemas": ["urn:ietf:params:scim:schemas:core:2.0:Group"],
    "displayName": prefix, "members": [{"value": uid} for uid in user_ids]})
  check("create-group", status == 201 and isinstance(row, dict) and bool(row.get("id")))
  group_id = row["id"]
  for token in ("a-two", "b"):
   status, row = call("POST", "/Users", {"schemas": ["urn:ietf:params:scim:schemas:core:2.0:User"],
     "userName": prefix + "A", "active": True}, token=token)
   check("create-foreign-" + token, status == 201 and bool(row.get("id")))
   foreign_ids.append((token, row["id"]))
  filter_text = "userName sw " + json.dumps(prefix) + " and active eq true"
  status, page = call("GET", "/Users?" + urlencode({"filter": filter_text, "attributes": "id"}))
  check("user-get-filter", status == 200 and page["totalResults"] == 1 and
    [r["id"] for r in page["Resources"]] == user_ids[:1] and "active" not in page["Resources"][0])
  status, page = call("POST", "/Users/.search", {"schemas": ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"],
    "filter": filter_text, "count": 0})
  check("user-post-filter", status == 200 and page["totalResults"] == 1 and page["Resources"] == [])
  group_filter = "displayName eq " + json.dumps(prefix) + " and members[value eq " + json.dumps(user_ids[0]) + "]"
  status, page = call("GET", "/Groups?" + urlencode({"filter": group_filter}))
  check("group-value-path", status == 200 and page["totalResults"] == 1 and
    [r["id"] for r in page["Resources"]] == [group_id])
  status, page = call("GET", "/Groups?" + urlencode({"filter": group_filter + " and not(members[value eq " + json.dumps(user_ids[1]) + "])"}))
  check("group-negation", status == 200 and page["totalResults"] == 0 and page["Resources"] == [])
  for token, uid in foreign_ids:
   status, page = call("GET", "/Users?" + urlencode({"filter": filter_text}), token=token)
   check("foreign-own-filter-" + token, status == 200 and page["totalResults"] == 1 and
     [r["id"] for r in page["Resources"]] == [uid])
   status, page = call("GET", "/Users?" + urlencode({"filter": "id eq " + json.dumps(uid)}))
   check("foreign-id-filter-" + token, status == 200 and page["totalResults"] == 0 and page["Resources"] == [])
  status, body = call("GET", "/Users?" + urlencode({"filter": 'active eq "false"'}))
  check("invalid-filter", status == 400 and body["scimType"] == "invalidFilter")
 finally:
  if group_id:
   status, _ = call("DELETE", "/Groups/" + quote(group_id, safe=""))
   check("cleanup-group", status == 204)
  for index, uid in enumerate(user_ids):
   status, _ = call("DELETE", "/Users/" + quote(uid, safe=""))
   check("cleanup-user-" + str(index), status == 204)
  for token, uid in foreign_ids:
   status, _ = call("DELETE", "/Users/" + quote(uid, safe=""), token=token)
   check("cleanup-foreign-" + token, status == 204)
  (w / "filter-probes.json").write_text(json.dumps(reports, indent=2) + "\n")

results=[]
fixture_events=[]
try:
 client=WSGISCIMClient(forward,base_url=f'http://127.0.0.1:{server.server_port}/identity/scim',headers={'Authorization':'Bearer a'})
 with (valid_group_members(fixture_events) if args.mode == "adapted" else nullcontext()):
  for r in iter_check_server(client, seed=7644):
   item={'id':r.id,'status':r.status.name,'outcome':r.status.outcome.name,'reason':str(r.reason),'data':str(r.data)}
   results.append(item); print(item['status'],item['id'],item['reason'],flush=True)
 print('SUMMARY',dict(collections.Counter(r['outcome'] for r in results)),flush=True)
 if args.generic:
  # Capture independent callback counts before running first-party probes.
  (w/'independent-host.log').write_text((w/'rfc-host.log').read_text())
  independent_trace = len(trace)
  try:
   generic_filter_probes()
  finally:
   (w/'filter-probe-http-trace.json').write_text(json.dumps(trace[independent_trace:],indent=2))
   del trace[independent_trace:]
finally:
 (w/'rfc-results.json').write_text(json.dumps(results,indent=2));(w/'rfc-http-trace.json').write_text(json.dumps(trace,indent=2))
 (w/'fixture-events.json').write_text(json.dumps(fixture_events,indent=2))
 server.shutdown();server.server_close();host.terminate();host.wait(timeout=5);log.close()
