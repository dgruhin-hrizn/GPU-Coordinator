"""GPU Coordinator client. Standard library only. One lease per busy workload."""
import contextlib
import fcntl
import json
import math
import tempfile
import os
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path.home() / "Library/Application Support/GPU Coordinator"


class Client:
    def __init__(self, app_id, root=ROOT, role="client"):
        if not re.fullmatch(r"[a-z][a-z0-9-]{0,47}", app_id) or role not in {"request", "client", "ready"}:
            raise ValueError("Invalid workload identifier or role")
        self.app_id, self.root, self.role = app_id, Path(root), role
        self.handle = None
        self.next_check = 0.0
        self.cached = None

    def __enter__(self):
        if self.handle is None:
            try:
                self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
                path = self.root / f"{self.role}-{self.app_id}.lock"
                fd = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
                self.handle = os.fdopen(fd, "r+b")
                fcntl.flock(self.handle, fcntl.LOCK_SH | fcntl.LOCK_NB)
            except OSError:
                self.close()
        return self

    def close(self):
        if self.handle is not None:
            self.handle.close()
            self.handle = None
        self.cached = None
        self.next_check = 0.0

    def __exit__(self, *args):
        self.close()

    def report(self, tokens_per_second):
        """Publish a current aggregate rate. Prefer samples ~0.5 s apart."""
        if self.handle is None or not math.isfinite(tokens_per_second) or not 0 < tokens_per_second <= 1e6:
            return
        temp = None
        try:
            with tempfile.NamedTemporaryFile(dir=self.root, mode="w", delete=False) as f:
                temp = Path(f.name)
                f.write(f"{time.time():.6f} {tokens_per_second:.3f}\n")
            temp.replace(self.root / f"rate-{self.app_id}")
        except OSError:
            if temp:
                with contextlib.suppress(OSError):
                    temp.unlink()

    def budget(self):
        """Return None if no live coordinator, or 100 if this client is unrestricted."""
        now = time.monotonic()
        if now >= self.next_check:
            self.next_check = now + 0.05
            self.cached = None
            try:
                state = json.loads((self.root / "state.json").read_bytes())
                age = time.time() - state["timestamp"]
                value = state["targets"].get(self.app_id, 100)
                if (state["version"] == 1 and 0 <= age <= 2 and type(value) is int
                        and 1 <= value <= 100):
                    self.cached = value
            except (OSError, TypeError, KeyError, AttributeError, ValueError, OverflowError):
                pass
        return self.cached

    def rest(self, seconds, cancel=lambda: False):
        start = time.monotonic()
        while not cancel():
            share = self.budget() or 100
            left = seconds * (100 - share) / share - (time.monotonic() - start)
            if left <= 0:
                break
            time.sleep(min(0.025, left))

    @contextlib.contextmanager
    def batch(self, synchronize=None, cancel=lambda: False):
        """Enclose bounded work. Async backends need a GPU completion barrier."""
        start = time.monotonic()
        yield
        if (self.budget() or 100) < 100:
            if synchronize:
                synchronize()
            self.rest(time.monotonic() - start, cancel)


def main(args):
    if len(args) < 3 or args[1] != "--":
        print("Usage: python3 gpucoord.py APP-ID -- COMMAND [ARG ...]", file=sys.stderr)
        return 2
    with Client(args[0], role="request") as client:
        if client.handle is None:
            print("Could not register demand", file=sys.stderr)
            return 1
        result = subprocess.run(args[2:], check=False)
        return result.returncode if result.returncode >= 0 else 128 - result.returncode


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
