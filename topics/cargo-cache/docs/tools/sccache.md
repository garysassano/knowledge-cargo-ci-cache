# `sccache`

## Summary

| Field         | Value                                                                                                                                                               |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Status        | Qualified candidate ([D7](../decisions/README.md)); on RunsOn, prefer `remote_cache: sccache` through the agent (RunsOn v3.6.0+) over direct S3                     |
| Use when      | Jobs start with a clean target, source changes frequently, and eligible compiler outputs are reusable across commits.                                               |
| Main tradeoff | Cargo orchestration, per-object remote operations, non-cacheable calls, build scripts, and final linking still run on every job; misses also lose Cargo pipelining. |

## Related Files

| File                                                                                    | Purpose                                                                                                               |
| --------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| [RunsOn `sccache` canary workflow](../../examples/workflows/runs-on-sccache-canary.yml) | Generic trusted-writer canary without a separate Cargo-input archive and with compiler-cache statistics.              |
| [Mr. Boxington comparison](mr-boxington.md)                                             | Experimental alternative with separate local and fresh-runner evidence.                                               |
| [Implementation reference](../reference/compiler-cache-implementation.md)               | Pinned compiler-cache behavior, embedded dependencies, durability boundaries, and dated release status.               |
| [RunsOn research](../research/runs-on-sccache/README.md)                                | Proposed lifecycle, transport, persistence, and performance work; not current features.                               |
| [RunsOn deployment](../deployments/runs-on/README.md)                                   | Direct S3 configuration, namespace, IAM, and runner-specific notes.                                                   |
| [Rust CI cache ecosystem sources](../reference/vendor-ci-cache-sources.md)              | External direct-object, near-cache-service, colocated archive-cache, persistent-runner, and compiler-wrapper designs. |

## Design

`sccache` caches eligible compiler invocations rather than a complete Cargo target tree:

```text
Cargo requests a rustc invocation
  sccache hashes compiler, source, flags, features, and relevant inputs
    hit  -> fetch and materialize that invocation's outputs
    miss -> compile locally and store the new outputs
Cargo continues orchestration and linking on the runner
```

```mermaid
flowchart LR
    cargo[Cargo graph and orchestration]
    wrapper[sccache rustc wrapper]
    key[Compiler-input key]
    store[(S3 compiler-object store)]
    local[Local compilation]
    target[Clean local target tree]
    link[Local non-cacheable work and linking]

    cargo --> wrapper --> key
    key -->|hit| store --> target
    key -->|miss| local --> target
    local --> store
    cargo --> link --> target
```

Old compiler objects can remain in S3 until lifecycle expiry without being downloaded into every job. A lockfile, feature, compiler, or flag change creates different object keys instead of copying a previous target archive into a new one.

## Required Configuration Principles

- Set `CARGO_INCREMENTAL=0`; `sccache` and rustc incremental compilation are not compatible.
- Keep `target/` disposable and on fast local storage.
- Use a repository-, platform-, and schema-specific S3 prefix.
- Install `sccache`; enabling a backend does not install the executable.
- Print `sccache --show-stats` even when the build fails.
- Keep Cargo registry/Git input caching as a separate measured choice.
- Confirm object lifecycle, request cost, namespace growth, and error handling.

## RunsOn backends

