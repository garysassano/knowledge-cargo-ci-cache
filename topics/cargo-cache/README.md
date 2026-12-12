# Cargo CI Cache

A growing knowledge base for LLMs and maintainers researching Rust/Cargo CI caching. Implementation guidance targets open-source components used directly in GitHub Actions; provider articles, other CI platforms, and unstable features remain tracked as research sources. See [scope and evidence rules](docs/README.md#scope-and-applicability).

## Current Answer

For most RunsOn Rust projects, start with mise, Magic Cache, input-only `Swatinem/rust-cache`, and a clean local `target/`. Keep no Rust cache as the control and remove the input cache when measurement shows no material benefit. Keep Magic Cache isolation on for RunsOn; it is the default from v3.7.0, but older CloudFormation stacks keep their current setting until it is set. For changing pull-request workloads whose compile time remains material, canary both `sccache` and Mr. Boxington object mode. On RunsOn with 32-vCPU runners, `remote_cache: mbx` (runs-on/action v2.6.0, RunsOn v3.6.0) was fastest when warm and on pull requests, on v3.6.0-rc.2 and again on released v3.8.0, while `remote_cache: sccache` beat no cache only when warm on rc.2 and not at all on v3.8.0, where its keys differed between runners; see the [v3.8.0 benchmark](docs/evidence/runs-on-agent-remote-cache-v3-8.md) and the [agent benchmark](docs/evidence/runs-on-agent-remote-cache-sccache-vs-mbx.md), which matched the earlier [Magic Cache benchmark](docs/evidence/runs-on-magic-cache-sccache-vs-mbx.md) of the unreleased integrations they replaced. A controlled September 22 retest qualifies mbx 1.15.0 with action 1.4.0: its three-run exact-warm workload median was 80.83 seconds, effectively tied with mbx 1.12.0 at 80.38 seconds and faster than sccache at 93.93 seconds. It restored seven additional actions and eliminated six native-library bypasses. Mr. Boxington target mode was faster in earlier immediate exact-warm tests, but it restores a mutable target tree and has not been qualified against the production lineage that grew from 206 MB to 17.82 GB. Keep it for narrow, stable, monitored workloads until a changed-source soak test establishes bounded growth.

Whole-target archives and native filesystem persistence are situation-specific options. RunsOn now offers managed EBS sticky disks; the custom snapshot action remains archived evidence. The canonical record is [Decisions](docs/decisions/README.md), and the platform mapping is [RunsOn Deployment Map](docs/deployments/runs-on/README.md).

## Choose A Path

| If you are here to...                                       | Start with                                                                               |
| ----------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| Get the answer fast                                         | [Quickstart](docs/quickstart.md)                                                         |
| Choose a RunsOn implementation                              | [RunsOn Deployment Map](docs/deployments/runs-on/README.md)                              |
| Choose cache strategies                                     | [Approaches and decision flow](docs/approaches/README.md)                                |
| Find engines/tools, including cargo-chef                    | [Tools](docs/tools/README.md)                                                            |
| Map strategies to S3/GHA, EBS, NVMe, or tmpfs               | [Storage topologies](docs/concepts/storage-topologies.md)                                |
| Establish the clean-target baseline                         | [Clean Target](docs/approaches/clean-target.md)                                          |
| Compare sccache, Mr. Boxington, and untested Kache          | [Compiler-cache comparison](docs/tools/compiler-caches.md)                               |
| Find CI strategies and decision diagrams                    | [Strategy map](docs/approaches/README.md), [cache layers](docs/concepts/cache-layers.md) |
| Find providers and their documentation/blog posts           | [Providers](docs/providers/README.md)                                                    |
| Explore freshness beyond mtimes and other unstable features | [Cargo freshness alternatives](docs/research/cargo-freshness-alternatives.md)            |
| Explore proposed compiler-cache improvements                | [Research](docs/research/README.md)                                                      |
| Evaluate compiler-output caching                            | [`sccache`](docs/tools/sccache.md)                                                       |
| Measure cache phases and runner bottlenecks                 | [Measuring Cache Performance](docs/operations/measuring-cache-performance.md)            |
| Diagnose recompilation                                      | [Diagnosing Cargo Rebuilds In CI](docs/operations/diagnosing-rebuilds.md)                |
| Understand why this works                                   | [Cargo Freshness Model](docs/concepts/cargo-freshness-model.md)                          |
| Review the measurements                                     | [Evidence](docs/evidence/README.md)                                                      |
| Copy workflow examples                                      | [Examples](examples/README.md)                                                           |

The full routing and ownership map is [Documentation](docs/README.md), and agent-specific editing rules are in [`AGENTS.md`](AGENTS.md).
