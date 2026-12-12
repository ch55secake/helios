# Worktree attribution probe

Run `swift build -c release` and `.build/release/HeliosProbe 5` for five
one-second samples. Output includes local paths, process names and PIDs.
The probe reads no arguments or environment from monitored processes.
It uses SDK `libproc` interfaces marked private by Apple. This experiment
is unsandboxed and runs without elevated privileges.

Run `python3 scripts/probe-worktrees.py` with Git, Cargo and rustc on PATH
to build two temporary worktrees offline alongside an unrelated Python task.
The script checks the three launched PIDs and displays observed rustc rows.

On macOS 27.2.1 both compiler processes resolved to their own checkout.
Unrestricted ancestry initially assigned Python to the launching shell's
project. Restricting inheritance to build tools kept Python unattributed.
One run sampled 556–566 processes in 5–15 ms per pass, excluding output.
Unreadable counts include processes outside our user when identity lookup
fails. They are not a count of missed build processes.

CPU is cumulative user + system time divided by elapsed Mach ticks between
matching PID/start identities (100% per core). A dash means no baseline.
Both compilers appeared only once in the short build, so their CPU was
absent from totals. Footprint is a sum of process physical footprints.
Compare longer builds with Activity Monitor and measure shorter sampling
intervals before using these numbers for recommendations.
