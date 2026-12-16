# Helios

Helios is a native macOS menu bar app that shows **which development projects
are using your CPU and memory**. It groups running processes by Git repository,
worktree and workload, so you can trace a spike back to a particular build,
test run or language server.

Run your usual commands in your terminal or editor. Helios discovers active
checkouts automatically, without a project list, editor plugin or build wrapper.
You can also review how much disk space Rust builds and shared Go caches use.

## Install

Requires **Apple silicon and macOS 27 or later**.

```sh
brew install --cask ch55secake/tap/helios
open -a Helios
```

You can also download the DMG from [GitHub Releases](https://github.com/ch55secake/helios/releases/latest)
and drag **Helios** into **Applications**. Builds are ad-hoc signed, not
notarised. If macOS blocks the first launch, review the download and use
**System Settings → Privacy & Security → Open Anyway** if you trust it.

## Find the busy worktree

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/helios-menu.png">
  <img align="right" src="docs/helios-menu-light.png" width="340" alt="Example Helios menu showing two atlas worktrees. The Cargo build in search uses 560% CPU, compared with 68% in sync.">
</picture>

Suppose you've used `git worktree` to check out two branches of `atlas` in
separate folders. Both are building, and Activity Monitor shows several
`rustc` processes. Which checkout is doing most of the work?

1. **Open the menu.** Click the ring icon in the menu bar. Helios has no Dock
   icon. Projects are ranked by CPU when you open the menu, then stay in place
   as the numbers update.
2. **Expand `atlas`.** In this example, the `search` worktree uses 572% CPU
   while `sync` uses 68%. Right-click a project or worktree and choose
   **Reveal in Finder** to locate its folder.
3. **Expand `search`.** The Cargo build accounts for 560% CPU across seven
   processes. The other 12% belongs to `rust-analyzer`, the editor's language
   server.
4. **Expand the build.** Each process has a name, process ID (PID), CPU usage
   and memory footprint. Hover over a process to see how Helios matched it to
   the checkout.

If only the main checkout is active, expanding the project takes you straight
to its workloads.

<br clear="right">

## Review build storage

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/helios-storage.png">
  <img align="right" src="docs/helios-storage-light.png" width="340" alt="Storage in the Helios menu: atlas has 31.25 GB of Rust targets, including 8.36 GB in old-parser for review. Shared Go caches use 4.56 GB.">
</picture>

Choose **Storage** beside **Agents** to scan active projects, linked Git
worktrees and shared Go caches right in the menu. Results appear as each
folder finishes. Drop Rust project folders onto the view or use the folder
button to enter a path for this review.

Use **Refresh** (⌘R) to measure again or the magnifying glass to reveal a
folder in Finder. Helios checks at startup and every six hours, shows Rust
first and keeps the last results in memory while refreshing. Closing the
menu lets the scan finish; use Stop to cancel. The Storage icon warns at 100 GB
total, 50 GB per project or under 20% free space on the home volume.

**Active** means Helios currently sees a process in the worktree, even if
it's idle. **For review** shows Git targets where Helios has seen no process
since the scan started and the newest file was modified at least 30 days ago.
A file can be read without changing its timestamp, so an old date alone
doesn't prove a folder is unused. Helios excludes incomplete measurements
and unknown activity from this filter.

**Cleanup** lets you select Git checkouts and preview old Rust compiler
sessions in `target/debug/incremental`. Confirming permanently deletes only
recognized session files. Helios checks Git ignore and tracked status, open
files, Caelum sessions, Cargo locks, age and file identity before removal.
Other targets, binaries, source and Go caches are outside cleanup scope.

After preview, **Automate** can authorize the selected checkouts for recurring
cleanup. This is off by default. Helios rechecks eligibility at startup and
every six hours while running. Currently busy or recent caches can become
eligible later. Replacing a checkout or creating another worktree requires
fresh selection. The minimum age applies to the whole incremental directory.
Open the gear in **Cleanup** to disable the rule, adjust warning thresholds,
enable macOS notifications or see the last ten cleanup summaries. Preferences,
authorized paths and summaries stay local. Budgets trigger warnings, not deletion.

- **Rust:** Helios looks for `target/` beside a root `Cargo.toml`. A **recorded
  rebuild** is the most recent Cargo `--timings` report in which every unit
  was rebuilt. It's a past measurement, not a prediction.
- **Go:** `~/Library/Caches/go-build` and `~/go/pkg/mod` are shared across
  projects. The build cache date ignores housekeeping files like `trim.txt`.
- **Size:** Helios counts allocated file blocks, skips symbolic links and
  counts hard links once per scan. APFS clones can share blocks, so the total
  isn't an estimate of space you could recover. Custom cache locations aren't
  detected.

<br clear="right">

## Reading the menu

The top of the menu shows system CPU, estimated memory use, memory pressure,
thermal state and battery level when available. On battery, the time below
the percentage (for example, **≈7h 15m**) is macOS’s estimate based on recent
power use. Helios checks it every 30 seconds and hides it while plugged in
or when macOS is still calculating. The menu bar icon fills as
memory or thermal pressure rises. An exclamation mark means either is critical.

| Reading | What it means |
| --- | --- |
| System CPU | The share of your Mac's total CPU capacity in use, from 0 to 100%. |
| CPU in the project list | 100% is one logical core. A build at 560% used the equivalent of 5.6 cores over the sample interval. |
| Footprint | The sum of the physical memory footprints macOS reports for the live processes in that row. |
| `≈` | The CPU total includes an estimate for workers that exited between samples, or some processes lack a baseline. |
| `—` | Helios hasn't measured enough to report a reliable value. |

Helios samples every half second during active builds or high system pressure.
Otherwise it checks every second with the menu open, every two seconds during
development and every five seconds when idle. Very short jobs can finish
between samples.

## Plan the next build

Choose **Next Build** beside **Projects**, then pick a worktree. Helios
suggests building locally, waiting, or considering Aegis through
[Nova](https://github.com/ch55secake/nova). It explains the suggestion using
thermal state, memory pressure, battery power and storage. It never starts or moves a
build.

For the optional remote check, register `aegis` with `nova builders add aegis`
and forward its [Stardust](https://github.com/ch55secake/stardust) metrics
port to this Mac:

```sh
ssh -N -L 127.0.0.1:28787:127.0.0.1:28787 aegis
```

Helios only checks the local forward when you select a worktree or refresh.
It reads Nova's local job limit and history without querying command arguments.
It shows the last successful run's total, queue and execution times if the
latest completed run for this exact worktree succeeded. Different commands
can have different costs, so these measurements don't predict a speedup.

Helios considers Aegis when this Mac has elevated thermal or memory pressure,
is on battery at 20% or below, or a scan from the last six hours shows a
storage warning. Project limits apply only to that project's worktrees;
total and free-space limits apply across projects. It requires a successful run within seven
days, room under this Mac's Nova job limit, no reservation for that worktree
and a matching Aegis sample below 75% CPU and 85% memory use. Capacity expires
after 30 seconds. Use **Refresh** to check again.

## Review Caelum sessions

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/helios-agents.png">
  <img align="right" src="docs/helios-agents-light.png" width="340" alt="Four Caelum sessions in the Helios menu. A shell uses 188% CPU, one session needs input, one is active and one is idle for review.">
</picture>

Choose **Agents** to see local [Caelum](https://github.com/caelurium/caelum)
sessions by worktree right in the menu. Worktrees with verified shell groups
come first. Select **Active** to see running, queued and waiting sessions.
Choose **Projects** to return to the dashboard.

Expand a shell group to see its processes, CPU and memory. In this example,
`rustc` accounts for nearly all the CPU in group 2412. The second session in
`search` is waiting for input.

**For review** shows sessions that OpenCode reports as idle with no activity
for at least 24 hours. Helios checks for running shells, background jobs,
queued work, active child sessions and requests for input or approval. A
quiet CPU alone never qualifies a session. Check the last activity time and
use **Refresh** (⌘R) for a new snapshot. Other sessions in that worktree may
still be active.

Helios reads `~/.caelum/workspace-v1.json` on demand and checks the registered
local OpenCode v2 service. It matches the session and directory, then verifies
the shell's start time, ancestry and process group. Shared servers and
ambiguous groups are excluded. These readings are another view of the work,
so they don't add to the project totals. Sessions without live evidence show
**Activity unknown** unless Caelum has pending work.

The stop button appears only beside a verified OpenCode background shell
job. After you confirm **Cancel Job** in the menu, Helios checks ownership
again and asks OpenCode to cancel that specific job.

<br clear="right">

## How Helios groups work

Helios starts in each process's working directory and looks up the folder tree
for a Git checkout. When a compiler runs outside the checkout, Helios can
follow its parent build tool back to the project. Linked worktrees share a
project total. Separate clones and submodules stay independent.

Even in the same worktree, two Cargo commands get their own rows. Helios
groups each command with its compiler and linker processes and lists language
servers separately.

| Ecosystem | Examples |
| --- | --- |
| Rust | Cargo, `rustc`, Clippy, Nextest, `rust-analyzer` |
| Go | Go builds, tests, `go vet`, `gopls` |
| Swift | SwiftPM, `swiftc`, Xcode builds, XCTest, `sourcekit-lsp` |
| Python | Python interpreters, pytest, Ruff, Pyright, `uv`, `pip` |

**Other** groups processes Helios doesn't recognise as a specific workload.
**Unattributed** means Helios couldn't link a process to a Git checkout, even
if it recognised the tool.

## Privacy and permissions

Helios monitors processes running under your user account without elevated
privileges. It keeps samples in memory on your Mac and doesn't read command
arguments or environment variables. That also limits what it can infer: a
`python` process is a Python runtime, even if the script is running tests.

Monitoring is read-only. Helios doesn't retain prompts, shell commands or
output, send process signals, change build commands or upload telemetry.

## Build from source

From a checkout of this repository with Xcode 27 or its Command Line Tools:

```sh
bash scripts/build.sh 0.0.0
open build/Helios.app
```

To inspect three samples in the terminal, including process IDs, local paths
and the evidence for each match:

```sh
swift run -c release HeliosProbe 3 --processes
```

The [probe notes](docs/probe.md) cover worktree discovery, CPU estimates for
short-lived processes and a reproducible two-worktree example.

## Releases

Successful builds of `main` publish a DMG and SHA-256 checksum to GitHub
Releases. The patch version increments automatically. To choose a higher
version, run the [release workflow](https://github.com/ch55secake/helios/actions/workflows/release.yml) on `main`
with a version such as `0.2.0`.

Each published release triggers the tap's `update-helios.yml` workflow.
Set Helios's `HOMEBREW_TAP_TOKEN` Actions secret to a fine-grained token
with Actions write access to `ch55secake/homebrew-tap` only. If dispatch
fails, rerun only the failed `homebrew` job to avoid publishing another release.
