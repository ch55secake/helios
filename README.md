# Helios

A native macOS menu bar app that shows which development projects are using your Mac’s resources.

Status: design stage. See the [project handoff](HANDOFF.md) for the first milestone.

## Releases

Helios is in development. Once the repository is public and the `Helios` scheme
in `Helios.xcodeproj` is available, successful builds of `main` publish Apple
silicon DMGs for macOS 27+. The first version is `0.1.0`, then the patch
increments automatically. To choose a higher version, run **CI** on `main`
with a version such as `0.2.0`. The app must use Xcode's marketing version.

After the first release, install with `brew install --cask ch55secake/tap/helios`.
The tap checks GitHub Releases hourly. Builds are ad-hoc signed, not notarised.
If macOS blocks first launch, review the download and use **System Settings →
Privacy & Security → Open Anyway** if you trust it.
