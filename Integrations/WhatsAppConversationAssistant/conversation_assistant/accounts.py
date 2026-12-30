"""Provision the second linked-device workspace without copying primary account data."""

import fcntl
import os
from pathlib import Path
import re
import secrets
import tempfile

from .account_profile import SOURCE
from .live_cli import DEFAULT, read_private, write_private
from .store import private_dir, open_private, sync_directory
from .types import AssistantError, utcnow

DASHBOARD_URLS = {1: "jdlocal://primary/", 2: "jdlocal://second/"}


def roster(project=SOURCE):
    first = read_private(project / ".setup/identity-observations.json")[
        "observed_sending_account"
    ]
    second = project / ".private/second-account/.setup/identity-observations.json"
    number = (
        read_private(second)["observed_sending_account"] if second.exists() else None
    )
    return {
        "accounts": [
            {"slot": 1, "ending": first[-4:], "url": DASHBOARD_URLS[1]},
            {
                "slot": 2,
                "ending": number[-4:] if number else "",
                "url": DASHBOARD_URLS[2],
            },
        ]
    }


def create_secondary(project, phone):
    if not isinstance(phone, str):
        raise AssistantError("enter_an_international_number")
    phone = re.sub(r"[ ()-]", "", phone.strip())
    if not re.fullmatch(r"\+[1-9][0-9]{7,14}", phone):
        raise AssistantError("enter_an_international_number")
    primary = read_private(project / ".setup/identity-observations.json")[
        "observed_sending_account"
    ]
    if phone == primary:
        raise AssistantError("choose_a_different_sending_number")
    base = project / ".private"
    destination = base / "second-account"
    fd = open_private(base / "account-setup.lock", write=True, create=True)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        if destination.exists():
            saved = read_private(destination / ".setup/identity-observations.json")
            if phone != saved["observed_sending_account"]:
                raise AssistantError("second_number_already_configured")
            return
        with tempfile.TemporaryDirectory(dir=base) as stage:
            folder = Path(stage) / "second-account"
            private_dir(folder)
            setup = folder / ".setup"
            root = folder / ".private"
            device = root / "headless"
            for path in (setup, root, device):
                private_dir(path)
            write_private(
                setup / "identity-observations.json",
                {
                    "observed_sending_account": phone,
                    "sending_profile_name": "Second account",
                    "contacts": [],
                },
            )
            write_private(
                root / "scope.json",
                {"schema_version": 1, "scope": "live_local_archive", "contacts": {}},
            )
            write_private(
                root / "live-config.json",
                {**DEFAULT, "enabled": False, "automatic_replies": False},
            )
            write_private(
                root / "control-settings.json",
                {
                    "schema_version": 1,
                    "transport": "headless",
                    "setup_status": "pairing_pending",
                    "interval_seconds": 180,
                    "requested_contacts": [],
                },
            )
            write_private(
                device / "config.json",
                {"account": phone, "contacts": [], "sending_enabled": False},
            )
            write_private(
                device / "relink-state.json",
                {
                    "phase": "pairing",
                    "account": phone,
                    "contacts": {},
                    "started_at": utcnow(),
                },
            )
            token = open_private(device / "auth.token", write=True, create=True)
            with os.fdopen(token, "w") as out:
                out.write(secrets.token_urlsafe(32) + "\n")
                out.flush()
                os.fsync(out.fileno())
            folder.rename(destination)
            sync_directory(base)
    finally:
        os.close(fd)
