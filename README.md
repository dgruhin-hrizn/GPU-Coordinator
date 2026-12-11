# GPU Coordinator

A macOS menu bar app for sharing Apple Silicon GPU time between local workloads. Keep an interactive request responsive while a background job continues, then let that job run at full speed again.

<p><img src="Docs/priorities.png" width="383" alt="Priorities and token targets using simulated data"> <img src="Docs/engines.png" width="383" alt="Engine library using simulated online status"></p>

The sliders always total **100%**. A participating worker yields between completed batches. Metal still schedules the hardware. The percentages describe relative priorities and requested duty cycles. Actual throughput depends on queue depth, synchronization, memory bandwidth and the work in each batch. An app without a cooperating adapter can request priority but cannot be slowed by this utility.

## Quick start

Use an Apple Silicon Mac with macOS 14 or later. [Download the release](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases) or build locally with the Xcode command line tools. The release app is ad hoc signed and has no Apple notarization. If Gatekeeper blocks it, build from reviewed source.

```sh
./build.sh
open "build/GPU Coordinator.app"
```

1. Open the chip in the menu bar. Use **Engines** to add local servers, or **Add app** for an SDK client, script or macOS application. Remove unused entries through their options menu. Existing settings are kept.
2. Connect the background worker using a supported adapter. A green dot during work confirms the coordinator sees its lease. An orange dot indicates observed demand.
3. Choose **Auto** and start at 50/50. For latency-sensitive inference, select **Keep at full speed** on its row. This reserves its priority but keeps its own submission gate open. Only the other workers yield. Use **Allow pacing** to reverse it.
4. For a worker with live token counts, enter a goal and choose **Adaptive**. If no rates arrive, Auto behavior applies. **Fixed** keeps idle shares unused. **Off** releases pacing. See [the user guide](Guide.txt) for tradeoffs and setup.

No kernel extension, administrator access, remote account or cloud service is required. Only one coordinator can own a settings directory. To run without the menu app, quit it and run `"build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator" --serve`.

## Integrations

| Workload | Demand signal | Can it yield? |
| --- | --- | --- |
| llama.cpp | `llama-server --metrics` or client lease | Yes, with the optional C++ hook |
| Strata | `/metrics/prometheus` or a recent Metal completion | Yes, at supported graph boundaries in a source build |
| MLX-LM | [Streaming iterator](Adapters/mlx_stream.py) | Yes, for wrapped calls |
| ComfyUI | [Separate prompt plugin](https://github.com/dgruhin-hrizn/ComfyUI-oMLX-Pacing) | Yes, on covered PyTorch MPS paths |
| oMLX / Splash | Optional oMLX activity API or native leases | Yes, on supported builds with [opt-in adapters](Docs/Adapters.md) |
| vLLM including compatible Metal servers | [Running requests and live tokens](https://docs.vllm.ai/en/latest/design/metrics/) | Observation only |
| Ollama | Local version detection plus [streaming relay](Adapters/relay.py) | Observation only |
| LM Studio | Local API discovery plus relay or [lms watcher](Adapters/lms_watch.py) | Observation only |
| Jan, whisper.cpp, Draw Things | Compatible relay endpoints, CLI wrapper or app focus | Observation only |
| Other programs | App focus, launch, request lease or SDK | Yes, when the worker calls an SDK |

[Setup and supported versions](Docs/Adapters.md) · [SDK and file protocol](Docs/Protocol.md) · [Registry contributions](CONTRIBUTING.md)

## What the controls change

In an isolated Apple Silicon test, a small llama.cpp model ran alongside continuous 4096 × 4096 MLX matrix multiplication. The inference client used **Keep at full speed**. Each row represents a 3,200-token request. The two unpaced runs bracketed the experiment.

| Mode | Inference tokens/s | Background products/s |
| --- | ---: | ---: |
| Off, before | 353 | 747 |
| Auto, 50% inference | 920 | 351 |
| Auto, 80% inference | 1,215 | 155 |
| Adaptive, 50% starting share, goal 1,100 | 988 | 304 |
| Off, after | 352 | 749 |

The interactive gain cost background throughput. The adaptive run ended before it reached the requested average. In a separate test with lighter background work, pacing both clients reduced throughput for both. Measure both sides before adopting a setting. These are illustrative measurements on a tiny model, with no prediction for production workloads.

Reproduce the comparison after [building the patched llama-server](Docs/Adapters.md) with an MLX Python environment and a small local GGUF. The reference run used a quantized 15M-parameter test model. The script starts temporary processes on loopback, uses a fresh policy and removes its files on exit. It runs genuine GPU work. Add `--pace-both` to test symmetric pacing.

```sh
python3 Tools/benchmark.py /path/to/llama-server /path/to/test.gguf
```

## Tests and privacy

Run `./test.sh` with Python 3.10+, Swift and clang++. The Rust test runs when Cargo and rustc 1.89+ are available. Tests use isolated directories, fake local servers and synthetic work. No installed model or running inference engine is needed.

The default settings directory is `~/Library/Application Support/GPU Coordinator`. It holds local names, IDs, ports, bundle identifiers, priorities, signals and rates. The coordinator never downloads executable adapters. It checks specific loopback endpoints for configured engines and while the library is open. The optional relay sees request data in transit. It does not record bodies. The optional oMLX API observer reads a local key in memory. Read [the privacy notes](Guide.txt) before enabling integrations. Treat other processes running as your user as trusted.

[MIT license](LICENSE). Third-party engines, the separate plugin and model files retain their own licenses.
