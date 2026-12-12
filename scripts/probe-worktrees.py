"""Exercise the release probe with two disposable offline Cargo builds."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp).resolve()
    main = base / "main"
    linked = base / "linked"
    subprocess.run(["cargo", "new", "--lib", "--vcs", "git", main], check=True)
    source = main / "src/lib.rs"
    source.write_text("".join(
        f"pub fn f{i}(x:u64)->u64 {{x.wrapping_mul({i})}}\n" for i in range(20000)
    ))
    subprocess.run(["git", "add", "."], cwd=main, check=True)
    subprocess.run(["git", "-c", "user.name=Probe", "-c", "user.email=probe@example.invalid",
                    "commit", "--quiet", "--no-gpg-sign", "-m", "test: seed fixture"], cwd=main, check=True)
    subprocess.run(["git", "worktree", "add", "--detach", linked], cwd=main, check=True)
    probe = Path(".build/release/HeliosProbe").resolve()
    os.chdir(base)
    builds = [subprocess.Popen(["cargo", "build", "--offline"], cwd=root) for root in (main, linked)]
    other = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(4)"], cwd=base)
    print(f"Expected: main={builds[0].pid}, linked={builds[1].pid}, unrelated={other.pid}", flush=True)
    try:
        output = subprocess.check_output([probe, "3", "--processes"], text=True)
    finally:
        results = [child.wait() for child in [*builds, other]]
    if any(results):
        raise SystemExit("Fixture process failed")
    expected = {builds[0].pid: str(main), builds[1].pid: str(linked), other.pid: "Unattributed"}
    seen = set()
    grouped = set()
    for line in output.splitlines():
        if line.startswith("Sampled"):
            print(line)
        elif not line.startswith("  "):
            root = line.split("  ", 1)[0]
        elif not line.startswith("    "):
            workload = line.strip()
            if root in (str(main), str(linked)):
                print(Path(root).name, workload)
        else:
            pid, name, *_ = line.split()
            pid = int(pid)
            if pid in expected:
                if root != expected[pid]:
                    raise SystemExit(f"PID {pid}: expected {expected[pid]}, got {root}")
                if pid == other.pid and not workload.startswith(f"Python [{pid}]"):
                    raise SystemExit(f"Unrelated interpreter grouped as {workload}")
                seen.add(pid)
            compiler = name in ("rustc", ".rustc-wrapped") and root in (str(main), str(linked))
            if compiler:
                driver = builds[0] if root == str(main) else builds[1]
                if not workload.startswith(f"Cargo build [{driver.pid}]"):
                    raise SystemExit(f"Compiler {pid} grouped as {workload}")
                grouped.add(driver.pid)
            if pid in expected or compiler:
                print(Path(root).name, line)
    if seen != set(expected):
        raise SystemExit(f"Missed fixture PIDs: {set(expected) - seen}")
    if grouped != {build.pid for build in builds}:
        raise SystemExit("Expected at least one compiler under each Cargo build")
