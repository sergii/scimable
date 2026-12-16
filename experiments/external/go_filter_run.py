# Disposable, synthetic loopback witness. Do not send real credentials.
import http.server, json, os, pathlib, subprocess, threading, urllib.parse
output = pathlib.Path(os.environ["SCIM_FILTER_OUTPUT"]).resolve()
output.mkdir()
source = pathlib.Path(os.environ["SCIM_SOURCE"]).resolve()
suite = pathlib.Path(os.environ["SCIM_SUITE"]).resolve()
env = dict(os.environ, RAILS_ENV="test", SCIMABLE_TEST_GENERIC="1",
           SCIMABLE_TEST_OPTIONAL_ACTIVE="1", SCIMABLE_TEST_PROBE_PATCH="0",
           SCIMABLE_TEST_CASE_EXACT="1" if os.environ["SCIM_DIAGNOSTIC_MODE"] == "adapted" else "0")
for key in ("RUBYLIB", "RUBYOPT", "BUNDLE_GEMFILE", "BUNDLE_BIN_PATH"):
    env.pop(key, None)
trace = []
with (output / "host.log").open("w") as log:
    host = subprocess.Popen(["ruby", str(source / "experiments/external/scim_host.rb")],
                            cwd=output, env=env, stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=log, text=True)
    class Handler(http.server.BaseHTTPRequestHandler):
        def request(self):
            body = self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode()
            url = f"http://127.0.0.1:{self.server.server_port}" + self.path
            request = dict(url=url, method=self.command, body=body, headers=dict(self.headers))
            host.stdin.write(json.dumps(request) + "\n")
            host.stdin.flush()
            result = json.loads(host.stdout.readline())
            response = result["body"].encode()
            trace.append(dict(method=self.command, path=self.path, status=result["status"], body=body, response=result["body"]))
            self.send_response(result["status"])
            for k, v in result["headers"].items():
                if k.lower() not in ("content-length", "transfer-encoding", "connection") and isinstance(v, str):
                    self.send_header(k, v)
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)
        do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = do_HEAD = request
        def log_message(self, *args):
            pass
    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        with (output / "upstream.log").open("w") as testlog:
            result = subprocess.run(["go", "test", "-mod=readonly", "./compliance/", "-v", "-count=1", "-timeout=8m",
                "-scim.url=http://127.0.0.1:%d/identity/scim" % server.server_port,
                "-scim.token=a", "-scim.force=filter", "-scim.report=" + str(output / "report.txt")],
                cwd=suite, stdout=testlog, stderr=subprocess.STDOUT, timeout=540)
        (output / "exit.json").write_text(json.dumps({"upstream_exit": result.returncode}))
    finally:
        server.shutdown()
        server.server_close()
        host.terminate()
        host.wait(timeout=10)
        (output / "trace.json").write_text(json.dumps(trace, indent=2))
# Retain genuine nonzero suite outcomes as diagnostics, not a pass claim.
report = json.loads((output / "report.json").read_text())
filters = [row for k in ("passed","failures","warnings","untested")
           for row in (report.get(k) or []) if row.get("feature") == "filter"]
requests = [row for row in trace if "filter" in urllib.parse.parse_qs(urllib.parse.urlsplit(row["path"]).query)
            or (row["method"] == "POST" and "/.search" in row["path"] and '"filter"' in row["body"])]
assert filters and requests, "Missing independent filter evidence"
assert any(r["outcome"] in ("pass","fail","warn") for r in filters), "No executed filter checks"
mode = os.environ["SCIM_DIAGNOSTIC_MODE"]
if mode == "adapted":
    selected = [r for r in filters if r["id"] == "RFC7643-7-L1748"]
    assert len(selected) == 1 and selected[0]["outcome"] == "pass", "Adapted case-exact scenario failed"
    for value, expected in (("caseexact", 0), ("CaSeExAcT", 1)):
        expr = 'caseExactString eq "' + value + '"'
        matches = [r for r in requests if "/TestResources" in r["path"] and urllib.parse.parse_qs(urllib.parse.urlsplit(r["path"]).query).get("filter") == [expr]]
        assert len(matches) == 1 and matches[0]["status"] == 200, "Missing successful HTTP case-exact witness"
        body = json.loads(matches[0]["response"])
        assert body["totalResults"] == expected and len(body["Resources"]) == expected
    print("ADAPTED_CASE_EXACT_HTTP PASS")
print("DIAGNOSTIC_MODE", mode)
print("UPSTREAM_EXIT", result.returncode)
print("FILTER_REQUESTS", len(requests))
for row in filters:
    print("FILTER", row["id"], row["outcome"], row.get("message",""))
(output / "filter-summary.json").write_text(json.dumps({"upstream_exit": result.returncode, "filter_requests": len(requests), "filter_requirements": filters}, indent=2))

