# Helios — new session handoff

Work in `~/Projects/helios` (`ch55secake/helios`, private). At handoff this repo contains documentation only. Helios was previously called Momentum.

## What I want

When my Mac slows down, I want to open the menu bar and see **which project is responsible, what it's doing, and what I can do about it**. I often have several Caelum coding sessions in separate Git worktrees, running Rust builds, language servers and tests on an M5 Pro with 24 GB RAM.

For example, instead of listing eight `rustc` processes, show something like:

```text
Memory pressure: Warning     Thermal: Fair     Battery: 42%

Caelum / sidebar-worktree                   684% CPU
  Cargo build · 8 compiler processes         612%
  rust-analyzer                               42%
  Desktop app                                 30%
Nova / main                                  124%
Shared or unattributed                        18%
```

These are sample values. Label CPU consistently with Activity Monitor (100% = one logical CPU). Show memory alongside CPU, with the metric clearly identified.

## First milestone: prove attribution on macOS

Start with a small, read-only Swift sampling prototype before investing in UI. Use public macOS APIs where possible. Inspect what an ordinary user process can see without elevated permissions. Verify any sandbox or distribution constraints rather than assuming access.

1. Launch overlapping builds in two worktrees of the same repo and an unrelated task. Record the expected associations.
2. Sample process identity, ancestry, CPU time, memory and available working-directory information. Handle process exits and PID reuse. Derive CPU from deltas over elapsed time.
3. Resolve Git worktree roots, including `.git` files. Use ancestry when a compiler runs outside the project directory. Explain each association. Keep ambiguous or shared workloads separate and avoid counting children twice.
4. Compare totals against Activity Monitor over matching intervals. Measure Helios's own idle CPU, memory and sampling overhead with the menu closed. Report missed processes and incorrect attribution.

Keep data local. Avoid retaining raw command lines or environment variables. A missing permission should degrade attribution gracefully. Do not stop processes, delete caches or redirect builds automatically.

## First usable app

Prefer SwiftUI `MenuBarExtra` with AppKit as needed. Show expandable projects and worktrees, CPU and memory, system memory pressure, thermal state and battery. Start with Cargo/rustc, rust-analyzer and Go builds. Keep sampling separate from presentation and test attribution with recorded, sanitised process snapshots.

The first useful recommendation could be: “Two Cargo builds are competing for memory. Wait for one to finish before starting another.” Only show advice supported by current observations.

## Later directions

- Suggest offloading the **next** compatible build to Aegis through Nova. Compare measured local and remote timings before claiming a speedup.
- Attribute work to individual Caelum sessions using explicit metadata where available.
- Identify stale build directories and idle development services, showing evidence and estimated recovery before offering cleanup.
- Add local history and power profiles once the live view is trustworthy.

## Related local projects

- `~/Projects/caelum` — coding workspace; inspect how sessions, worktrees and child processes are launched.
- `~/Projects/stardust` — inspect existing macOS telemetry and metric definitions.
- `~/Projects/nova` — remote builds; check current implementation before assuming any integration API exists.
- `~/Projects/atheon-config` and `~/Projects/aegis-config` — laptop and Mac Mini configuration. Aegis is the intended first remote builder. Exclude GT3RS, which is a flatmate's work laptop.

## Start the next session

Inspect the repo and relevant local projects. Recommend the smallest experiment that establishes whether reliable worktree attribution is possible. Explain any macOS API or packaging decisions that would be expensive to reverse. Discuss the approach with me before implementing the app.
