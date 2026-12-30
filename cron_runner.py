"""Run a dashboard-managed cron command and append its output to its log."""

import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

from process_state import matches_process, process_started


def main():
    if len(sys.argv) not in (2, 3):
        return 2
    job_id = sys.argv[1]
    data_file = (
        Path(sys.argv[2])
        if len(sys.argv) == 3
        else Path.home() / ".local/share/mac-job-dashboard"
    ) / "cron-jobs.json"
    state_path = data_file.parent / "run-state" / (job_id + ".json")
    lock = None
    child = None
    stopped = False

    def stop(signum, frame):
        nonlocal stopped
        stopped = True

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        import fcntl

        state_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        lock = state_path.with_suffix(".lock").open("a")
        os.fchmod(lock.fileno(), 0o600)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        job = json.loads(data_file.read_text())[job_id]
        archive_path = data_file.parent / "archived-jobs.json"
        if archive_path.exists() and ("cron:" + job_id) in json.loads(
            archive_path.read_text()
        ):
            return 0
        log_path = Path(job["log"]).expanduser()
        log_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        state_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        log_path.parent.chmod(0o700)
        state_path.parent.chmod(0o700)
        log_path.touch(mode=0o600, exist_ok=True)
        log_path.chmod(0o600)
        state_path.write_text(
            json.dumps({"pid": os.getpid(), "started": process_started(os.getpid())})
        )
        state_path.chmod(0o600)
        with log_path.open("ab") as log:
            child = subprocess.Popen(
                ["/bin/zsh", "-lc", job["command"]],
                cwd=job["cwd"],
                stdin=subprocess.DEVNULL,
                stdout=log,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
            deadline = time.monotonic() + 86400
            while child.poll() is None and not stopped and time.monotonic() < deadline:
                time.sleep(0.1)
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(timeout=45)
                except subprocess.TimeoutExpired:
                    os.killpg(child.pid, signal.SIGKILL)
                    child.wait()
                # The command has finished cleanup. Remove any remaining
                # descendants that ignored termination in its private group.
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            return child.returncode
    except (OSError, KeyError, ValueError):
        return 1
    finally:
        # A duplicate invocation must not erase the active runner's state.
        try:
            state = json.loads(state_path.read_text())
            if state.get("pid") == os.getpid() and matches_process(state):
                state_path.unlink(missing_ok=True)
        except (OSError, ValueError):
            pass
        if lock:
            lock.close()


if __name__ == "__main__":
    raise SystemExit(main())
