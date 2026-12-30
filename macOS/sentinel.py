"""Local observations only. No network requests, privilege changes or secret reads."""

import hashlib
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import time


def command(*args):
    try:
        r = subprocess.run(
            args,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            env={
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "LC_ALL": "C",
                "HOME": str(Path.home()),
            },
            timeout=6,
        )
        if r.returncode == 0:
            return r.stdout.decode("utf8", "replace").strip()
    except (OSError, subprocess.TimeoutExpired):
        pass
    return None


def clean(value):
    return "".join(c for c in value if c.isprintable() and c not in "\r\n")[:128]


def finding(key, group, title, status, evidence, advice, target="", details=()):
    return dict(
        id=key,
        category=group,
        title=title,
        status=status,
        evidence=evidence,
        advice=advice,
        target=target,
        details=list(details)[:200],
    )


def protection(key, title, args, yes, no, advice, target, risk="high"):
    output = command(*args)
    if output and re.fullmatch(yes, output, re.I):
        state, note = "ok", output
    elif output and re.fullmatch(no, output, re.I):
        state, note = risk, output
    else:
        state, note = "unknown", "macOS did not return a recognized status."
    return finding(key, "Mac", title, state, note, advice, target)


def system_checks():
    yield protection(
        "firewall",
        "Application firewall",
        ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"],
        r"Firewall is enabled.*\(State = [12]\)",
        r"Firewall is disabled.*\(State = 0\)",
        "Review incoming connections under Network → Firewall. Enable the firewall and allow only services you need. Check remote access dependencies first.",
        "firewall",
    )
    yield protection(
        "filevault",
        "FileVault",
        ["/usr/bin/fdesetup", "status"],
        r"FileVault is On\.?",
        r"FileVault is Off\.?",
        "Check Privacy & Security → FileVault. Store the recovery key separately before relying on disk protection.",
        "privacy",
    )
    yield protection(
        "sip",
        "System Integrity Protection",
        ["/usr/bin/csrutil", "status"],
        r"System Integrity Protection status: enabled\.?",
        r"System Integrity Protection status: disabled\.?",
        "Investigate disabled or custom protection with your administrator or Apple Support. Changes may require macOS Recovery.",
        "sip",
    )
    yield protection(
        "gatekeeper",
        "Gatekeeper",
        ["/usr/sbin/spctl", "--status"],
        "assessments enabled",
        "assessments disabled",
        "Review app download protections in Privacy & Security. Investigate any unexpected exceptions.",
        "privacy",
    )
    yield protection(
        "updates",
        "Automatic update checks",
        ["/usr/sbin/softwareupdate", "--schedule"],
        r"Automatic checking for updates is turned on\.?",
        r"Automatic checking for updates is turned off\.?",
        "Check General → Software Update for pending fixes. This checks the schedule only. It does not query Apple's servers or certify patch level.",
        "updates",
        "review",
    )
    for key, title in (
        ("CriticalUpdateInstall", "Automatic security data installation"),
        ("AutomaticDownload", "Automatic update downloads"),
    ):
        output = command(
            "/usr/bin/defaults",
            "read",
            "/Library/Preferences/com.apple.SoftwareUpdate",
            key,
        )
        yield finding(
            key,
            "Mac",
            title,
            {"1": "ok", "0": "review"}.get(output, "unknown"),
            {
                "1": "The system preference is enabled.",
                "0": "The system preference is disabled.",
            }.get(output, "No explicit setting was available."),
            "Review automatic update options and background security improvements. A preference alone does not verify installed updates.",
            "updates",
        )
    guest = command(
        "/usr/bin/defaults",
        "read",
        "/Library/Preferences/com.apple.loginwindow",
        "GuestEnabled",
    )
    yield finding(
        "guest",
        "Mac",
        "Guest login",
        {"0": "ok", "1": "review"}.get(guest, "unknown"),
        {"0": "Guest login is disabled.", "1": "Guest login is enabled."}.get(
            guest, "Guest login could not be verified."
        ),
        "Check Users & Groups for guest access and accounts you no longer recognize.",
        "users",
    )


