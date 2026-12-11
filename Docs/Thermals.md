# Thermals on Apple Silicon

Open **Thermals** under the GPU graph. On a fresh install or an upgrade from 0.2, **Monitor** shows readings without reducing work. The standard download always leaves fan control with macOS.

<p><img src="thermals.png" width="360" alt="Standard app with a custom workload curve and simulated temperatures"> <img src="fan-boost.png" width="360" alt="Fan Boost edition with the experimental controls off"></p>

*Simulated readings. The right panel exists only in the Fan Boost edition.*

## What can work on each Mac

| Capability | Requirement | If unavailable |
| --- | --- | --- |
| Pressure-based pacing | Apple Silicon, macOS 14 or later and a cooperating worker | Unknown pressure alone causes no additional reduction. Apple's own thermal management continues. |
| GPU temperatures | Readable, plausible GPU channels from AppleSMC | Temperature curves fall back to pressure. No CPU temperature is substituted. |
| Fan RPM | All reported fans provide plausible readings | The app shows unavailable or no fans. Fanless Macs still support workload pacing. |
| Experimental boost | Fan Boost edition, valid temperatures, compatible per-fan mode and target keys, all fans automatic and macOS authorization | Disabled or refused. Readable RPM does not guarantee writable controls. |

The design uses capabilities across the M series. Read-only telemetry was checked on an M5 Ultra Mac Studio with 168 usable GPU channels and two fans. Other chip families and macOS releases may expose different keys or none. **No physical fan writes were tested.** Fan control and fault recovery were exercised with simulated devices. These profiles express workload preferences, not Apple temperature limits or safety ratings.

## Understanding the readings

[macOS thermal pressure](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/RespondToThermalStateChanges.html) is system-wide. GPU load is the device utilization the driver publishes. Neither attributes temperature or utilization to a specific job.

[SensorReader](../Sources/Sensors.swift) enumerates `Tg*` channels. **GPU average** is the arithmetic mean of the accepted readings, calculated here. **Hottest GPU** is their maximum. The app skips unreadable values, readings outside 15–120°C and exact 40°C values that may be inactive placeholders. That heuristic can also omit genuine 40°C readings. The channel count can change. The reader normally samples every two seconds, expires old samples after six seconds and backs off when hardware data is unavailable. These are undocumented interfaces.

## Workload pacing

The profile reduces live **targets** for cooperating workers. It leaves the displayed priority split intact. For example, a 50% target at an 80% thermal scale becomes 40%. Protected workers remain exempt unless **Include protected apps** is selected. Adaptive feedback pauses while a thermal limit applies. The main **Off** mode disables workload pacing.

| Profile | Temperature response | Pressure response |
| --- | --- | --- |
| Monitor | None | None |
| Auto | None | Serious caps the scale at 60%, critical at 25% |
| Quiet | 60–80°C, down to 40% | Auto limits plus 85% at fair |
| Sustained | 75–90°C, down to 65% | Auto limits |
| Custom | Choose start, end, minimum scale and recovery delay | Auto limits |

The lower of the two scales wins. Reductions start immediately. Recovery waits ten seconds by default, then adds up to five percentage points every two seconds. Start with Auto, especially if your Mac lacks usable temperature readings.

## Experimental fan boost

**Manual fan control is experimental. No physical writes have been verified.** Start with the standard edition if you only need workload pacing. Check [the privileged code and its limitations](../SECURITY.md) before granting access.

Choose the **Fan Boost** ZIP on the [release page](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases/tag/v0.3.1) and [verify the download](Verification.md). Quit the standard app and replace it with the Fan Boost edition. Both have the same name and share settings. The standard app has no privileged helper. To compile the optional edition yourself, run

```sh
./build.sh --with-fan-boost
open "build/boost/GPU Coordinator.app"
```

1. Close other fan utilities and confirm the fans are in automatic mode. Leave boost off if there is any doubt.
2. Under **Thermals → Fan boost**, choose Early (55–78°C), Balanced (65–85°C), Late (75–90°C) or Custom. The curve starts at 40% of the interval between each fan's reported minimum and maximum RPM. Custom can cap the peak. The optional load setting advances the start by 5°C after five seconds at or above 80% utilization. The temperature filter rises faster than it falls.
3. **Start 30-minute boost** asks for confirmation and macOS administrator authorization. Sessions do not restart automatically. Changing a profile alone cannot authorize writes. **Off** in the scheduling panel does not stop an authorized boost.

The [app](../Sources/BoostSession.swift) stages a temporary copy in a root-only directory, checks its SHA-256 against a digest embedded at build time and runs it with a clean environment. The [helper](../Helper/main.swift) connects to a private Unix socket. Both peers check user IDs. The app sends only a percentage, automatic or stop. The [guard](../Sources/FanControl.swift) checks the fan count, limits, existing mode, target and readback. It requests increases only. A falling curve can release the fans back to macOS. There is no firmware override, arbitrary key writer, persistent privileged service or password storage.

## Stop and recover

Choose **Stop boost** and check for the return-to-macOS confirmation. The [watchdog](../Helper/Session.swift) also attempts to restore automatic mode on app disconnect, a four-second heartbeat timeout, expiration, lost valid telemetry, serious or critical pressure or a failed write. The app requests a stop before sleep and on normal quit. A lost reply is not confirmation of handback.

If the helper is killed, the driver hangs or firmware refuses the reset, automatic handback can fail. Stop heavy work, quit other fan controllers and restart the Mac if you cannot verify automatic operation. Do not restart boost. If abnormal fan behavior continues, stop using the feature and contact Apple support. Never disable SIP or use arbitrary SMC writes to force support.

## References

[MacFanControl](https://github.com/raminsharifi/MacFanControl) was a useful reference for sensor filtering and the variation between Apple Silicon machines. See also the community [SMC key notes](https://github.com/sebhildebrandt/macos-smc/blob/main/docs/smc-keys.md) and [SMC protocol description](https://github.com/yolo-labz/fand/blob/main/docs/SMC-PROTOCOL.md). The implementation here is independent Swift code. These projects do not endorse or certify it.
