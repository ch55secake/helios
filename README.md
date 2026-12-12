# Helios

A native macOS menu bar app that shows which development projects are using your Mac’s resources.

Click the Solar Core icon to see system CPU, estimated memory use, pressure,
thermal state and battery. Expand a project to inspect worktrees, workloads and
processes. Right-click a project or worktree to reveal it in Finder.

System CPU spans 0–100%. In the project list, 100% means one logical core.
`≈` marks estimates or missing process baselines. Footprint sums live processes'
physical footprints. The [probe notes](docs/probe.md) explain attribution and
sampling limits.

## Run locally

On Apple silicon with macOS 27 and Xcode 27 or its Command Line Tools:

```sh
bash scripts/build.sh 0.0.0
open build/Helios.app
```

Helios lives in the menu bar without a Dock icon. For a terminal breakdown,
run `swift run -c release HeliosProbe 3 --processes`.

## Releases

Successful builds of `main` publish Apple silicon DMGs for macOS 27+.
The first version is `0.1.0`, then the patch
increments automatically. To choose a higher version, run **release** on `main`
with a version such as `0.2.0`.

After the first release, install with `brew install --cask ch55secake/tap/helios`.
Builds are ad-hoc signed, not notarised.
If macOS blocks first launch, review the download and use **System Settings →
Privacy & Security → Open Anyway** if you trust it.

Each published release triggers the tap's `update-helios.yml` workflow.
Set Helios's `HOMEBREW_TAP_TOKEN` Actions secret to a fine-grained token
with Actions write access to `ch55secake/homebrew-tap` only. If dispatch
fails, rerun only the failed `homebrew` job to avoid publishing another release.
