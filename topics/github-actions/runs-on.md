# RunsOn Runners

[RunsOn](https://runs-on.com/) starts each GitHub Actions job on a fresh EC2 instance in your own AWS account, from a stack you deploy with CloudFormation or Terraform. This page covers RunsOn as a runner: stack upgrades, job labels, and release changes that alter how jobs start or behave. Its cache features (Magic Cache, the agent's `remote_cache`, sticky disks, `extras=git-cache` with Cargo) belong to the cargo-cache topic's [RunsOn deployment map](../cargo-cache/docs/deployments/runs-on/README.md).

Reviewed: 2026-12-12, against [v3.8.0](https://github.com/runs-on/runs-on/releases/tag/v3.8.0) and [`runs-on/action` v2.7.1](https://github.com/runs-on/action/releases/tag/v2.7.1). A Flex test stack was upgraded from v3.6.0-rc.2 to v3.8.0 that day and ran the workflows below; everything else on this page is from release notes and RunsOn's documentation. The announcement inbox is [news/runs-on.md](../../news/runs-on.md).

## Upgrading a CloudFormation stack

Each release publishes its template at `https://runs-on.s3.eu-west-1.amazonaws.com/cloudformation/template-vX.Y.Z.yaml`; the release notes link it. Read the [upgrade guide](https://runs-on.com/guides/upgrade/) and the version's own guide ([v3.7](https://runs-on.com/docs/maintenance/v3-7-upgrade/), [v3.8](https://runs-on.com/docs/maintenance/v3-8-upgrade/)) first.

What the v3.6.0-rc.2 to v3.8.0 upgrade of the test stack showed:

- **Compare the parameters before updating.** `aws cloudformation get-template-summary --template-url <url>` lists the new template's parameters. Between v3.6.0-rc.2 and v3.8.0, `AmiLabelAllowed`, `AmiLabelOwners`, `AvailabilityZoneCount` and `RepoConfigDefaultBranchOnly` were added.
- **Check whether the stack runs a modified template.** A stack deployed from a patched template loses the patch when it is updated with the official one, and a parameter the official template lacks looks like an upstream removal. The test stack ran a template with an idle scale-to-zero option for the worker ([runs-on/runs-on#562](https://github.com/runs-on/runs-on/pull/562), not merged), so the upgrade dropped it and the worker ran around the clock until the patch was re-applied on v3.8.0. Compare `aws cloudformation get-template` with the release's template before updating, and re-apply local changes to the new one.
- **Pass every kept parameter with `UsePreviousValue`, and set the isolation flags explicitly.** An `update-stack` or change set that leaves a parameter out takes the template's default, and from v3.7.0 `EnableCacheIsolation` and `EnableStickyDiskIsolation` default to `true`. The console and `aws cloudformation deploy` keep current values instead.
- **Mind `AvailabilityZoneCount`** (v3.7.0). Its default, `auto`, means three zones (two in us-west-1). According to the v3.7.0 release notes, moving an older two-zone stack to three adds two subnets and replaces nothing, but with `NetworkFirewallPolicyArn` set it also adds a firewall endpoint at about $290 a month; `2` avoids both. The test stack was kept at `2`.
- **Preview with a change set.** On the test stack it modified 26 resources, of which only the launch templates, the worker's task definition and two custom resources could be replaced, and removed six: a queue policy, plus the scale-to-zero patch's scaling target, two scaling policies and two alarms. The VPC, subnets, bucket and tables were untouched.
- **It is quick.** The update ran 2 min 13 s to `UPDATE_COMPLETE_CLEANUP_IN_PROGRESS` and 2 min 46 s in all, with no jobs running. Jobs queued straight afterwards started normally.

## Job labels on Flex stacks

From v3.8.0 a Flex stack leaves a job queued, without an error in the workflow, when its `runs-on:` labels include a label RunsOn does not know (`self-hosted`, `linux`, `ubuntu-latest`), repeat a label, or give `runs-on=` a value other than the run ID with an optional suffix that does not start with a digit. The server logs `Rejecting job with disallowed or mismatched RunsOn labels`. Fleet stacks are not affected. ([v3.8.0 release](https://github.com/runs-on/runs-on/releases/tag/v3.8.0), [label rules](https://runs-on.com/docs/runners/labels/#label-rules))

These forms started on the upgraded v3.8.0 test stack:

- One slash-separated label: `runs-on: runs-on=${{ github.run_id }}/cpu=2/family=m7/image=ubuntu24-full-x64/extras=s3-cache`.
- The same with a suffix: `runs-on=${{ github.run_id }}-base-${{ matrix.fetcher }}/...`, where the suffix starts with a letter.
- Several jobs and matrix entries of one run sharing the same `runs-on=${{ github.run_id }}` value.

`ami=` is off by default from v3.8.0: jobs using it fail with `the ami= job label is disabled by stack configuration` until `AmiLabelAllowed=true`, and the AMI's owner must then be in `AmiLabelOwners`. `image=` and `.github/runs-on.yml` images work as before.

## Isolation defaults

v3.7.0 turned on two separate settings by default; both are worth keeping on.

- **Cache isolation** (`EnableCacheIsolation`) scopes each job's Magic Cache and git-cache access to its repository and branch, following GitHub's cache rules. Turning it on makes the first build per repository and branch start with a cold cache.
- **Sticky-disk isolation** (`EnableStickyDiskIsolation`) removes the EBS volume and snapshot permissions from the runner's instance role, so only the control plane handles sticky disks. `sticky=` disks keep working and keep their snapshots; `runs-on/snapshot@v1` and actions derived from it stop working, because they create volumes and snapshots from the runner. The cargo-cache topic records [what that means for snapshot-based Cargo caches](../cargo-cache/docs/deployments/runs-on/README.md#version-boundary).

## Runner changes by release

- **v3.8.0**: the Flex label rules and `ami=` default above; `RepoConfigDefaultBranchOnly` reads `.github/runs-on.yml` only from the default branch on private repositories too.
- **v3.7.1**: Linux runners return from `fsync` at once unless the job sets `extras=real-fsync`, so I/O-heavy timings from before and after this release are not comparable. With `spot=only` a job waits for Spot capacity instead of moving to an on-demand instance.
- **v3.7.0**: isolation defaults above; `zone=` labels to pin runners to zones; `ubuntu26-minimal-x64` and `ubuntu26-minimal-arm64` images; `AvailabilityZoneCount` for CloudFormation stacks.
- **v3.6.0**: RunsOn's own build of the Actions runner (the job log prints `RunsOn runner release: 'v2.338.2-runs-on.5'` or similar), `extras=apt-cache`, and `extras=git-cache`, which serves `actions/checkout` and other git CLI fetches of a fresh repository from the stack's S3 cache.
- **v3.5.0**: Linux jobs run in `/home/runner/work`, so caches keyed on the absolute workspace path miss once after upgrading.
- **v2** gets critical fixes only after 2026-09-15.
