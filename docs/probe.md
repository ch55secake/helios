# Worktree attribution probe

Run `swift build -c release` and `.build/release/HeliosProbe 5` for five
samples after a baseline. Output includes local paths, process names and PIDs.
The probe reads no arguments or environment from monitored processes.
It uses SDK `libproc` interfaces marked private by Apple. This experiment
is unsandboxed and runs without elevated privileges.

Run `python3 scripts/probe-worktrees.py` with Git, Cargo and rustc on PATH
to build two temporary worktrees offline alongside an unrelated Python task.
The script checks that both worktrees appear under one project, each compiler
appears under the correct Cargo invocation and the separate Python runtime
remains unattributed.

On macOS 27.2.1 both compiler processes resolved to their own checkout.
Unrestricted ancestry initially assigned Python to the launching shell's
project. Restricting inheritance to build tools kept Python unattributed.
One run sampled 556–566 processes in 5–15 ms per pass, excluding output.
Unreadable counts include processes outside our user when identity lookup
fails. They are not a count of missed build processes.

## Projects and worktrees

The probe groups active checkouts by their canonical shared Git directory.
Project totals sum each worktree's CPU (including the estimated portion once),
missing baselines and footprint. A project with just its main checkout active
uses one row. A linked checkout is shown under its project even when the main
checkout is idle.

For linked checkouts Helios follows the `.git` file and `commondir`, checking
that the administrative `gitdir` points back to the checkout. Relative paths
are resolved from the file containing them. Stale links stay isolated. Clones
and submodules have independent Git directories, regardless of folder names.
Discovery is cached per snapshot and does not run Git or enumerate inactive
worktrees.

## Workload grouping

Each worktree groups processes by invocation. Add `--processes`
to include each PID, executable name, CPU, footprint and attribution evidence:

```sh
.build/release/HeliosProbe 3 --visible --processes
```

The PID in square brackets identifies the driver. Two Cargo commands in one
worktree stay separate. A compiler or linker joins a driver only with a valid
parent chain and matching worktree. Each live process contributes to exactly
one row. `Other` collects unrecognised processes, and `Unattributed` means
there is no known worktree, even if the tool itself is recognisable.

Labels describe observed activity. `rustc` under Cargo indicates a build phase;
it cannot distinguish `cargo build` from compilation during `cargo test`.
A `.test` child of `go` indicates Go tests. Swift drivers group their compiler
frontends. Language servers stay separate. An interpreter named `Python` is
labelled as a runtime even if a script launched it; only an explicit `pytest`
or `py.test` process name identifies a Python test runner.

## Adaptive sampling

The next delay is 500 ms for active build tools, a memory pressure warning
or critical event, or serious/critical thermal state. Otherwise `--visible`
simulates the open menu (1 s). New worktree processes or worktree CPU at
or above 1% per process trigger a 2 s delay; idle sampling uses 5 s. The
probe still scans all processes each time. Build activity means a newly seen
tool, CPU usage of at least 1%, or a change in collected child CPU. One quiet
tick bridges gaps; sleeping launchers then fall back to the regular cadence.
A whole build can finish between idle scans. Memory pressure is event-driven
and initially unknown.

## CPU accounting

User + system Mach ticks divided by actual elapsed ticks give CPU (100% per
core). For a new process born after the last snapshot, use zero at the prior
boundary. A dash means no reliable baseline. Footprint sums live processes only.

macOS reports cumulative CPU of children collected by their parent, including
their own collected children. The probe reads parents before children and
tracks one total per outermost build: live CPU ticks plus collected ticks across
the tree. It subtracts CPU already accounted for, including this interval's live
deltas. The running balance never decreases when a child exits before its
parent collects it. Only the excess appears as `estimated exited children`
on the driver, and is included once in the worktree total.

The estimate can arrive a sample late. It requires a surviving build driver
and consistent worktree evidence. Mixed or incomplete trees lose recovery
for the remainder of the observed build. A child never seen live is inferred
from its driver; its identity and actual working directory are unknown.
If the driver exits too, its final counters are lost.
