# Runner Behavior

Notes on how GitHub Actions runners behave underneath a workflow: disks, mounts, cleanup, and preinstalled software. Cache capabilities of specific runner providers (RunsOn, Blacksmith, Depot, and others) belong in the cargo-cache topic's [provider pages](../cargo-cache/docs/providers/README.md).

## Slow file deletion on Azure-backed runners

Status: reported externally, not yet measured here. Source: Daniel Lockyer on X, 2026-12-11.

GitHub-hosted runners run on Azure. On those machines, deleting many files is reported to be about ten times slower than on AWS-hosted runners, and remounting the root filesystem with `nodiscard` removes the difference:

| Machine     | With discard | Without discard | Speedup |
| ----------- | ------------ | --------------- | ------- |
| AWS x64     | 0.9 s        | 0.9 s           | 1.0×    |
| Azure x64   | 13.2 s       | 1.3 s           | 10.4×   |
| Azure arm64 | 9.5 s        | 1.1 s           | 9.1×    |

The `discard` mount option sends a TRIM to the disk for every freed block as files are deleted; `nodiscard` skips it. That the hosted image mounts `/` with `discard` is an inference from the speedup; check it with `findmnt -no OPTIONS /` on a runner.

```yaml
- name: Skip online TRIM for file deletes
  if: runner.environment == 'github-hosted'
  run: sudo mount -o remount,nodiscard /
```

Add the step before the first step that deletes many files. Candidates are "free disk space" steps that remove preinstalled SDKs, `cargo clean` or removing `target/`, and cache restores that replace existing trees.

It is safe on ephemeral runners: the VM is discarded after the job, so blocks left untrimmed cost nothing. On a persistent self-hosted runner, run `fstrim` on a schedule instead of leaving the disk untrimmed. It only affects the filesystem it remounts; if the deleted files live on another mount, remount that one.

The table shows no gain on AWS, so RunsOn runners do not need the step.

Before relying on the numbers, measure one deletion-heavy job on `ubuntu-latest` with and without the step and record the result here.
