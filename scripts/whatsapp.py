"""Install the optional native WhatsApp runtime without starting a sender."""

import argparse
import getpass
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import venv

SOURCE = Path(__file__).resolve().parents[1] / "Integrations"
BASE = Path.home() / ".local/share/mac-job-dashboard/integrations"
APP = BASE / "WhatsAppConversationAssistant"
QUEUE = BASE / "WhatsAppScheduler"
PY = BASE / "env/bin/python"
AGENT = "local.jobdeck.dispatch"
LABEL = "Scheduled recipient"


def secure(path):
    if path.resolve() != path.absolute():
        raise SystemExit("Use a real directory without symbolic links.")
    path.mkdir(mode=0o700, exist_ok=True, parents=True)
    if path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077:
        raise SystemExit("An owner-only directory is required.")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build():
    tools = APP / ".tools"
    proof = APP / "evidence"
    secure(tools)
    secure(proof)
    src = APP / "headless"
    hashes = {
        p.name: digest(p) for p in src.iterdir() if p.suffix in {".go", ".mod", ".sum"}
    }

    def compile(folder, name):
        subprocess.run(
            [
                "go",
                "build",
                "-mod=readonly",
                "-trimpath",
                "-buildvcs=false",
                "-o",
                tools / name,
                ".",
            ],
            cwd=folder,
            env={**os.environ, "CGO_ENABLED": "1"},
            check=True,
        )
        return digest(tools / name)

    first = compile(src, "headless-bridge")
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / "bridge"
        shutil.copytree(src, target)
        main = target / "main.go"
        text = main.read_text()
        old = 'const listenAddress = "127.0.0.1:8769"'
        if text.count(old) != 1:
            raise SystemExit("Unexpected bridge listener declaration.")
        main.write_text(text.replace(old, old.replace("8769", "8770")))
        second = compile(target, "second-bridge")
    (proof / "headless-build.json").write_text(
        json.dumps(dict(binary_sha256=first, sources=hashes))
    )
    (tools / "second-bridge.json").write_text(
        json.dumps(dict(sha256=second, port=8770, sources=hashes))
    )
    subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-O",
            APP / "scripts/LocalVisual.swift",
            "-o",
            tools / "local-visual",
        ],
        check=True,
    )


def install():
    if sys.version_info < (3, 11):
        raise SystemExit("Use Python 3.11 or newer.")
    if BASE.exists() or BASE.is_symlink():
        raise SystemExit("Integration directory exists. No files changed.")
    if not shutil.which("go"):
        raise SystemExit("Install Go 1.26 or later and retry.")
    agents = Path.home() / "Library/LaunchAgents"
    if (
        any(agents.glob("local.codex.whatsapp.conversations*.plist"))
        or (agents / f"{AGENT}.plist").exists()
    ):
        raise SystemExit(
            "An existing WhatsApp service was found. Do not start duplicate senders."
        )
    agents.mkdir(parents=True, exist_ok=True)
    secure(BASE)
    venv.EnvBuilder(with_pip=False).create(BASE / "env")
    for dest in (APP, QUEUE):
        secure(dest)
        root = SOURCE / dest.name
        for path in root.rglob("*"):
            if (
                path.is_symlink()
                or not path.is_file()
                or any(
                    n.startswith(".") or n == "__pycache__"
                    for n in path.relative_to(root).parts
                )
            ):
                continue
            if path.suffix not in (".py", ".go", ".sum", ".mod", ".swift"):
                continue
            target = dest / path.relative_to(root)
            target.parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(path, target)
    build()
    print(
        "Runtime ready. Use the init subcommand to set up an account. No services started."
    )


def number(prompt):
    raw = getpass.getpass(prompt).strip()
    if (
        not re.fullmatch(r"\+[1-9][0-9]{7,14}", raw)
        or getpass.getpass("Enter the same number again: ").strip() != raw
    ):
        raise SystemExit(
            "Expected two matching numbers, including country code and leading +."
        )
    return raw


def initialize(phone):
    from conversation_assistant.live_cli import DEFAULT, write_private, make_worker
    from conversation_assistant.types import utcnow
    from conversation_assistant.store import open_private
    from queue_store import Store

    root = APP / ".private"
    setup = APP / ".setup"
    if setup.exists() or root.exists() or (QUEUE / ".runtime").exists():
        raise SystemExit("Existing account or queue detected. Setup cancelled.")
    device = root / "headless"
    for folder in (root, setup, device):
        secure(folder)
    write_private(
        setup / "identity-observations.json",
        dict(
            observed_sending_account=phone, sending_profile_name="Primary", contacts=[]
        ),
    )
    write_private(
        root / "scope.json",
        dict(schema_version=1, scope="live_local_archive", contacts={}),
    )
    write_private(root / "live-config.json", DEFAULT.copy())
    write_private(
        root / "control-settings.json",
        dict(
            schema_version=1,
            transport="headless",
            setup_status="pairing_pending",
            interval_seconds=180,
            requested_contacts=[],
        ),
    )
    write_private(
        device / "config.json", dict(account=phone, contacts=[], sending_enabled=False)
    )
    write_private(
        device / "relink-state.json",
        dict(phase="pairing", account=phone, contacts={}, started_at=utcnow()),
    )
    with os.fdopen(
        open_private(device / "auth.token", write=True, create=True), "w"
    ) as token:
        token.write(secrets.token_urlsafe(32) + "\n")
    worker, _ = make_worker(APP)
    worker.store.pause_all()
    store = Store()
    store.set_setting("execution_backend", "headless")
    store.set_setting("headless_enabled", False)
    print("Account initialized and paused. Open Bridge in Jobdeck to pair.")


