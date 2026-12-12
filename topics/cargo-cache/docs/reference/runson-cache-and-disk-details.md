# RunsOn Cache And Disk Details

This page preserves the detailed ownership, data-flow, lifecycle, and isolation notes behind the [RunsOn deployment map](../deployments/runs-on/README.md). The platform documentation and released action were refreshed on September 6, 2026, and the RunsOn v3.6.0 to v3.8.0 and action v2.7.x release changes on December 12, 2026. This is source review, not a new AWS deployment; see the [version boundary](../deployments/runs-on/README.md#version-boundary) and [source catalog](../providers/runs-on.md).

## State Ownership

| Mechanism                                | Persistent state                                                                                            | Data movement                                                                     | `target/` at job start   | Primary invalidation unit                 | Writer model                                   |
| ---------------------------------------- | ----------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- | ------------------------ | ----------------------------------------- | ---------------------------------------------- |
| Magic Cache with input-only `rust-cache` | Cargo registry and Git inputs; optional mise tool state                                                     | Restore and save compressed archives through the cache protocol                   | Clean                    | Complete archive key                      | Prefer one trusted default-branch writer       |
| Magic Cache with whole-target cache      | Cargo inputs and a cleaned or complete target tree                                                          | Restore, extract, clean, recompress, and upload the complete selected archive     | Restored archive         | Complete archive key and fallback lineage | One trusted writer; exact source/build lineage |
| Direct S3 `sccache`                      | Independently keyed eligible compiler outputs                                                               | Per-compiler-call object lookup, materialization, and optional write              | Clean                    | One compiler invocation                   | Trusted writers enforced by IAM                |
| Sticky built-in `rust` mode              | Cargo registry and Git directories on a native disk                                                         | Restore and commit EBS-backed disk snapshots                                      | Clean                    | Disk lineage                              | Last completed clean snapshot in the lineage   |
| Sticky custom target                     | Native Cargo inputs and target filesystem                                                                   | Restore and commit EBS-backed disk snapshots                                      | Native persistent target | Disk lineage and Cargo freshness          | Partition or serialize writers                 |
| Sticky `git` mode                        | Bare mirror of workflow-repository history                                                                  | Loopback proxy serves checkout from disk; restore and commit EBS-backed snapshots | Clean                    | Disk lineage                              | Last completed clean snapshot in the lineage   |
| Local archived EBS snapshot action       | Explicit mounted filesystem subtree, potentially including workspace, Cargo home, target, and helper caches | Create, attach, mount, unmount, detach, and snapshot an EBS volume                | Native persistent target | Workflow-defined snapshot key/lineage     | Workflow-owned lifecycle and save policy       |

Keep each path under one owner. In particular, do not let `rust-cache` clean a target or Cargo-home directory that a sticky disk or filesystem snapshot is intended to preserve natively.

## Backend Boundaries

```mermaid
flowchart LR
    subgraph job[GitHub Actions job on RunsOn]
        cache_actions[actions/cache-compatible actions]
        cargo[Cargo]
        wrapper[sccache wrapper]
        sticky_mount[Sticky native mount]
        local_target[Ephemeral local target]
    end

    magic[Magic Cache proxy]
    archive_store[(S3 archive objects)]
    object_store[(S3 compiler objects)]
    ebs_volume[(Attached EBS volume)]
    ebs_snapshot[(EBS snapshots)]

    cache_actions <-->|archive protocol| magic
    magic <-->|complete objects| archive_store
    cargo --> wrapper
    wrapper <-->|per-invocation objects| object_store
    cargo --> local_target
    sticky_mount <--> ebs_volume
    ebs_volume <--> ebs_snapshot
    cargo <--> sticky_mount
```

Magic Cache changes the backend for compatible archive actions. It does not change their keys, selected paths, extraction, cleanup, exact-hit behavior, or save rules. Direct `sccache` and sticky disks bypass that archive path and need separate lifecycle and trust controls.

Since v3.5.0, Magic Cache also serves per-object clients through the same GitHub Actions cache protocol; the unreleased `sccache: true`, `gocacheprog` and `mbx: true` inputs measured here used it. runs-on/action v2.6.0 instead ships `remote_cache`, which needs RunsOn v3.6.0 (released 2026-11-04): the RunsOn agent serves Bazel's HTTP cache, sccache's WebDAV storage and a plain key/value cache, and stores entries in the same S3 cache bucket with GitHub's branch scoping. The [implementation reference](compiler-cache-implementation.md#release-refresh-2026-11-02) owns their versioned behavior.

## Lifecycle Comparison

### Magic Cache Archive

```text
compute primary and fallback keys
restore one immutable archive
download and extract all selected contents
run the workload
optional action-specific cleanup
compress all selected contents
save a new immutable object after a miss or partial restore
```

The [RunsOn Magic Cache documentation](https://runs-on.com/docs/performance/caching/actions/), rechecked on September 6, 2026, describes a fixed S3 Lifecycle window with a 10-day default and expiration rounded up to the next midnight UTC. Restoring an object does not renew that window, so the default schedule retains a newly created object for about 10–11 days rather than 10 days since its last use.

Backend lifecycle deletes complete old objects. It cannot remove stale files from the active object. More storage capacity, shorter retention, a faster S3 link, or a new key prefix does not eliminate extraction and recompression of a large current archive.

GitHub cache inventory commands are not necessarily the operational control plane for a third-party S3-backed cache object. Confirm deletion, expiration, and object size against the configured RunsOn backend rather than assuming the GitHub cache API can see or remove it.

### Direct S3 `sccache`

```text
Cargo issues compiler request
sccache computes an invocation key
hit  -> fetch and materialize matching outputs
miss -> compile locally and optionally upload outputs
Cargo continues build scripts, orchestration, unsupported outputs, and linking
```

Old objects consume storage until lifecycle expiration, but a job does not reconstruct every old object into one target tree. The residual floor is Cargo orchestration, non-cacheable calls, linking, and many individual object operations.

### Sticky Disk

```text
select newest clean snapshot in the disk lineage
create and attach an EBS volume
mount configured paths
run directly on the native filesystem
unmount cleanly
record the resulting snapshot as the newest lineage state
```

No tar archive is created or extracted. Native persistence removes archive serialization but transfers cleanup responsibility to the disk owner.

### Archived Local Snapshot Action

The archived local action follows a similar volume lifecycle but exposes snapshot identity, save policy, retention, mount layout, and credential scrubbing directly to the workflow. It offers more explicit control at the cost of broader EC2/EBS permissions and custom maintenance.

## Sticky-Disk Lineage And Fallback

The released RunsOn sticky-disk design derives a lineage from repository identity, the explicit sticky cache name, Git ref, operating system, and architecture.

- A branch first restores its newest clean snapshot.
- If the branch has no usable snapshot, it can fall back to the repository default branch.
- A pull-request job can consume default-branch state without writing into the default-branch lineage.
- Concurrent jobs start from independent volumes based on the chosen snapshot.
- The latest job whose post step records a clean unmount becomes the newest state for that lineage.
- A failed or cancelled job can still advance the lineage if its post step reaches the clean-unmount record.
- Inactive lineages expire after the configured service interval; the documented default is 10 days.
- `sticky_cache` is not supported in `container:` jobs. From [v3.7.1](https://github.com/runs-on/runs-on/releases/tag/v3.7.1), the post step stops any container that still mounts the disk, for example one started with `docker run -d -v`, before the snapshot, without a grace period; stop such containers in the job if they need a clean shutdown.

For a mutable target, use concurrency controls or separate lineages for workloads with different profiles, features, targets, or trust levels. Test cancellation and failure paths instead of assuming only successful builds can update persistent state.

## Sticky-disk initialization and isolation

The [current capability guide](https://runs-on.com/docs/runners/capabilities/sticky-disks/) specifies GP3 defaults of 3,000 IOPS and 400 MiB/s throughput. Restoring a snapshot requests 200 MiB/s provisioned initialization by default, independently of normal volume throughput; a blank volume does not need initialization. The label accepts `100mibps-init` through `300mibps-init`, or `lazy-init` to avoid the provisioned-initialization charge at the cost of potentially slower first reads. Capacity/quota failures can fall back to lazy initialization with a warning. Include initialization, live volume, and retained snapshot costs in comparisons.

The [v3.2 upgrade guide](https://runs-on.com/docs/maintenance/v3-2-upgrade/) treats `EnableStickyDiskIsolation` (CloudFormation) / `enable_stickydisk_isolation` (Terraform Flex/Fleet) separately from Magic Cache isolation. It removes legacy runner-side EBS permissions while managed sticky operations stay in the control plane. A workflow using `runs-on/snapshot@v1` or the archive's custom derivative must migrate before that flag is enabled.

[RunsOn v3.7.0](https://github.com/runs-on/runs-on/releases/tag/v3.7.0) turns the flag on by default; the [v3.7 upgrade guide](https://runs-on.com/docs/maintenance/v3-7-upgrade/) and the v3.7.0 template say:

- Terraform/OpenTofu stacks turn it on at the next apply unless the module sets it, and new CloudFormation stacks start with it. CloudFormation console and `aws cloudformation deploy` updates keep the current value; an `update-stack` call that omits the parameter takes the new default.
- With it on, the runner role has no EBS volume or snapshot permissions, and the legacy actions' EC2 calls fail with `UnauthorizedOperation`. `sticky=` lineages are not reset.
- Existing snapshots are not vetted: a restore trusts any snapshot in the lineage with matching tags, including snapshots taken while isolation was off and snapshots planted by other stacks in the same account and region running pre-v3.7.0 releases with isolation off. `roc cleanup <job-url> --include-default-branch` deletes the sticky-disk snapshots and cache entries of the job's branch and the default branch.
- With it off, v3.7.0 still narrows runner EBS permissions to the stack's own volumes and snapshots: creation must carry the `runs-on-stack-name` tag, and other calls need it on the resource. Jobs of other repositories on the same stack can still reach each other's sticky volumes and snapshots.

## Sticky-Disk Capacity And Reset

Non-BuildKit sticky modes do not provide selective Cargo-aware garbage collection.

The released action reports low-capacity warnings when:

- Free disk space falls below 20%.
- Free inodes fall below 10%.

At action start, if either free space or free inodes is below 5%, the action attempts a reset before cache-hit detection. It warns and skips that automatic reset when mount or mode state indicates the cache is already in use.

From [v3.7.1](https://github.com/runs-on/runs-on/releases/tag/v3.7.1), the Linux post step runs `fstrim` before the clean unmount, so a snapshot holds the live data rather than every block the cache ever wrote. RunsOn reports 0.1 s (10 GiB) to 2 s (200 GiB) of extra post-step time, capped at 60 s and never failing the job; it is skipped on Windows, some older instance families, `standard` volumes, some regions, and restore-only jobs ([sticky-disk documentation](https://runs-on.com/docs/runners/capabilities/sticky-disks/#freed-space-is-discarded-before-the-snapshot)). It reduces snapshot storage cost; it does not prune the live filesystem.

Treat those thresholds as last-resort platform behavior, not the experiment's operating target. Record bytes, file count, free space, and free inodes; set an earlier project-specific reset threshold; and test a manual lineage reset before adoption.

## Sticky-disk failure boundary

Source refresh: 2026-09-06, pinned to `runs-on/action` v2.3.1. At that review the [sticky-disk capability page](https://runs-on.com/docs/runners/capabilities/sticky-disks/) described unavailable storage as a setup failure and mentioned a five-minute wait; on December 12, 2026 it matched the table below. The [released implementation](https://github.com/runs-on/action/blob/v2.3.1/internal/stickydisk/stickydisk.go) distinguishes these states:

| State                                                    | Released action behavior                                                                           |
| -------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| Agent explicitly creates the terminal unavailable marker | Warns, leaves `cache-hit` false, continues without sticky caches, and skips sticky post-job hooks. |
| Required agent contract variables are missing            | Setup error; the wrapper has not yet had an opportunity to provide its own fallback.               |
| No ready/unavailable marker arrives before the deadline  | Setup error. A ready marker is waited for, not required to exist immediately.                      |
| A ready marker exists but the mount is invalid           | Setup validation error.                                                                            |

The [v2.3.1 tests](https://github.com/runs-on/action/blob/v2.3.1/internal/stickydisk/stickydisk_test.go) include continuing on explicit unavailability and erroring on timeout. The [action metadata](https://github.com/runs-on/action/blob/v2.3.1/action.yml) and implementation use a 15-minute default; set `sticky_wait_timeout: 15m` explicitly. This is pinned source behavior, not a live failure-injection result. Test each state in the deployed platform instead of treating all missing-disk states as equivalent.

## Sticky Git checkout mode

Source refresh: 2026-09-26, pinned to `runs-on/action` v2.3.1. The modes first shipped in [v2.3.0](https://github.com/runs-on/action/releases/tag/v2.3.0). This summary comes from the [released README](https://github.com/runs-on/action/blob/v2.3.1/README.md#git-mode-fast-checkouts), the [mode definitions](https://github.com/runs-on/action/blob/v2.3.1/internal/stickydisk/modes.go), the [invocation validation](https://github.com/runs-on/action/blob/v2.3.1/internal/stickydisk/stickydisk.go), and the [proxy source](https://github.com/runs-on/action/tree/v2.3.1/internal/gitproxy). It has not been deployed or measured.

| Aspect                               | `git` (alias `checkout`)                                                                                                                       | `git-full`                                           |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------- |
| Mirror scope                         | Workflow-repository history reachable from `GITHUB_SHA`, plus branch or tag tips that the workflow repository requests, in a private namespace | Every requested github.com repository, with all refs |
| Other repositories and unlisted SHAs | Forwarded to github.com unchanged                                                                                                              | Mirrored                                             |
| Cold cost                            | Bounded by the workflow repository's history                                                                                                   | Can need a much larger download and more disk space  |

Behavior shared by both modes:

- Setup starts a loopback smart-HTTP proxy and adds a global `url.<proxy>/github.com/.insteadOf https://github.com/` rewrite. It also appends an identity `url.https://github.com/.pushInsteadOf`, so pushes go straight to GitHub with the pusher's own credential.
- Mirror syncs and forwarded reads use the `token` input, which defaults to `github.token`. Other private repositories need a token with access to them, because the rewritten URL no longer matches the credentials that `actions/checkout` set up.
- LFS, receive-pack, objects missing from the mirror, and mirror failures are forwarded to github.com. A mirroring failure should fall back to github.com instead of failing the job.
- Constraints: the action runs before `actions/checkout`, one invocation cannot combine a Git mode with workspace-relative records, and `git` and `git-full` are mutually exclusive. The modes are Linux-only. They do not rewrite SSH remotes and do not speed up container jobs or GitHub Enterprise Server.
- The post step stops the proxy and cleans interrupted repacks before the snapshot. A failed proxy stop fails the job instead of risking an inconsistent snapshot.

Cargo interaction, which is inference and has not been tested: the rewrite is global Git configuration, so any Git client in the job that honors `insteadOf` also sends its github.com fetches through the proxy. Cargo with `net.git-fetch-with-cli = true` is one example. In `git` mode, Cargo Git dependencies count as other repositories and are forwarded upstream. In `git-full` mode, they may also be mirrored on the disk, duplicating what the `rust` mode keeps under `~/.cargo/git`. A private Git dependency that relied on credentials for `https://github.com/` depends on the `token` input having access. It has not been checked whether Cargo's default libgit2 or gitoxide transport applies the global rewrite. Test with a public and a private Git dependency before adopting either mode.

Trust notes:

- In the pinned proxy source, forwarded reads replace the job's opaque client credential with the `token` identity. A PAT passed as `token` therefore gives read access to any process in the job that uses the configured Git remote. Prefer the default token. If a PAT is needed, limit it to read access on the repositories involved.
- Mirrors persist in the disk lineage, which pull-request jobs may restore through [default-branch fallback](#sticky-disk-lineage-and-fallback). With `git-full` and a cross-repository PAT, objects from other private repositories persist there too. Do not use that combination on lineages that less-trusted jobs restore.

## Magic Cache Isolation

RunsOn v3.2 added optional repository and branch isolation for the Magic Cache protocol. It stayed disabled by default through v3.6.x (`EnableCacheIsolation: "false"`). [v3.7.0](https://github.com/runs-on/runs-on/releases/tag/v3.7.0) makes it the default for new stacks and for Terraform at the next apply, while CloudFormation updates keep the stack's current value unless the parameter is set ([v3.7 upgrade guide](https://runs-on.com/docs/maintenance/v3-7-upgrade/)). RunsOn recommends it on every stack.

When enabled (v3.5.0 template, reviewed 2026-10-15):

- Magic Cache objects move from `cache/*` to `scoped-cache/<ownerID>/<repoID>/<scope>/<version>/…`, keyed by GitHub's numeric owner and repository IDs, where `<scope>` is the first 16 hex characters of the SHA-256 of the ref (for example `refs/pull/2/merge`). The first build per repository and branch is cold; older objects are not migrated and expire normally. Renaming a repository keeps its cache; transferring it to another owner starts a new one. From v3.6.0, the `extras=git-cache` checkout cache uses the same scoped layout, and its unscoped `cache/git/v1/` entries become unreadable at once when isolation is turned on.
- Magic Cache fails closed: when the broker cannot issue credentials, requests miss and the job logs a warning, with no fallback to `cache/*`.
- On GitHub Enterprise Server, supported again from v3.7.0, isolation is per repository rather than per branch, because the GHES job token does not name its repository. A user who can run jobs in one repository and on the default branch of another on the same appliance could write the first repository's default-branch entries.
- Only sessions minted by a cache-credential broker can reach `scoped-cache/*`. The broker validates the job's GitHub runtime token and builds the session policy from its `ac` claim: read for scopes with permission bit 1, write for bit 2. A pull request can therefore read its own ref, its base branch and the default branch, and write only its own ref. GitHub's `cache-mode: read` and low-trust triggers produce read-only tokens, which the broker honors.
- The runner instance role keeps get, put and delete on `cache/*` for every repository on the stack: "Repository prefixes prevent collisions; they are not an IAM isolation boundary." Direct S3 clients such as `sccache: s3` stay in that shared space, and RunsOn's docs say isolation "is not a trust boundary for untrusted job code"; use separate stacks for untrusted repositories.

Two Magic Cache properties matter for per-object clients that use the GitHub Actions cache protocol, such as sccache's GHA backend:

- The lookup index that serves entries written by other jobs covers a cache-version directory only while it holds fewer than 50,000 entries, and only after 8 lookups asked for it. Behavior beyond that is not public.
- Retention is fixed from creation: "Cache hits do not extend that window." Entries that a client never rewrites, such as dependency compilations, expire together.

RunsOn's [caching overview](https://runs-on.com/docs/performance/caching/how-it-works/), checked on December 12, 2026, applies the fixed retention to every Magic Cache entry, including the agent's build-tool caches. Whether the lookup index applies to entries the agent stores for `remote_cache` was not assessed. The agent's isolation is documented: `remote_cache` entries follow GitHub's branch scoping, and the stack's cache isolation covers them when it is enabled ([action README](https://github.com/runs-on/action/blob/v2.6.0/README.md#remote_cache)).

The same [v3.2 upgrade guide](https://runs-on.com/docs/maintenance/v3-2-upgrade/) records a Fleet-specific cold classic-cache transition even when isolation remains disabled: the previous empty repository prefix is corrected to `cache/v1/<owner>/<repo>/...`. Do not attribute every first miss after an upgrade to enabling isolation.

## Runner-local and shared storage

| Capability                                                                                     | Current documented placement and lifetime                                                                                                                                                                                                                                                                                                                           | Deployment implications                                                                                                                                                                                               |
| ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Local instance-store NVMe](https://runs-on.com/docs/runners/capabilities/local-storage-nvme/) | Linux stripes available instance-store devices as ext4 under `/mnt/ephemeral`, relocating runner home, Docker state, and temporary files. Windows v3.2+ uses NTFS/Storage Spaces for the runner work directory.                                                                                                                                                     | Automatic on compatible instance types; no instance-store device means root-EBS fallback. Reboot differs from stop/hibernate/termination, which loses this storage.                                                   |
| [tmpfs / YOLO](https://runs-on.com/docs/runners/capabilities/yolo-mode/)                       | Linux Flex/Fleet only. `/tmp` and `/home/runner` use overlays; `/var/lib/docker` is bind-mounted to RAM-backed storage. Since [v3.6.0](https://github.com/runs-on/runs-on/releases/tag/v3.6.0) it is sized at the runner's memory minus a small reserve (7 GiB on an 8 GiB runner) instead of 150 % of RAM, so filling it fails the step instead of losing the job. | Takes precedence over Linux NVMe setup. Track tmpfs utilization separately from process memory. Docker state disappears on stop/start; recreate required containers in prerun/job hooks for stopped pools.            |
| [EFS](https://runs-on.com/docs/runners/capabilities/shared-volumes/)                           | Linux Flex only, mounted at `/mnt/efs` with `extras=efs`; explicitly enable `EnableEfs` / `enable_efs` and use an image with the EFS mount helper.                                                                                                                                                                                                                  | Shared across stack runners, with no automatic cleanup. Disabled/missing prerequisites can leave the mount absent without failing; check the mount before writing. Fleet and Windows are not documented as supported. |
| [Warm pools](https://runs-on.com/docs/performance/warm-pools/)                                 | Hot instances avoid a fresh boot; stopped instances retain warmed EBS image state and must restart; exhausted pools overflow to cold launches.                                                                                                                                                                                                                      | Startup preparation does not establish reuse of a previous job's target. Pool-owned runner settings belong in the catalog/config, and volatile storage still follows its own lifetime.                                |

## Website and release differences

Checked September 6, 2026; the sticky readiness and tool-cache rows were rechecked on December 12, 2026. Resolve these against the exact installed release when copying examples:

| Topic                           | Discrepancy and handling                                                                                                                                                                                                                                                                                                                                      |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sticky readiness/failure        | Resolved by December 12, 2026: the website now matches the [released failure contract](#sticky-disk-failure-boundary), with a 15-minute default, a warning and cold continuation on explicit unavailability, and failure on timeout.                                                                                                                          |
| Sticky path table               | The website lists `~/.pnpm-store` and `~/.bundle`; [v2.3.1 mode definitions](https://github.com/runs-on/action/blob/v2.3.1/internal/stickydisk/modes.go) use the pnpm data-store path (`~/.local/share/pnpm/store` or `$XDG_DATA_HOME/pnpm/store`) and `~/.bundle/cache`. Verify the tool's actual configured path.                                           |
| BuildKit blog example           | The [sticky introduction](https://runs-on.com/blog/introducing-sticky-disks/) uses `buildkit-inline-config`, which is absent from [v2.3.1 metadata](https://github.com/runs-on/action/blob/v2.3.1/action.yml). The released README uses `buildkit-builder`, fixed builder topology, and `cleanup: false`; do not copy the unsupported output.                 |
| Docker ECR availability         | The [Docker page](https://runs-on.com/docs/performance/caching/docker/) says the ephemeral registry is Flex-only in its availability paragraph but also gives Fleet `enable_ecr` configuration. Treat Fleet availability as requiring release/module verification, not as a settled conclusion from that page alone.                                          |
| sccache prefix input            | Landed as `0b7a05e` from [PR #58](https://github.com/runs-on/action/pull/58) and released in [v2.4.0](https://github.com/runs-on/action/releases/tag/v2.4.0): the default `SCCACHE_S3_KEY_PREFIX` is scoped by repository and platform, and the `sccache_prefix` input was dropped. The prefix still does not enforce IAM isolation.                          |
| Sticky Git modes                | Checked September 26, 2026. The website lists only `git`/`checkout`, described as GitHub.com repository mirrors. In v2.3.1, `git` covers only workflow-repository history, and `git-full` provides full mirrors. Use the released README and the [Git-mode details](#sticky-git-checkout-mode).                                                               |
| Managed tool installation cache | From maintainer [PR #54](https://github.com/runs-on/action/pull/54) and stacked [PR #55](https://github.com/runs-on/action/pull/55); the sticky-disk page documents `tool-cache` as a mode from action v2.4.0, and v2.7.1 metadata lists it. Not reviewed here for Rust toolchains; Cargo's built-in `rust` mode still does not persist installed toolchains. |

Issue [#541](https://github.com/runs-on/runs-on/issues/541) records BuildKit selecting cache API v1 when v2.12.1-rc.4 supplied `ACTIONS_CACHE_SERVICE_V2=on`. Explicit `version=2` worked in the report; it is not a reproduction on current v3. Issue [#542](https://github.com/runs-on/runs-on/issues/542) separately requests better diagnostics for transient public-download slowdowns. Immediate cache-protocol failures and slow public package transfers need different evidence; aggregate network bytes do not establish egress impairment.

## Proposed upstream fixes

These contributions were open at the September 6, 2026 review. They are source proposals, not installed behavior or new performance evidence.

| Report                                                                                                                                                                                                     | Contribution                                                                                                                                                      | Remaining boundary                                                                                                                                             |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [sccache prefix proposal](https://github.com/runs-on/action/pull/58)                                                                                                                                       | Released in v2.4.0 (squashed as `0b7a05e`).                                                                                                                       | Remove the manual prefix override on v2.4.0 or newer; the namespace still does not enforce IAM isolation.                                                      |
| [BuildKit API selection #541](https://github.com/runs-on/runs-on/issues/541)                                                                                                                               | [Action PR #60](https://github.com/runs-on/action/pull/60) normalizes the legacy affirmative flag and documents explicit API v2 configuration.                    | Requires the action before BuildKit; current-agent confirmation and an AWS integration run remain separate from local regression tests.                        |
| [Transient download diagnostics #542](https://github.com/runs-on/runs-on/issues/542)                                                                                                                       | [CLI PR #26](https://github.com/runs-on/cli/pull/26) adds a bounded Linux workflow probe and interpretation guide.                                                | Workflow-collected observations; no automatic provider telemetry/alerting or reproduced egress defect.                                                         |
| [Snapshot matrix #21](https://github.com/runs-on/snapshot/issues/21), [tool setup #22](https://github.com/runs-on/snapshot/issues/22), and [smart save #23](https://github.com/runs-on/snapshot/issues/23) | [Draft snapshot PR #25](https://github.com/runs-on/snapshot/pull/25) adds keyed streams, restore outputs, Git-path save decisions, and a Cargo/tool setup recipe. | Legacy action proposal requiring EBS lifecycle and service-cleanup validation; distinct from the archive's measured custom fork and from managed sticky disks. |

## Trust Boundaries

| Data path             | Workflow setting                                                             | Infrastructure control still required                                                                   |
| --------------------- | ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| Magic Cache archive   | Cache key, branch save condition, optional protocol isolation                | Separate stack/role for genuinely untrusted code; backend lifecycle and encryption                      |
| Direct S3 `sccache`   | Repository-specific prefix and optional `SCCACHE_S3_RW_MODE=READ_ONLY`       | IAM-enforced read-only readers and trusted writers; dedicated bucket or prefix policy where appropriate |
| Direct S3 MBX         | Repository-specific `MBX_REMOTE_NAMESPACE` and client-side `MBX_REMOTE_MODE` | IAM-enforced scope; exported instance-role credentials remain available to workflow code                |
| Managed MBX server    | OIDC audience, namespace, and requested mode                                 | Server-side claim grants, private endpoint, database/storage roles, lifecycle, and service operation    |
| Sticky disk           | Separate lineage names and workflow concurrency                              | Runner/repository trust boundary, encrypted EBS, snapshot permissions, and retention                    |
| Archived EBS snapshot | Workflow save policy and credential scrub step                               | Least-privilege EC2/EBS role, encryption, retention, and deletion controls                              |

Never persist Cargo registry credentials, cloud credentials, or tokens in a save-capable archive or disk. If Cargo home is persistent, scrub `credentials`, `credentials.toml`, and any generated config containing secrets before the post step.

## Performance Cost Shape

| Mechanism             | Dominant warm-path risks                                                                                         |
| --------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Input-only archive    | Fixed cache setup can approach the dependency-download time it avoids                                            |
| Whole-target archive  | Complete-tree extraction, metadata writes, cleanup, compression, and immutable-object growth                     |
| Direct S3 `sccache`   | Cargo orchestration, many small object operations, non-cacheable calls, and linking                              |
| Direct S3 MBX         | Raw per-object transfer, speculative prefetch volume, credentials, and S3 request count                          |
| Managed MBX server    | Service/database operation, private networking, pack behavior, and unmeasured workload performance               |
| Sticky Cargo inputs   | Snapshot restore/commit, wait time, and EBS cost                                                                 |
| Sticky target         | Snapshot restore/commit, native target growth, inode pressure, source-mtime mismatches, and last-writer behavior |
| Archived EBS snapshot | Attach/mount/snapshot lifecycle, custom cleanup, permissions, and snapshot storage                               |

The measured archive incident was dominated by local extraction and compression rather than S3 transfer. A separate controlled compiler-cache test comparing c8a with m8idn was instead sensitive to CPU/compiler throughput and per-object orchestration; m8idn was slower for every tested strategy. This distinct CPU-family comparison says nothing about relative CPU performance among the same-processor c8a, m8a, and r8a families. See [Target Archive Growth In Production](../evidence/target-archive-growth.md) and [Cache Strategy Benchmarks](../evidence/cache-strategy-benchmarks.md).

## Official References

- [RunsOn action](https://github.com/runs-on/action)
- [RunsOn sticky disks](https://runs-on.com/docs/runners/capabilities/sticky-disks/)
- [RunsOn Magic Cache](https://runs-on.com/docs/performance/caching/actions/)
- [`sccache` S3 backend](https://github.com/mozilla/sccache/blob/main/docs/S3.md)
- [`sccache` Rust support](https://github.com/mozilla/sccache/blob/main/docs/Rust.md)
