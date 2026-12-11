# GPU Coordinator

GPU Coordinator is a macOS menu bar app that helps local AI workloads share an Apple Silicon GPU. A background job can give an interactive request room to run, then return to full speed when the request ends.

**Free · MIT · Apple Silicon · macOS 14+**

[Releases](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases) · [Verify a download](Docs/Verification.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Connect an engine](Docs/Adapters.md) · [Contribute](CONTRIBUTING.md)

[![Tests](https://github.com/dgruhin-hrizn/GPU-Coordinator/actions/workflows/ci.yml/badge.svg)](https://github.com/dgruhin-hrizn/GPU-Coordinator/actions/workflows/ci.yml)

> **Before you install**
>
> Monitoring works as soon as you open the app. To share GPU time, at least one workload needs a pacing adapter. Version 0.3.4 comes in two editions, both Developer ID signed by **HORIZN INC** and notarized by Apple. Neither has analytics or a cloud backend. You can [review and build it locally](Docs/Verification.md#build-and-inspect-locally). Development used substantial AI assistance. There has been no independent security audit.

## Choose one download

| [Release 0.3.4](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/tag/v0.3.4) | What it includes |
| --- | --- |
| [Standard for Apple Silicon](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/download/v0.3.4/GPU-Coordinator-0.3.4-macOS-arm64.zip) | Recommended. Workload priorities, adaptive pacing, temperatures and fan RPM. No privileged helper or administrator prompt. |
| [Fan Boost for Apple Silicon](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/download/v0.3.4/GPU-Coordinator-0.3.4-Fan-Boost-macOS-arm64.zip) | All standard features plus experimental fixed RPM holds and temperature curves. Requires administrator approval only when starting boost. Fixed holds have simulation coverage. Short curve handback tests passed on one M5 Ultra Mac Studio. [Read the safety limits first](Docs/Thermals.md#experimental-fan-boost). |

[Verify the ZIP and publisher](Docs/Verification.md), extract the app and drag **GPU Coordinator.app** to **Applications**. Open it from there and look for a fan or chip in the menu bar. Both editions keep the same settings and launch with boost off.

**Upgrading or switching editions?** Stop any active boost first and confirm all fans say **Automatic** in Thermals. Choose **Gear → Quit GPU Coordinator**, replace the application in Applications, then open the new copy.

## The menu bar

<p><img src="Docs/menu-bar.gif" width="253" alt="Animated menu bar preview with 82 percent GPU load and two fans at 1480 and 1490 RPM"></p>

The percentage is total GPU load. The two numbers are measured fan speeds in RPM. The icon follows the faster fan, scaled down so you can see the blades turn. The preview uses simulated readings.

- **Hover** over the icon for temperatures, pressure, fan targets and control modes. Click to open the panel. Hover over any mode, profile or priority slider to learn what it does before changing it.
- **Gear → Menu bar** lets you show GPU and fan speeds, add average temperature, show the fastest fan, or choose just GPU load or fan speeds. The menu reserves space for changing digits to keep the panel steady.
- **Animate fan** toggles motion independently of monitoring. macOS Reduce Motion also stops it. A fanless Mac shows a chip and GPU load. Monitoring needs no administrator access.

The gear opens a **Settings page** in the panel. While the panel is open, the menu bar icon and numbers stay still so you can finish changing settings. The live readings inside Thermals, workload pacing and the fan watchdog keep running. Close the panel to see your new menu bar layout.

<p><img src="Docs/settings.png" width="360" alt="Settings with five display options, the animation switch, priority presets and links to local documentation"></p>

## Why we built it

We wanted to ask a local language model a question while a long render was running on the same Mac Studio. Both workloads fit comfortably in unified memory. Each ran well on its own. Once the render started, the model could slow to a few tokens a second. Stopping the render every time we needed a reply defeated the point of running both locally.

Our first prototype let the renderer pause between batches of GPU work while the model was generating. Putting that pause in the worker meant we could leave saved workflows alone. We then split the responsibility so other apps could join in. Each worker knows **where it can safely pause**. GPU Coordinator watches demand and tells each worker **how much to yield**.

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

<p><img src="Docs/priorities.png" width="383" alt="Priorities and token targets using simulated data"> <img src="Docs/engines.png" width="383" alt="Engine library using simulated online status"></p>

*Screenshots use simulated activity and settings.*

1. **Choose workloads.** Open **Engines** for a local server, or **Add app** for an application, script or SDK client. A new configuration includes example ComfyUI and oMLX rows. Remove unused rows with their **•••** menus. The coordinator never installs an engine or plugin for you.
2. **Check the connection.** For a server, confirm that you trust the service on the listed loopback port before choosing **Add**. Use **Added → Change port** if needed. The optional library scan stops when you leave the library. Online only means a server responded.
3. **Connect a background worker.** Follow the [adapter instructions](Docs/Adapters.md) for your engine. For a custom worker, use **••• → Copy app ID** and supply that ID to the [SDK](Docs/Protocol.md). The green dot during work means a pacing client is connected. Orange indicates demand that can ask other workers to yield.
4. **Start with Auto.** With two workloads, click **Equalize** for 50/50. Drag a slider or use its stepper to change priority. Other shares adjust to keep the total at 100%. For an interactive model, choose **••• → Keep at full speed** to reserve its share while allowing it to run without pauses.
5. **Try it under load.** Start only the background job. Its target should reach 100% in Auto with thermal pacing on Monitor. Start a chat request and watch that target drop. When the request ends it should recover. If nothing changes, check the signal for the chat workload and the pacing adapter on the background job.

| Mode | When to use it |
| --- | --- |
| Auto | Share capacity across active workloads and return idle shares to busy workers. |
| Adaptive | Use **••• → Set token goal** on a worker with live rate data. The app adjusts shares as measurements arrive. Enter zero to clear a goal. |
| Fixed | Keep configured shares even when another workload is idle. |
| Off | Release workload limits and keep monitoring. A fan session has its own Stop button. |

For an oMLX server, **••• → Observe oMLX activity** can detect generation without changing the requesting client. This opt-in reads the port and key from the local oMLX settings and sends the key to the loopback activity endpoint. Only enable it for a trusted service. See [privacy and removal](PRIVACY.md).

## Thermals

<p><img src="Docs/thermals.png" width="383" alt="Custom workload curve with fixed columns for fan readings"> <img src="Docs/fan-boost.png" width="383" alt="Fan Boost profile, temperature thresholds, and the Start curve button"></p>

*Simulated readings. Workload pacing is available in both editions. The Fan control tab requires the optional Fan Boost edition.*

Click **Thermals** below the GPU graph. Each row separates **Live RPM** from the **Target** the controller is requesting. **Automatic** means macOS controls the fan. The orange dot shows where the current temperature falls on the curve. The back arrow returns to priorities and changes are saved as you make them.

**To manage heat through workload pacing**, leave **Monitor** selected for readings only, or choose **Auto** to respond to serious or critical pressure from macOS. This works on fanless Macs. **Quiet**, **Sustained** and **Custom** also use GPU temperature when available. Choose **GPU average** for a steadier signal or **Hottest GPU** to react to the warmest channel. Both curves use that choice.

### Set a fixed fan speed

<p><img src="Docs/fixed-rpm.png" width="365" alt="Fixed RPM editor showing a saved 3500 RPM target within a simulated range of 1000 to 3625 RPM"></p>

1. In the **Fan Boost edition**, open **Thermals → Fan control → Fixed RPM**. Close other fan utilities and check every fan says **Automatic**.
2. Type a whole number in the range shown for your Mac. For example, enter **3500** only if it is within your displayed range. **Save** or Return remembers the number without changing hardware.
3. Choose **Start hold…** and approve the administrator prompt. **Save & start…** does both steps. Check **Target** for the requested RPM and **Live RPM** for actual speed. A fan already at or above the request stays with macOS. The app never requests a slowdown.
4. Choose **Stop hold** before editing the speed or quitting. Check that all fans return to **Automatic**. The hold has no 30-minute session timer. It ends on Stop, normal quit, sleep, loss of valid readings or a safety check. A saved target never starts itself.

### Use a temperature curve instead

Choose **Temperature curve** to vary speed with temperature for up to 30 minutes. **Early** starts at 55°C, **Balanced** at 65°C and **Late** at 75°C. **Custom** lets you set both thresholds and the peak. The preview estimates the requested RPM. Choosing a profile alone saves a preference. **Start curve…** requests authorization. Below the start temperature or when the fan is already fast enough, the helper can wait without changing the speed. **Stop curve** requests automatic control.

**Fan control is experimental.** Fixed holds have been tested with simulated fans. Two short hardware tests of the curve helper on one M5 Ultra confirmed automatic handback after Stop and lost heartbeat. A helper crash, forced termination or firmware error can prevent recovery. [Read the limits and recovery steps](Docs/Thermals.md#stop-and-recover).

### Build from source

With Xcode command line tools installed, run these commands from the repository root to build the standard app locally.

```sh
./build.sh
open "build/GPU Coordinator.app"
```

See [build and verification instructions](Docs/Verification.md#build-and-inspect-locally) for the optional edition. Only one coordinator can own a settings directory. For headless operation, quit the menu app and run `"build/GPU Coordinator.app/Contents/MacOS/GPUCoordinator" --serve`. The [user guide](Guide.txt) covers workload settings and the local relay.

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