def listeners(raw):
    if not raw:
        return None
    rows = set()
    name = ""
    for line in raw.splitlines():
        if line.startswith("p"):
            name = ""
        if line.startswith("c"):
            name = clean(line[1:])
        if line.startswith("n"):
            host, _, port = line[1:].rpartition(":")
            if not name or not host or not port.isdigit() or not 0 < int(port) <= 65535:
                return None
            local = (
                host == "[::1]"
                or host.startswith("127.")
                or host.startswith("[::ffff:127.")
            )
            rows.add((name, int(port), local))
    return sorted(rows) or None


def network_checks():
    rows = listeners(command("/usr/sbin/lsof", "-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"))
    other = [(name, port) for name, port, local in rows or [] if not local]
    visible = sorted({f"{name}  ·  TCP {port}" for name, port in other})
    hint = "Only processes visible to your user are included. A listening socket does not prove internet reachability. Check Sharing and Firewall before restricting a service."
    yield finding(
        "listeners",
        "Network",
        "Network listeners",
        "unknown" if rows is None else "review" if visible else "ok",
        "Listener data unavailable."
        if rows is None
        else f"{len(visible)} visible service and port pairs listen beyond this Mac’s loopback interface.",
        hint,
        "sharing",
        visible,
    )
    remote = [
        f"{n}  ·  TCP {p}"
        for n, p in other
        if p in {22, 445, 3283, 5900, 5988, 5989}
        or n in {"sshd", "ARDAgent", "screensharingd"}
    ]
    yield finding(
        "remote",
        "Network",
        "Remote access & sharing",
        "unknown" if rows is None else "review" if remote else "ok",
        "Listener data unavailable."
        if rows is None
        else "Review the remote or sharing services listed below."
        if remote
        else "No matching remote service in the visible TCP listeners.",
        "Check Remote Management, Remote Login, Screen Sharing and File Sharing under General → Sharing. Confirm the allowed users. "
        + hint,
        "sharing",
        remote,
    )
    old = [
        f"{n}  ·  TCP {p}" for n, p, _ in rows or [] if p in (8765, 8767, 8768, 8771)
    ]
    yield finding(
        "retired",
        "Network",
        "Retired dashboard ports",
        "review" if old else "ok" if rows else "unknown",
        "A former dashboard port is in use."
        if old
        else "No visible listeners on 8765, 8767, 8768 or 8771."
        if rows
        else "Listener data unavailable.",
        "Check the process identity in Activity Monitor. An unrelated app may have reused a port.",
        "activity",
        old,
    )
    bridge = [(n, p, l) for n, p, l in rows or [] if p in (8769, 8770)]
    exposed = any(not l for _, _, l in bridge)
    paired = {(n, p) for n, p, _ in bridge} == {
        ("headless-bridge", 8769),
        ("second-bridge", 8770),
    }
    yield finding(
        "bridges",
        "WhatsApp",
        "WhatsApp bridge listeners",
        "unknown" if not rows else "high" if exposed else "ok" if paired else "review",
        "Listener data unavailable."
        if not rows
        else "A bridge port is listening beyond loopback."
        if exposed
        else "Both expected processes listen on loopback only."
        if paired
        else "One or both expected local listeners could not be confirmed.",
        "Verify both identities and links under WhatsApp → Bridge. Listener checks do not verify pairing or authenticate a process.",
        "whatsapp",
        [
            f"{n}  ·  {p}  ·  " + ("loopback" if local else "network")
            for n, p, local in bridge
        ],
    )
    active = command("/usr/sbin/lsof", "-nP", "-iTCP", "-sTCP:ESTABLISHED", "-Fcn")
    names = set()
    name = ""
    for line in (active or "").splitlines():
        if line.startswith("c"):
            name = clean(line[1:])
        if name and line.startswith("n") and "->" in line:
            peer = line.split("->")[-1].rpartition(":")[0]
            if (
                peer
                and peer != "[::1]"
                and not peer.startswith(("127.", "[::ffff:127."))
            ):
                names.add(name)
    yield finding(
        "connections",
        "Network",
        "Active TCP connections",
        "info" if active else "unknown",
        f"{len(names)} visible process names with non-loopback peers."
        if active
        else "No connection data available.",
        "This snapshot includes local-network traffic. It cannot establish direction or trust. Peer addresses are discarded. Review unfamiliar processes in Activity Monitor.",
        "activity",
        sorted(names),
    )


