import contextlib
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import unittest

PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT / "Adapters"))
from gpucoord import Client
from relay import Relay
from lms_watch import busy

BINARY = PROJECT / "build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator"


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/metrics":
            body = f'vllm:num_requests_running{{rank="0"}} {int(self.server.active)}\n'
            body += f'vllm:generation_tokens_total{{rank="0"}} {int(time.monotonic()*100)}\n'
        elif self.path == "/api/version":
            body = '{"version":"mock"}'
        elif self.path == "/api/v0/models":
            body = '{"data":[{"state":"loaded"}]}'
        else:
            return self.send_error(404)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(body.encode())

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.end_headers()
        self.wfile.write(b'{"done":false}\n')
        self.server.release.wait(4)
        self.wfile.write(b'{"done":true}\n')


class Integration(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.root = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack = stack
        self.fixture = ThreadingHTTPServer(("127.0.0.1",0),Fixture)
        self.fixture.active = False
        self.fixture.release = threading.Event()
        self.serve(self.fixture)
        self.port = self.fixture.server_port

    def serve(self, service):
        self.stack.enter_context(service)
        threading.Thread(target=service.serve_forever, args=(.025,), daemon=True).start()
        self.stack.callback(service.shutdown)

    def start(self, mode="Auto"):
        entries = [dict(name=k,id=k,adapter=k,port=self.port,source="client",weight=25)
                   for k in ("vllm","ollama","studio","client")]
        entries[-1]["goal"] = 100
        (self.root/"policy.json").write_text(json.dumps(dict(mode=mode, apps=entries)))
        proc = subprocess.Popen([BINARY,"--serve","--lab",self.root])
        self.stack.callback(proc.wait,5)
        self.stack.callback(proc.terminate)
        self.wait(lambda s: set(s["detected"])=={"vllm","ollama","studio"})

    def wait(self, test):
        state = None
        for _ in range(120):
            try:
                state = json.loads((self.root/"state.json").read_bytes())
                if test(state):
                    return state
            except FileNotFoundError:
                pass
            time.sleep(.04)
        self.fail(str(state))

    def test_protected(self):
        self.start()
        policy = json.loads((self.root/"policy.json").read_text())
        policy["apps"][-1]["protect"] = True
        temp = self.root/"tmp"
        temp.write_text(json.dumps(policy))
        temp.replace(self.root/"policy.json")
        with Client("client",self.root), Client("other",self.root), Client("ollama",self.root):
            s = self.wait(lambda s:s["targets"]=={"client":100,"ollama":50})
            self.assertEqual(s["allocations"],{"client":50,"ollama":50})
        self.wait(lambda s:s["targets"]=={})

    def test_metrics(self):
        self.start()
        self.wait(lambda s:not s["targets"])
        with Client("client",self.root):
            self.wait(lambda s:s["targets"] == {"client":100})
            self.fixture.active = True
            self.wait(lambda s:s["targets"] == {"client":50,"vllm":50} and 80 < s["rates"].get("vllm",0) < 120)
            self.fixture.active = False
            self.wait(lambda s:s["targets"] == {"client":100} and not s["rates"])

    def test_expiring_feedback_and_pulse(self):
        self.start("Adaptive")
        with Client("client",self.root) as worker, Client("ollama",self.root,"request"):
            self.wait(lambda s:s["targets"] == {"client":50,"ollama":50})
            worker.report(55)
            self.wait(lambda s:s["targets"]["client"] > 50)
            self.wait(lambda s:s["targets"]["client"] == 50 and not s["rates"])
        (self.root/"pulse-client").write_text(f"{time.time()} 1")
        self.wait(lambda s:s["clients"] == ["client"])
        self.wait(lambda s:s["targets"] == {})
        for status in ("processingPrompt","generating","computingEmbedding","computingDecision"):
            self.assertTrue(busy([{"status":status}]))
        self.assertFalse(busy([{"status":"idle","queued":0}]))

    def test_streaming_and_security(self):
        self.start()
        service = Relay("ollama", self.port, 0, self.root)
        self.serve(service)
        def request(path, headers=None):
            c = http.client.HTTPConnection("127.0.0.1", service.server_port,timeout=4)
            self.stack.callback(c.close)
            c.request("POST",path,b'{"test":"discard-me"}',headers or {})
            return self.stack.enter_context(c.getresponse())
        self.assertEqual(request("/api/pull").status,404)
        self.assertEqual(request("/api/chat",{"Origin":"https://example.org"}).status,403)
        self.assertEqual(request("/api/chat",{"Host":"example.org"}).status,403)
        self.assertEqual(request("/api/chat",{"X-GPU-Coordinator-Relay":"1"}).status,403)
        self.assertEqual(request("/api/chat",{"Transfer-Encoding":"chunked"}).status,411)
        response = request("/api/chat")
        self.assertEqual(response.readline(),b'{"done":false}\n')
        self.wait(lambda s:s["targets"]=={"ollama":100} and not s["clients"])
        self.fixture.release.set()
        self.assertEqual(response.read(),b'{"done":true}\n')
        self.wait(lambda s:not s["targets"])
        for f in self.root.iterdir():
            self.assertNotIn(b"discard-me",f.read_bytes())

    def test_crash_releases_demand(self):
        self.start()
        with Client("client", self.root):
            worker = subprocess.Popen([sys.executable, "-c",
                "import sys,time;from gpucoord import Client;c=Client('ollama',sys.argv[1]).__enter__();time.sleep(20)",
                self.root],cwd=PROJECT/"Adapters")
            try:
                self.wait(lambda s:s["targets"]=={"client":50,"ollama":50})
            finally:
                worker.kill()
                worker.wait(timeout=3)
            self.wait(lambda s:s["targets"]=={"client":100})
