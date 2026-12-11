# GPU Coordinator

GPU Coordinator is a macOS menu bar app that helps local AI workloads share an Apple Silicon GPU. A background job can give an interactive request room to run, then return to full speed when the request ends.

**Free · MIT · Apple Silicon · macOS 14+**

[Releases](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases) · [Verify a download](Docs/Verification.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Connect an engine](Docs/Adapters.md) · [Contribute](CONTRIBUTING.md)

[![Tests](https://github.com/dgruhin-hrizn/GPU-Coordinator/actions/workflows/ci.yml/badge.svg)](https://github.com/dgruhin-hrizn/GPU-Coordinator/actions/workflows/ci.yml)

> **Before you install**
>
> At least one workload needs a pacing adapter. Version 0.3.2 comes in two editions, both Developer ID signed by **HORIZN INC** and notarized by Apple. Neither has analytics or a cloud backend. You can [review and build it locally](Docs/Verification.md#build-and-inspect-locally). Development used substantial AI assistance. There has been no independent security audit.

## Choose one download

| [Release 0.3.2](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/tag/v0.3.2) | What it includes |
| --- | --- |
| [Standard for Apple Silicon](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/download/v0.3.2/GPU-Coordinator-0.3.2-macOS-arm64.zip) | Recommended. Workload priorities, adaptive pacing, temperatures and fan RPM. No privileged helper or administrator prompt. |
| [Fan Boost for Apple Silicon](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/download/v0.3.2/GPU-Coordinator-0.3.2-Fan-Boost-macOS-arm64.zip) | All standard features plus experimental, opt-in fan curves. Requires administrator approval only when starting boost. Short handback tests passed on one M5 Ultra Mac Studio. [Read the safety limits first](Docs/Thermals.md#experimental-fan-boost). |

Quit any running copy before replacing it. Both editions use the same app name and settings. Opening either app leaves fan control with macOS. [Check the publisher and download integrity](Docs/Verification.md).

## Why we built it

We wanted to ask a local language model a question while a long render was running on the same Mac Studio. Both workloads fit comfortably in unified memory. Each ran well on its own. Once the render started, the model could slow to a few tokens a second. Stopping the render every time we needed a reply defeated the point of running both locally.

Our first prototype let the renderer pause between batches of GPU work while the model was generating. Putting that pause in the worker meant we could leave saved workflows alone. We then split the responsibility so other apps could join in. Each worker knows **where it can safely pause**. GPU Coordinator watches demand and tells each worker **how much to yield**.

<p><img src="Docs/priorities.png" width="383" alt="Priorities and token targets using simulated data"> <img src="Docs/engines.png" width="383" alt="Engine library using simulated online status"></p>

*Screenshots use simulated activity and settings.*

## How it works

1. **Detect demand.** A worker can announce when it starts and stops. The coordinator can also observe a local server's active requests. An idle model can stay in memory without reserving a share.
2. **Divide the available time.** Your configured priorities always total 100%. In Auto, the coordinator divides those shares among active workloads and publishes a target for each. Adaptive can adjust the split using fresh token rates.
3. **Yield between batches.** A cooperating worker finishes a short batch, checks its target and waits before submitting more. At 50%, a batch that took 8 ms would normally be followed by about 8 ms of rest. The worker checks again as demand changes.

### What 50/50 means during a render

Suppose a renderer and a chat model have equal priority in Auto. The renderer has a pacing adapter. The model has **Keep at full speed** enabled.

| What’s happening | Renderer target | Chat behavior |
| --- | ---: | --- |
| The model is loaded and idle | 100% | No share reserved |
| A request is active | 50% | Reserves half the priority and can run without pauses |
| The request ends | 100% | Releases its reservation |

The two percentages on the sliders are **priorities**. A worker's live target describes how often it should submit work. Protecting chat lets it use the gaps the renderer creates, even if the model cannot pace itself. Making both workers pause can leave the GPU idle and slow both jobs.

**At least one worker must cooperate.** Metal still schedules GPU cores. The coordinator cannot interrupt a long command that is already running or force an unmodified app to pause. A target of 50% does not guarantee half the cores or half the throughput. [See the measured tradeoff](#what-the-controls-change) or [read the local protocol](Docs/Protocol.md).

## Quick start

[Verify a release](Docs/Verification.md) or review the source and build with the Xcode command line tools. From the repository root, run

```sh
./build.sh
open "build/GPU Coordinator.app"
```

1. Open the chip in the menu bar. Use **Engines** to add local servers, or **Add app** for an SDK client, script or macOS application. Remove unused entries through their options menu. Existing settings are kept.
2. Connect the background worker using a supported adapter. A green dot during work confirms the coordinator sees its lease. An orange dot indicates observed demand.
3. Choose **Auto** and start at 50/50. For latency-sensitive inference, select **Keep at full speed** on its row. This reserves its priority but keeps its own submission gate open. Only the other workers yield. Use **Allow pacing** to reverse it.
4. For a worker with live token counts, enter a goal and choose **Adaptive**. If no rates arrive, Auto behavior applies. **Fixed** keeps idle shares unused. **Off** releases pacing. See [the user guide](Guide.txt) for tradeoffs and setup.

No kernel extension or remote account is required. Only one coordinator can own a settings directory. To run without the menu app, quit it and run `"build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator" --serve`.

## Thermals

The menu bar shows GPU load and the **measured RPM of both fans** on a dual-fan Mac. Choose **Gear → Menu bar** for the fastest fan, fan speeds alone, GPU alone or a view with GPU average temperature. Hover to see each fan’s actual speed, target and automatic or manual mode when available. Monitoring requires no administrator access.

Open **Thermals** to see macOS thermal pressure, fan RPM and the average and hottest available GPU temperatures. **Monitor** is the default. **Auto** reduces cooperating workloads when the system reports serious or critical thermal pressure, including on fanless Macs. **Quiet**, **Sustained** and **Custom** can also react to temperature. Hardware readings vary by model. GPU average is calculated across valid channels.

The standard release leaves the fans with macOS. The [Fan Boost edition](Docs/Thermals.md#experimental-fan-boost) adds an administrator-authorized session with a 30-minute limit and automatic handback attempts. Two short hardware tests on one M5 Ultra Mac Studio confirmed both fans returned to automatic mode after Stop and a missed heartbeat. Read the [test results, compatibility and recovery guidance](Docs/Thermals.md#hardware-test) before considering it.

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

[Setup and supported versions](Docs/Adapters.md) · [SDK and file protocol](Docs/Protocol.md) · [Contributing an adapter](CONTRIBUTING.md#connect-another-engine)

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

## How it compares

[GridCore](https://github.com/w512/GridCore) schedules requests around llama.cpp. GPU Coordinator works across cooperating engines and can change targets during a running job. It requires a safe yield point in the worker. [MacFanControl](https://github.com/raminsharifi/MacFanControl) focuses on fan control. GPU Coordinator can reduce submitted work even on a fanless Mac. Neither changing a fan curve nor observing a busy server gives the coordinator control over arbitrary Metal jobs.

## Help improve GPU Coordinator

You can help even if you don’t write Swift. [Report a workload pair](https://github.com/dgruhin-hrizn/GPU-Coordinator/issues/new/choose) with the interactive speed and background progress you saw with pacing off and on. Please use generic workload descriptions and omit prompts, files, credentials and private machine details.

If you maintain an engine, start by signaling when a request is active. If you also control its GPU submission loop, the [Python, Swift, C++ and Rust examples](Docs/Protocol.md#client-examples) show where to yield. The [contributor guide](CONTRIBUTING.md) includes a model-free test, a map of the code and specific experiments that would help improve the scheduler.

## Tests and privacy

Run `./test.sh` with Python 3.10+, Swift and clang++. The Rust test runs when Cargo and rustc 1.89+ are available. Tests use isolated directories, fake local servers and synthetic work. No installed model or running inference engine is needed.

A fresh install uses local SDK signals. Adding a server enables loopback checks. Scanning other library entries is optional. An upgrade keeps existing observers. The oMLX observer can read a local API key. The optional relay sees request bodies and authentication headers in memory. Only use trusted ports and software on this Mac.

[Privacy, data retention and removal](PRIVACY.md) · [Report a vulnerability privately](https://github.com/dgruhin-hrizn/GPU-Coordinator/security/advisories/new) · [Build and release checks](Docs/Verification.md) · [Changes](CHANGELOG.md)

[MIT license](LICENSE). Third-party engines, the separate plugin and model files retain their own licenses.