def applications(home):
    marks, partial = {}, False
    for folder, scope in [
        (Path("/Applications"), "Mac"),
        (home / "Applications", "User"),
    ]:
        try:
            for item in folder.iterdir():
                if item.suffix.lower() != ".app":
                    continue
                meta = item.lstat()
                marks[scope + " / " + clean(item.name)] = (
                    f"{meta.st_ino}-{meta.st_ctime_ns}"
                )
        except FileNotFoundError:
            continue
        except OSError:
            partial = True
    return finding(
        "applications",
        "Apps",
        "Installed applications",
        "unknown" if partial or not marks else "info",
        f"{len(marks)} app bundles observed in the two top-level Applications folders."
        + (" Partial access." if partial else ""),
        "Review unexpected installations and replacements. Folder metadata cannot verify app contents, signatures or permissions. Check Reviews for access settings.",
        "applications",
        sorted(marks),
    ), marks


def startup(home):
    marks, labels, writable = {}, [], []
    incomplete = False
    for folder, group in [
        (home / "Library/LaunchAgents", "User"),
        (Path("/Library/LaunchAgents"), "Shared"),
        (Path("/Library/LaunchDaemons"), "Daemon"),
    ]:
        try:
            for p in sorted(folder.iterdir()):
                if p.suffix != ".plist":
                    continue
                key = group + " / " + clean(p.name)
                info = p.lstat()
                if stat.S_ISLNK(info.st_mode) or info.st_mode & 0o022:
                    writable.append(key)
                if not stat.S_ISREG(info.st_mode) or info.st_size > 1024 * 1024:
                    incomplete = True
                    continue
                # Metadata is sufficient to detect replacement or modification.
                marks[key] = f"{info.st_ino}-{info.st_ctime_ns}-{info.st_size}"
                labels.append(key)
        except FileNotFoundError:
            continue
        except OSError:
            incomplete = True
    cron = command("/usr/bin/crontab", "-l")
    if cron is not None:
        marks["User / crontab"] = hashlib.sha256(cron.encode()).hexdigest()
    row = finding(
        "startup",
        "Apps",
        "Background jobs",
        "review" if writable else "unknown" if incomplete or not labels else "info",
        f"{len(labels)} launch files observed. "
        + ("Crontab tracked." if cron is not None else "No readable crontab.")
        + (f" {len(writable)} shared-write or linked entries." if writable else "")
        + (" Partial access." if incomplete else ""),
        "Review new or modified entries under Jobs and General → Login Items & Extensions. The first inventory establishes a baseline. Startup file metadata cannot determine whether a job is trustworthy.",
        "login",
        ["Inspect  ·  " + s for s in writable] + labels,
    )
    return row, marks


def permissions(home):
    repos = home / ".local/share/mac-job-dashboard/integrations"
    root = repos / "WhatsAppConversationAssistant/.private"
    paths = []
    for name, p in (
        ("First account", root),
        ("Second account", root / "second-account/.private"),
    ):
        paths.extend(
            [
                (name, p),
                (name + " bridge", p / "headless"),
                (name + " authorization", p / "headless/auth.token"),
            ]
        )
    runtime = repos / "WhatsAppScheduler/.runtime"
    paths.extend(
        [("Scheduler", runtime), ("Schedule database", runtime / "queue.sqlite3")]
    )
    for group, key, title, items in (
        ("WhatsApp", "sessions", "WhatsApp storage permissions", paths),
        (
            "Apps",
            "jobstore",
            "Jobdeck storage permissions",
            [("Job settings", home / ".local/share/mac-job-dashboard")],
        ),
    ):
        problems, missing = [], []
        for label, path in items:
            try:
                m = path.lstat()
                if (
                    m.st_uid != os.getuid()
                    or m.st_mode & 0o077
                    or stat.S_ISLNK(m.st_mode)
                ):
                    problems.append(label + "  ·  inspect owner or mode")
            except OSError:
                missing.append(label + "  ·  unavailable")
        yield finding(
            key,
            group,
            title,
            "high" if problems else "unknown" if missing else "ok",
            f"{len(items) - len(problems) - len(missing)} of {len(items)} expected locations have owner-only Unix permissions.",
            "Review ownership, shared access and backups. This check inspects metadata only. It does not read private contents or verify extended ACLs.",
            "whatsapp" if group == "WhatsApp" else "settings",
            problems + missing,
        )


