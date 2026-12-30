"""User headless worker service. Never controls a browser or the other scheduler."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
from .live_cli import PROJECT, make_worker
from .store import open_private
from .types import AssistantError
from .account_profile import SECOND, SOURCE, SERVICE

LABEL = SERVICE


def definition(project=PROJECT):
    python = sys.executable
    return {
        "Label": LABEL,
        "ProgramArguments": [python, "-m", "conversation_assistant.live_cli", "run"],
        "WorkingDirectory": str(SOURCE if SECOND else project),
        "RunAtLoad": True,
        "ProcessType": "Background",
        "ExitTimeOut": 60,
        # Relaunch only after failure; an intentional Stop exits zero and stays stopped.
        "KeepAlive": {"SuccessfulExit": False},
        "ThrottleInterval": 30,
        "StandardOutPath": str(project / ".private/worker.stdout.log"),
        "StandardErrorPath": str(project / ".private/worker.stderr.log"),
        "EnvironmentVariables": {
            "PYTHONUNBUFFERED": "1",
            **({"CONVERSATION_ACCOUNT": "second"} if SECOND else {}),
        },
        "Umask": 0o077,
    }


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "command", choices=["write", "install", "load", "start", "status", "unload"]
    )
    args = parser.parse_args(argv)
    domain = "gui/" + str(os.getuid())
    path = Path.home() / "Library/LaunchAgents" / f"{LABEL}.plist"
    if args.command == "status":
        r = subprocess.run(
            ["/bin/launchctl", "print", domain + "/" + LABEL],
            capture_output=True,
            text=True,
            timeout=10,
        )
        print(
            json.dumps(
                {
                    "loaded": r.returncode == 0,
                    "label": LABEL,
                    "plist_exists": path.exists(),
                }
            )
        )
        return 0
    if args.command == "unload":
        command = ["/bin/launchctl", "bootout", domain + "/" + LABEL]
    else:
        data = definition()
        if args.command in {"install", "load", "start"}:
            worker, settings = make_worker()
            if (
                not settings["enabled"]
                or not settings["automatic_replies"]
                or worker.store.controls()["paused"]
                or not worker.transport.enrolled
                or not worker.ready()
            ):
                raise AssistantError("headless_pairing_and_verification_required")
        target = (
            PROJECT / ".private/worker.launchagent.plist"
            if args.command == "write"
            else path
        )
        if args.command in {"load", "start"}:
            fd = open_private(path)
            with os.fdopen(fd, "rb") as file:
                stored = plistlib.load(file)
            if stored != data:
                raise AssistantError("existing_service_definition_mismatch")
        else:
            if target.exists():
                raise AssistantError("existing_service_file_not_overwritten")
            for name in ("StandardOutPath", "StandardErrorPath"):
                fd = open_private(Path(data[name]), write=True, create=True)
                os.close(fd)
            fd = open_private(target, write=True, create=True)
            with os.fdopen(fd, "wb") as file:
                plistlib.dump(data, file)
        if args.command == "write":
            print(json.dumps({"status": "prepared_headless_disabled"}))
            return 0
        command = (
            ["/bin/launchctl", "kickstart", domain + "/" + LABEL]
            if args.command == "start"
            else ["/bin/launchctl", "bootstrap", domain, str(path)]
        )
    result = subprocess.run(command, capture_output=True, text=True, timeout=15)
    if result.returncode:
        raise AssistantError("launchctl_operation_failed")
    print(
        json.dumps(
            {
                "status": "unloaded" if args.command == "unload" else "loaded",
                "label": LABEL,
            }
        )
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssistantError as error:
        print(json.dumps({"status": "blocked", "reason": str(error)}))
        raise SystemExit(2)
