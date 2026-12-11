"""Opt-in source adapters. Run only on a disposable, clean checkout."""
import argparse
import hashlib
from pathlib import Path

SOURCES = {
    "llama": ("tools/server/server-context.cpp",
              "7b2786eb888209041e7218de667ebe1c69db605f3d42729f9e0675a0983aacc5"),
    "strata": ("engine/metal/src/mtl_rt.mm",
               "d7a477747e329c0350a5aecabf71a0a5db24fa6645f99a2e8cf05f62be0ded7c"),
}


def prepare(kind, checkout):
    relative, digest = SOURCES[kind]
    path = checkout / relative
    header = path.with_name("GPUClient.hpp")
    if path.is_symlink() or header.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit("Expected a clean source checkout at the revision in Docs/Adapters.md")
    source = '#include "GPUClient.hpp"\n' + path.read_text()
    if kind == "llama":
        source = source.replace("struct server_context_impl {", """struct server_context_impl {
    double gpuBurstStart = 0;
    gpucoord::Client gpuShare {std::getenv("GPU_COORDINATOR_ID") ? std::getenv("GPU_COORDINATOR_ID") : ""};""")
        source = source.replace("if (all_idle) {", "if (all_idle) {\n                gpuShare.idle(); gpuBurstStart = 0;")
        source = source.replace("bool ok = decode(n_batch, off);", """gpuShare.begin();
                if (!gpuBurstStart) gpuBurstStart = gpucoord::Client::now();
                bool ok = decode(n_batch, off);
                if (!ok || gpuShare.budget() == 100) {
                    gpuBurstStart = 0;
                } else if (gpucoord::Client::now() - gpuBurstStart >= 0.004) {
                    llama_synchronize(ctx_tgt);
                    gpuShare.rest(gpucoord::Client::now() - gpuBurstStart);
                    gpuBurstStart = 0;
                }""")
        source = source.replace("slot.stats.n_gen += 1;", "slot.stats.n_gen += 1; gpuShare.token();")
    else:
        source = source.replace("namespace mtl {", """namespace mtl {
static double coordinated(double seconds) {
    static thread_local gpucoord::Client gate(std::getenv("GPU_COORDINATOR_ID") ? std::getenv("GPU_COORDINATOR_ID") : "");
    return gate.completed(seconds);
}""", 1)
        # Skip the filler worker. Defer only AFTER the host has signalled all cuts.
        for marker in ("run(", "run_graph_flat(", "run_graph(", "wait_async(", "run_icb("):
            start = source.index("double Context::" + marker)
            end = source.index("return cb.GPUEndTime - cb.GPUStartTime;", start)
            source = source[:end] + source[end:].replace("return cb.GPUEndTime - cb.GPUStartTime;",
                                                       "return coordinated(cb.GPUEndTime - cb.GPUStartTime);", 1)
        source = source.replace("seg_tm_.gpu_ms += gpu * 1e3;\n        return gpu;",
                                "seg_tm_.gpu_ms += gpu * 1e3;\n        return coordinated(gpu);")
        assert source.count("return coordinated(") == 6
    with header.open("xb") as out:
        out.write(Path(__file__).with_name(header.name).read_bytes())
    path.write_text(source)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", choices=SOURCES)
    parser.add_argument("checkout", type=Path)
    args = parser.parse_args()
    prepare(args.engine, args.checkout)
