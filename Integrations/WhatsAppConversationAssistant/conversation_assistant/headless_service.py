"""One approved pairing process, then a persistent reconnect-only bridge."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import socket
import subprocess
import time

from .headless_transport import HeadlessClient
from .live_cli import PROJECT, read_private, write_private
from .store import open_private, private_dir
from .types import AssistantError, utcnow

from .account_profile import BRIDGE_PORT, SECOND, SOURCE, SERVICE

LABEL = SERVICE + ".headless"


def definition(project=PROJECT, *, pair=False):
    root = project / ".private/headless"
    args = [
        str(
            SOURCE / ".tools/second-bridge"
            if SECOND
            else project / ".tools/headless-bridge"
        ),
        "--data",
        str(root),
        "--config",
        str(root / "config.json"),
        "--token-file",
        str(root / "auth.token"),
    ]
    if pair:
        args.append("--pair")
    data = {
        "Label": LABEL + (".pair" if pair else ""),
        "ProgramArguments": args,
        "WorkingDirectory": str(project),
        "RunAtLoad": True,
        "ProcessType": "Background",
        "ExitTimeOut": 45,
        "Umask": 0o077,
        "StandardOutPath": str(root / "bridge.stdout.log"),
        "StandardErrorPath": str(root / "bridge.stderr.log"),
    }
    if not pair:
        data["KeepAlive"] = {"SuccessfulExit": False}
        data["ThrottleInterval"] = 30
    return data


def loaded(label):
    return (
        subprocess.run(
            ["/bin/launchctl", "print", f"gui/{os.getuid()}/" + label],
            capture_output=True,
            text=True,
            timeout=10,
        ).returncode
        == 0
    )


def execute(command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=20)
    if result.returncode:
        raise AssistantError("headless_service_control_failed")


def verify_binary():
    if SECOND:
        proof = json.loads((SOURCE / ".tools/second-bridge.json").read_text())
        if proof.get("port") != 8770 or hashlib.sha256(
            (SOURCE / ".tools/second-bridge").read_bytes()
        ).hexdigest() != proof.get("sha256"):
            raise AssistantError("second_bridge_binary_integrity_changed")
        return {"binary_sha256": proof["sha256"]}
    proof = json.loads((PROJECT / "evidence/headless-build.json").read_text())
    if (
        hashlib.sha256((PROJECT / ".tools/headless-bridge").read_bytes()).hexdigest()
        != proof["binary_sha256"]
    ):
        raise AssistantError("headless_binary_integrity_changed")
    for name, expected in proof["sources"].items():
        if (
            hashlib.sha256((PROJECT / "headless" / name).read_bytes()).hexdigest()
            != expected
        ):
            raise AssistantError("headless_source_rebuild_required")
    return proof


def submit(path, data):
    for name in ("StandardOutPath", "StandardErrorPath"):
        fd = open_private(Path(data[name]), write=True, create=True)
        os.close(fd)
    fd = open_private(path, write=True, create=True)
    with os.fdopen(fd, "wb") as file:
        file.truncate(0)
        plistlib.dump(data, file)
    execute(["/bin/launchctl", "bootstrap", f"gui/{os.getuid()}", str(path)])


def reconnect_state(project, runner=subprocess.run):
    """Classify an unreachable device without starting or changing any service."""
    root = project / ".private/headless"
    marker = root / "relink-state.json"
    if marker.exists() and read_private(marker).get("phase") == "pairing":
        return "pairing"
    if not all(
        (root / name).is_file() for name in ("config.json", "auth.token", "device.db")
    ):
        return "not_started"
    target = f"gui/{os.getuid()}/" + LABEL
    try:
        pairing = runner(
            ["/bin/launchctl", "print", target + ".pair"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        if pairing.returncode == 0:
            return "pairing"
        service = runner(
            ["/bin/launchctl", "print", target],
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (OSError, subprocess.TimeoutExpired):
        return "unknown"
    if service.returncode:
        return "unloaded"
    if re.search(
        r"^\s*(?:pid = [1-9]\d*|state = (?:running|spawn scheduled|starting))\s*$",
        service.stdout,
        re.M,
    ):
        return "starting"
    return "stopped"


def start_existing(project=PROJECT):
    """Reconnect the saved account only. Never issue a QR or enable sending."""
    state = reconnect_state(project)
    if state == "starting":
        return {"status": "bridge_already_running"}
    if state not in ("stopped", "unloaded"):
        raise AssistantError("check_whatsapp_link_before_starting")
    root = project / ".private/headless"
    settings = read_private(root / "config.json")
    expected = read_private(project / ".setup/identity-observations.json")[
        "observed_sending_account"
    ]
    if not expected or settings.get("account") != expected:
        raise AssistantError("linked_account_mismatch")
    for name in ("auth.token", "device.db"):
        os.close(open_private(root / name))
    verify_binary()
    domain = f"gui/{os.getuid()}"
    path = Path.home() / "Library/LaunchAgents" / f"{LABEL}.plist"
    data = definition(project)
    if path.exists():
        with os.fdopen(open_private(path), "rb") as stream:
            if plistlib.load(stream) != data:
                raise AssistantError("existing_bridge_service_definition_changed")
    elif state == "stopped":
        raise AssistantError("installed_bridge_definition_missing")
    # Recheck just before launch. A reconnect can take several seconds. Never
    # replace a running process or take ownership from a pairing session.
    current = reconnect_state(project)
    if current == "starting":
        return {"status": "bridge_already_running"}
    if current != state:
        raise AssistantError("bridge_status_changed_refresh")
    if state == "stopped":
        execute(["/bin/launchctl", "kickstart", domain + "/" + LABEL])
    elif path.exists():
        execute(["/bin/launchctl", "bootstrap", domain, str(path)])
    else:
        submit(path, data)
    return {"status": "bridge_start_requested"}


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "command", choices=["pair", "refresh", "status", "handoff", "unload", "start"]
    )
    parser.add_argument("--approved-new-linked-device", action="store_true")
    args = parser.parse_args(argv)
    root = PROJECT / ".private/headless"
    client = HeadlessClient(root / "auth.token")
    domain = f"gui/{os.getuid()}"
    if args.command == "start":
        print(json.dumps(start_existing()))
        return 0
    if args.command == "status":
        result = {
            "pair_process_loaded": loaded(LABEL + ".pair"),
            "bridge_service_loaded": loaded(LABEL),
        }
        if client.configured:
            try:
                status = client.call("/v1/status")
                result.update(
                    {
                        k: status.get(k)
                        for k in (
                            "paired",
                            "connected",
                            "pairing_qr_available",
                            "pairing_state",
                            "capture_healthy",
                        )
                    }
                )
            except AssistantError:
                result["connection"] = "unavailable"
        print(json.dumps(result))
        return 0
    if args.command == "pair":
        if not args.approved_new_linked_device:
            raise AssistantError("explicit_new_linked_device_approval_required")
        if loaded(LABEL) or loaded(LABEL + ".pair"):
            raise AssistantError("a_headless_bridge_is_already_loaded")
        proof = verify_binary()
        private_dir(root)
        if not (root / "auth.token").exists():
            fd = open_private(root / "auth.token", write=True, create=True)
            with os.fdopen(fd, "w", encoding="ascii") as file:
                file.write(secrets.token_urlsafe(32) + "\n")
                file.flush()
                os.fsync(file.fileno())
        observations = read_private(PROJECT / ".setup/identity-observations.json")
        config = {
            "account": observations["observed_sending_account"],
            "sending_enabled": False,
            "contacts": [
                {
                    "id": v["requested_id"],
                    "label": v["display_label"],
                    "phone": v["observed_address"],
                }
                for v in observations["contacts"]
            ],
        }
        if (root / "config.json").exists():
            existing = read_private(root / "config.json")
            if (
                existing["account"] != config["account"]
                or existing["contacts"] != config["contacts"]
            ):
                raise AssistantError("existing_headless_scope_preserved")
        else:
            write_private(root / "config.json", config)
        write_private(
            root / "pairing-approval.json",
            {
                "approved_at": utcnow(),
                "scope": "one_linked_device_on_this_mac",
                "account": config["account"],
                "contacts": [v["id"] for v in config["contacts"]],
                "binary_sha256": proof["binary_sha256"],
                "sending_enabled": False,
            },
        )
        submit(root / "pairing.launchagent.plist", definition(pair=True))
        print(
            json.dumps(
                {
                    "status": "pairing_started",
                    "control_url": "jobdeck://whatsapp",
                    "sending_enabled": False,
                }
            )
        )
        return 0
    if args.command == "refresh":
        proof = verify_binary()
        approval = read_private(root / "pairing-approval.json")
        config = read_private(root / "config.json")
        status = client.call("/v1/status")
        if (
            loaded(LABEL)
            or status.get("paired") is not False
            or status.get("connected") is not False
            or status.get("pairing_state") != "expired_or_unavailable"
        ):
            raise AssistantError("only_an_expired_unpaired_attempt_can_be_refreshed")
        if (
            approval.get("account") != config["account"]
            or approval.get("binary_sha256") != proof["binary_sha256"]
            or config["sending_enabled"]
        ):
            raise AssistantError("pairing_scope_or_approval_changed")
        if loaded(LABEL + ".pair"):
            execute(["/bin/launchctl", "bootout", domain + "/" + LABEL + ".pair"])
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            try:
                with socket.create_connection(("127.0.0.1", BRIDGE_PORT), timeout=0.2):
                    pass
            except OSError:
                break
            time.sleep(0.2)
        else:
            raise AssistantError("expired_pairing_process_still_listening")
        write_private(
            root / "pairing-refresh.json",
            {
                "requested_at": utcnow(),
                "reason": "expired_unpaired_code",
                "original_approved_at": approval["approved_at"],
            },
        )
        submit(root / "pairing.launchagent.plist", definition(pair=True))
        print(
            json.dumps(
                {
                    "status": "pairing_refresh_started",
                    "control_url": "jobdeck://whatsapp",
                    "sending_enabled": False,
                }
            )
        )
        return 0
    if args.command == "unload":
        for label in (LABEL + ".pair", LABEL):
            if loaded(label):
                execute(["/bin/launchctl", "bootout", domain + "/" + label])
        print(json.dumps({"status": "bridge_unloaded"}))
        return 0
    verify_binary()
    status = client.call("/v1/status")
    config = read_private(root / "config.json")
    if (
        not status.get("paired")
        or not status.get("connected")
        or status.get("account") != config["account"]
    ):
        raise AssistantError("paired_expected_account_not_verified")
    if config["sending_enabled"]:
        raise AssistantError("disable_sends_before_service_handoff")
    if loaded(LABEL + ".pair"):
        execute(["/bin/launchctl", "bootout", domain + "/" + LABEL + ".pair"])
    deadline = time.monotonic() + 35
    while time.monotonic() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", BRIDGE_PORT), timeout=0.2):
                pass
        except OSError:
            break
        time.sleep(0.2)
    else:
        raise AssistantError("old_pairing_process_still_listening")
    path = Path.home() / "Library/LaunchAgents" / f"{LABEL}.plist"
    data = definition()
    if path.exists():
        fd = open_private(path)
        with os.fdopen(fd, "rb") as file:
            previous = plistlib.load(file)
        if previous != data:
            raise AssistantError("existing_bridge_service_not_overwritten")
    if not loaded(LABEL):
        submit(path, data)
    print(
        json.dumps(
            {
                "status": "persistent_reconnect_only_bridge_loaded",
                "auto_pairing": False,
                "sending_enabled": False,
            }
        )
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssistantError, OSError, ValueError, KeyError) as error:
        print(
            json.dumps(
                {
                    "status": "blocked",
                    "reason": str(error)
                    if isinstance(error, AssistantError)
                    else "headless_setup_unavailable",
                }
            )
        )
        raise SystemExit(2)
