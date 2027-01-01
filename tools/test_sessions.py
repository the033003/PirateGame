"""Launch isolated Godot processes for the loopback integration tests."""
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
GODOT = sys.argv[1] if len(sys.argv) > 1 else "godot"


def run_case(script, guests):
    with tempfile.TemporaryDirectory() as folder:
        processes = []

        def launch(role):
            log = Path(folder) / f"{len(processes)}.log"
            with log.open("wb") as output:
                child = subprocess.Popen(
                    [GODOT, "--headless", "--script", f"tools/{script}.gd", "--", role],
                    cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                )
            processes.append((child, log))

        try:
            launch("host")
            host, log = processes[0]
            deadline = time.monotonic() + 35
            while "LISTENING" not in log.read_text(errors="replace"):
                if time.monotonic() > deadline or host.poll() is not None:
                    raise RuntimeError(f"{script} host did not start")
                time.sleep(0.1)
            for _ in range(guests):
                launch("client")
            for child, output in processes:
                rc = child.wait(timeout=75)
                report = output.read_text(errors="replace")
                if rc or "ERROR:" in report or "FAIL" in report:
                    raise RuntimeError(f"{script} failed")
        finally:
            for child, output in processes:
                if child.poll() is None:
                    child.kill()
                    child.wait()
                print(output.read_text(errors="replace").strip())


if __name__ == "__main__":
    run_case("test_crew", 1)
    run_case("test_party", 3)
