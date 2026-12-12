# mbx through the RunsOn agent's remote cache

Status: one-run smoke test, 2026-11-02. It checks behavior, not performance.

## Question

Does `remote_cache: mbx` from runs-on/action v2.6.0 serve mbx's conditional manifest contract, and does a fresh runner build from what another job published through it?

## Test setup

| Item      | Value                                                                                                                                                                                      |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Stack     | RunsOn v3.6.0-rc.2 (public release candidate), Flex CloudFormation, `EnableCacheIsolation: "true"`, default 10-day retention                                                               |
| Runners   | Two fresh 2-vCPU Linux x64 spot runners with `extras=s3-cache`, one per job                                                                                                                |
| Action    | `runs-on/action@v2` (v2.6.0) with `remote_cache: mbx`, then `jdx/mr-boxington-action@v1.7.2` with `backend: remote`, which installed mbx 1.29.1                                            |
| Workload  | A generated two-crate workspace depending on `serde` 1.0.228 with `derive`, `serde_json` 1.0.145 and `anyhow` 1.0.100; `mbx build --workspace --locked`, dev profile                       |
| Namespace | `MBX_REMOTE_NAMESPACE` unique to the run, so the first job started from an empty remote                                                                                                    |
| Publish   | The first job ran `mbx build` with `GITHUB_EVENT_NAME=push GITHUB_REF_TYPE=branch GITHUB_REF_PROTECTED=true` so mbx's client would publish; the agent still scoped writes to the job's ref |
| Probe     | Before the build, `curl` against a random `v1/action-manifests/...` key under `MBX_REMOTE_URL`, with mbx's protocol and namespace headers                                                  |

The second job depended on the first and ran the same build without the publishing override.

## Observations

Protocol probe on one manifest key:

| Request                                   | mbx expects        | Agent                          |
| ----------------------------------------- | ------------------ | ------------------------------ |
| `GET` on a missing key                    | 404                | 404                            |
| `PUT` with `If-None-Match: *`, new key    | 2xx                | 204                            |
| `PUT` with `If-None-Match: *`, key exists | 412                | 204; the entry was replaced    |
| `GET` on the existing key                 | 200, strong `ETag` | 200, `ETag: "<32 hex digits>"` |
| `PUT` with `If-Match: "stale"`            | 412                | 204; the entry was replaced    |
| `PUT` with `If-Match` of the current tag  | 2xx                | 204                            |

mbx's own summaries:

| Job                      | mbx summary                                                                                           | Cargo `Finished` |
| ------------------------ | ----------------------------------------------------------------------------------------------------- | ---------------- |
| Publish, empty remote    | 0 hits, 0 misses, 26 not looked up, 4 bypassed (build-script declarations pending); 76.8 MiB uploaded | 6.95 s           |
| Fresh runner, same input | 26 hits, 0 misses, 26 prefetched; 76.8 MiB downloaded; 9.80 s compiler time avoided                   | 1.23 s           |

Neither build logged a manifest lookup failure or a remote request failure.

## Interpretation

- The agent's `ETag` is strong, so mbx reads and publishes manifests through it; the fresh runner found its predictions and prefetched every object.
- The agent's `PUT` ignores conditional headers. mbx resolves a concurrent manifest update only when the server answers 412, so two jobs publishing the same task manifest at once can lose one job's predictions without either client noticing. The [implementation reference](../reference/compiler-cache-implementation.md#remote_cache-mbx) traces the client code and what a lost prediction costs.
- The first build's 26 "not looked up" compilations show that an empty remote gives a fresh checkout no keys to look up; mbx still publishes them.

## Limitations

- One run per job, on a release candidate; v3.6.0 may change before release.
- A small dependency graph on 2-vCPU runners. The timings show the path works; they are not a benchmark and do not compare with the [Magic Cache helper results](runs-on-magic-cache-sccache-vs-mbx.md), which used a different transport, workload and runner size.
- The lost-update consequence is inferred from mbx's source and the probe; no concurrent publishers were run.
- Lookup-index limits, retention, request counts and pull-request reads were not checked.

## Implications

- `remote_cache: mbx` works end to end on v3.6.0-rc.2 for a single publisher.
- Qualify it with concurrent publishers of one manifest before relying on it. The upstream question is on [runs-on/action#81](https://github.com/runs-on/action/pull/81#issuecomment-6567779634). Performance and a pull request reading its base branch are covered by the [agent benchmark](runs-on-agent-remote-cache-sccache-vs-mbx.md).
