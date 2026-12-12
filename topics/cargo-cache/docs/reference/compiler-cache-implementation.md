# Compiler-cache implementation reference

Status: Pinned source observations with release refreshes on 2026-09-06, 2026-10-15, 2026-11-02 and 2026-12-12. This page owns versioned sccache, OpenDAL, Mr. Boxington remote-protocol, and RunsOn integration behavior. A refresh does not update the versions or outcomes of archived measurements. Use [the sccache profile](../tools/sccache.md) for selection, [RunsOn deployment](../deployments/runs-on/README.md) for configuration, and [research](../research/README.md) for proposed changes.

## Release refresh: 2026-12-12

Source review of the RunsOn release notes for [v3.6.0](https://github.com/runs-on/runs-on/releases/tag/v3.6.0) (2026-11-04), [v3.6.1](https://github.com/runs-on/runs-on/releases/tag/v3.6.1), [v3.6.2](https://github.com/runs-on/runs-on/releases/tag/v3.6.2), [v3.7.0](https://github.com/runs-on/runs-on/releases/tag/v3.7.0) (2026-11-27), [v3.7.1](https://github.com/runs-on/runs-on/releases/tag/v3.7.1) and [v3.8.0](https://github.com/runs-on/runs-on/releases/tag/v3.8.0) (2026-12-10), the v3.5.0, v3.6.0, v3.7.0 and v3.8.0 CloudFormation templates, the diff of [runs-on/action v2.7.0](https://github.com/runs-on/action/releases/tag/v2.7.0) and [v2.7.1](https://github.com/runs-on/action/releases/tag/v2.7.1) against v2.6.0, and the current RunsOn pages on [sccache](https://runs-on.com/docs/performance/caching/sccache/), [mbx](https://runs-on.com/docs/performance/caching/mbx/), [how Magic Cache works](https://runs-on.com/docs/performance/caching/how-it-works/) and the [v3.7](https://runs-on.com/docs/maintenance/v3-7-upgrade/) and [v3.8](https://runs-on.com/docs/maintenance/v3-8-upgrade/) upgrades. No stack was deployed; the archived measurements stay on v3.5.0 and v3.6.0-rc.2.

### runs-on/action v2.7.0 and v2.7.1

- v2.7.0 adds `remote_cache: turbo` ([#85](https://github.com/runs-on/action/pull/85)) and v2.7.1 `remote_cache: nx` ([#86](https://github.com/runs-on/action/pull/86)). The diff from v2.6.0 does not touch the `sccache`, `mbx`, `sccache: s3` or sticky-disk code, and `sticky_wait_timeout` still defaults to `15m`.
- The agent's registration answer gains an optional `writable` flag, which the action uses to keep turbo read-only when the token cannot write, as in a pull request from a fork. Agents that omit it count as writable.
- The documented `kv` contract is unchanged: `PUT` replaces an entry. Only the agent's Nx protocol refuses to replace an entry (409), as Nx's API requires.

### RunsOn v3.6.0 to v3.8.0

- v3.6.0, released 2026-11-04, is the first release whose agent serves `remote_cache`. The [v3.6.0-rc.2 observations](#runs-onaction-v260-remote_cache), including the ignored `If-Match` and `If-None-Match: *` on `kv` writes, have not been rechecked on a released stack; neither the release notes through v3.8.0 nor the mbx page mention conditional writes.
- v3.7.1 adds read prefetch for `remote_cache: sccache`. At the end of a job the agent stores the keys the job used; the next run of the same job downloads those entries in the background, at most 256 entries ahead of its reads and stopping at 2 GiB or a quarter of the free disk space. After 50 misses under a key prefix, the agent lists that prefix, up to 20,000 entries, so later misses answer at once. RunsOn reports a hit at about 1 ms instead of 35 ms and a warm Rust build from 46 s to 39 s. The page does not define "the same job", and documents prefetch only for sccache, not for mbx or the GitHub Actions cache mode. It does not change the client behavior in the [v0.18.0 table](#sccache-v0180): a miss still holds its dependents.
- RunsOn's caching overview now says that every Magic Cache entry expires with the bucket's lifecycle rule and that restoring one does not extend it, and it describes the build-tool caches as served by the agent through Magic Cache. That is a documented answer for `remote_cache` retention. The 50,000-entry lookup index is not mentioned, and whether it applies to agent-stored entries remains not assessed.
- `EnableCacheIsolation` and `EnableStickyDiskIsolation` default to `"true"` in the v3.7.0 template and `"false"` in v3.6.0. The broker's scoped prefix is `scoped-cache/<ownerID>/<repoID>/<scope>/`, from GitHub's numeric owner and repository IDs in both v3.5.0 and v3.7.0, so renaming a repository keeps its cache and transferring it to another owner starts a new one. Old `cache/` entries are not migrated and expire normally. The runner role keeps its stack-wide `cache/*` grant for direct clients such as `sccache: s3`.
- From v3.7.0, Magic Cache works on GitHub Enterprise Server again, with weaker isolation: the GHES job token does not name its repository, so RunsOn takes the repository from the runner and the branch rules from the token. A user who can run jobs in one repository and on the default branch of another on the same appliance could write the first repository's default-branch entries; caches of repositories they cannot run jobs in stay out of reach.

## Release refresh: 2026-11-02

Source review of [runs-on/action v2.6.0](https://github.com/runs-on/action/releases/tag/v2.6.0) (released 2026-10-27; [README](https://github.com/runs-on/action/blob/v2.6.0/README.md#remote_cache)), its pull requests [#81](https://github.com/runs-on/action/pull/81) and [#85](https://github.com/runs-on/action/pull/85), [RunsOn v3.5.1](https://github.com/runs-on/runs-on/releases/tag/v3.5.1), the public v3.6.0-rc.2 CloudFormation template and control-plane image, and [mbx v1.29.1](https://github.com/jdx/mr-boxington/tree/v1.29.1). On a v3.6.0-rc.2 stack, a protocol smoke test is recorded in the [agent remote-cache evidence](../evidence/runs-on-remote-cache-mbx-manifests.md) and the ruff measurements in the [agent benchmark](../evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md).

### runs-on/action v2.6.0 `remote_cache`

- One input configures per-object caches served by the RunsOn agent, one tool per line: `bazel`, `go`, `gradle`, `mbx` and `sccache` ([#81](https://github.com/runs-on/action/pull/81), merged 2026-10-21). `turbo` was added on `main` after the release ([#85](https://github.com/runs-on/action/pull/85)).
- It requires Magic Cache (`extras=s3-cache`) and RunsOn v3.6.0; otherwise the action warns and each tool builds without a remote cache. On 2026-11-02 the latest RunsOn release was v3.5.1, a security fix. The v3.6.0-rc.1 and rc.2 templates and images were public. The v3.5.0 agent has no `/_runs-on/tools` endpoint; the v3.6.0-rc.2 agent has it.
- The action sends the job's runtime token to the agent once (`POST /_runs-on/tools`). The agent answers with an ID standing for the token and a path per protocol: `bazel` (Bazel's HTTP cache), `sccache` (WebDAV) and `kv`, a plain key/value cache that `go`, `gradle`, `mbx` and other clients use under namespaces of their own. Entries go to the stack's S3 cache bucket with GitHub's branch scoping, and the stack's cache isolation covers them when enabled. The URLs are plain HTTP on the runner and stand for the token: anything that reads them can use the job's cache scopes on that runner until the token expires.
- The `kv` contract is `GET` and `HEAD` answering the entry or 404, and `PUT` replacing it ([README](https://github.com/runs-on/action/blob/v2.6.0/README.md#other-clients)). On v3.6.0-rc.2, `GET` returned a strong `ETag`, and `PUT` ignored `If-None-Match: *` and `If-Match`: both conditional writes on an existing key returned 204 and replaced it.
- Not assessed: whether Magic Cache's 50,000-entry lookup index and fixed retention apply to agent-stored entries.

| Inputs replaced before release                                                | Fate                                                                                                                                       |
| ----------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `gocacheprog: true` ([#75](https://github.com/runs-on/action/pull/75))        | Merged, then replaced by `remote_cache: go` before any release.                                                                            |
| `bazel_remote_cache: true` ([#79](https://github.com/runs-on/action/pull/79)) | Merged, then replaced by `remote_cache: bazel` before any release.                                                                         |
| `sccache: true` ([#78](https://github.com/runs-on/action/pull/78))            | Closed 2026-10-19 in favour of the agent's WebDAV endpoint ([#80](https://github.com/runs-on/action/pull/80), folded into #81).            |
| `mbx: true` ([#65](https://github.com/runs-on/action/pull/65))                | Closed 2026-11-02; #81's mbx support builds on it. The helper's GitHub Actions cache transport and conditional manifests were not adopted. |

`sccache: s3` is unchanged. When `remote_cache` also lists `sccache`, it wins and the action ignores `sccache: s3` with a warning.

### `remote_cache: sccache`

- Exports `SCCACHE_WEBDAV_ENDPOINT` (the agent's `sccache` path), `RUSTC_WRAPPER=sccache` and `SCCACHE_GHA_ENABLED=false`. Tested upstream with sccache 0.18.0; sccache has had WebDAV storage since 0.4.0.
- Install sccache after the action and before compiling. The action never starts or stops the daemon; its first client starts it with the exported settings.
- sccache ranks WebDAV below S3, Redis, Memcached, GCS, the GitHub Actions cache and Azure, so a leftover setting for one of them, or a `SCCACHE_MULTILEVEL_CHAIN` without `webdav`, wins. The action warns from the environment only; storages in sccache's config file also win. A job that sets WebDAV credentials keeps its own server, and `SCCACHE_WEBDAV_RW_MODE=READ_ONLY` applies to the agent's cache.
- The client behavior in the [v0.18.0 table](#sccache-v0180) is independent of the backend: a miss still holds its dependents until the whole compile and upload finish.

### `remote_cache: mbx`

- Exports `MBX_REMOTE_URL`, a path in the `kv` cache's `mbx` namespace, and, unless the job sets it, `MBX_REMOTE_NAMESPACE` (the repository ID). The agent ignores mbx's namespace header, so the URL carries one path per mbx namespace; set `MBX_REMOTE_NAMESPACE` before the action for it to separate entries.
- Stores a capabilities document claiming no optional features, which `mbx doctor` and `jdx/mr-boxington-action` require. Batches, blob packs, promises and compression are therefore unused.
- Leaves mbx alone, with a warning, when the job sets `MBX_REMOTE_TOKEN`, `MBX_REMOTE_TOKEN_FILE`, `MBX_REMOTE_OIDC_AUDIENCE` or `MBX_REMOTE_S3_*`.
- mbx v1.29.1 refuses a manifest response without a strong `ETag` and treats it as a failed lookup ([`lib.rs`](https://github.com/jdx/mr-boxington/blob/v1.29.1/crates/mbx-cache-core/src/lib.rs#L574-L589)); the agent's tag satisfies that. On a 412 it re-reads the manifest, merges and retries ([`agent.rs`](https://github.com/jdx/mr-boxington/blob/v1.29.1/crates/mbx-cache-core/src/agent.rs#L1803-L1812)). Because the agent never answers 412, two jobs publishing the same task manifest at once can drop each other's predictions, and neither client can tell. Reported on [#81](https://github.com/runs-on/action/pull/81#issuecomment-6567779634).
- Manifests carry the predictions that let a fresh checkout compute rustc action keys before compiling. Without one, mbx reports those compilations as "not looked up" rather than as misses ([how it works](https://github.com/jdx/mr-boxington/blob/v1.29.1/docs/how-it-works.md#prediction-and-dep-info)). A lost prediction therefore costs remote lookups on later fresh runners, not only prefetch, until a later publish restores it.

## Release refresh: 2026-10-15

Source review of [sccache v0.18.0](https://github.com/mozilla/sccache/tree/v0.18.0), [RunsOn v3.5.0](https://github.com/runs-on/runs-on/releases/tag/v3.5.0) (template at `ed675e2`), [runs-on/action `main`](https://github.com/runs-on/action) at `cb1cb4f` with its open pull requests, and [mbx v1.24.0](https://github.com/jdx/mr-boxington/tree/v1.24.0). The [Magic Cache benchmark](../evidence/runs-on-magic-cache-sccache-vs-mbx.md) measured the behavior below.

### sccache v0.18.0

| Behavior                                                                                                                                                                                | Source                                                                                                                     | Consequence                                                                                                                                                                                               |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The GitHub Actions cache backend stores every entry under one cache version, `sccache-v{VERSION}` or `sccache-v{VERSION}-{SCCACHE_GHA_VERSION}`, with keys like `sccache/f/c/b/<hash>`. | [`src/cache/gha.rs`](https://github.com/mozilla/sccache/blob/v0.18.0/src/cache/gha.rs#L36-L42)                             | Every sccache upgrade starts an empty cache. All of a scope's entries share one version directory, which Magic Cache's lookup index covers only below 50,000 entries (see [RunsOn v3.5.0](#runson-v350)). |
| A miss's cache write is awaited before the compile result is returned, from v0.10.0 through v0.18.0.                                                                                    | [`src/server.rs`](https://github.com/mozilla/sccache/blob/v0.18.0/src/server.rs#L1646-L1664)                               | Uploads finish before Cargo continues; no write is lost when a job ends.                                                                                                                                  |
| The client writes rustc's output to Cargo only after the server reports the compile finished.                                                                                           | [`src/commands.rs`](https://github.com/mozilla/sccache/blob/v0.18.0/src/commands.rs) `handle_compile_finished`             | rustc's "metadata ready" notice reaches Cargo only at the end, so a miss holds its dependents until its whole compile is done; Cargo pipelining is lost on misses.                                        |
| Before each lookup, hits included, sccache runs rustc with `--emit dep-info` to list the source files it hashes.                                                                        | [`src/compiler/rust.rs`](https://github.com/mozilla/sccache/blob/v0.18.0/src/compiler/rust.rs)                             | A hit still costs a compiler front-end pass.                                                                                                                                                              |
| Incremental compilations are not cacheable, and the compile's working directory is part of the key.                                                                                     | [`src/compiler/rust.rs` L1208 and L1594-L1595](https://github.com/mozilla/sccache/blob/v0.18.0/src/compiler/rust.rs#L1208) | Keep `CARGO_INCREMENTAL=0`; keep checkout paths identical across runners.                                                                                                                                 |
| At startup the server writes `.sccache_check`. "Already exists" counts as writable; any other error prints `storage write check failed` and makes the server read-only.                 | [`src/cache/cache.rs`](https://github.com/mozilla/sccache/blob/v0.18.0/src/cache/cache.rs#L296-L339)                       | A read-only cache token produces the same message as an incompatible backend.                                                                                                                             |

### RunsOn v3.5.0

- Magic Cache serves sccache's GitHub Actions cache backend from v3.5.0 ([release notes](https://github.com/runs-on/runs-on/releases/tag/v3.5.0)); earlier versions left it read-only.
- `EnableCacheIsolation` defaults to `"false"`. When enabled, Magic Cache data moves from `cache/*` to `scoped-cache/<ownerID>/<repoID>/<sha256(scope)[:16]>/<version>/…`, using GitHub's numeric IDs,, reachable only with broker-minted sessions. The broker reads the job's runtime token `ac` claim: scopes with permission bit 1 are readable, bit 2 writable. The runner instance role keeps get, put and delete on `cache/*` for every repository on the stack: "Repository prefixes prevent collisions; they are not an IAM isolation boundary" (template comment).
- Magic Cache's lookup index "covers a directory only while it holds fewer than 50,000 entries, and only once 8 lookups asked for it", where each cache version is one directory ([gocacheprog comment](https://github.com/runs-on/action/blob/cb1cb4f4afe8d615403f5e04d61c7e424001215f/internal/gocacheprog/cache.go#L162-L169)). Behavior past that limit is not public.
- Retention is fixed: objects expire `S3CacheExpirationInDays` (default 10) after creation, rounded to midnight UTC, and "cache hits do not extend that window" ([caching docs](https://runs-on.com/docs/performance/caching/)). GitHub's own cache instead evicts entries unused for seven days. Per-object caches that never rewrite a hot entry lose it on schedule.
- Linux jobs run under `/home/runner/work` since v3.5.0, so caches keyed on the absolute workspace path, such as sccache's, miss once after the upgrade.
- [GitHub's `cache-mode` and low-trust trigger rules](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching) issue read-only cache tokens; with isolation enabled, the broker enforces them.

### runs-on/action integrations through Magic Cache

Superseded by [`remote_cache`](#runs-onaction-v260-remote_cache) before any of these inputs was released; kept as the state the [Magic Cache benchmark](../evidence/runs-on-magic-cache-sccache-vs-mbx.md) measured.

| Input                      | State on 2026-10-15                                       | Mechanism                                                                                                                                                                                                                                                              |
| -------------------------- | --------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `gocacheprog: true`        | Merged ([#75](https://github.com/runs-on/action/pull/75)) | The action binary serves Go's cache protocol and stores entries through the GitHub Actions cache API, spread over 16 versions for the lookup index.                                                                                                                    |
| `sccache: true`            | Open ([#78](https://github.com/runs-on/action/pull/78))   | The action starts the sccache server with the GHA backend pointed at Magic Cache and the runtime token in the server's environment only. Requires sccache ≥ 0.10.0 installed before the action, and RunsOn ≥ v3.5.0. `sccache: s3` remains and warns on v3.5.0.        |
| `bazel_remote_cache: true` | Open ([#79](https://github.com/runs-on/action/pull/79))   | The agent serves a Bazel HTTP cache; the action registers the token and receives an HMAC path standing for it. Requires v3.5.1.                                                                                                                                        |
| `mbx: true`                | Open ([#65](https://github.com/runs-on/action/pull/65))   | A helper started by the action serves mbx's remote protocol on `127.0.0.1` and stores each object as a GitHub Actions cache entry. It receives the runtime token on stdin, requires a per-job bearer token, and drains in-flight requests when the post step stops it. |

### Mr. Boxington v1.24.0 remote protocol

- Baseline resources: `GET /v1/capabilities` (optional for builds, required by `mbx doctor`), action results and blobs (`GET`, and `PUT` with `If-None-Match: *`, where 409 or 412 means already stored), and action manifests (`GET` returns a strong `ETag`; `PUT` sends `If-Match` or `If-None-Match: *`). Batches, blob packs, promises and zstd uploads are optional capabilities ([protocol compatibility](https://github.com/jdx/mr-boxington/blob/v1.24.0/docs/protocol-compatibility.md)).
- A server URL may carry a path prefix. Plain HTTP is accepted without a token for any host, with a warning off loopback; with a token or OIDC audience it is accepted only on loopback. The `s3://` client refuses `http://` endpoints except loopback ([`remote_http.rs`](https://github.com/jdx/mr-boxington/blob/v1.24.0/crates/mbx-cache-core/src/remote_http.rs#L1695-L1724)).
- The client publishes only on a GitHub push to a protected branch, with no override ([`policy.rs`](https://github.com/jdx/mr-boxington/blob/v1.24.0/crates/mbx/src/policy.rs#L65)). The docs call this "not an access-control boundary".
- Uploads are queued during the build and drained before the build session exits ([deferred publication](https://github.com/jdx/mr-boxington/blob/v1.24.0/docs/remote-cache.md)).
- Action manifests are keyed by the lockfile and paths: two jobs share predictions only with the same lockfile and checkout paths.

## Release refresh: 2026-09-06

| Component             | Newer source check                                                                                                                                                                                            | Implication                                                                                                                                                                                         |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| RunsOn action         | [v2.3.1 sccache setup](https://github.com/runs-on/action/blob/v2.3.1/internal/sccache/sccache.go) is unchanged from the v2.3.0 file reviewed below.                                                           | It still exports backend/wrapper settings without installing or coordinating the compiler-cache lifecycle. The released caller now enables this helper on Windows as well as Linux.                 |
| RunsOn stack          | [v3.2.3 template](https://github.com/runs-on/runs-on/blob/v3.2.3/cloudformation/template.yaml) is newer than the v3.2.2 design baseline.                                                                      | Recheck actual deployed policies and sticky behavior before adoption; the pinned discussion below describes v3.2.2.                                                                                 |
| sccache               | [v0.17.0 Cargo.lock](https://github.com/mozilla/sccache/blob/v0.17.0/Cargo.lock) still uses OpenDAL 0.55.0.                                                                                                   | New OpenDAL releases do not change the tested binary.                                                                                                                                               |
| OpenDAL GHA           | [v0.59.0 writer](https://github.com/apache/opendal/blob/v0.59.0/core/services/ghac/src/writer.rs) propagates finalization errors; [PR #8136](https://github.com/apache/opendal/pull/8136) is in that release. | The upstream fix exists. Qualifying a sccache build with the fix and verifying RunsOn protocol compatibility remain separate work.                                                                  |
| OpenDAL S3 Express    | [v0.59.0 release](https://github.com/apache/opendal/releases/tag/v0.59.0) includes session-authentication support through [PR #8135](https://github.com/apache/opendal/pull/8135); tracker #8053 is closed.   | Do not describe directory-bucket support as wholly absent upstream. The tested sccache dependency still needs replacement and integration qualification.                                            |
| S3 conditional writes | The [current PutObject API](https://docs.aws.amazon.com/AmazonS3/latest/API/API_PutObject.html) documents `If-None-Match` without the earlier proposal's blanket directory-bucket exclusion.                  | Verify conditional creation in the selected client and directory-bucket operation. An external key coordinator is a fallback if that contract is unavailable, not an unconditional AWS requirement. |

These checks are source review, not a fresh infrastructure deployment or benchmark. See [alternative backend qualification](../research/runs-on-sccache/alternative-backends.md) before changing transports.

## Source And Version Scope

### Pinned Implementations

The implementation claims in this reference use released or explicitly identified revisions rather than movable default branches.

| Component                                                                                                                                   | Revision reviewed                          | Role in this reference                                                                       |
| ------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------ | -------------------------------------------------------------------------------------------- |
| [`runs-on/action` v2.3.0](https://github.com/runs-on/action/tree/46910bf61b41721b0579f237e186afb35477007a)                                  | `46910bf61b41721b0579f237e186afb35477007a` | Action inputs at this revision, exported environment, setup/post lifecycle, and sticky modes |
| [RunsOn v3.2.2](https://github.com/runs-on/runs-on/tree/9fa7739208d5d034e597c550f9bec5e2340225c1)                                           | `9fa7739208d5d034e597c550f9bec5e2340225c1` | Cache bucket, S3 endpoint, IAM, lifecycle, Magic Cache broker, and runner roles              |
| [`sccache` v0.17.0](https://github.com/mozilla/sccache/tree/c037e117c7625a2668633574028a6addf2a96a6e)                                       | `c037e117c7625a2668633574028a6addf2a96a6e` | Backend behavior, multilevel semantics, timeouts, shutdown, and Rust compatibility           |
| [`Mozilla-Actions/sccache-action` v0.0.11](https://github.com/Mozilla-Actions/sccache-action/tree/fc920bf0ec8de6ee65d409111f7ec508035751ba) | `fc920bf0ec8de6ee65d409111f7ec508035751ba` | External installer at this revision and post-run statistics reporter                         |
| [OpenDAL 0.55.0 source used by `sccache` v0.17.0](https://github.com/apache/opendal/tree/48c48b1a1d3821af0864adc878e3864019ee9755)          | `48c48b1a1d3821af0864adc878e3864019ee9755` | Released GHA and remote-storage implementation under the tested `sccache`                    |
| [OpenDAL v0.58.2](https://github.com/apache/opendal/releases/tag/v0.58.2)                                                                   | `5add929a5a4995f0650300dfb818ab510f999d61` | Later released behavior checked for relevant fixes                                           |

[`runs-on/action` PR #57](https://github.com/runs-on/action/pull/57) is useful design input for repository-scoped prefixes, but it was closed without merging on 2026-08-22. It is not released action behavior. Its successor, [PR #58](https://github.com/runs-on/action/pull/58), is open and proposes `sccache_prefix` plus a repository/platform-scoped default. The released v2.3.1 helper still uses `cache/sccache`; an open PR does not remove the explicit override required by the [current deployment](../deployments/runs-on/README.md#direct-s3-sccache).

### Evidence Classification

Apply the [claim classes and retrieval rules](../README.md#evidence-and-retrieval). This page records source observations; measurements and proposed changes have separate owners.

Implementation claims below refer to the named releases. Performance explanations are hypotheses unless the experiment isolated that cause. Later release checks belong in the refresh table; they do not retroactively change the binaries used in archived measurements.

Vendor case studies and product descriptions are comparison inputs, not evidence that the same result applies to RunsOn. The maintained source catalog is [Rust CI Cache Ecosystem Sources](vendor-ci-cache-sources.md).

## Architecture at the pinned revisions

### Workflow Path

The archived RunsOn canary uses an ephemeral local `target/`, installs a pinned `sccache` binary separately, asks `runs-on/action` to export direct-S3 settings, disables Rust incremental compilation, and lets the normal `sccache` daemon contact S3.

```mermaid
flowchart LR
    workflow[GitHub Actions workflow]
    action[runs-on/action v2.3.0]
    installer[Mozilla sccache installer]
    cargo[Cargo]
    daemon[sccache daemon]
    bucket[(RunsOn S3 cache bucket)]

    action -->|exports five variables| workflow
    installer -->|installs binary| workflow
    workflow --> cargo
    cargo --> daemon
    daemon <-->|per-invocation objects| bucket
```

The two actions have overlapping lifecycle implications but no single owner coordinates installation, backend validation, daemon configuration, statistics, drain, and shutdown.

### Released `runs-on/action` Behavior

For `sccache: s3`, action v2.3.0 exports exactly:

```text
SCCACHE_GHA_ENABLED=false
SCCACHE_BUCKET=<RUNS_ON_S3_BUCKET_CACHE>
SCCACHE_REGION=<RUNS_ON_AWS_REGION>
SCCACHE_S3_KEY_PREFIX=cache/sccache
RUSTC_WRAPPER=sccache
```

The implementation is in [`internal/sccache/sccache.go`](https://github.com/runs-on/action/blob/46910bf61b41721b0579f237e186afb35477007a/internal/sccache/sccache.go#L9-L50).

The released action does not:

- Install or checksum a `sccache` binary.
- Pin a binary version.
- Set `CARGO_INCREMENTAL=0`.
- Validate that the selected executable is the expected version.
- Validate S3 read or write authority.
- Detect an already-running daemon with stale backend configuration.
- Start the daemon on a private, known endpoint and health-check it.
- Reset statistics before the workload.
- Capture JSON statistics after the workload.
- Wait for outstanding background storage work.
- Stop the daemon in its post step.
- Reject unsupported backends or missing S3 settings with a failing result.
- Enforce whether the job is a trusted writer, a read-only reader, or cache-disabled.

Missing bucket or region settings and unsupported backend values log an error or warning but return success. `RUSTC_WRAPPER` is exported at the same time as the backend variables rather than after installation and readiness have succeeded.

### Released RunsOn Stack Behavior

RunsOn v3.2.2 provisions:

- A normal S3 gateway VPC endpoint without an explicit restrictive endpoint policy.
- An S3 cache bucket encrypted with SSE-KMS and S3 Bucket Keys.
- Suspended bucket versioning.
- Age-based expiration for `cache/` and `scoped-cache/`, using the configured cache expiration with a default of ten days.
- One-day cleanup for incomplete multipart uploads.
- A retained cache bucket on stack replacement or deletion according to the template policies.
- Broad direct-client runner permissions to list `cache/*` and get, put, delete, list parts, and abort multipart uploads under `cache/*`.
- A separate brokered `scoped-cache/*` namespace for Magic Cache sessions.

The primary references are the [bucket and lifecycle resource](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L1814-L1863), [direct-client IAM](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L2140-L2203), and [brokered Magic Cache IAM](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L2222-L2257).

The S3 gateway endpoint proves that an appropriate route is provisioned. It does not prove low request latency, rule out DNS, KMS, S3 request, throttling, client, or network effects, or provide an authorization boundary.

Direct `sccache` traffic does not inherit Magic Cache repository or branch isolation. A direct-client prefix prevents accidental key collisions, but every runner with the released direct-client role can still reach the broader `cache/*` namespace allowed by IAM.

### Released `sccache` Behavior Relevant To RunsOn

`sccache` v0.17.0:

- Requires Rust incremental compilation to be disabled for compatible cache use. See [the Rust documentation](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Rust.md#L1-L13).
- Constructs storage when its daemon starts, so later environment changes do not reconfigure an already-running daemon without restart.
- Awaits a normal single-backend write before the compiler response, while recording a write failure rather than failing an otherwise successful compilation.
- Converts remote read errors other than not-found into cache misses, making authorization, throttling, timeout, and backend failures difficult to distinguish from legitimate misses.
- Uses a hard-coded 60-second cache-lookup timeout on the compiler path.
- Materializes remote reads into complete in-memory byte buffers before decoding them.
- Defaults cache-entry zstd compression to level 3.
- Requires a local disk cache directory to have one `sccache` server owner; multiple servers can race and produce spurious failures.
- Requests daemon shutdown and waits at most ten seconds for active service references, but has no explicit join for all detached storage tasks.

The relevant source paths are [`src/cache/cache.rs`](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/cache/cache.rs#L228-L240), [`src/compiler/compiler.rs`](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/compiler/compiler.rs#L576-L606), [`src/server.rs`](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/server.rs#L659-L752), and [local-cache documentation](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Local.md).

### Multilevel Durability Boundary

With the default `l0` multilevel write-error policy, `sccache` waits specifically for L0 only when L0 is read-write. A read-only L0 is skipped, and writable L1 and later operations are detached rather than awaited. Lower-tier read hits also trigger detached backfills, and the implementation fetches raw data again from the hit tier for backfill after it has already fetched and decoded the hit.

`SCCACHE_MULTILEVEL_WRITE_ERROR_POLICY=all` is stronger only in a narrow sense: on the no-error path it waits for writes to all read-write levels for that compilation. It does not make a cache error fail the Rust compilation, and an early error can return while other spawned writes continue. It is not a job-level flush or a replacement for explicit drain.

See [`src/cache/multilevel.rs`](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/cache/multilevel.rs#L595-L875).

### Native GHA Durability Boundary

Released `sccache` v0.17.0 embeds OpenDAL 0.55.0. In that implementation, the GitHub Actions cache v2 writer performs upload finalization but discards the finalization result. The same behavior remained in OpenDAL 0.58.2. OpenDAL 0.59.0 now propagates the finalization error, but `sccache` 0.17.0 still embeds 0.55.0; updating a separate OpenDAL installation does not update that binary.

For the tested `sccache` binary, this makes native GHA through Magic Cache an unverified experiment, not a production alternative: an upload can complete its data transfer while finalization failure is not propagated to the caller. Compatibility must also be tested across the Twirp control protocol, signed upload URLs, token and scope behavior, duplicate keys, visibility from a fresh job, and RunsOn's proxy.

See [OpenDAL 0.55.0 GHA writer finalization](https://github.com/apache/opendal/blob/48c48b1a1d3821af0864adc878e3864019ee9755/core/src/services/ghac/writer.rs#L189-L195) and [OpenDAL 0.58.2 GHA writer finalization](https://github.com/apache/opendal/blob/5add929a5a4995f0650300dfb818ab510f999d61/core/services/ghac/src/writer.rs#L271-L277).

## Verified References

### RunsOn

- [`runs-on/action` v2.3.0 `sccache` setup](https://github.com/runs-on/action/blob/46910bf61b41721b0579f237e186afb35477007a/internal/sccache/sccache.go#L9-L50)
- [`runs-on/action` v2.3.0 main and post lifecycle](https://github.com/runs-on/action/blob/46910bf61b41721b0579f237e186afb35477007a/main.go#L78-L145)
- [`runs-on/action` v2.3.0 sticky Rust paths](https://github.com/runs-on/action/blob/46910bf61b41721b0579f237e186afb35477007a/internal/stickydisk/modes.go#L42-L59)
- [RunsOn v3.2.2 S3 endpoint](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L639-L650)
- [RunsOn v3.2.2 bucket and lifecycle](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L1814-L1863)
- [RunsOn v3.2.2 direct-client IAM](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L2140-L2203)
- [RunsOn v3.2.2 brokered Magic Cache IAM](https://github.com/runs-on/runs-on/blob/9fa7739208d5d034e597c550f9bec5e2340225c1/cloudformation/template.yaml#L2222-L2257)
- [`runs-on/action` PR #57](https://github.com/runs-on/action/pull/57)

### `sccache` And OpenDAL

- [`sccache` v0.17.0 Rust support](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Rust.md)
- [`sccache` v0.17.0 S3 backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/S3.md)
- [`sccache` v0.17.0 multilevel backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/MultiLevel.md)
- [`sccache` v0.17.0 local backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Local.md)
- [`sccache` v0.17.0 WebDAV backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Webdav.md)
- [`sccache` v0.17.0 Redis backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Redis.md)
- [`sccache` v0.17.0 Memcached backend](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/docs/Memcached.md)
- [`sccache` v0.17.0 remote error handling](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/cache/cache.rs#L228-L240)
- [`sccache` v0.17.0 lookup timeout](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/compiler/compiler.rs#L576-L606)
- [`sccache` v0.17.0 multilevel implementation](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/cache/multilevel.rs#L595-L875)
- [`sccache` v0.17.0 shutdown](https://github.com/mozilla/sccache/blob/c037e117c7625a2668633574028a6addf2a96a6e/src/server.rs#L659-L752)
- [OpenDAL 0.55.0 GHA finalization](https://github.com/apache/opendal/blob/48c48b1a1d3821af0864adc878e3864019ee9755/core/src/services/ghac/writer.rs#L189-L195)
- [OpenDAL 0.58.2 GHA finalization](https://github.com/apache/opendal/blob/5add929a5a4995f0650300dfb818ab510f999d61/core/services/ghac/src/writer.rs#L271-L277)
- [OpenDAL S3 Express issue #8053](https://github.com/apache/opendal/issues/8053)

### AWS And GitHub

- [AWS STS `AssumeRole`](https://docs.aws.amazon.com/STS/latest/APIReference/API_AssumeRole.html)
- [AWS IAM role-session revocation behavior](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_use_revoke-sessions.html)
- [Limiting access to EC2 instance metadata](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instance-metadata-limiting-access.html)
- [Amazon S3 policy keys](https://docs.aws.amazon.com/AmazonS3/latest/userguide/amazon-s3-policy-keys.html)
- [Amazon S3 conditional writes](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html)
- [Amazon S3 conditional-write policy enforcement](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes-enforce.html)
- [Amazon S3 object integrity](https://docs.aws.amazon.com/AmazonS3/latest/userguide/checking-object-integrity.html)
- [Networking for S3 Express directory buckets](https://docs.aws.amazon.com/AmazonS3/latest/userguide/directory-bucket-az-networking.html)
- [S3 Express One Zone authorization](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-express-security-iam.html)
- [Amazon S3 `PutObject` and conditional requests](https://docs.aws.amazon.com/AmazonS3/latest/API/API_PutObject.html)
- [S3 Express directory-bucket lifecycle](https://docs.aws.amazon.com/AmazonS3/latest/userguide/directory-buckets-objects-lifecycle.html)
- [Creating crash-consistent Amazon EBS snapshots](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-creating-snapshot.html)
- [GitHub Actions OpenID Connect reference](https://docs.github.com/en/actions/reference/security/oidc)
- [GitHub Actions secure-use reference](https://docs.github.com/en/actions/reference/security/secure-use)
