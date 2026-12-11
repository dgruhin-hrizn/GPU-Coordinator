import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT / 'Adapters'))
from gpucoord import Client
import omlx_adapter

BINARY = PROJECT / "build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator"


class Tests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.root = self.home / "Library/Application Support/GPU Coordinator"
        self.root.mkdir(parents=True)

    def state(self, **targets):
        return {"targets": targets, "timestamp":time.time(), "version":1}

    def write(self, filename, data):
        temp = self.root / "tmp"
        temp.write_text(json.dumps(data, sort_keys=True, separators=(',',':')))
        temp.replace(self.root / filename)

    def test_stale_and_invalid(self):
        for state in [dict(self.state(omlx=30), timestamp=time.time()-3),
                      self.state(omlx=0), self.state(omlx=-1), {}, self.state(omlx=True)]:
            self.write("state.json", state)
            with Client("omlx", self.root) as c:
                self.assertIsNone(c.budget())
        with self.assertRaises(ValueError):
            Client("../escape",self.root)

    def test_native_bursts(self):
        self.write("state.json",self.state(omlx=50))
        class Engine:
            active = True
            def __init__(self):
                self.scheduler = SimpleNamespace(has_requests=lambda: self.active)
            def _step_burst(self):
                time.sleep(0.01)
                return [SimpleNamespace(has_work=True)]
            async def _engine_loop(self):
                pass
        with patch.object(omlx_adapter, "Client", lambda name: Client(name,self.root)):
            calls = []
            omlx_adapter.install(Engine,lambda:calls.append(True))
            omlx_adapter.install(Engine,lambda:calls.append(True))
            worker = Engine()
            start = time.monotonic()
            self.assertTrue(worker._step_burst()[0].has_work)
            self.assertGreaterEqual(time.monotonic() - start,0.019)
            worker.active = False
            worker._step_burst()
            self.assertIsNone(worker._gpu_coord_client.handle)
            self.assertEqual(calls,[True])

    def test_splash(self):
        self.write("state.json",self.state(omlx=25))
        subprocess.run([PROJECT / 'build/test-gate'], check=True,
                       env=dict(os.environ, HOME=str(self.home), GPU_COORDINATOR_SPLASH="1"))

    def test_live_coordinator(self):
        proc = subprocess.Popen([BINARY, "--serve", "--test-directory", self.root])
        def check(**expected):
            for _ in range(60):
                if (self.root / "state.json").exists():
                    state = json.loads((self.root / "state.json").read_text())
                    if state["targets"] == expected:
                        return
                time.sleep(.05)
            self.fail(f"expected {expected}, got {state}")
        try:
            with Client("comfyui",self.root) as c:
                check(comfyui=100)
                with Client("omlx",self.root):
                    check(comfyui=50,omlx=50)
                    policy = json.loads((self.root / "policy.json").read_text())
                    policy["apps"][0]["weight"] = 75
                    policy["apps"][1]["weight"] = 25
                    self.write("policy.json",policy)
                    check(comfyui=75,omlx=25)
                    self.assertEqual(c.budget(),75)
                    subprocess.run([PROJECT/'build/test-gate'],check=True,
                        env=dict(os.environ,HOME=str(self.home),GPU_COORDINATOR_SPLASH="1"))
                    with Client("omlx",self.root,role="request"):
                        check(comfyui=75,omlx=25)
                check(comfyui=100)
                policy["mode"] = "Fixed"
                self.write("policy.json",policy)
                check(comfyui=75)
                policy["mode"] = "Off"
                self.write("policy.json",policy)
                check(comfyui=100)
            check()
        finally:
            proc.terminate()
            proc.wait(timeout=5)
