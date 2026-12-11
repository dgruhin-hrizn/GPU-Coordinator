"""Reject unexpected files and elevation code in the standard release bundle."""
import hashlib
import plistlib
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1] if len(sys.argv) > 1 else "build/GPU Coordinator.app")
if app.is_symlink() or any(p.is_symlink() for p in app.rglob("*")):
    sys.exit("Unexpected link inside app")
contents = app / "Contents"
expected = {"Info.plist", "_CodeSignature/CodeResources", "MacOS/GPUCoordinator",
            "Resources/AppIcon.icns"}
resources = ["LICENSE", "Guide.txt", "PRIVACY.md", "SECURITY.md", "Registry/engines.json",
             "Adapters/gpucoord.py", "Adapters/lms_watch.py", "Adapters/mlx_stream.py", "Adapters/relay.py"]
for path in resources:
    source = Path(path)
    name = "Resources/" + (path if path.startswith("Adapters/") else source.name)
    expected.add(name)
    if (contents/name).read_bytes() != source.read_bytes():
        sys.exit(f"Resource differs from source: {path}")
actual = {str(p.relative_to(contents)) for p in contents.rglob("*") if p.is_file()}
if actual != expected or set(app.iterdir()) != {contents}:
    sys.exit(f"Unexpected bundle layout: {actual ^ expected}")
binary = contents / "MacOS/GPUCoordinator"
data = binary.read_bytes()
for marker in (b"/usr/bin/osascript", b"with administrator privileges", b"GPUFanBoost", b"/Users/"):
    if marker in data:
        sys.exit("Unexpected elevation code or home path in standard executable")
if plistlib.loads((contents/"Info.plist").read_bytes()) != plistlib.loads(Path("Info.plist").read_bytes()):
    sys.exit("Unexpected bundle metadata")
if subprocess.check_output(["lipo", "-archs", binary]).strip() != b"arm64":
    sys.exit("Unexpected architecture")
subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
print("PASS standard bundle inventory, resources, metadata, architecture and signature")
print("Executable SHA-256", hashlib.sha256(data).hexdigest())
