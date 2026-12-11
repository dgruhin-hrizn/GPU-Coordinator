# Changelog

## 0.3.3 · December 10, 2026

- Added an original animated menu bar fan. It follows the fastest measured RPM, respects Reduce Motion and can be paused from the gear menu. The animation reuses the existing sensor sample.
- Stabilized menu width and temperature, RPM, target and mode columns. Thermals now separates live readings from fan and pacing profiles, with clearer curve markers and an always-visible Stop button on either Thermals tab during boost.
- Added hover instructions for priorities, scheduling modes, local engines, temperature sources, curves and boost controls.

## 0.3.2 · December 10, 2026

- Show measured fan speeds in the menu bar in both editions. Choose a display under Gear → Menu bar. Thermals and the hover text include per-fan targets and mode when available.
- Fixed a premature Fan Boost stop on hardware that reports the old target briefly after accepting a new one. The helper waits for confirmation without repeating a boost write and reports specific reasons for stopping.
- Verified Stop and heartbeat timeout on one dual-fan M5 Ultra Mac Studio using an instrumented helper. Both fans returned to automatic mode in both short tests. [Details and limitations](Docs/Thermals.md#hardware-test).

## 0.3.1 · December 10, 2026

- Added two Developer ID signed and Apple-notarized downloads for Apple Silicon. Standard contains no privileged helper. Fan Boost includes optional fan curves and keeps manual control off at launch.
- Made Cancel the default in the fan authorization dialog and added a warning about simulation-only testing.
- Signed the helper before embedding its digest in the app. Release checks verify the publisher, secure timestamps, hardened runtime, helper digest, stapled tickets and Gatekeeper acceptance.
- Added signed download hashes to the tagged source. GitHub attests the source archive and the release checksum manifest. The signing key stays outside GitHub.

## 0.3.0 · December 10, 2026

- Added a read-only thermal dashboard, calculated GPU average, hottest channel, fan RPM and optional workload pacing profiles. Monitor is the default. Existing scheduling preferences are retained.
- Made additional engine discovery a per-visit choice. Configured local observers continue to run. A credentialed oMLX probe now requires an explicit configured port. If activity disappears, verify the server configuration or use SDK signals.
- Restricted snapshot permissions and rejected duplicate or ambiguous relay headers. Added privacy, removal and private disclosure instructions.
- Added Apple Silicon CI, a standard bundle inventory check and a tag-based build provenance workflow.
- Added a separate experimental fan-enabled source build. Direct writes require a temporary authorized session. Automatic handback has simulated test coverage only. The public app contains no fan helper.

## [0.2.0](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/tag/v0.2.0)

- Introduced the standalone coordinator, automatic and adaptive priorities, protected clients, the local file protocol, four SDKs and optional engine adapters.
