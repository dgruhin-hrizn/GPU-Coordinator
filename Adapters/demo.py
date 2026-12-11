"""Simulate short synchronous batches without loading any models."""
import sys
import time
from gpucoord import Client

with Client(sys.argv[1]) as client:
    last = -1
    stop = time.monotonic() + 15
    while time.monotonic() < stop:
        share = client.budget() or 100
        if share != last:
            print(f"{client.app_id} target {share}%", flush=True)
            last = share
        with client.batch():
            time.sleep(0.01)
