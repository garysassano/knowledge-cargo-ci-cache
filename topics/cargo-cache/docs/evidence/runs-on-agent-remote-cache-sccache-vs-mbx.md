# sccache and Mr. Boxington through the RunsOn agent's remote cache

Measured 2026-11-02. Raw records: [`data/runs-on-agent-remote-cache-sccache-mbx.jsonl`](data/runs-on-agent-remote-cache-sccache-mbx.jsonl).

## Question

Do the released `remote_cache: sccache` and `remote_cache: mbx` integrations of runs-on/action v2.6.0, which store entries through the RunsOn agent, perform like the unreleased Magic Cache integrations measured in the [Magic Cache benchmark](runs-on-magic-cache-sccache-vs-mbx.md)?

- `remote_cache: sccache` points sccache's WebDAV storage at the agent.
- `remote_cache: mbx` points mbx's remote at the agent's key/value cache.

The design repeats the earlier benchmark so that, apart from the RunsOn version, only the transport changes.

## Test setup

| Field       | Value                                                                                                                                               |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| Stack       | RunsOn v3.6.0-rc.2 (public release candidate), Flex CloudFormation, `EnableCacheIsolation: "true"`, default 10-day cache retention                  |
| Runner      | `c7a.8xlarge` on demand (32 vCPU, x86_64), fresh runner per job, `ubuntu24-full-x64` image                                                          |
| Workload    | Public [ruff](https://github.com/astral-sh/ruff) 0.17.0, `cargo build --locked -p ruff`, dev profile, Rust 1.99.0, `CARGO_INCREMENTAL=0`            |
| Timed phase | The build command only. Toolchain installation and `cargo fetch --locked` ran in an earlier, untimed step.                                          |
| Action      | `runs-on/action@v2.6.0` with `remote_cache: sccache` or `remote_cache: mbx`; the no-cache jobs did not run the action                               |
| sccache     | 0.18.0 installed with `taiki-e/install-action` after the action, as its documentation requires                                                      |
| mbx         | 1.24.0, the version of the earlier benchmark, through `jdx/mr-boxington-action@v1.7.2` with `backend: remote`, running `mbx build --locked -p ruff` |
| Repetitions | Two per strategy and scenario, each with its own `SCCACHE_WEBDAV_KEY_PREFIX` / `MBX_REMOTE_NAMESPACE` so repetitions never shared entries           |

The scenarios are those of the earlier benchmark: **cold** (a push with an empty namespace, which builds and publishes), **warm** (another runner, same commit and namespace, after the cold jobs), **pull request, first run** (a pull request that appends one constant to `crates/ruff_linter/src/lib.rs`, reading what the push published) and **pull request, re-run** (the same run re-run a few minutes later). As before, push jobs ran `mbx build` with `GITHUB_EVENT_NAME=push GITHUB_REF_TYPE=branch GITHUB_REF_PROTECTED=true` because the test repository cannot protect branches; pull-request jobs ran unmodified.

## Observations

Build-step seconds, both repetitions:

| Scenario                                       | No cache   | `remote_cache: sccache` | `remote_cache: mbx` |
| ---------------------------------------------- | ---------- | ----------------------- | ------------------- |
| Cold: empty cache, publishes                   | 31.7, 32.6 | 60.5, 61.0              | 35.1, 35.2          |
| Warm: another runner, same commit              | not run    | 11.4, 11.4              | 6.5, 6.6            |
| Pull request changing `ruff_linter`, first run | 31.8, 32.1 | 55.0, 54.9              | 27.1, 27.0          |
| Same pull request, re-run                      | 32.1, 32.1 | 11.4, 55.2              | 27.0, 27.0          |

Whole-job seconds, including setup, toolchain, fetch and post steps:

| Scenario                | No cache | `remote_cache: sccache` | `remote_cache: mbx` |
| ----------------------- | -------- | ----------------------- | ------------------- |
| Cold                    | 58, 55   | 86, 87                  | 62, 62              |
| Warm                    | not run  | 36, 36                  | 31, 32              |
| Pull request, first run | 56, 56   | 79, 78                  | 53, 53              |
| Pull request, re-run    | 55, 55   | 35, 79                  | 54, 51              |

Cache counters:

| Scenario                | sccache                                                                                                              | mbx                                                                               |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| Cold                    | 401 compile requests: 310 misses, 310 writes, 0 write errors, 81 not cacheable; writes took 14.1 s and 14.7 s summed | 597 actions not looked up, 339 bypassed; 1.7 GiB uploaded                         |
| Warm                    | 310 hits, 0 misses                                                                                                   | 410 action hits, 0 misses, 130 and 138 prefetched, 3 bypassed; 1.6 GiB downloaded |
| Pull request, first run | 280 hits, 30 misses, 30 writes                                                                                       | 403 hits, 7 misses, 150 and 143 prefetched, 0 uploads                             |
| Pull request, re-run    | Repetition 1: 310 hits, 0 misses. Repetition 2: 280 hits, 30 misses, 30 writes                                       | 403 hits, 7 misses, 142 and 144 prefetched, 0 uploads                             |

`mbx_summary` action counts are recorded as `action_hits`, `action_misses`, `prefetched_actions`, `actions_not_looked_up` and `bypassed_actions` in the data file, and the bucket size of each cold namespace as `stored_bytes`.

Stored per cold build, from the bucket listing: sccache 311 objects, 251,524,229 bytes (240 MiB); mbx 4,605 objects, 1,785,734,851 bytes (1.7 GiB), including one manifest and the capabilities document. Push entries landed under the isolated `scoped-cache/<owner>/<repo>/<ref scope>/` prefix of the pushed branch, in `sccache/<key prefix>/` and `kv/mbx/<namespace path>/`. The pull request's sccache writes landed under its own ref scope; mbx wrote nothing there but the capabilities document.

Offsets from the start of the build step, pull-request first run:

| Strategy                | `ruff_linter` starts | Its dependents start | Build ends   |
| ----------------------- | -------------------- | -------------------- | ------------ |
| No cache                | +11.9, +12.0 s       | 11.9, 12.1 s after   | +31.8, +32.1 |
| `remote_cache: mbx`     | +6.8, +6.7 s         | 11.9, 11.9 s after   | +27.0, +26.9 |
| `remote_cache: sccache` | +17.5, +17.6 s       | 21.5, 21.4 s after   | +55.0, +54.9 |

In the sccache re-run that hit everything, `ruff_linter` started at +6.2 s and its dependents 2.4 s later.

### Pull-request re-run

The second sccache repetition's re-run wrote 30 entries under keys that its first run had not used: its pull-request scope held 60 entries afterwards, against 30 for the first repetition. All 30 rebuilt compilations, `ruff_linter` included, got new keys. The first repetition's re-run found its own 30 entries and hit everything. The earlier benchmark saw the second behavior in both repetitions and in a third run. The cause was not found.

## Interpretation

- Changing the transport changed almost nothing. Apart from the sccache re-run that hit, every build-step result is within about 1 s of the [Magic Cache benchmark](runs-on-magic-cache-sccache-vs-mbx.md#observations); mbx's warm build was about 0.8 s faster (6.55 s against 7.3 s on average). Whole jobs were 1.5–7 s shorter than on 2026-10-15, no-cache jobs included, so that difference is not attributable to the agent.
- The ranking holds on this 32-vCPU runner. mbx cost about 3 s over no cache when cold, saved about 25.5 s warm and about 5 s on the pull request. sccache saved about 20.5 s warm but cost about 28.5 s cold and 23 s on the pull request.
- sccache's pipelining loss is unchanged: the dependents of a missed `ruff_linter` waited 21.5 s against 12 s without a cache, as before. It belongs to sccache's client, not to the storage.
- The agent stores what the clients send: object counts and bytes match the earlier benchmark, with mbx at about 7× sccache's storage.
- sccache's pull-request re-runs can reuse their own entries, but not reliably: one of two did here, none did before.

## Limitations

- A release candidate; RunsOn v3.6.0 may change before release.
- One public workload, one runner size, one profile and two repetitions. Smaller runners, leaf-crate changes and no-op re-runs were not measured.
- mbx 1.24.0 was kept for comparability; the current release was 1.29.1.
- One publisher per namespace. The agent ignores conditional manifest writes ([smoke test](runs-on-remote-cache-mbx-manifests.md)); concurrent publishers were not run.
- The agent's diagnostics endpoint returned at most 256 operations, so request counts through the agent are not recorded.
- mbx publishing relied on overriding its trusted-context variables in push jobs.
- Times exclude cache expiry and concurrency between jobs.

## Implications

- [D7](../decisions/README.md) and [D9](../decisions/README.md) record the resulting statuses: the released integrations behave like the measured ones.
- The [RunsOn deployment map](../deployments/runs-on/README.md#compiler-caches-through-magic-cache) owns the configuration, and the [implementation reference](../reference/compiler-cache-implementation.md#release-refresh-2026-11-02) owns the versioned behavior.
