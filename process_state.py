"""Identify a recorded process without confusing a reused PID for a job."""

import subprocess


def process_started(pid):
    if isinstance(pid, bool) or not isinstance(pid, int) or pid <= 1:
        return None
    try:
        result = subprocess.run(
            ["/bin/ps", "-p", str(pid), "-o", "lstart=", "-o", "stat="],
            capture_output=True,
            text=True,
            timeout=3,
        )
        parts = result.stdout.strip().rsplit(None, 1)
        if result.returncode or len(parts) != 2 or parts[1].startswith("Z"):
            return None
        return parts[0]
    except (OSError, subprocess.TimeoutExpired):
        return None


def matches_process(state):
    started = state.get("started")
    return bool(started and process_started(state.get("pid")) == started)
