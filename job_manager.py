"""Read and manage this user's native macOS launchd and cron jobs."""

from __future__ import annotations

import base64
import hashlib
import json
import math
import os
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
import threading
import uuid
from pathlib import Path
from xml.parsers.expat import ExpatError

from process_state import matches_process


class JobError(Exception):
    pass


class JobManager:
    def __init__(
        self,
        home: Path | None = None,
        runner=None,
        data_dir: Path | None = None,
        *,
        cron_launcher=None,
        desktop=False,
    ):
        self.home = Path(home or Path.home()).expanduser().resolve()
        self.uid = os.getuid()
        self.runner = runner or subprocess.run
        self.data_dir = Path(data_dir or self.home / ".local/share/mac-job-dashboard")
        self.agent_dir = self.home / "Library/LaunchAgents"
        self.log_dir = self.home / "Library/Logs/MacJobDashboard"
        self.static_dir = Path(__file__).resolve().parent / "static"
        self._action_lock = threading.RLock()
        self._cron_children = []
        self.desktop = desktop
        self.skipped_agents = 0
        self.cron_warning = None
        self.cron_launcher = cron_launcher or [
            sys.executable,
            str(Path(__file__).with_name("cron_runner.py")),
        ]

    @staticmethod
    def _private_dir(path):
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
        path.chmod(0o700)

    @staticmethod
    def _private_file(path, content):
        with path.open("w", encoding="utf-8") as file:
            os.fchmod(file.fileno(), 0o600)
            file.write(content)

    def _command(self, args, *, input_text=None, timeout=12, check=True):
        try:
            result = self.runner(
                args, input=input_text, text=True, capture_output=True, timeout=timeout
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise JobError(str(exc)) from exc
        if check and result.returncode != 0:
            detail = (result.stderr or result.stdout or "Command failed").strip()
            raise JobError(detail[:1000])
        return result

    def _launchctl(self, *args, check=True, timeout=12):
        return self._command(["/bin/launchctl", *args], check=check, timeout=timeout)

    def _domain(self):
        return f"gui/{self.uid}"

    def _service(self, label):
        return f"{self._domain()}/{label}"

    def _loaded_jobs(self):
        result = self._launchctl("list", check=self.desktop)
        loaded = {}
        if result.returncode:
            return loaded
        for line in result.stdout.splitlines()[1:]:
            parts = line.split("\t", 2)
            if len(parts) == 3:
                pid, exit_code, label = parts
                loaded[label] = {
                    "pid": int(pid) if pid.isdigit() else None,
                    "exit": exit_code,
                }
        return loaded

    def _disabled_jobs(self):
        result = self._launchctl("print-disabled", self._domain(), check=self.desktop)
        disabled = set()
        if result.returncode == 0:
            for label, value in re.findall(
                r'"([^"]+)"\s*=>\s*(disabled|enabled|true|false)', result.stdout
            ):
                if value in ("disabled", "true"):
                    disabled.add(label)
        return disabled

    @staticmethod
    def _schedule_description(plist):
        if isinstance(plist.get("StartInterval"), int):
            seconds = plist["StartInterval"]
            if seconds % 3600 == 0:
                return f"Every {seconds // 3600} hour(s)"
            if seconds % 60 == 0:
                return f"Every {seconds // 60} minute(s)"
            return f"Every {seconds} seconds"
        calendar = plist.get("StartCalendarInterval")
        if isinstance(calendar, dict):
            hour, minute = calendar.get("Hour", 0), calendar.get("Minute", 0)
            weekday = calendar.get("Weekday")
            return (
                f"Weekly, day {weekday}" if weekday is not None else "Daily"
            ) + f" at {hour:02d}:{minute:02d}"
        if isinstance(calendar, list):
            return f"{len(calendar)} calendar times"
        if plist.get("RunAtLoad"):
            return "At login"
        if plist.get("KeepAlive"):
            return "Keep alive"
        return "On demand / other trigger"

    @staticmethod
    def _service_table(text):
        """Use only the service section. Fall back on unknown or truncated output."""
        rows = {}
        inside = False
        for line in text.splitlines():
            if not inside:
                inside = line.strip() == "services = {"
                continue
            if line.strip() == "}":
                return rows
            fields = line.split(maxsplit=2)
            if not fields:
                continue
            if len(fields) != 3 or not re.fullmatch(r"[0-9]{1,10}", fields[0]):
                return {}
            pid, _, label = fields
            if label in rows:
                return {}
            rows[label] = int(pid) or None
        return {}

    def _system_services(self):
        try:
            result = self._launchctl("print", "system", check=False, timeout=4)
        except (JobError, UnicodeError):
            return {}
        return self._service_table(result.stdout) if not result.returncode else {}

    @staticmethod
    def _valid_agent(plist):
        if not isinstance(plist, dict) or not isinstance(plist.get("Label"), str):
            return False
        if not plist["Label"] or "\x00" in plist["Label"]:
            return False
        argv = plist.get("ProgramArguments", [])
        if not isinstance(argv, list) or not all(isinstance(v, str) for v in argv):
            return False
        if not isinstance(plist.get("EnvironmentVariables", {}), dict):
            return False
        if any(not isinstance(plist.get(k, ""), str) for k in
               ("Program", "StandardOutPath", "StandardErrorPath", "WorkingDirectory")):
            return False
        if "StartInterval" in plist:
            value = plist["StartInterval"]
            if type(value) is not int or not 0 < value < 2**63:
                return False
        schedule = plist.get("StartCalendarInterval")
        if isinstance(schedule, dict):
            for k, limit in (("Hour", 23), ("Minute", 59), ("Weekday", 7)):
                value = schedule.get(k, 0)
                if type(value) is not int or not 0 <= value <= limit:
                    return False
        return True

    def list_launchd(self):
        loaded = self._loaded_jobs()
        disabled = self._disabled_jobs()
        metadata = self._launchd_metadata()
        locations = (
            ("user", self.agent_dir),
            ("shared-agent", Path("/Library/LaunchAgents")),
            ("system-daemon", Path("/Library/LaunchDaemons")),
        )
        jobs = []
        services = None
        self.skipped_agents = 0
        for scope, directory in locations:
            if not directory.is_dir():
                continue
            for path in sorted(directory.glob("*.plist")):
                try:
                    if not path.is_file():
                        self.skipped_agents += 1
                        continue
                    with path.open("rb") as file:
                        plist = plistlib.load(file)
                    # These directories can also contain metadata plists.
                    if isinstance(plist, dict) and "Label" not in plist:
                        continue
                    if not self._valid_agent(plist):
                        self.skipped_agents += 1
                        continue
                    label = plist["Label"]
                except (OSError, ValueError, TypeError, OverflowError, RecursionError,
                        plistlib.InvalidFileException, ExpatError):
                    self.skipped_agents += 1
                    continue
                state = loaded.get(label, {}) if scope != "system-daemon" else {}
                is_disabled = label in disabled if scope != "system-daemon" else False
                if scope == "system-daemon":
                    if services is None:
                        services = self._system_services()
                    if label in services:
                        state = {"pid": services[label]}
                        status = "running" if state["pid"] else "loaded"
                    else:
                        detail = self._launchctl("print", f"system/{label}", check=False)
                        if detail.returncode == 0:
                            pid_match = re.search(
                                r"^\s*pid = (\d+)", detail.stdout, re.MULTILINE
                            )
                            state = {"pid": int(pid_match[1]) if pid_match else None}
                            status = (
                                "running"
                                if re.search(
                                    r"^\s*state = running$", detail.stdout, re.MULTILINE
                                )
                                else "loaded"
                            )
                        else:
                            status = "stopped"
                else:
                    status = (
                        "disabled"
                        if is_disabled
                        else (
                            "running"
                            if state.get("pid")
                            else "loaded"
                            if label in loaded
                            else "stopped"
                        )
                    )
                argv = plist.get("ProgramArguments") or [plist.get("Program", "")]
                managed = scope == "user" and label.startswith("local.macjobs.")
                command = (
                    str(argv[2])
                    if managed and len(argv) >= 3 and argv[:2] == ["/bin/zsh", "-lc"]
                    else shlex.join([str(arg) for arg in argv if arg])
                )
                jobs.append(
                    {
                        "id": f"launchd:{scope}:{label}",
                        "kind": "launchd",
                        "scope": scope,
                        "name": metadata.get(label, label),
                        "label": label,
                        "status": status,
                        "pid": state.get("pid"),
                        "running": status == "running",
                        "lastExit": state.get("exit"),
                        "schedule": self._schedule_description(plist),
                        "scheduleData": self._schedule_data(plist),
                        "command": command,
                        "cwd": str(plist.get("WorkingDirectory") or self.home),
                        "stdout": plist.get("StandardOutPath") or "",
                        "stderr": plist.get("StandardErrorPath") or "",
                        "path": str(path),
                        "managed": managed,
                        "manualRun": bool(
                            managed
                            and plist.get("EnvironmentVariables", {}).get(
                                "JOBDECK_RUN_REQUEST"
                            )
                        ),
                        "keepAlive": bool(plist.get("KeepAlive")),
                        "controllable": scope == "user"
                        and label != "local.jobdeck.dashboard",
                    }
                )
        return jobs

    @staticmethod
    def _schedule_data(plist):
        if "StartInterval" in plist:
            return {"type": "interval", "seconds": plist["StartInterval"]}
        calendar = plist.get("StartCalendarInterval")
        if isinstance(calendar, dict):
            if "Weekday" in calendar:
                return {
                    "type": "weekly",
                    "time": f"{calendar.get('Hour', 0):02d}:{calendar.get('Minute', 0):02d}",
                    "weekday": calendar["Weekday"],
                }
            return {
                "type": "daily",
                "time": f"{calendar.get('Hour', 0):02d}:{calendar.get('Minute', 0):02d}",
            }
        if plist.get("RunAtLoad") and not calendar:
            return {"type": "login"}
        return {"type": "other"}

    def _crontab(self):
        result = self._command(["/usr/bin/crontab", "-l"], check=False)
        if result.returncode:
            if "no crontab for" in result.stderr.lower():
                return ""
            raise JobError(result.stderr.strip() or "Could not read crontab")
        return result.stdout

    @staticmethod
    def _cron_parts(line):
        if line.startswith("@"):
            parts = line.split(None, 1)
            return (parts[0], parts[1]) if len(parts) == 2 else ("", "")
        parts = line.split(None, 5)
        return (" ".join(parts[:5]), parts[5]) if len(parts) == 6 else ("", "")

    def _cron_entries(self):
        lines = self._crontab().splitlines()
        entries = []
        pending_id = None
        for index, line in enumerate(lines):
            stripped = line.strip()
            if stripped.startswith("# macjob-dashboard:id="):
                pending_id = stripped.partition("=")[2]
                continue
            if not stripped:
                pending_id = None
                continue
            disabled = stripped.startswith("# macjob-dashboard:disabled:")
            if disabled:
                try:
                    encoded = stripped.partition(":disabled:")[2]
                    original = base64.urlsafe_b64decode(encoded.encode()).decode()
                except (ValueError, UnicodeDecodeError):
                    continue
            elif stripped.startswith("#"):
                continue
            else:
                original = line
            expression, command = self._cron_parts(original)
            if not expression or not command:
                pending_id = None
                continue
            entry_id = (
                pending_id
                or hashlib.sha256(f"{index}:{original}".encode()).hexdigest()[:16]
            )
            entries.append(
                {
                    "id": f"cron:{entry_id}",
                    "kind": "cron",
                    "scope": "user",
                    "name": f"Cron {expression}",
                    "status": "disabled" if disabled else "scheduled",
                    "running": False,
                    "pid": None,
                    "schedule": expression,
                    "scheduleData": {"type": "cron", "expression": expression},
                    "command": command,
                    "lineIndex": index,
                    "originalLine": original,
                    "managed": bool(pending_id),
                    "controllable": True,
                    "stdout": "",
                    "stderr": "",
                    "cwd": str(self.home),
                }
            )
            pending_id = None
        return lines, entries

    def list_cron(self):
        self._cron_children[:] = [
            child for child in self._cron_children if child.poll() is None
        ]
        _, jobs = self._cron_entries()
        metadata = self._cron_metadata()
        for job in jobs:
            key = job["id"].partition(":")[2]
            info = metadata.get(key, {})
            if info:
                job["name"] = info.get("name") or job["name"]
                job["command"] = info.get("command") or job["command"]
                job["cwd"] = info.get("cwd") or job["cwd"]
                job["stdout"] = info.get("log") or ""
                job["stderr"] = info.get("log") or ""
            state = self._cron_state(key)
            if state:
                job["pid"] = state["pid"]
                job["running"] = True
                if job["status"] != "disabled":
                    job["status"] = "running"
        return jobs

    def list_jobs(self):
        archives = self._archives()
        agents = self.list_launchd()
        self.cron_warning = None
        try:
            cron = self.list_cron()
        except JobError as exc:
            if not self.desktop:
                raise
            self.cron_warning = f"Cron unavailable. {exc}"
            cron = []
        if self.skipped_agents:
            message = f"Skipped {self.skipped_agents} unreadable or invalid launchd definitions."
            self.cron_warning = " ".join(filter(None, (self.cron_warning, message)))
        active = [job for job in agents + cron if job["id"] not in archives]
        archived = [
            dict(
                record["job"],
                status="archived",
                archived=True,
                running=False,
                pid=None,
                archivedAt=record["archivedAt"],
            )
            for record in archives.values()
        ]
        jobs = active + archived
        for job in jobs:
            job["name"] = self._display_name(job["name"])
        return jobs

    @staticmethod
    def _display_name(name):
        # Earlier desktop builds could store UTF-8 bytes as escaped low
        # surrogates. Recover just those runs. Swift rejects even one lone
        # surrogate in a JSON response. Never rewrite identifiers or commands.
        name = re.sub(
            r"[\udc80-\udcff]+",
            lambda match: (
                match[0].encode("ascii", "surrogateescape").decode("utf-8", "replace")
            ),
            name,
        )
        return re.sub(r"[\ud800-\udfff]", "\ufffd", name)

    def _cron_state(self, key):
        try:
            state = json.loads(
                (self.data_dir / "run-state" / f"{key}.json").read_text()
            )
            return state if isinstance(state, dict) and matches_process(state) else None
        except (OSError, ValueError, TypeError):
            return None

    def _archives(self):
        path = self.data_dir / "archived-jobs.json"
        try:
            data = json.loads(path.read_text())
            if not isinstance(data, dict):
                raise ValueError("Invalid archive")
            return data
        except FileNotFoundError:
            return {}
        except (OSError, ValueError) as exc:
            raise JobError(f"Could not read the job archive: {exc}") from exc

    def _save_archives(self, data):
        self._private_dir(self.data_dir)
        path = self.data_dir / "archived-jobs.json"
        temporary = path.with_suffix(".tmp")
        self._private_file(temporary, json.dumps(data, indent=2))
        temporary.replace(path)

    def get_job(self, job_id):
        return next((job for job in self.list_jobs() if job["id"] == job_id), None)

    def _cron_metadata(self):
        path = self.data_dir / "cron-jobs.json"
        try:
            return json.loads(path.read_text())
        except (OSError, ValueError):
            return {}

    def _launchd_metadata(self):
        path = self.data_dir / "launchd-jobs.json"
        try:
            return json.loads(path.read_text())
        except (OSError, ValueError):
            return {}

    def _save_launchd_metadata(self, data):
        self._private_dir(self.data_dir)
        path = self.data_dir / "launchd-jobs.json"
        temporary = path.with_suffix(".tmp")
        self._private_file(temporary, json.dumps(data, indent=2))
        temporary.replace(path)

    def _save_cron_metadata(self, data):
        self._private_dir(self.data_dir)
        path = self.data_dir / "cron-jobs.json"
        temporary = path.with_suffix(".tmp")
        self._private_file(temporary, json.dumps(data, indent=2))
        temporary.replace(path)

    def _write_crontab(self, lines):
        current = self._crontab()
        if current:
            backups = self.data_dir / "crontab-backups"
            self._private_dir(backups)
            backup = backups / f"crontab-{int(time.time())}-{uuid.uuid4().hex[:8]}.txt"
            self._private_file(backup, current)
        text = "\n".join(lines).rstrip("\n") + "\n" if lines else ""
        if text:
            self._command(["/usr/bin/crontab", "-"], input_text=text)
        else:
            self._command(["/usr/bin/crontab", "-r"])

    @staticmethod
    def _validate_cron_expression(expression):
        if not isinstance(expression, str) or "\n" in expression or "\r" in expression:
            raise JobError("Enter a five-field cron expression.")
        fields = expression.split()
        if len(fields) != 5:
            raise JobError("Enter a five-field cron expression, such as 0 9 * * 1-5.")
        limits = ((0, 59), (0, 23), (1, 31), (1, 12), (0, 7))
        for field, (low, high) in zip(fields, limits):
            for item in field.split(","):
                base, slash, step = item.partition("/")
                if slash and (not step.isdigit() or int(step) < 1):
                    raise JobError("Cron steps must be positive numbers.")
                if base == "*":
                    continue
                endpoints = base.split("-")
                if len(endpoints) > 2 or any(
                    not endpoint.isdigit() for endpoint in endpoints
                ):
                    raise JobError("Use numeric cron fields, ranges, lists, or steps.")
                numbers = [int(endpoint) for endpoint in endpoints]
                if any(
                    number < low or number > high for number in numbers
                ) or numbers != sorted(numbers):
                    raise JobError("A cron field is outside its allowed range.")
        return " ".join(fields)

    @staticmethod
    def _validate_command(value):
        if (
            not isinstance(value, str)
            or not value.strip()
            or len(value) > 4000
            or "\x00" in value
        ):
            raise JobError("Enter a command (up to 4,000 characters).")
        return value.strip()

    def _validate_cwd(self, value):
        path = Path(value or self.home).expanduser().resolve()
        if not path.is_dir():
            raise JobError("Working directory does not exist.")
        return str(path)

    @staticmethod
    def _validate_name(value):
        name = str(value or "").strip()
        if not name or len(name) > 100 or re.search(r"[\r\n\x00\ud800-\udfff]", name):
            raise JobError("Enter a job name (up to 100 characters).")
        return name

    @staticmethod
    def _schedule(payload):
        kind = payload.get("type")
        if kind == "interval":
            try:
                seconds = int(payload.get("seconds"))
            except (TypeError, ValueError):
                raise JobError("Interval must be a number of seconds.") from None
            if not 60 <= seconds <= 31536000:
                raise JobError("Interval must be between 60 seconds and one year.")
            return {"StartInterval": seconds}
        if kind in ("daily", "weekly"):
            match = re.fullmatch(
                r"([01]\d|2[0-3]):([0-5]\d)", str(payload.get("time", ""))
            )
            if not match:
                raise JobError("Enter a time in HH:MM format.")
            calendar = {"Hour": int(match[1]), "Minute": int(match[2])}
            if kind == "weekly":
                try:
                    weekday = int(payload.get("weekday"))
                except (TypeError, ValueError):
                    raise JobError("Select a weekday.") from None
                if not 0 <= weekday <= 6:
                    raise JobError("Weekday must be Sunday (0) through Saturday (6).")
                calendar["Weekday"] = weekday
            return {"StartCalendarInterval": calendar}
        if kind == "login":
            return {"RunAtLoad": True}
        raise JobError("Choose interval, daily, weekly, or login schedule.")

    def create_job(self, payload):
        if not isinstance(payload, dict):
            raise JobError("Invalid job details.")
        kind = payload.get("kind", "launchd")
        name = self._validate_name(payload.get("name"))
        command = self._validate_command(payload.get("command"))
        cwd = self._validate_cwd(payload.get("cwd"))
        if kind == "launchd":
            return self._create_launchd(
                name,
                command,
                cwd,
                payload.get("schedule") or {},
                payload.get("manualRun", False),
            )
        if kind == "cron":
            expression = self._validate_cron_expression(
                (payload.get("schedule") or {}).get("expression")
            )
            return self._create_cron(name, command, cwd, expression)
        raise JobError("Choose launchd or cron.")

    def _create_launchd(self, name, command, cwd, schedule, manual_run=False):
        slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:40] or "job"
        label = f"local.macjobs.{slug}.{uuid.uuid4().hex[:8]}"
        self.agent_dir.mkdir(parents=True, exist_ok=True)
        self._private_dir(self.log_dir)
        path = self.agent_dir / f"{label}.plist"
        plist = {
            "Label": label,
            "ProgramArguments": ["/bin/zsh", "-lc", command],
            "WorkingDirectory": cwd,
            "StandardOutPath": str(self.log_dir / f"{label}.out.log"),
            "StandardErrorPath": str(self.log_dir / f"{label}.err.log"),
            "EnvironmentVariables": {
                "PATH": os.environ.get("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
            },
            **self._schedule(schedule),
        }
        if manual_run:
            self._configure_manual_run(plist, True)
        for key in ("StandardOutPath", "StandardErrorPath"):
            log = Path(plist[key])
            log.touch(mode=0o600, exist_ok=True)
            log.chmod(0o600)
        with path.open("xb") as file:
            plistlib.dump(plist, file)
        try:
            self._launchctl("bootstrap", self._domain(), str(path))
        except JobError:
            path.unlink(missing_ok=True)
            raise
        metadata = self._launchd_metadata()
        metadata[label] = name
        self._save_launchd_metadata(metadata)
        return {
            "id": f"launchd:user:{label}",
            "message": "LaunchAgent created and scheduled.",
        }

    def _create_cron(self, name, command, cwd, expression):
        job_uuid = uuid.uuid4().hex
        self._private_dir(self.log_dir)
        metadata = self._cron_metadata()
        metadata[job_uuid] = {
            "name": name,
            "command": command,
            "cwd": cwd,
            "log": str(self.log_dir / f"cron-{job_uuid}.log"),
        }
        cron_command = shlex.join([*self.cron_launcher, job_uuid])
        if any(c in cron_command for c in "%\n\r"):
            raise JobError("Move Jobdeck to Applications before creating cron jobs.")
        lines, _ = self._cron_entries()
        self._save_cron_metadata(metadata)
        lines.extend(
            [f"# macjob-dashboard:id={job_uuid}", f"{expression} {cron_command}"]
        )
        try:
            self._write_crontab(lines)
        except JobError:
            metadata.pop(job_uuid, None)
            self._save_cron_metadata(metadata)
            raise
        return {"id": f"cron:{job_uuid}", "message": "Cron job created and scheduled."}

    def update_job(self, job_id, payload):
        with self._action_lock:
            return self._update_job(job_id, payload)

    def _update_job(self, job_id, payload):
        job = self.get_job(job_id)
        if job and job.get("archived"):
            raise JobError("Restore this archived job before editing it.")
        if not job or not job["managed"]:
            raise JobError("Only jobs created by this dashboard can be edited.")
        if not isinstance(payload, dict):
            raise JobError("Invalid job details.")
        name = self._validate_name(payload.get("name"))
        command = self._validate_command(payload.get("command"))
        cwd = self._validate_cwd(payload.get("cwd"))
        schedule = payload.get("schedule") or {}
        if job["kind"] == "launchd":
            path = Path(job["path"])
            old_bytes = path.read_bytes()
            plist = plistlib.loads(old_bytes)
            plist["ProgramArguments"] = ["/bin/zsh", "-lc", command]
            plist["WorkingDirectory"] = cwd
            if "manualRun" in payload:
                self._configure_manual_run(plist, bool(payload["manualRun"]))
            for key in ("StartInterval", "StartCalendarInterval", "RunAtLoad"):
                plist.pop(key, None)
            plist.update(self._schedule(schedule))
            was_loaded = job["status"] in ("loaded", "running")
            if was_loaded:
                self._launchctl("bootout", self._domain(), str(path))
            temporary = path.with_suffix(".tmp")
            try:
                temporary.write_bytes(plistlib.dumps(plist))
                temporary.replace(path)
                if was_loaded:
                    self._launchctl("bootstrap", self._domain(), str(path))
            except (OSError, JobError) as exc:
                path.write_bytes(old_bytes)
                temporary.unlink(missing_ok=True)
                if was_loaded:
                    self._launchctl("bootstrap", self._domain(), str(path), check=False)
                raise JobError(f"Update failed; original job restored: {exc}") from exc
            metadata = self._launchd_metadata()
            metadata[job["label"]] = name
            self._save_launchd_metadata(metadata)
            return "LaunchAgent updated."

        expression = self._validate_cron_expression(schedule.get("expression"))
        lines, entries = self._cron_entries()
        current = next((item for item in entries if item["id"] == job_id), None)
        if not current:
            raise JobError("Cron job changed. Refresh and try again.")
        index = current["lineIndex"]
        _, old_command = self._cron_parts(current["originalLine"])
        new_line = f"{expression} {old_command}"
        if current["status"] == "disabled":
            encoded = base64.urlsafe_b64encode(new_line.encode()).decode()
            lines[index] = f"# macjob-dashboard:disabled:{encoded}"
        else:
            lines[index] = new_line
        self._write_crontab(lines)
        metadata = self._cron_metadata()
        key = job_id.partition(":")[2]
        metadata[key].update({"name": name, "command": command, "cwd": cwd})
        self._save_cron_metadata(metadata)
        return "Cron job updated."

    def action(self, job_id, action, run_options=None):
        with self._action_lock:
            return self._action(job_id, action, run_options)

    def _action(self, job_id, action, run_options=None):
        job = self.get_job(job_id)
        if not job:
            raise JobError("Job not found. Refresh the job list.")
        if not job["controllable"]:
            raise JobError("System jobs are read-only in this dashboard.")
        if job.get("archived"):
            if action != "restore":
                raise JobError(
                    "Restore this archived job before running or changing it."
                )
            return self._restore(job)
        if action == "archive":
            return self._archive(job)
        if action == "stop_run":
            return self._stop_run(job)
        if job["kind"] == "launchd":
            return self._launchd_action(job, action, run_options)
        if run_options is not None:
            raise JobError(
                "Run options require a LaunchAgent that supports manual sessions."
            )
        return self._cron_action(job, action)

    def _stop_run(self, job):
        if not job.get("running"):
            return "No active run. The schedule is unchanged."
        if job["kind"] == "launchd":
            target = self._service(job["label"])
            grace = min(
                300,
                max(
                    1,
                    int(
                        plistlib.loads(Path(job["path"]).read_bytes()).get(
                            "ExitTimeOut", 5
                        )
                    ),
                ),
            )
            self._launchctl("kill", "SIGTERM", target)
            deadline = time.monotonic() + grace
            while self._loaded_jobs().get(job["label"], {}).get("pid") == job["pid"]:
                if time.monotonic() >= deadline:
                    self._launchctl("kill", "SIGKILL", target)
                    break
                time.sleep(0.2)
            return (
                "Current run stopped. The schedule is unchanged."
                if not job.get("keepAlive")
                else "Current run stopped. This KeepAlive agent may restart; Pause or Archive prevents restarting."
            )
        state = self._cron_state(job["id"].partition(":")[2])
        if not state:
            return "The run has already ended. The schedule is unchanged."
        try:
            os.kill(state["pid"], signal.SIGTERM)
        except ProcessLookupError:
            return "The run has already ended. The schedule is unchanged."
        deadline = time.monotonic() + 50
        while matches_process(state):
            if time.monotonic() >= deadline:
                raise JobError(
                    "The run is still cleaning up. Inspect its logs and try again."
                )
            time.sleep(0.2)
        return "Current run stopped. The schedule is unchanged."

    def _bootout(self, job):
        plist = plistlib.loads(Path(job["path"]).read_bytes())
        timeout = max(12, min(300, int(plist.get("ExitTimeOut", 5)) + 10))
        # bootout waits for the job's native shutdown grace period.
        if (
            self._launchctl(
                "print", self._service(job["label"]), check=False
            ).returncode
            == 0
        ):
            self._launchctl("bootout", self._domain(), job["path"], timeout=timeout)

    def _archive(self, job):
        archives = self._archives()
        record = {"job": job, "archivedAt": time.time()}
        if job["kind"] == "launchd":
            path = Path(job["path"])
            if path.parent != self.agent_dir or path.is_symlink():
                raise JobError("Only regular user LaunchAgent files can be archived.")
            record["plist"] = base64.b64encode(path.read_bytes()).decode()
            record["mode"] = path.stat().st_mode & 0o777
        else:
            lines, entries = self._cron_entries()
            current = next((item for item in entries if item["id"] == job["id"]), None)
            if not current:
                raise JobError("Cron job changed. Refresh and try again.")
            index = current["lineIndex"]
            record["lines"] = [lines[index]]
            if (
                current["managed"]
                and index > 0
                and lines[index - 1].startswith("# macjob-dashboard:id=")
            ):
                record["lines"].insert(0, lines[index - 1])
                index -= 1
            record["lineIndex"] = index
            del lines[index : index + len(record["lines"])]
        # Save a durable recovery copy before changing native schedules.
        archives[job["id"]] = record
        self._save_archives(archives)
        try:
            if job["kind"] == "launchd":
                self._launchctl("disable", self._service(job["label"]))
                self._bootout(job)
                path.unlink()
                if job["managed"]:
                    self._manual_request_path(job["label"]).unlink(missing_ok=True)
            else:
                self._stop_run(job)
                state_key = job["id"].partition(":")[2]
                deadline = time.monotonic() + 50
                while self._cron_state(state_key):
                    if time.monotonic() >= deadline:
                        raise JobError(
                            "The run is still cleaning up. Try Archive again after it stops."
                        )
                    time.sleep(0.2)
                self._write_crontab(lines)
        except (OSError, JobError) as exc:
            archives.pop(job["id"])
            self._save_archives(archives)
            if job["kind"] == "launchd" and path.exists():
                if job["status"] != "disabled":
                    self._launchctl("enable", self._service(job["label"]), check=False)
                if job["status"] in ("running", "loaded"):
                    self._launchctl("bootstrap", self._domain(), str(path), check=False)
            raise JobError(f"Archive failed: {exc}") from exc
        return "Job archived. Its schedule is off; settings and logs are saved for restoration."

    def _restore(self, job):
        archives = self._archives()
        record = archives[job["id"]]
        original = record["job"]
        if job["kind"] == "launchd":
            path = Path(job["path"])
            if path.parent != self.agent_dir:
                raise JobError("Invalid archived LaunchAgent location.")
            if (
                path.exists()
                or path.is_symlink()
                or self._launchctl(
                    "print", self._service(job["label"]), check=False
                ).returncode
                == 0
            ):
                raise JobError(
                    "A LaunchAgent already exists at this path or label. Resolve the conflict before restoring."
                )
            self._private_dir(self.agent_dir)
            try:
                with path.open("xb") as file:
                    os.fchmod(file.fileno(), record.get("mode", 0o600))
                    file.write(base64.b64decode(record["plist"]))
                if original["status"] == "disabled":
                    self._launchctl("disable", self._service(job["label"]))
                else:
                    self._launchctl("enable", self._service(job["label"]))
                    if original["status"] in ("loaded", "running"):
                        self._launchctl("bootstrap", self._domain(), str(path))
            except (OSError, JobError) as exc:
                self._launchctl("disable", self._service(job["label"]), check=False)
                self._launchctl(
                    "bootout", self._domain(), str(path), check=False, timeout=55
                )
                path.unlink(missing_ok=True)
                raise JobError(
                    f"Restore failed; the archive is retained: {exc}"
                ) from exc
        else:
            lines, entries = self._cron_entries()
            if any(
                item["id"] == job["id"]
                or item["originalLine"] == original["originalLine"]
                for item in entries
            ):
                raise JobError(
                    "This cron entry already exists. Resolve the conflict before restoring."
                )
            index = min(record["lineIndex"], len(lines))
            lines[index:index] = record["lines"]
            self._write_crontab(lines)
        archives.pop(job["id"])
        self._save_archives(archives)
        return "Job restored with its previous schedule and settings."

    def _manual_request_path(self, label):
        return self.data_dir / "run-requests" / f"{label}.json"

    def _configure_manual_run(self, plist, enabled):
        environment = plist.setdefault("EnvironmentVariables", {})
        if enabled:
            path = self._manual_request_path(plist["Label"])
            self._private_dir(path.parent)
            environment["JOBDECK_RUN_REQUEST"] = str(path)
            # Session cleanup may include stopping the emulator and quitting an
            # IDE. launchd's default five seconds can kill that cleanup midway.
            plist["ExitTimeOut"] = 45
        else:
            environment.pop("JOBDECK_RUN_REQUEST", None)

    def _write_manual_request(self, job, options=None):
        plist = plistlib.loads(Path(job["path"]).read_bytes())
        configured = plist.get("EnvironmentVariables", {}).get("JOBDECK_RUN_REQUEST")
        if not configured:
            if options is not None:
                raise JobError("This job does not support manual session options.")
            return None
        path = self._manual_request_path(job["label"])
        if not job["managed"] or configured != str(path):
            raise JobError("Invalid manual run request location.")
        if job["status"] == "running":
            raise JobError(
                "This session is already running. Pause it before starting again."
            )
        request = {"expiresAt": time.time() + 60, "mode": "manual"}
        if options is not None:
            if not isinstance(options, dict) or set(options) - {
                "durationSeconds",
                "switchSeconds",
                "validateOnly",
            }:
                raise JobError("Invalid manual run options.")
            for key, maximum in (("durationSeconds", 600), ("switchSeconds", 1200)):
                value = options.get(key, 160 if key == "durationSeconds" else 40)
                if (
                    isinstance(value, bool)
                    or not isinstance(value, (int, float))
                    or not math.isfinite(value)
                    or not 1 <= value <= maximum
                ):
                    raise JobError(f"{key} must be between 1 and {maximum} seconds.")
                request[key] = value
            if not isinstance(options.get("validateOnly", True), bool):
                raise JobError("validateOnly must be true or false.")
            request["validateOnly"] = options.get("validateOnly", True)
        self._private_dir(path.parent)
        if path.exists():
            try:
                pending = json.loads(path.read_text())
                if pending.get("expiresAt", 0) > time.time():
                    raise JobError(
                        "A manual start is already pending. Wait for startup or inspect the logs."
                    )
            except (ValueError, TypeError, AttributeError):
                pass
        temporary = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
        self._private_file(temporary, json.dumps(request))
        temporary.replace(path)
        return path

    def _launchd_action(self, job, action, run_options=None):
        label, path = job["label"], job["path"]
        target = self._service(label)
        if action == "stop":
            self._launchctl("disable", target)
            self._bootout(job)
            if job["managed"]:
                self._manual_request_path(label).unlink(missing_ok=True)
            return "LaunchAgent stopped and disabled."
        if action == "start":
            self._launchctl("enable", target)
            if self._launchctl("print", target, check=False).returncode != 0:
                self._launchctl("bootstrap", self._domain(), path)
            return "LaunchAgent enabled and scheduled."
        if action == "run":
            if job.get("running"):
                raise JobError(
                    "This job is already running. Stop it before starting again."
                )
            request_path = self._write_manual_request(job, run_options)
            try:
                if job["status"] in ("stopped", "disabled"):
                    self._launchd_action(job, "start")
                self._launchctl("kickstart", target, timeout=45)
            except JobError:
                if request_path:
                    request_path.unlink(missing_ok=True)
                raise
            return "LaunchAgent started now."
        if action == "delete" and job["managed"]:
            self._launchctl("bootout", self._domain(), path, check=False)
            self._launchctl("enable", target, check=False)
            trash = self.data_dir / "trash"
            self._private_dir(trash)
            shutil.move(path, trash / f"{Path(path).stem}-{int(time.time())}.plist")
            metadata = self._launchd_metadata()
            metadata.pop(label, None)
            self._save_launchd_metadata(metadata)
            return "LaunchAgent removed. Its plist was saved in the dashboard trash."
        raise JobError("This action is not available for this LaunchAgent.")

    def _cron_action(self, job, action):
        if action == "run":
            if job.get("running"):
                raise JobError(
                    "This cron job is already running. Stop it before starting again."
                )
            key = job["id"].partition(":")[2]
            metadata = self._cron_metadata()
            if key not in metadata:
                self._private_dir(self.log_dir)
                metadata[key] = {
                    "command": job["command"],
                    "cwd": job["cwd"],
                    "log": str(self.log_dir / f"manual-{key}.log"),
                }
                self._save_cron_metadata(metadata)
            child = subprocess.Popen(
                [*self.cron_launcher, key]
                + ([] if self.desktop else [str(self.data_dir)]),
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            self._cron_children.append(child)
            return "Cron command started now."
        if action not in ("stop", "start", "delete"):
            raise JobError("This action is not available for this cron job.")
        lines, entries = self._cron_entries()
        current = next((item for item in entries if item["id"] == job["id"]), None)
        if not current:
            raise JobError("Cron job changed. Refresh and try again.")
        index = current["lineIndex"]
        if action == "stop":
            if current["status"] == "disabled":
                return "Cron schedule is already paused."
            encoded = base64.urlsafe_b64encode(lines[index].encode()).decode()
            lines[index] = f"# macjob-dashboard:disabled:{encoded}"
            message = "Cron schedule paused."
        elif action == "start":
            if current["status"] != "disabled":
                return "Cron schedule is already active."
            lines[index] = current["originalLine"]
            message = "Cron schedule enabled."
        else:
            lines.pop(index)
            if (
                current["managed"]
                and index > 0
                and lines[index - 1].startswith("# macjob-dashboard:id=")
            ):
                lines.pop(index - 1)
            message = "Cron job removed."
        self._write_crontab(lines)
        if action == "delete" and current["managed"]:
            metadata = self._cron_metadata()
            metadata.pop(job["id"].partition(":")[2], None)
            self._save_cron_metadata(metadata)
        return message

    def read_log(self, job_id, stream="stdout", limit=60000):
        job = self.get_job(job_id)
        if not job:
            raise JobError("Job not found.")
        value = job["stderr" if stream == "stderr" else "stdout"]
        if not value or value == "/dev/null":
            return "No log file is configured for this stream."
        path = Path(value).expanduser()
        try:
            stat = path.stat()
            if not path.is_file() or stat.st_uid != self.uid:
                return "Log file is unavailable or not owned by this user."
            with path.open("rb") as file:
                file.seek(max(0, stat.st_size - limit))
                data = file.read(limit)
            return data.decode("utf-8", errors="replace")
        except OSError:
            return "Log file does not exist yet."
