"""Apply the opt-in gate to a clean Splash 1.7.5 or 1.8.0 source checkout only."""
import hashlib
from pathlib import Path
import sys

ENGINE = Path(sys.argv[1]).resolve() / "runtime/engine"
header = ENGINE / "Engine.hpp"
source = ENGINE / "Engine.cpp"
gate = ENGINE / "GPUCoordinator.hpp"
compatible = {
    ("583cb8f65f7c80955bd8eed9e0a541b33507119f4a75f2d3ebbed774976a52ee",
     "db612bacd91921713cf4dbe4aa97073d2998ffe2791856872f1178b21b19d525"),
    ('06c8a7b47f5675ea2155d5ccbb2b0a328ce68091f568cddde1ee0dbed63aa0f3', '7c08a1eecbb3131f24ba1bb017011299d122b041ab9c91d319af95a24889558d'),
}
if gate.exists() or tuple(hashlib.sha256(f.read_bytes()).hexdigest() for f in (source, header)) not in compatible:
    raise SystemExit("Expected clean Splash 1.7.5 or 1.8.0 Engine.cpp and Engine.hpp")
h = header.read_text().replace('#include "ops/Vision.hpp"', '#include "GPUCoordinator.hpp"\n#include "ops/Vision.hpp"')
h = h.replace('  std::optional<double> busySinceMilliseconds_;',
              '  GPUCoordinatorGate gpuCoordinator_;\n  std::optional<double> busySinceMilliseconds_;')
s = source.read_text()
for needle, text in [
    ("    busySinceMilliseconds_ = now;", """    gpuCoordinator_.completed(now);
    busySinceMilliseconds_ = now;"""),
    ("  // No request runs until the weights are back:", """  if (gpuCoordinator_.defer(now, !requests_.empty())) {
    busySinceMilliseconds_.reset();
    return progressed;
  }
  // No request runs until the weights are back:"""),
    ("      std::unique_ptr<ModelBatchTicket> ticket =", """      gpuCoordinator_.submitted(now);
      std::unique_ptr<ModelBatchTicket> ticket ="""),
    ("  return result;\n}\n\nEngineSnapshot Engine::snapshot()", """  if (auto wake = gpuCoordinator_.wake(); wake && (!result || *wake < *result))
    result = wake;
  return result;
}

EngineSnapshot Engine::snapshot()""")]:
    if s.count(needle) != 1:
        raise SystemExit("Unexpected engine structure")
    s = s.replace(needle, text)
gate.write_bytes(Path(__file__).with_name(gate.name).read_bytes())
header.write_text(h)
source.write_text(s)
