# sccache and Mr. Boxington through the RunsOn agent on v3.8.0

Measured 2026-12-12. Raw records: [`data/runs-on-agent-remote-cache-v3-8.jsonl`](data/runs-on-agent-remote-cache-v3-8.jsonl).

## Question

Does the [agent benchmark](runs-on-agent-remote-cache-sccache-vs-mbx.md), run on the v3.6.0-rc.2 release candidate, still hold on a released stack with current tools? Its conclusion that `remote_cache: mbx` is the leading RunsOn option waited on a released RunsOn and on qualification at the target runner size.

## Test setup

The design, workload and scenarios are those of the [agent benchmark](runs-on-agent-remote-cache-sccache-vs-mbx.md#test-setup); only these changed:

| Field   | Then (2026-11-02)                    | Now (2026-12-12)                                                                                                          |
| ------- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------- |
| Stack   | RunsOn v3.6.0-rc.2, cache isolation on | RunsOn v3.8.0, upgraded in place, `EnableCacheIsolation: "true"`, `EnableStickyDiskIsolation: "false"`, 10-day retention |
| Action  | `runs-on/action@v2.6.0`              | `runs-on/action@v2.7.1`                                                                                                   |
| sccache | 0.18.0                               | 0.21.0, plus a control pair with 0.18.0                                                                                   |
| mbx     | 1.24.0 through `mr-boxington-action@v1.7.2` | 2.0.1 through `mr-boxington-action@v1.10.0`                                                                        |

Runner (`c7a.8xlarge` on demand, 32 vCPU, `ubuntu24-full-x64`), workload (ruff 0.17.0, `cargo build --locked -p ruff`, dev profile, Rust 1.99.0, `CARGO_INCREMENTAL=0`), repetitions (two, each with its own namespace) and the four scenarios (cold, warm, pull request changing `ruff_linter`, its re-run a few minutes later) are unchanged.

## Observations

Build-step seconds, both repetitions:

| Scenario                                       | No cache   | `remote_cache: sccache` (0.21.0) | `remote_cache: mbx` (2.0.1) |
| ---------------------------------------------- | ---------- | -------------------------------- | --------------------------- |
| Cold: empty cache, publishes                   | 32.0, 33.0 | 36.3, 36.8                       | 39.5, 39.8                  |
| Warm: another runner, same commit              | not run    | 31.7, 31.7                       | 6.5, 6.4                    |
| Pull request changing `ruff_linter`, first run | 32.1, 31.6 | 31.5, 31.7                       | 18.4, 19.0                  |
| Same pull request, re-run                      | 31.8, 31.9 | 28.9, 11.3                       | 19.1, 19.4                  |

Whole-job seconds:

| Scenario                | No cache | `remote_cache: sccache` | `remote_cache: mbx` |
| ----------------------- | -------- | ----------------------- | ------------------- |
| Cold                    | 58, 60   | 64, 64                  | 68, 67              |
| Warm                    | not run  | 57, 59                  | 34, 36              |
| Pull request, first run | 56, 59   | 59, 58                  | 47, 47              |
| Pull request, re-run    | 55, 58   | 56, 37                  | 45, 46              |

Cache counters:

| Scenario                | sccache                                                                           | mbx                                                                          |
| ----------------------- | --------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| Cold                    | 310 misses, 310 writes, 0 write errors, 81 not cacheable                          | 597 actions not looked up, 339 bypassed; 2.1 GiB uploaded                    |
| Warm                    | 280 hits, 30 misses, 30 writes                                                    | 410 hits, 0 misses, 195 and 186 prefetched, 3 bypassed; 1.7 GiB downloaded   |
| Pull request, first run | 280 hits, 30 misses, 30 writes                                                    | 403 hits, 7 misses, 202 and 207 prefetched, 0 uploads; 1.9 GiB downloaded    |
| Pull request, re-run    | Repetition 1: 304 hits, 6 misses. Repetition 2: 310 hits, 0 misses                | 403 hits, 7 misses, 200 and 220 prefetched, 0 uploads                        |

Control pair with sccache 0.18.0, the version of the earlier benchmark, on the same v3.8.0 stack: cold 59.8 and 60.1 s, warm 54.4 and 55.0 s, warm counters again 280 hits and 30 misses. On v3.6.0-rc.2 the same version had hit all 310 compilations warm in 11.4 s.

### Why sccache's warm builds miss

A third pair on 8-vCPU runners with `SCCACHE_LOG=sccache::compiler=trace` reproduced the 30 warm misses (cold 64.1 s, warm 47.3 s). The warm runner computed 30 hash keys that the cold runner never produced: `get_size2`, `char_str` and 28 of ruff's own crates, which all depend on `get_size2`. `get_size2`'s arguments, sources and environment dependencies match on both runners; its externs include the proc-macro `libget_size_derive2-<hash>.so` under the same path. sccache does not cache proc-macro crates, so each runner compiles that library itself, and sccache hashes the file's contents as an input of every crate that uses it. The keys therefore show that the two runners produced different `get_size_derive2` libraries. Why they differ, and why they did not on v3.6.0-rc.2, was not established: the libraries were not kept.

The other proc-macros in the build (`serde_derive` and others) did not cause misses, so the effect is specific to that crate's output on this stack, not to proc-macros in general.

## Interpretation

- `remote_cache: mbx` holds and improves on a released stack. Warm builds are unchanged (6.5 s against 6.55 s before, five times faster than no cache), and pull requests changing a central crate are now 13 s faster than no cache (18.7 s against 31.9 s on average), against 5 s with mbx 1.24.0. Cold builds cost 7 s more than no cache, against 3 s before, because mbx 2.0.1 uploads 2.1 GiB instead of 1.7 GiB.
- `remote_cache: sccache` lost its warm advantage on this workload. sccache 0.21.0 makes cold builds much cheaper (36.5 s against 60.8 s with 0.18.0, 4 s over no cache), but warm builds and first pull-request runs now match no cache, because one proc-macro library differs between runners and invalidates 30 dependents. The 0.18.0 control shows the change came with the stack or image, not with sccache.
- mbx hit all 410 actions warm on its own cold and warm runners, so a differing library of this kind did not reach its keys. Why was not traced; mbx predicts tasks from published manifests rather than hashing each extern file as sccache does, which would explain it (inference).
- The re-run result is unchanged in kind: one sccache re-run reused its own entries and one did not.

## Limitations

- One workload, one runner size (plus one 8-vCPU diagnostic pair), two repetitions.
- Versions of the stack, action, sccache and mbx all changed at once; only sccache's was isolated with a control.
- The cause of the differing `get_size_derive2` library is unknown, so other workloads may see more, fewer or no such misses. Checking for it needs `SCCACHE_LOG=sccache::compiler=trace` and a comparison of hash keys across two runners, as here.
- One publisher per namespace; concurrent publishers were not run, and the agent still ignores conditional manifest writes ([v3.8.0 checks](runs-on-v3-8-checks.md#agent-manifest-writes)).
- RunsOn v3.7.1 changed `fsync` to return at once; I/O-heavy phases are not like for like with the release-candidate runs.

## Implications

- [D9](../decisions/README.md): `remote_cache: mbx` is qualified on released RunsOn at 32 vCPU for a single publisher per manifest; concurrent publishers remain the open condition.
- [D7](../decisions/README.md): `remote_cache: sccache` needs a two-runner warm check on the target workload before adoption; on ruff it currently saves nothing warm.
- The [RunsOn deployment map](../deployments/runs-on/README.md#compiler-caches-through-magic-cache) owns the configuration.