def bind(phone):
    from conversation_assistant.live_cli import read_private, write_private
    from queue_store import Store

    config = APP / ".private/headless/config.json"
    bridge = read_private(config)
    owner = bridge["account"]
    store = Store()
    if (
        phone == owner
        or store.list_contacts()
        or bridge.get("scheduled")
        or not store.get_setting("paused", True)
        or store.execution_ready()
    ):
        raise SystemExit("A new, paused queue and a different recipient are required.")
    pin = next((c for c in bridge["contacts"] if c.get("phone") == phone), None)
    if pin and pin["label"] != LABEL:
        raise SystemExit(
            "The shared chat must have the exact label 'Scheduled recipient'."
        )
    folder = APP / ".private/scheduled-recipient"
    secure(folder)
    path = folder / "manifest.json"
    if path.exists():
        raise SystemExit("An approval file already exists.")
    cid = store.save_contact(
        LABEL,
        phone,
        owner,
        dict(backend="headless", title=LABEL, account=owner, phone=phone),
    )
    contact = store.contact(cid)
    migration = secrets.token_hex(16)
    manifest = dict(
        schema_version=1,
        migration_id=migration,
        account=owner,
        contact=dict(id=cid, label=LABEL, phone=phone),
        entries=[],
    )
    if pin:
        manifest["conversation_contact_id"] = pin["id"]
    write_private(path, manifest)
    binding = {k: contact[k] for k in ("id", "phone", "account", "identity_hash")}
    store.set_setting("headless_binding", dict(binding, migration_id=migration))
    store.set_setting("headless_manifest_path", str(path))
    bridge["scheduled"] = dict(
        enabled=True, queue_path=str(store.db), manifest_path=str(path)
    )
    write_private(config, bridge)
    print(
        "Recipient configured. Queue remains paused and disabled. Verify the linked account and recipient in Schedules."
    )


def writer(slot):
    from conversation_assistant.live_cli import read_private, write_private
    from conversation_assistant.codex_provider import BUNDLED_CODEX

    path = (
        APP if slot == 1 else APP / ".private/second-account"
    ) / ".private/live-config.json"
    config = read_private(path)
    if not BUNDLED_CODEX.is_file():
        raise SystemExit(
            "Install the supported ChatGPT desktop client with Codex CLI first."
        )
    if config["enabled"] and config["automatic_replies"]:
        raise SystemExit("Configure the writer before starting the assistant.")
    print(
        "This allows selected chat context to be processed by your cloud writer when you use the assistant."
    )
    if (
        input(f"Type AUTHORIZE {slot} to opt in for account {slot}: ")
        != f"AUTHORIZE {slot}"
    ):
        raise SystemExit("Cancelled.")
    model = input("Optional model ID (blank uses your CLI default): ").strip()
    if model and not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,79}", model):
        raise SystemExit("Invalid model ID.")
    config.update(model=model, cloud_processing_authorized=True)
    write_private(path, config)
    print("Writer configured. No worker was started.")


def dispatch_agent(remove=False):
    from queue_store import Store

    target = Path.home() / "Library/LaunchAgents" / (AGENT + ".plist")
    definition = dict(
        Label=AGENT,
        ProgramArguments=[str(PY), "-B", str(QUEUE / "scheduler.py")],
        WorkingDirectory=str(QUEUE),
        StartInterval=20,
        Umask=0o077,
    )
    if target.is_symlink() or (
        target.exists() and plistlib.loads(target.read_bytes()) != definition
    ):
        raise SystemExit("Unrecognized service definition.")
    domain = f"gui/{os.getuid()}"
    if remove:
        if target.exists():
            subprocess.run(
                ["/bin/launchctl", "bootout", domain, str(target)], check=True
            )
            target.unlink()
        return
    store = Store()
    if not store.get_setting("paused", True) or not store.get_setting(
        "headless_binding"
    ):
        raise SystemExit("Configure the recipient and pause schedules first.")
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists():
        with target.open("xb") as f:
            plistlib.dump(definition, f)
    subprocess.run(["/bin/launchctl", "bootstrap", domain, str(target)], check=True)
    print("Dispatcher installed. The queue remains paused.")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=[
            "install",
            "build",
            "init",
            "recipient",
            "writer",
            "dispatcher",
            "remove-dispatcher",
        ],
    )
    parser.add_argument("--account", type=int, choices=[1, 2], default=1)
    args = parser.parse_args()
    if args.command == "install":
        return install()
    for p in [BASE, APP, QUEUE]:
        if not p.is_dir():
            raise SystemExit("Install the integration first.")
        secure(p)
    if args.command == "build":
        return build()
    os.environ["CONVERSATION_ACCOUNT"] = "primary"
    sys.path[:0] = [str(APP), str(QUEUE)]
    if args.command == "init":
        initialize(number("Your WhatsApp number: "))
    elif args.command == "recipient":
        bind(number("Single approved recipient number: "))
    elif args.command == "writer":
        writer(args.account)
    else:
        dispatch_agent(args.command == "remove-dispatcher")


if __name__ == "__main__":
    main()