RunsOn has two released sccache integrations in runs-on/action v2.6.0. The canonical configuration is in the [RunsOn deployment map](../deployments/runs-on/README.md#compiler-caches-through-magic-cache) and the versioned behavior in the [implementation reference](../reference/compiler-cache-implementation.md#remote_cache-sccache).

| Input                   | Backend                                                                                                     | Isolation                                                         | Status on 2026-12-12                                                                                                      |
| ----------------------- | ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `remote_cache: sccache` | sccache's WebDAV storage served by the RunsOn agent (RunsOn v3.6.0+), stored in the stack's S3 cache bucket | GitHub branch scoping and the stack's cache isolation             | Released; needs RunsOn v3.6.0 (released 2026-11-04); measured on rc.2; v3.7.1 adds read prefetch                          |
| `sccache: s3`           | Direct S3 in the stack bucket, with the runner role                                                         | None at the IAM level: every job on the stack can write `cache/*` | Released; basis of the archived S3 benchmarks                                                                             |
| `sccache: true`         | sccache's GitHub Actions cache backend served by Magic Cache (RunsOn v3.5.0+)                               | GitHub branch scoping and the stack's cache isolation             | Closed unreleased ([runs-on/action#78](https://github.com/runs-on/action/pull/78)); measured in the Magic Cache benchmark |

Each requires installing `sccache` separately. With `remote_cache: sccache`, install it after the action and before compiling; the first client starts the daemon with the exported settings.

## Trust And Isolation

- With `remote_cache: sccache` on a stack with Magic Cache isolation, writes are limited by the job's GitHub cache token: a pull request writes only its own scope, and low-trust triggers only read. The WebDAV URL stands for the job's token, so any process in the job that reads it can use those scopes on the runner.
- Direct S3 traffic does not inherit that isolation. `SCCACHE_S3_RW_MODE=READ_ONLY` limits `sccache` itself, but arbitrary workflow code can still use the runner role's stack-wide permissions. Use direct S3 only where every job is trusted, or enforce read-only access with a separate role or stack.

The writer policy must be enforced by credentials or an equivalent infrastructure boundary, not only by a workflow condition.

## What It Reuses

Current upstream Rust support caches crate outputs that do not invoke the system linker, including common `rlib`, `staticlib`, and metadata compilation. Outputs that invoke linking, such as binaries, procedural macros, `cdylib`, and `dylib`, are not cached in the same way.

Even a perfect cacheable hit rate leaves:

- Cargo dependency-graph traversal.
- Build-script execution and related orchestration.
- Procedural-macro and other linker-invoking outputs.
- Individual remote object lookups, downloads, decompression, and writes.
- Final linking and unsupported outputs.
- Creation of a fresh target tree.

## Strengths

- Reuses compiler work without restoring a complete historical target archive.
- Misses and invalidation occur per compiler invocation instead of per monolithic target tree.
- Avoids full-target tar/zstd extraction and recompression.
- Supports reuse across source changes when unaffected compiler inputs remain identical.
- Exposes hits, misses, non-cacheable calls, errors, and cache size statistics.

## Limitations

- High hit rate can still have modest absolute value on short builds.
- Thousands of small remote operations can create a latency floor.
- Build scripts, linking, and unsupported crate types remain local.
- Warm-cache and cold-population behavior differ.
- On a miss, the client passes rustc's output to Cargo only when the compile has finished, so Cargo cannot start dependent crates early (pipelining). On a large runner a cold build, or a change to a central crate, can be slower than no cache.
- Every lookup, hits included, first runs rustc with `--emit dep-info` to list the crate's sources.
- The GitHub Actions backend, which the unreleased `sccache: true` used, keeps all entries under one version that includes sccache's own version, so each upgrade starts empty, and a busy scope can exceed Magic Cache's 50,000-entry lookup index. Whether that index applies to the agent's WebDAV storage was not assessed.
- Direct object storage needs lifecycle, IAM, namespace, monitoring, and cost ownership.
- A compiler-cache outage or wrapper failure needs a tested rollback to direct rustc execution.

## Evidence

- [Agent benchmark](../evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md) (sccache 0.18.0, `remote_cache: sccache`, RunsOn v3.6.0-rc.2, 32 vCPU): 11.4 s warm against about 32 s for no cache, but 60.8 s cold and 55.0 s on a pull request changing a central crate. The dependents of a missed crate again started 21.5 s after it, against 12 s without a cache. One of two pull-request re-runs reused its own entries (11.4 s); the other wrote its 30 entries under new keys.
- [Magic Cache benchmark](../evidence/runs-on-magic-cache-sccache-vs-mbx.md) (sccache 0.18.0, the unreleased `sccache: true`, RunsOn v3.5.0, 32 vCPU): within about 1 s of the agent results. Re-runs of the same pull request wrote their 30 entries under new keys each time and never reused them; the cause was not found.
- [Cache-strategy benchmarks](../evidence/cache-strategy-benchmarks.md) (direct S3, sccache 0.17): the strong default-server warm result, cold-population regression, input-archive ablation, slower client-side modes, and incomplete multilevel writes. The read-only control showed that uploads were not the sole cold penalty.
- [Mr. Boxington comparison](../evidence/mr-boxington-vs-sccache.md): separate local and containerized fresh-runner observations.

## Decision

[D7](../decisions/README.md) owns the status. On RunsOn, use `remote_cache: sccache` through the agent rather than direct S3, and qualify it on the target runner size and change pattern: its warm benefit can be outweighed by its miss path, which is in sccache's client whatever the storage. Do not combine it with a separate input-only Cargo archive by default, do not enable client-side or multilevel modes from architecture claims alone, keep a direct-rustc rollback, and do not adopt any mode from hit rate alone.

## Upstream References

- [`sccache` Rust support and limitations](https://github.com/mozilla/sccache/blob/main/docs/Rust.md)
- [`sccache` S3 backend](https://github.com/mozilla/sccache/blob/main/docs/S3.md)
- [`Mozilla-Actions/sccache-action`](https://github.com/Mozilla-Actions/sccache-action)
- [RunsOn `sccache` example](https://github.com/runs-on/action#sccache)
- [sccache GitHub Actions cache backend](https://github.com/mozilla/sccache/blob/main/docs/GHA.md)
