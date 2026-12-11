# Changelog

## 0.3.0 · December 10, 2026

- Added a read-only thermal dashboard, calculated GPU average, hottest channel, fan RPM and optional workload pacing profiles. Monitor is the default. Existing scheduling preferences are retained.
- Made additional engine discovery a per-visit choice. Configured local observers continue to run. A credentialed oMLX probe now requires an explicit configured port. If activity disappears, verify the server configuration or use SDK signals.
- Restricted snapshot permissions and rejected duplicate or ambiguous relay headers. Added privacy, removal and private disclosure instructions.
- Added Apple Silicon CI, a standard bundle inventory check and a tag-based build provenance workflow.
- Added a separate experimental fan-enabled source build. Direct writes require a temporary authorized session. Automatic handback has simulated test coverage only. The public app contains no fan helper.

## [0.2.0](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/tag/v0.2.0)

- Introduced the standalone coordinator, automatic and adaptive priorities, protected clients, the local file protocol, four SDKs and optional engine adapters.
