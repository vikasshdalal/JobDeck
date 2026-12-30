"""Private one-request transport. Data travels over anonymous pipes only."""

import json
import os
import re
import sys

import cron_runner
from job_manager import JobError, JobManager


def dispatch(manager, request):
    operation = request["operation"]
    key = request.get("id")
    if operation == "diagnostics":
        if __package__:
            from .diagnostics import diagnostics
        else:
            from diagnostics import diagnostics
        return {"rows": diagnostics(request)}
    if operation == "sentinel":
        if __package__:
            from .sentinel import assess
        else:
            from sentinel import assess
        return {"sentinel": assess(full=request.get("quick") is not True)}
    if operation == "inventory":
        jobs = manager.list_jobs()
        return {"jobs": jobs, "warning": manager.cron_warning}
    if operation == "logs":
        stream = request.get("stream")
        if stream not in ("stdout", "stderr"):
            raise JobError("Unknown log stream.")
        return {"text": manager.read_log(key, stream)}
    if operation == "create":
        return manager.create_job(request["job"])
    if operation == "update":
        return {"message": manager.update_job(key, request["job"])}
    if operation in ("recover", "pocket_run"):
        import hashlib
        from pathlib import Path
        job = manager.get_job(key)
        if not (job and job.get("managed") and job.get("controllable")
                and job.get("kind") == "launchd" and job.get("scope") == "user"
                and job.get("status") == "loaded" and not job.get("running")
                and not job.get("archived") and not job.get("manualRun")
                and (operation == "pocket_run" or (re.fullmatch(r"-?[0-9]+", str(job.get("lastExit")))
                     and int(job["lastExit"]) != 0))):
            raise JobError("Agent is no longer eligible for this request.")
        path = Path(job["path"])
        if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != request.get("digest"):
            raise JobError("Agent definition changed. Review before retrying.")
        # Do not bootstrap, enable, force restart or change a schedule.
        manager._launchctl("kickstart", manager._service(job["label"]), timeout=45)
        return {"message": "Requested one start of the approved agent."}
    if operation == "action":
        return {
            "message": manager.action(key, request["action"], request.get("runOptions"))
        }
    raise JobError("Unknown request.")


def main():
    if sys.argv[1:2] == ["--cron"]:
        del sys.argv[1]
        if len(sys.argv) != 2 or not re.fullmatch(r"[a-f0-9]{16,32}", sys.argv[1]):
            return 2
        return cron_runner.main()
    try:
        # Finder launches with a minimal PATH. Match common command locations.
        os.environ["PATH"] = (
            "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        )
        manager = JobManager(cron_launcher=[sys.executable, "--cron"], desktop=True)
        # Swift sends UTF-8 bytes. Finder's locale may give stdin an ASCII
        # decoder with surrogateescape, which corrupts non-ASCII job names.
        reply = dispatch(manager, json.loads(sys.stdin.buffer.read().decode("utf-8")))
    except Exception as exc:
        reply = {"error": str(exc) or "Could not complete this request."}
    print(json.dumps(reply))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
