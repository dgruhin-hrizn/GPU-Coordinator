"""Run alongside LM Studio. Read status fields from the local lms CLI."""
import argparse
import json
import subprocess
import time
from gpucoord import Client


def busy(rows):
    return isinstance(rows, list) and any(isinstance(row, dict) and
        str(row.get("status","")).lower() in {"generating", "processingprompt", "computingembedding", "computingdecision"}
        for row in rows)


def watch(executable):
    lease = Client("lm-studio", role="request")
    try:
        while True:
            try:
                result = subprocess.run([executable, "ps", "--json"], capture_output=True, check=True, timeout=2)
                active = busy(json.loads(result.stdout))
            except (OSError, ValueError, subprocess.SubprocessError):
                active = False
            if active:
                lease.__enter__()
            else:
                lease.close()
            time.sleep(0.75)
    finally:
        lease.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lms", default="lms")
    try:
        watch(parser.parse_args().lms)
    except KeyboardInterrupt:
        pass
