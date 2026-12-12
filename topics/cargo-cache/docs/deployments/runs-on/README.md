# RunsOn Deployment Map

This page maps the repository's cache approaches onto RunsOn. It owns RunsOn runner prerequisites, Magic Cache and the agent's per-object compiler caches (`remote_cache`), direct S3 `sccache`, sticky-disk behavior, and the boundary with the archived EBS snapshot approach. Generic Cargo tradeoffs remain in [Approaches](../../approaches/README.md).

## Choose A Platform Shape

| Situation                                                        | RunsOn shape                                                                                                                         | Status                                                                                                                  | Example                                                                                                                              |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| Establish a safe PR-CI baseline                                  | Mise-managed tools, input-only `Swatinem/rust-cache` through Magic Cache, ephemeral local `target/`, and normal checkout             | Recommended practical default; remove the input cache if it does not pay for itself                                     | [`runs-on-mise-rust-cache.yml`](../../../examples/workflows/runs-on-mise-rust-cache.yml)                                             |
| Reuse compiler outputs across changing commits                   | Ephemeral local `target/` with `remote_cache: sccache` or `remote_cache: mbx` through the RunsOn agent, with cache isolation enabled | mbx measured on released v3.8.0 at 32 vCPU; sccache needs a two-runner warm check; concurrent mbx publishers untested | [Compiler caches through Magic Cache](#compiler-caches-through-magic-cache)                                                          |
| Reuse compiler outputs with released components only             | Ephemeral local `target/` with Mr. Boxington GitHub object mode, or direct S3 `sccache` on a trusted stack                           | Qualified canaries; direct S3 is not repository-isolated                                                                | [Mr. Boxington](../../tools/mr-boxington.md), [`runs-on-sccache-canary.yml`](../../../examples/workflows/runs-on-sccache-canary.yml) |
| Persist Cargo registry and Git inputs without archives           | RunsOn sticky disk with built-in `rust` mode                                                                                         | Test after RunsOn v3.2 upgrade                                                                                          | [Sticky-Disk Options](#sticky-disk-options)                                                                                          |
| Preserve a native target filesystem                              | Sticky disk with built-in `rust` mode and a custom target path                                                                       | Higher-complexity fallback experiment                                                                                   | [Sticky-Disk Options](#sticky-disk-options)                                                                                          |
| Speed up repeated checkouts of a large repository                | `extras=git-cache` (v3.6.0+), or a sticky disk with `git` mode before `actions/checkout`                                             | git-cache smoke-tested on v3.8.0; serves Cargo Git dependencies only with `CARGO_NET_GIT_FETCH_WITH_CLI=true`           | [Git Checkout Mode](#git-checkout-mode)                                                                                              |
| Repeat an exact, stable workload with a small target tree        | Whole-target archive through Magic Cache with source/build identity in the restore lineage                                           | Conditional narrow option                                                                                               | [`rust-cache-mtime-checkout.yml`](../../../examples/workflows/rust-cache-mtime-checkout.yml)                                         |
| Preserve a complete filesystem with explicit lifecycle ownership | Local EBS snapshot action and mounted snapshot root                                                                                  | Archived alternative                                                                                                    | [`ebs-snapshot.yml`](../../../examples/workflows/ebs-snapshot.yml)                                                                   |

Do not combine archive-managed and sticky/snapshot-managed ownership of the same Cargo paths. The canonical compatibility rule is in [Cargo Path Coverage](../../concepts/cargo-path-coverage.md#compatibility-rule-canonical).

## Version Boundary

Live documentation and release-source review: December 12, 2026, against [RunsOn v3.8.0](https://github.com/runs-on/runs-on/releases/tag/v3.8.0) and [`runs-on/action` v2.7.1](https://github.com/runs-on/action/releases/tag/v2.7.1), covering every release since the November 2 review of v3.5.1, the v3.6.0-rc.2 template, and action v2.6.0. The same day a test stack with cache isolation on was upgraded from v3.6.0-rc.2 to v3.8.0 and re-measured: the [v3.8.0 agent benchmark](../../evidence/runs-on-agent-remote-cache-v3-8.md) and the [v3.8.0 behavior checks](../../evidence/runs-on-v3-8-checks.md) (manifest writes, git-cache with Cargo, the custom snapshot action). Earlier, the stack ran v3.5.0 for the [Magic Cache benchmark](../../evidence/runs-on-magic-cache-sccache-vs-mbx.md) and v3.6.0-rc.2 for the [agent benchmark](../../evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md) and [smoke test](../../evidence/runs-on-remote-cache-mbx-manifests.md). Stack upgrades, Flex label rules and other runner changes are in the github-actions topic's [RunsOn runners](https://github.com/garysassano/knowledge-cicd/blob/main/topics/github-actions/runs-on.md) page. The [provider source map](../../providers/runs-on.md) lists the pages checked, and the [implementation reference](../../reference/compiler-cache-implementation.md#release-refresh-2026-12-12) owns the versioned behavior.

- Sticky disks require RunsOn v3.2.0 or newer. Magic Cache serves sccache's GitHub Actions cache backend from v3.5.0. `remote_cache` requires [v3.6.0](https://github.com/runs-on/runs-on/releases/tag/v3.6.0), released on November 4, 2026; on older stacks the action warns and builds without a remote cache.
- [v3.7.0](https://github.com/runs-on/runs-on/releases/tag/v3.7.0) turns cache isolation and sticky-disk isolation on by default; set both explicitly when upgrading ([how](https://github.com/garysassano/knowledge-cicd/blob/main/topics/github-actions/runs-on.md#upgrading-a-cloudformation-stack)). Enabling cache isolation makes the first build per repository and branch cold. Enabling sticky-disk isolation breaks `runs-on/snapshot@v1` and the archive's [custom snapshot action](#archived-ebs-snapshot-alternative), as [checked on v3.8.0](../../evidence/runs-on-v3-8-checks.md#snapshot-action); `sticky=` disks keep their lineages.
- [v3.8.0](https://github.com/runs-on/runs-on/releases/tag/v3.8.0) leaves Flex jobs with unknown, repeated or malformed labels queued and turns `ami=` off ([label rules](https://github.com/garysassano/knowledge-cicd/blob/main/topics/github-actions/runs-on.md#job-labels-on-flex-stacks)). The RunsOn examples in this archive use `runs-on=${{ github.run_id }}-<name>` with RunsOn labels only and no `ami=`; the same label forms started on the v3.8.0 test stack.
- From [v3.7.1](https://github.com/runs-on/runs-on/releases/tag/v3.7.1), Linux runners return from `fsync` at once unless the job sets `extras=real-fsync`. The archived timings predate this, so record the stack version with every [measurement](../../operations/measuring-cache-performance.md) and do not compare I/O-heavy phases across that boundary as like for like.
- Treat a v2 to v3 migration as a separate infrastructure project with a parallel stack, representative workflow tests, and a rollback window.
- v3.5.0 moved Linux jobs to `/home/runner/work`. Caches keyed on the absolute workspace path miss once after upgrading.
- `runs-on/action@v2` and the sticky-disk documentation agree on a `15m` default for `sticky_wait_timeout`; the examples still set it explicitly.
- Changes in this range that do not alter the Cargo cache shapes here: v3.6.0 `extras=apt-cache` and RunsOn's own runner build; v3.6.1 and v3.6.2 Nx support, security and scheduling fixes; v3.7.0 `zone=` labels, Ubuntu 26.04 minimal images and three Availability Zones for CloudFormation; v3.7.1 `spot=only`. Action [v2.7.0](https://github.com/runs-on/action/releases/tag/v2.7.0) and [v2.7.1](https://github.com/runs-on/action/releases/tag/v2.7.1) add only `remote_cache: turbo` and `remote_cache: nx`.

Establish the clean-target baseline first, upgrade independently, then test compiler caches or sticky storage.

## Magic Cache Input-Only Baseline

Magic Cache replaces the backend used by compatible `actions/cache` calls. It improves transport and capacity characteristics, but cached paths are still archived, downloaded, extracted, cleaned by their owning action, and saved as new immutable objects. Since v3.6.0 large restores download in parallel ranged requests; RunsOn reports a 4 GB restore in 3 to 6 s against about 8 s on v3.5. That shortens the transfer only, not the extraction and recompression that dominated the [archive growth incident](../../evidence/target-archive-growth.md).

The workflow shapes here use Flex per-job labels. For Fleet, configure the capability in the Terraform runner catalog and target the named fleet from workflow YAML; do not copy Flex resource labels into a Fleet job.

Use this order:

1. Select a runner with `extras=s3-cache`.
2. Run `runs-on/action@v2` before any action that uses the cache protocol.
3. Check out normally; source-mtime preservation is unnecessary when `target/` starts clean.
4. Set up Rust and helper tools.
5. Restore Cargo registry and Git inputs with `cache-targets: false` as the pragmatic default, or omit this step for the no-cache control.
6. Build into an ephemeral local target directory.

The input-only settings are:

```yaml
env:
  CARGO_INCREMENTAL: "0"

steps:
  - uses: runs-on/action@v2

  - uses: Swatinem/rust-cache@v2
    with:
      prefix-key: rust-inputs-v1
      cache-targets: false
      cache-bin: false
      cache-all-crates: false
      save-if: ${{ github.event_name == 'push' && github.ref == 'refs/heads/main' }}
```

Use a fresh prefix when cutting over from target caching. Keep PR jobs restore-only and use one trusted canonical writer. This is the low-risk default for most projects because it avoids mutable target persistence. If input-only setup is effectively tied with normal dependency downloads, remove the Rust cache and keep the simpler no-cache baseline.

`jdx/mise-action` can continue to cache Rust, Zig, and helper-tool setup through Magic Cache. Keep `MISE_DATA_DIR` stable, keep Cargo credentials out of it, and do not treat setup-tool caching as Cargo target freshness.

## Compiler caches through Magic Cache

Keep cache isolation on first: it is the default from v3.7.0, but a CloudFormation stack created earlier keeps `EnableCacheIsolation: "false"` until you set it. Magic Cache then stores each repository's entries under its own scoped prefix with GitHub's branch rules: a job reads its own ref, its base branch and the default branch, and writes only its own ref. Low-trust triggers and `cache-mode: read` get read-only tokens. Without isolation, Magic Cache data stays in `cache/*`, which every runner of the stack can write, so the scoping is logical only. The agent's `remote_cache` entries follow the same branch scoping, and isolation covers them.

`runs-on/action` v2.6.0 configures per-object compiler caches through the RunsOn agent with `remote_cache`. It requires RunsOn v3.6.0, released on 2026-11-04; v2.7.0 and v2.7.1 change only non-Rust tools. The versions below are those measured on v3.8.0:

```yaml
# sccache: install it after the action and before compiling
- uses: runs-on/action@v2
  with:
    remote_cache: sccache
- uses: taiki-e/install-action@v2
  with:
    tool: sccache@0.21.0

# Mr. Boxington: set it up after the action
- uses: runs-on/action@v2
  with:
    remote_cache: mbx
- uses: jdx/mr-boxington-action@v1.10.0
  with:
    backend: remote
    version: 2.0.1
```

Measured on ruff with 32-vCPU runners, build-step means of two repetitions, on v3.8.0 with sccache 0.21.0 and mbx 2.0.1 ([evidence](../../evidence/runs-on-agent-remote-cache-v3-8.md)) and on v3.6.0-rc.2 with sccache 0.18.0 and mbx 1.24.0 ([evidence](../../evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md)):

| Build                                 | No cache (v3.8.0) | sccache (v3.8.0) | mbx (v3.8.0) | sccache (rc.2) | mbx (rc.2) |
| ------------------------------------- | ----------------- | ---------------- | ------------ | -------------- | ---------- |
| Cold                                  | 32.5 s            | 36.6 s           | 39.7 s       | 60.8 s         | 35.2 s     |
| Warm, another runner                  | about 32 s        | 31.7 s           | 6.5 s        | 11.4 s         | 6.6 s      |
| Pull request changing a central crate | 31.9 s            | 31.6 s           | 18.7 s       | 55.0 s         | 27.1 s     |

The rc.2 results match, within about 1 s, the unreleased Magic Cache integrations they replaced ([earlier benchmark](../../evidence/runs-on-magic-cache-sccache-vs-mbx.md)).

- On v3.8.0, sccache's warm runner missed 30 of 310 compilations on the same commit, with 0.21.0 and with 0.18.0 alike: a proc-macro library that sccache rebuilds on each runner (`get_size_derive2` in ruff) came out different on the two runners, and every crate using it got a new key. Before adopting `remote_cache: sccache`, build one commit on two runners and check that the second one hits everything; `SCCACHE_LOG=sccache::compiler=trace` shows which keys differ ([diagnosis](../../evidence/runs-on-agent-remote-cache-v3-8.md#why-sccaches-warm-builds-miss)).

- sccache's miss path is in its client, not its storage: on a miss it delays dependent crates until the whole compile is done, so on a large runner a cold build, or a pull request that changes a central crate, is slower than no cache. Pin the sccache version, because each release starts an empty cache, and keep `CARGO_INCREMENTAL=0`.
- From v3.7.1 the agent prefetches, for `remote_cache: sccache`, the entries that the previous run of the same job used. RunsOn reports a hit at about 1 ms instead of 35 ms and a warm Rust build going from 46 s to 39 s. The v3.8.0 runs above had it, but their warm and pull-request jobs ran under different job names from the cold ones, so whether it applied was not checked; prefetch speeds hits and does not change the miss path.
- mbx publishes only from pushes to protected branches. Pull requests read their base branch's objects and rebuild their own changes on every push. Set `MBX_REMOTE_NAMESPACE` before the action to separate namespaces. The agent ignores conditional writes, on v3.6.0-rc.2 and still on v3.8.0, so concurrent publishers of one manifest can lose each other's predictions ([rc.2 evidence](../../evidence/runs-on-remote-cache-mbx-manifests.md), [v3.8.0 check](../../evidence/runs-on-v3-8-checks.md#agent-manifest-writes)).
- mbx stores about 7× more than sccache for the same build (1.7 GiB versus 240 MiB on ruff with mbx 1.24.0; mbx 2.0.1 uploaded 2.1 GiB); the agent stores objects as the clients send them.
- RunsOn's [cache documentation](https://runs-on.com/docs/performance/caching/how-it-works/) now applies the fixed retention (default 10 days; hits do not extend it) to every Magic Cache entry, which includes the agent's build-tool caches. Whether the 50,000-entry lookup index applies to agent-stored entries was not assessed.

Choose on the target runner size and change pattern, measured with the [procedure](../../operations/measuring-cache-performance.md). Keep direct `rustc` as the rollback.

## Direct S3 `sccache`

`sccache: s3` writes straight to the stack's S3 bucket. It is released and unchanged in action v2.6.0, whose documentation points to `remote_cache: sccache` for branch scoping and isolation; when both are set, `remote_cache` wins. It remains the configuration behind the archived [S3 benchmarks](../../evidence/cache-strategy-benchmarks.md) and the [canary workflow](../../../examples/workflows/runs-on-sccache-canary.yml):

```yaml
- uses: runs-on/action@v2
  with:
    sccache: s3
- uses: Mozilla-Actions/sccache-action@v0.0.11
  with:
    version: v0.17.0
```

The action exports `SCCACHE_BUCKET`, `SCCACHE_REGION`, a repository- and platform-scoped `SCCACHE_S3_KEY_PREFIX` (from [#58](https://github.com/runs-on/action/pull/58)), `SCCACHE_GHA_ENABLED=false`, and `RUSTC_WRAPPER=sccache`. It does not install `sccache`. Apply overrides before anything starts the daemon; a running daemon keeps its startup configuration.

Direct S3 is outside Magic Cache isolation. The runner role can read and write `cache/*` for every repository on the stack, so a prefix separates objects but does not protect them, and `SCCACHE_S3_RW_MODE=READ_ONLY` constrains only the `sccache` process. Use direct S3 only on a stack where every job is trusted, or enforce untrusted read-only behavior with a separate stack or role.

Keep `CARGO_INCREMENTAL=0`, leave `target/` on local runner storage, print statistics on every canary, and confirm lifecycle expiry, request volume, cache errors, and rollback to direct `rustc`.

## Mr. Boxington backend boundary

| Interface                                        | Responsibility                                                                              | Status on 2026-12-12                                                                                                                                                                                                 |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `jdx/mr-boxington-action` with `backend: github` | `objects` or `target` payload archives through Magic Cache                                  | Released; qualified object-mode canary ([D9](../../decisions/README.md))                                                                                                                                             |
| `remote_cache: mbx`                              | `MBX_REMOTE_URL` in the agent's key/value cache, per object, branch-scoped and isolated     | Released in action v2.6.0; needs RunsOn v3.6.0 (released 2026-11-04); [measured](../../evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md) on v3.6.0-rc.2, where conditional manifest writes were ignored         |
| `mbx: true`                                      | A helper in the job serving mbx's remote protocol from Magic Cache, per object and isolated | Closed unreleased ([runs-on/action#65](https://github.com/runs-on/action/pull/65)), superseded by `remote_cache: mbx`; measured in the [Magic Cache benchmark](../../evidence/runs-on-magic-cache-sccache-vs-mbx.md) |
| Direct MBX `s3://` to the stack bucket           | Per-object storage with the runner role                                                     | Rejected: not isolated, and RunsOn is retiring direct-S3 adapters                                                                                                                                                    |
| `mr-boxington-cache` server                      | Self-hosted server with OIDC grants and protocol extensions                                 | Not pursued on RunsOn because it requires deployed infrastructure; untested here                                                                                                                                     |

See [Mr. Boxington remote backends](../../research/mr-boxington-remote-backends.md) for the history and remaining proposals.

## Sticky-Disk Options

RunsOn now provides [managed sticky disks](https://runs-on.com/docs/runners/capabilities/sticky-disks/) for the EBS approach: a per-job native filesystem is restored and preserved through EBS snapshots, avoiding tar/zstd archive extraction and recompression. The current documentation positions this as the successor to `runs-on/snapshot@v1`, which stops working once sticky-disk isolation is on, the default from v3.7.0; the archive's [custom snapshot implementation](../../approaches/ebs-snapshot.md) remains separate historical evidence. The disk is bounded by its configured size, but Cargo artifacts can still accumulate until cleanup or reset.

The runner requests a named disk lineage with an illustrative size:

```yaml
runs-on:
  - runs-on=${{ github.run_id }}
  - cpu=16
  - image=ubuntu24-full-x64
  - sticky=rust-inputs-v1:20gb
```

The built-in Cargo-input mode persists only Cargo registry and Git paths:

```yaml
- uses: runs-on/action@v2
  with:
    sticky_cache: rust
    sticky_wait_timeout: 15m
```

It does not persist workspace `target/`. A custom target experiment must opt in explicitly:

```yaml
- uses: runs-on/action@v2
  with:
    sticky_cache: |
      rust
      custom,path=sticky-target
    sticky_wait_timeout: 15m
```

Run the action after checkout when a custom path is relative to the GitHub workspace. Keep source paths stable and preserve or account for source mtimes before judging target reuse. RunsOn's [Rust guide](https://runs-on.com/docs/guides/languages/rust/), rechecked on December 12, 2026, reports a sticky `target/` as the slowest setup it measured on openai/codex, at 18 to 21 minutes per job with `target/` reaching 100 GB, and recommends sticky disks only for `~/.cargo/registry` and `~/.cargo/git`. That is a vendor result, not a measurement here, but it supports testing the built-in `rust` mode first.

Before enabling a custom target:

- Measure target bytes and file count across source, lockfile, feature, profile, and toolchain changes.
- Monitor free bytes and inodes, and define warning, reset, and maximum-utilization thresholds.
- Serialize or deliberately partition writers because concurrent jobs start from independent snapshots and the newest completed clean-unmount snapshot becomes the next restore point.
- Test successful, failed, and cancelled jobs, disk wait failures, default-branch fallback, and reset behavior.
- Keep the sticky disk as the sole owner of the target and Cargo-input paths it mounts.

From v3.7.1 the post step discards freed blocks before the snapshot, so snapshot storage follows the live data on the disk instead of every block the cache ever wrote ([release](https://github.com/runs-on/runs-on/releases/tag/v3.7.1)). This lowers the stored cost of a churning target; it does not bound the live target tree, which still needs the cleanup and reset controls above.

The dense lineage, fallback, expiry, free-space, and last-writer semantics are in [RunsOn Cache And Disk Details](../../reference/runson-cache-and-disk-details.md). A [proposed Cargo sticky-disk workflow](../../research/runs-on-sccache/sticky-cargo-canary.yml) is retained under research and has not been benchmarked. Use it only after verifying the required platform, trusted writer, capacity, and lifecycle controls; promote a copyable canary into the main examples together with its first measurements.

For missing storage, distinguish explicit cold fallback from setup errors using the [v2.3.1 failure contract](../../reference/runson-cache-and-disk-details.md#sticky-disk-failure-boundary). These source checks do not qualify a managed sticky-target benchmark.

### Git Checkout Mode

Since v2.3.0, `runs-on/action` also accepts `sticky_cache: git` (alias `checkout`) and `git-full`. v2.3.1 was still the latest release on September 26, 2026. These modes keep bare Git mirrors on the sticky disk and serve `actions/checkout` through a local proxy. They speed up checkout transport only. They do not persist the source worktree, its mtimes, or `target/`. Unlike the other modes, the action must run before checkout. The `rust` paths are under the runner home, not the workspace, so both modes can share one invocation on the same disk:

```yaml
- uses: runs-on/action@v2
  with:
    sticky_cache: |
      git
      rust
    sticky_wait_timeout: 15m
- uses: actions/checkout@v7
```

A workspace-relative record, such as `custom,path=sticky-target`, cannot share that invocation. Put it in a second `runs-on/action@v2` step after checkout. `git` and `git-full` are mutually exclusive. Prefer `git`; use `git-full` only when the workflow needs arbitrary refs or repeatedly checks out other repositories. Both modes are Linux-only and do not speed up SSH remotes, container jobs, or GitHub Enterprise Server. Size the disk for the mirror plus any other modes on it. This archive has not measured either mode. The [versioned Git-mode details](../../reference/runson-cache-and-disk-details.md#sticky-git-checkout-mode) cover proxy behavior, token handling, Cargo Git dependencies, and trust.

RunsOn v3.6.0 added a second checkout accelerator that needs no workflow change: with `extras=git-cache`, the first checkout of a commit is stored in the stack's S3 cache bucket and later checkouts of it stream from there ([Git checkout caching](https://runs-on.com/docs/performance/caching/git/)). It is Linux-only, depends on RunsOn's runner build, does not cover container jobs, Docker builds or GitHub Enterprise Server, and with cache isolation caches only the job's own repository and public repositories. Like the sticky modes it is checkout transport only. For Cargo Git dependencies it works only with `CARGO_NET_GIT_FETCH_WITH_CLI=true`: on v3.8.0, Cargo's built-in Git client never reached the cache, while the CLI stored five Git dependencies on the first runner and served them on the second, cutting `cargo generate-lockfile` from about 23 s to 16.5 s ([check](../../evidence/runs-on-v3-8-checks.md#git-cache-with-cargos-git-dependencies)). It serves only fetches into an empty repository, so a restored `CARGO_HOME/git/db` goes to GitHub.

## Conditional Whole-Target Archives

Magic Cache can still back a whole-target `rust-cache` or separate `actions/cache` entry, but the backend does not make a growing target archive cheap to serialize.

Use whole-target archives only when:

- Source and build identity are included in the restore lineage.
- There is no broad target fallback across changed source, lockfile, profile, feature, target, toolchain, or compiler-wrapper state.
- One trusted canonical job writes the lineage.
- Compressed bytes, target bytes, file count, restore time, and save time remain bounded and cheaper than recompilation.

Restricting saves to the default branch does not fix a large restore: every reader still downloads and extracts it, and the canonical writer can keep rolling it forward. More backend capacity, shorter object retention, and namespace rotation also do not prune files inside the active archive.

## Archived EBS Snapshot Alternative

The local [EBS snapshot approach](../../approaches/ebs-snapshot.md) remains the strongest measured option for complete Cargo no-op fidelity because it preserves the workspace, Cargo home, target, and related filesystem state together. It also requires custom EC2/EBS permissions, snapshot retention, clean mount/unmount handling, concurrency control, and credential scrubbing.

The `EnableStickyDiskIsolation` / `enable_stickydisk_isolation` setting removes the runner EBS permissions this legacy action needs, and from v3.7.0 it is on by default: Terraform turns it on at the next apply, and new CloudFormation stacks start with it. The action's EC2 calls then fail with `UnauthorizedOperation`. Keep the setting off only on a stack that still runs the action, and migrate first; managed sticky disks continue through control-plane-owned EBS operations. With isolation off, v3.7.0 limits runner EBS permissions to volumes and snapshots tagged with the stack's `runs-on-stack-name`. The archive's action copies the runner's custom tags, which include that tag, onto new volumes and snapshots, and on a v3.8.0 stack with isolation off it saved and restored a snapshot; with isolation on, its first call, `DescribeSnapshots`, failed with `403 UnauthorizedOperation` ([check](../../evidence/runs-on-v3-8-checks.md#snapshot-action)).

Prefer supported sticky disks for new post-v3.2 experiments. Keep the local snapshot action as archived evidence and as an explicit fallback when its additional lifecycle control is required.

## Storage And Isolation Notes

Use the [storage topology reference](../../concepts/storage-topologies.md) for the generic model and the [RunsOn storage details](../../reference/runson-cache-and-disk-details.md#runner-local-and-shared-storage) for platform-specific mount paths, lifetime, and availability.

- Keep Magic Cache isolation on (`EnableCacheIsolation: "true"`). It is the default from v3.7.0 for new stacks and Terraform; a CloudFormation stack created earlier keeps its current value until you set it. Enabling it makes the first build per repository and branch cold, and when the broker cannot issue credentials, cache requests miss rather than fall back to `cache/*`.
- Isolation covers the Magic Cache protocol and the agent's `remote_cache` only. Direct S3 clients and job code keep the runner role's stack-shared `cache/*` access; RunsOn recommends a separate stack for untrusted repositories. The `remote_cache` URLs stand for the job's runtime token, so any process in the job that reads them can use the job's cache scopes on that runner.
- Local instance-store NVMe suits a disposable target with remote compiler objects. It survives reboot but loses data on stop/termination; an NVMe device name alone does not prove instance-store backing.
- Linux `extras=tmpfs` takes precedence over automatic NVMe placement and competes with compilation for RAM. It provides no cross-job durability by itself.
- EFS is an explicitly enabled Linux Flex shared filesystem. Verify that it is mounted before writing; the docs describe a missing/disabled mount as silently skipped.
- Magic Cache isolation and sticky-disk isolation are separate settings, both on by default from v3.7.0. The former scopes protocol credentials; the latter removes legacy runner EBS authority. Turning sticky-disk isolation on does not vet existing snapshots: a restore trusts any snapshot in the lineage with matching tags, including ones written while isolation was off. If less-trusted jobs could have written a lineage, start it over with `roc cleanup <job-url> --include-default-branch` ([v3.7 upgrade guide](https://runs-on.com/docs/maintenance/v3-7-upgrade/)).
- Never persist Cargo registry credentials, cloud credentials, or tokens on a sticky or snapshotted path. Scrub credential-bearing files before a save-capable post step.

## Ownership And Maintenance

This page owns RunsOn-specific deltas only. Cache selection lives in [Approaches](../../approaches/README.md), current conclusions live in [Decisions](../../decisions/README.md), tool setup lives in [Mise Tool Setup](../../operations/mise-tool-setup.md), and measurement procedure lives in [Measuring Cache Performance](../../operations/measuring-cache-performance.md).

Before changing this deployment map, verify the current RunsOn stack requirement, runner-label syntax, `runs-on/action` major and metadata, Magic Cache isolation behavior, sticky-disk lifecycle, `sccache` helper behavior, and S3 IAM/lifecycle assumptions. Record behavior changes according to the [maintenance checklist](../../operations/maintenance-checklist.md).

## Related Pages

- [Quickstart](../../quickstart.md)
- [Decisions](../../decisions/README.md)
- [Approaches](../../approaches/README.md)
- [Clean Target](../../approaches/clean-target.md)
- [`sccache`](../../tools/sccache.md)
- [RunsOn Cache And Disk Details](../../reference/runson-cache-and-disk-details.md)
- [Measuring Cache Performance](../../operations/measuring-cache-performance.md)
- [Target Archive Growth In Production](../../evidence/target-archive-growth.md)
- [Cache Strategy Benchmarks](../../evidence/cache-strategy-benchmarks.md)

## Proposed improvements

The [archived RunsOn sccache research](../../research/runs-on-sccache/README.md) designed a gateway, broker and trust contract for direct S3 `sccache`; RunsOn's isolated Magic Cache and the agent's `remote_cache` supersede most of it. Open proposals are in [Research](../../research/README.md).
