"""Isolated llama-server + MLX contention benchmark. No prompts or outputs logged."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import contextlib
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

import mlx.core as mx

PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT / "Adapters"))
from gpucoord import Client

BINARY = PROJECT / "build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator"


@contextlib.contextmanager
def running(*args, env):
    child = subprocess.Popen(args, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        yield child
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=6)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


def benchmark(args, root):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1",0))
        port = sock.getsockname()[1]
    env = dict(os.environ, HOME=str(root), GPU_COORDINATOR_ROOT=str(root), GPU_COORDINATOR_ID="llama")

    def state():
        return json.loads((root/"state.json").read_bytes())

    def wait(check, timeout=8):
        deadline = time.monotonic()+timeout
        while time.monotonic() < deadline:
            if server.poll() is not None or app.poll() is not None:
                raise RuntimeError("server or coordinator exited, check build and model path")
            if (root/"state.json").exists() and check(state()):
                return
            time.sleep(.04)
        raise TimeoutError("coordinator did not report expected state")

    def policy(mode, share):
        apps = [
            dict(id="llama", name="Inference", weight=share, protect=not args.pace_both,
                 source="client", goal=args.goal, adapter="llama", port=port),
            dict(id="matmul", name="Compute", source="client", weight=100-share),
        ]
        tmp = root/"tmp"
        tmp.write_text(json.dumps(dict(mode=mode, apps=apps)))
        tmp.replace(root/"policy.json")

    def generate(n):
        data = dict(prompt="A red apple", n_predict=n, ignore_eos=True, temperature=0, cache_prompt=False)
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=180)
        try:
            t = time.monotonic()
            conn.request("POST", "/completion", json.dumps(data), {"Content-Type":"application/json"})
            response = conn.getresponse()
            if response.status != 200:
                raise RuntimeError(f"llama-server returned HTTP {response.status}")
            count = json.loads(response.read())["timings"]["predicted_n"]
            return count, time.monotonic()-t
        finally:
            conn.close()

    a = mx.random.normal((4096,4096), dtype=mx.float16)
    b = mx.random.normal((4096,4096), dtype=mx.float16)
    mx.eval(a,b)
    mx.eval(a@b)

    def test(mode, share, background=True):
        policy(mode,share)
        wait(lambda s:s["mode"]==mode)
        time.sleep(.35)
        with ThreadPoolExecutor(max_workers=1) as pool:
            with Client("matmul",root) if background else contextlib.nullcontext() as client:
                if background:
                    wait(lambda s:"matmul" in s["targets"])
                jobs, counts, last = 0, Counter(), time.monotonic()
                future = pool.submit(generate,args.tokens)
                while not future.done():
                    if background:
                        with client.batch():
                            for _ in range(4):
                                mx.eval(a@b)
                                jobs += 1
                    else:
                        time.sleep(.01)
                    if time.monotonic()-last > .12:
                        counts[state()["allocations"].get("llama",0)] += 1
                        last = time.monotonic()
                n, elapsed = future.result()
                print(json.dumps(dict(mode=mode, priority=share, concurrent=background, tokens=n,
                    seconds=round(elapsed,3), tokens_s=round(n/elapsed,1),
                    matrices_s=round(jobs/elapsed,1), allocation_samples=counts)),flush=True)
        wait(lambda s:not s["targets"])

    policy("Auto",50)
    with running(BINARY,"--serve","--lab",root,env=env) as app, running(
            args.server.resolve(),"-m",args.model.resolve(),"--port",str(port),
            "--host","127.0.0.1","--metrics","--context-shift","-c","1024","-np","1","-ngl","99",env=env) as server:
        wait(lambda s:"llama" in s["detected"],60)
        generate(10)
        test("Auto",50,False)
        test("Off",50)
        test("Auto",50)
        test("Auto",80)
        test("Adaptive",50)
        test("Off",50)
        test("Auto",50,False)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("server",type=Path)
    cli.add_argument("model",type=Path)
    cli.add_argument("--tokens",type=int,default=3200)
    cli.add_argument("--goal",type=int,default=1100)
    cli.add_argument("--pace-both",action="store_true")
    args = cli.parse_args()
    if not 1 <= args.tokens <= 100000 or not 1 <= args.goal <= 100000:
        cli.error("choose positive values up to 100000")
    with tempfile.TemporaryDirectory() as tmp:
        benchmark(args,Path(tmp))
