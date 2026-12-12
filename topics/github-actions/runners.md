# Runner Behavior

Notes on how GitHub Actions runners behave underneath a workflow: images, hardware, disks, mounts, and cleanup. Cache capabilities of specific runner providers (RunsOn, Blacksmith, Depot, and others) belong in the cargo-cache topic's [provider pages](../cargo-cache/docs/providers/README.md).

Reviewed: 2026-12-12.

## Hosted runner fleet

- **Jobs can land on AWS.** Since 2026-10-28, standard 2-core and 4-core Linux runners, and compatible 2-core and 4-core larger runners without special configuration, may run on AWS as well as Azure. This is automatic on Free, Pro, and Team; Enterprise Cloud opts in under Enterprise Settings > Policies > Actions > General > Hosted compute cloud providers. Windows runners and runners with private networking stay on Azure. Allowlists must follow the `actions` ranges from `GET https://api.github.com/meta`, not Azure ranges. ([Changelog](https://github.blog/changelog/2026-10-28-github-actions-adds-multi-cloud-compute-to-improve-reliability/))
- **`ubuntu-latest` is Ubuntu 26.04.** The label moved from 24.04 between 2026-10-19 and 2026-11-19; 26.04 removes or changes some preinstalled tools. Pin `ubuntu-24.04` while a workflow still depends on them. ([Changelog](https://github.blog/changelog/2026-09-17-ubuntu-26-generally-available-and-latest-migration/))
- **`ubuntu-slim`** is a 1 vCPU, 5 GB container (not a VM) with a 15-minute job limit, meant for labeling, linting, and API calls. ([Changelog](https://github.blog/changelog/2026-01-22-1-vcpu-linux-runner-now-generally-available-in-github-actions/))
- **arm64 standard runners** (`ubuntu-24.04-arm`, `ubuntu-26.04-arm`, `windows-11-arm`) work in private repositories since 2026-01-29 with two vCPUs, four in public repositories, and count towards plan minutes. ([Changelog](https://github.blog/changelog/2026-01-29-arm64-standard-runners-are-now-available-in-private-repositories/))
- **JavaScript actions run on Node 24.** Node 20 and the `ACTIONS_ALLOW_USE_UNSECURE_NODE_VERSION` opt-out are gone since 2026-09-23; an action still declaring `node20` must be upgraded. ([Changelog](https://github.blog/changelog/2026-09-23-node-20-is-no-longer-available-in-github-actions/))
- **ARM32 job execution** on hosted Linux and Windows runners ended on 2026-12-08. ([Changelog](https://github.blog/changelog/2026-11-12-actions-for-arm32-linux-windows-retirement/))
- **macOS 14** images (`macos-14`, `-large`, `-xlarge`) were retired on 2026-11-02. ([Changelog](https://github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement/))
- **Docker** on Ubuntu and Windows images is Engine 29.1 with Compose 2.40 or later since 2026-02-09 (not on `ubuntu-slim`). ([Changelog](https://github.blog/changelog/2026-01-30-docker-and-docker-compose-version-upgrades-on-hosted-runners/))
- **Custom images** for larger runners are generally available since 2026-03-26, can build on other custom images since 2026-06-18 ([Changelog](https://github.blog/changelog/2026-06-18-actions-build-custom-images-from-custom-images/)), and RHEL 9 and 10 base images are available for larger runners on Team and Enterprise Cloud since 2026-11-19. ([GA](https://github.blog/changelog/2026-03-26-custom-images-for-github-hosted-runners-are-now-generally-available/), [RHEL](https://github.blog/changelog/2026-11-19-red-hat-enterprise-linux-runner-images-now-generally-available/))

## Self-hosted runners

Registering a runner requires v2.329.0 or later, and a runner more than 30 days behind the latest release stops receiving jobs; on Enterprise Cloud full enforcement began on 2026-09-29. Runners with auto-update disabled, including ARC with `disableUpdate=true`, must be upgraded by hand. `GET /actions/runners/deprecations/{version}` returns the registration and runtime deprecation dates for a version. ([Enforcement](https://github.blog/changelog/2026-09-28-self-hosted-runner-version-enforcement-date-has-moved/), [API](https://github.blog/changelog/2026-09-03-github-actions-early-september-2026-updates/))

## Slow file deletion on Azure-backed runners

Status: reported externally, not yet measured here. Source: Daniel Lockyer on X, 2026-12-11.

Deleting many files is reported to be about ten times slower on Azure-hosted runners than on AWS-hosted ones, and remounting the root filesystem with `nodiscard` removes the difference:

| Machine     | With discard | Without discard | Speedup |
| ----------- | ------------ | --------------- | ------- |
| AWS x64     | 0.9 s        | 0.9 s           | 1.0×    |
| Azure x64   | 13.2 s       | 1.3 s           | 10.4×   |
| Azure arm64 | 9.5 s        | 1.1 s           | 9.1×    |

The `discard` mount option sends a TRIM to the disk for every freed block as files are deleted; `nodiscard` skips it. That the hosted image mounts `/` with `discard` is an inference from the speedup; check it with `findmnt -no OPTIONS /` on a runner.

Because a standard Linux job may now run on either cloud (see [Hosted runner fleet](#hosted-runner-fleet)), the same workflow can see either timing. The step is harmless on AWS, so add it unconditionally on hosted Linux VMs:

```yaml
- name: Skip online TRIM for file deletes
  if: runner.environment == 'github-hosted' && runner.os == 'Linux'
  run: sudo mount -o remount,nodiscard /
```

Add it before the first step that deletes many files. Candidates are "free disk space" steps that remove preinstalled SDKs, `cargo clean` or removing `target/`, and cache restores that replace existing trees. Skip it on `ubuntu-slim`, which is a container rather than a VM.

It is safe on ephemeral runners: the VM is discarded after the job, so blocks left untrimmed cost nothing. On a persistent self-hosted runner, run `fstrim` on a schedule instead of leaving the disk untrimmed. It only affects the filesystem it remounts; if the deleted files live on another mount, remount that one. RunsOn runners run on AWS and do not need it.

Before relying on the numbers, measure one deletion-heavy job on `ubuntu-latest` with and without the step and record the result here, including which cloud the job ran on.
