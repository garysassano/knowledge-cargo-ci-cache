# RunsOn v3.8.0 behavior checks

Status: one run per check, 2026-12-12. They check behavior, not performance; the git-cache timings are single samples.

## Question

Three findings about RunsOn came from a release candidate or from release notes only. On a released stack:

1. Does the agent's key/value cache now honour mbx's conditional manifest writes?
2. Does `extras=git-cache` serve Cargo's fetches of git dependencies?
3. Does the archive's [custom snapshot action](../approaches/ebs-snapshot.md) still work, with sticky-disk isolation off and on?

## Test setup

| Item      | Value                                                                                                                                                                                                                              |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Stack     | RunsOn v3.8.0 Flex CloudFormation, upgraded in place from v3.6.0-rc.2 the same day; `EnableCacheIsolation: "true"`; `EnableStickyDiskIsolation: "false"`, then `"true"` for the last check                                           |
| Runners   | Fresh 2-vCPU `m7` Linux x64 spot runners (`m7i-flex.large`), `ubuntu24-full-x64` image (`runs-on-v2.2-ubuntu24-full-x64-20261204135158`), RunsOn runner release `v2.338.2-runs-on.5`                                                 |
| Manifests | The [manifest smoke test](runs-on-remote-cache-mbx-manifests.md) workflow unchanged: `runs-on/action@v2` (resolved to v2.7.1) with `remote_cache: mbx`, `jdx/mr-boxington-action@v1.7.2` (mbx 2.0.1), a probe of one manifest key, then a publish job and a reader job |
| git-cache | A package with five git dependencies pinned to commits (`tokio`, `serde`, `regex`, `clap`, and `bevy_ecs` from the 180 MB `bevyengine/bevy` repository); `cargo generate-lockfile` with a fresh `CARGO_HOME`, with Cargo's built-in git client and with `CARGO_NET_GIT_FETCH_WITH_CLI=true`; a plain `git fetch` of the `bevy` commit into an empty repository as a control; the agent's counters from `http://127.0.0.1:6871/_runs-on/git-cache` before and after |
| Snapshot  | The [custom snapshot action](../../examples/actions/snapshot/README.md) built on the runner from this repository, `volume_size: 5`, `save: "true"`, `wait_for_completion: "true"`; one job saves a marker file, a second job restores it                                    |

## Observations

### Agent manifest writes

| Request                                   | mbx expects        | Agent on v3.8.0               |
| ----------------------------------------- | ------------------ | ----------------------------- |
| `GET` on a missing key                    | 404                | 404                           |
| `PUT` with `If-None-Match: *`, new key    | 2xx                | 204                           |
| `PUT` with `If-None-Match: *`, key exists | 412                | 204; the entry was replaced   |
| `GET` on the existing key                 | 200, strong `ETag` | 200, `ETag: "<32 hex digits>"` |
| `PUT` with `If-Match: "stale"`            | 412                | 204; the entry was replaced   |
| `PUT` with `If-Match` of the current tag  | 2xx                | 204                           |

The publish job uploaded 77.4 MiB with 26 compilations not looked up; the reader on a fresh runner got 26 hits, 0 misses, 26 prefetched, and finished Cargo in 1.22 s. Both match v3.6.0-rc.2.

### git-cache with Cargo's git dependencies

| Runner                          | Git client | `cargo generate-lockfile` | Agent counters after Cargo                    | Control `git fetch` of `bevy`             |
| ------------------------------- | ---------- | ------------------------- | --------------------------------------------- | ----------------------------------------- |
| Without `extras=git-cache`      | built-in   | 23.2 s                    | no agent endpoint                             | 11.8 s                                    |
| Without `extras=git-cache`      | CLI        | 22.9 s                    | no agent endpoint                             | 10.4 s                                    |
| First with `extras=git-cache`   | built-in   | 26.0 s                    | 0 fetches                                     | 8.6 s, hit (176.7 MiB from S3)            |
| First with `extras=git-cache`   | CLI        | 22.1 s                    | 5 fetches: 5 misses, 5 stored, 231 MiB from GitHub | 8.6 s, hit                           |
| Second with `extras=git-cache`  | built-in   | 22.8 s                    | 0 fetches                                     | 8.3 s, hit                                |
| Second with `extras=git-cache`  | CLI        | 16.5 s                    | 5 fetches: 5 hits, 231 MiB from S3, 0 from GitHub | 11.1 s, bypassed, fetched from GitHub |

The two "first" jobs ran at the same time, so the built-in job's control fetch already hit what the CLI job had stored. The job-end summary of the second CLI job read `Git cache: 6 fetches (5 hits, 1 miss), 230.9 MiB from S3, 176.8 MiB from GitHub`. The control fetch that bypassed the cache there followed Cargo's own fetch of the same commit on that runner; why it bypassed was not investigated.

### Snapshot action

| `EnableStickyDiskIsolation` | Save job                                                                                              | Restore job                                                         |
| --------------------------- | ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| `"false"`                   | Created and attached a blank 5 GiB volume, wrote the marker, created a snapshot and waited for it       | Found the snapshot by branch and key, restored the marker, saved a new snapshot |
| `"true"`                    | Failed at the first EC2 call: `DescribeSnapshots` returned `403 UnauthorizedOperation`                  | Skipped                                                             |

## Interpretation

- The agent still ignores conditional writes on v3.8.0 with action v2.7.1, so the [lost-update risk](runs-on-remote-cache-mbx-manifests.md#interpretation) for concurrent mbx publishers stands.
- `extras=git-cache` works for Cargo only through the git command-line client. Cargo's built-in client never reached the cache (zero fetches counted), while `CARGO_NET_GIT_FETCH_WITH_CLI=true` stored all five repositories on the first runner and served them on the second, cutting resolution from about 23 s to 16.5 s here. The cache serves "fetches in a fresh workspace", which an empty `CARGO_HOME/git/db` repository is; a restored `CARGO_HOME` with existing objects would go to GitHub.
- The custom snapshot action works on v3.8.0 exactly as long as sticky-disk isolation is off, as the v3.7.0 release notes said; with it on, the runner's role has no EC2 snapshot permissions.

## Limitations

- One run per check, on 2-vCPU runners; git-cache timings include crates.io index resolution, which is the same in every row.
- The git dependencies were public repositories; with cache isolation, other private repositories go straight to GitHub.
- The snapshot check used a 5 GiB volume and a single marker file, not a Cargo workload.

## Implications

- [D9](../decisions/README.md) keeps concurrent publishers as the open condition for `remote_cache: mbx`.
- The [RunsOn deployment map](../deployments/runs-on/README.md#git-checkout-mode) records `CARGO_NET_GIT_FETCH_WITH_CLI=true` as the condition for git-cache to help Cargo.
- [D4](../decisions/README.md) is confirmed on v3.8.0: the custom snapshot action needs a stack with sticky-disk isolation off.
