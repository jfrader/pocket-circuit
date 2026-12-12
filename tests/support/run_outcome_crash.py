"""Real process-death tests. No shared user save and no graceful writer exit."""
import os
from pathlib import Path
import selectors
import shutil
import signal
import subprocess
import sys
import tempfile


project, godot = sys.argv[1:3]
points = ("initial_failure", "before_receipt", "receipt_temp_validated", "receipt_backup", "receipt_promotion", "receipt_promoted",
          "receipt", "mutation", "temp_validated", "backup", "promotion", "promotion_gap", "promoted", "acknowledgement")
scenarios = sys.argv[3:4] or ("race", "rival", "act_rival", "terminal")
points = sys.argv[4:5] or points


def require(condition, detail):
    if not condition:
        raise AssertionError(detail)


def run(mode, root, scenario, point):
    env = os.environ.copy()
    for key, suffix in (("HOME", "home"), ("XDG_CONFIG_HOME", "config"),
                        ("XDG_DATA_HOME", "data"), ("XDG_CACHE_HOME", "cache")):
        folder = root / suffix
        folder.mkdir(exist_ok=True)
        env[key] = str(folder)
    cmd = [godot, "--headless", "--path", project, "--script",
           "res://tests/support/run_outcome_crash_worker.gd", "--",
           mode, str(root), scenario, point]
    if mode not in ("writer", "replay_writer", "blocked_writer"):
        result = subprocess.run(cmd, env=env, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=180)
        require(result.returncode == 0 and f"CRASH_WORKER PASS {mode}" in result.stdout, result.stdout)
        require("ERROR:" not in result.stdout and "leaked at exit" not in result.stdout, result.stdout)
        return
    process = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = b""
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ)
            while f"CRASH_BARRIER {point}\n".encode() not in output:
                require(selector.select(timeout=180), output.decode())
                chunk = os.read(process.stdout.fileno(), 65536)
                require(chunk, output.decode())
                output += chunk
            require(b"ERROR:" not in output, output.decode())
            if mode == "blocked_writer":
                marker = f"BLOCKED_PRESENTATION PASS {scenario}"
                require(marker.encode() in output, output.decode())
                print(marker, flush=True)
            process.send_signal(signal.SIGKILL)
            require(process.wait(timeout=30) == -signal.SIGKILL, "writer was not SIGKILLed")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        process.stdout.close()


with tempfile.TemporaryDirectory(prefix="pc-outcome-crash-", dir=os.environ.get("TMPDIR")) as scratch:
    for scenario in scenarios:
        fixture = Path(scratch) / f"{scenario}-fixture"
        fixture.mkdir()
        run("setup", fixture, scenario, "")
        for point in points:
            root = Path(scratch) / f"{scenario}-{point}"
            root.mkdir()
            for source in fixture.glob("*.json"):
                shutil.copyfile(source, root / source.name)
            run("blocked_writer" if point == "initial_failure" else "writer", root, scenario, point)
            if point in ("receipt", "mutation"):
                run("blocked_reader", root, scenario, point)
                run("replay_writer", root, scenario, "replay_promotion")
            run("reader", root, scenario, point)
            run("reader", root, scenario, point)
            print(f"KILL_MATRIX PASS {scenario} {point} restarts=2", flush=True)
        root = Path(scratch) / f"{scenario}-conflicting-report"
        root.mkdir()
        for source in fixture.glob("*.json"):
            shutil.copyfile(source, root / source.name)
        run("writer", root, scenario, "receipt")
        run("conflicting_reader", root, scenario, "receipt")
        run("reader", root, scenario, "receipt")
        print(f"KILL_MATRIX PASS {scenario} conflicting_report restarts=2", flush=True)
        root = Path(scratch) / f"{scenario}-championship-reset"
        root.mkdir()
        for source in fixture.glob("*.json"):
            shutil.copyfile(source, root / source.name)
        run("writer", root, scenario, "receipt")
        run("championship_reader", root, scenario, "receipt")
        run("reader", root, scenario, "receipt")
        run("reader", root, scenario, "receipt")
        print(f"KILL_MATRIX PASS {scenario} championship_reset restarts=2", flush=True)
        if scenario == "race":
            for primary in ("intact_primary", "missing_primary", "unlink_denied"):
                for kind in ("settings", "championship", "receipt"):
                    root = Path(scratch) / f"failed-{primary}-{kind}"
                    root.mkdir()
                    for source in fixture.glob("*.json"):
                        shutil.copyfile(source, root / source.name)
                    run("failed_writer", root, primary, kind)
                    run("failure_reader", root, primary, kind)
                    run("failure_reader", root, primary, kind)
                    print(f"SAVE_FAILURE_RESTART PASS {primary} {kind} restarts=2", flush=True)