def developer(home):
    root = home / "Developer"
    count = broad = 0
    partial = False
    try:
        for project in root.iterdir():
            if project.is_symlink() or not project.is_dir():
                continue
            for p in project.iterdir():
                if p.name in (
                    ".env",
                    ".npmrc",
                    ".netrc",
                    "credentials.json",
                    "id_ed25519",
                    "id_rsa",
                    "auth.token",
                ) or p.name.endswith((".p12", ".key", ".pfx")):
                    m = p.lstat()
                    if stat.S_ISREG(m.st_mode):
                        count += 1
                        broad += bool(m.st_mode & 0o077)
    except OSError:
        partial = True
    yield finding(
        "dev",
        "Data",
        "Developer file permissions",
        "review" if broad else "unknown" if partial else "info",
        f"{count} sensitive-looking filenames at project roots. {broad} have group or other permission bits."
        + (" Partial or unavailable inventory." if partial else ""),
        "Review environment files and private keys at project roots. Check repository exclusions and permissions. Only filenames and modes are checked. Contents and nested projects are outside this check.",
        "developer",
    )
    services = home / ".local/share/mac-job-dashboard/integrations"
    known = [
        services / "WhatsAppConversationAssistant/.private",
        services / "WhatsAppScheduler/.runtime",
    ]
    present = sum(p.is_dir() for p in known)
    configured = False
    try:
        configured = any(
            (home / "Library/LaunchAgents").glob(
                "local.macjobs.developer-to-onedrive-*.plist"
            )
        )
    except OSError:
        pass
    yield finding(
        "mirror",
        "Data",
        "Developer mirror & cloud access",
        "review" if configured and present else "unknown",
        f"Developer mirror job found. {present} private WhatsApp folders are outside the default mirror."
        if configured
        else "Expected mirror job could not be confirmed.",
        "The Developer mirror can include hidden files, sessions and credentials. Review OneDrive sharing links, account access and exclusions. Local paths cannot prove upload or public exposure. Do not delete the mirror as a security fix.",
        "developer",
    )


def backups():
    try:
        with open("/Library/Preferences/com.apple.TimeMachine.plist", "rb") as f:
            data = plistlib.load(f)
        dates = [
            dt
            for d in data.get("Destinations", [])
            for dt in d.get("SnapshotDates", [])
            if hasattr(dt, "timestamp")
        ]
        if dates:
            from datetime import timezone

            age = time.time() - max(
                dt.replace(tzinfo=timezone.utc).timestamp() for dt in dates
            )
            if age >= 0:
                return finding(
                    "backup",
                    "Data",
                    "Time Machine history",
                    "review" if age > 7 * 86400 else "info",
                    f"Newest recorded snapshot is {int(age / 3600)} hours old.",
                    "Confirm the backup destination, encryption and a recent restore. A recorded snapshot alone does not verify recoverability.",
                    "backup",
                )
    except (
        OSError,
        ValueError,
        TypeError,
        AttributeError,
        plistlib.InvalidFileException,
    ):
        pass
    return finding(
        "backup",
        "Data",
        "Time Machine history",
        "unknown",
        "No readable local snapshot history.",
        "Open General → Time Machine. Confirm the most recent successful backup and encryption. Check another backup provider separately if applicable.",
        "backup",
    )


def assess(full=True):
    home = Path.home()
    startup_row, marks = startup(home)
    apps, app_marks = applications(home)
    marks.update(app_marks)
    rows = [startup_row, apps, *network_checks(), *permissions(home)]
    if full:
        rows.extend(system_checks())
        rows.extend(developer(home))
        rows.append(backups())
    return {"findings": rows, "marks": marks, "full": full}
