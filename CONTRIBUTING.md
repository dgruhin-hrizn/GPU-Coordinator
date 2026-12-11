# Adding an adapter

Start with the least invasive signal the engine supports. Detection means a service responded. Observation requires an actual request or task. Cooperation requires pacing at a safe completion boundary. Adaptive feedback also needs a fresh, meaningful throughput measurement.

For an engine using an existing probe, add a JSON record to [the registry](Registry/engines.json). Test locally with a JSON array in `adapters.json` beside `policy.json` and restart the coordinator. Local IDs must be unique. Bundled IDs win collisions. An example follows.

```json
[{"id":"local-chat","name":"Local Chat","kind":"openai","port":12345,"hint":"Use the relay to observe active requests."}]
```

Available kinds are `client`, `openai`, `llama`, `strata`, `studio`, `ollama` and `vllm`. The registry accepts only built-in probe types. It cannot name code, arbitrary hosts, headers, URLs or shell commands. A client-only entry can omit the port. Keep names under 41 characters and hints under 101 characters.

For a new protocol, add a bounded loopback parser in `Sources/Discovery.swift` and fixture tests for busy, resident-but-idle, unavailable, malformed and expired data. Avoid capturing prompts or keys. Describe what the signal measures, its failure behavior, supported versions, how to disable it and which checks you ran. For a native patch, pin the source hash and gate the change behind an explicit per-process opt-in.

Run `./test.sh`. Keep real models, logs, private configuration, GPU traces and machine identifiers out of pull requests. Use deterministic fixtures or clearly identified simulated data in screenshots.
