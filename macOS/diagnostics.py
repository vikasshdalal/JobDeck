"""Fixed local diagnostics for Nexus. Never follow project symlinks or read file bodies."""

import os
import re
import plistlib
import stat
import subprocess
import time
from pathlib import Path


def run(*args, timeout=6):
    try:
        r = subprocess.run(
            args,
            capture_output=True,
            stdin=subprocess.DEVNULL,
            env={"LC_ALL": "C", "PATH": "/bin:/sbin:/usr/bin:/usr/sbin"},
            timeout=timeout,
        )
        return r.returncode, (r.stdout + r.stderr).decode(errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        return None, ""


def trust(name, home, automatic=False):
    scope, _, leaf = name.partition(" / ")
    folder = {"Mac": Path("/Applications"), "User": home / "Applications"}.get(scope)
    if not folder or "/" in leaf or not leaf.endswith(".app"):
        raise ValueError("Choose a listed application.")
    app = folder / leaf
    if folder.is_symlink() or app.is_symlink() or not app.is_dir():
        raise ValueError("Application unavailable or linked.")
    status, info = run("/usr/bin/codesign", "-dv", "--verbose=4", app)
    check, _ = run("/usr/bin/codesign", "--verify", "--strict", app, timeout=35)
    if automatic:
        team = next(
            (
                v.split("=", 1)[-1][:80]
                for v in info.splitlines()
                if v.startswith("TeamIdentifier=")
            ),
            "unidentified",
        )
        return [
            {0: "verified", None: "unavailable"}.get(check, "review")
            + " · team "
            + team
        ]
    allowed, policy = run(
        "/usr/sbin/spctl",
        "--assess",
        "--type",
        "execute",
        "--verbose=4",
        app,
        timeout=35,
    )
    rows = [
        "Signature integrity · "
        + {0: "verified", None: "unavailable"}.get(check, "verification failed"),
        "Gatekeeper · "
        + {0: "accepted", None: "unavailable"}.get(allowed, "acceptance unconfirmed"),
    ]
    if status == 0:
        rows.extend(
            line[:160]
            for line in info.splitlines()
            if line.startswith(
                ("Authority=", "TeamIdentifier=", "Identifier=", "Signature=")
            )
        )
    rows.extend(
        line[:160]
        for line in policy.splitlines()
        if line.startswith(("source=", "origin="))
    )
    rows.append(
        "Notarization · "
        + (
            "reported by Gatekeeper"
            if allowed == 0 and "source=Notarized Developer ID" in policy
            else "not established by this check"
        )
    )
    info_file = app / "Contents/Info.plist"
    try:
        if (
            info_file.is_symlink()
            or (app / "Contents").is_symlink()
            or not info_file.is_file()
            or info_file.stat().st_size > 4194304
        ):
            raise ValueError()
        with info_file.open("rb") as f:
            manifest = plistlib.load(f)
        permissions = sorted(
            key[2:-16]
            for key in manifest
            if key.startswith("NS") and key.endswith("UsageDescription")
        )
        rows.append(
            "Declared access purposes · "
            + (", ".join(permissions) or "none in main bundle")
        )
    except (OSError, ValueError, plistlib.InvalidFileException, TypeError):
        rows.append("Declared purposes unavailable")
    rows.append(
        "Declarations do not indicate granted permissions. Review current grants in System Settings."
    )
    bundle = next(
        (line[11:] for line in info.splitlines() if line.startswith("Identifier=")), ""
    )
    rows.extend(grants(bundle))
    return rows


def resources():
    status, data = run("/bin/ps", "-A", "-o", "pcpu=,rss=,comm=")
    rows = []
    for line in data.splitlines() if status == 0 else []:
        try:
            cpu, rss, name = line.strip().split(None, 2)
            rows.append((float(cpu), int(rss), Path(name).name[:65]))
        except ValueError:
            continue
    return [
        f"{n}  ·  {cpu:g}% CPU  ·  {rss // 1024} MiB"
        for cpu, rss, n in sorted(rows, reverse=True)[:5]
        + sorted(rows, key=lambda r: -r[1])[:5]
    ]


def mirror(home):
    files = list(
        (home / "Library/Logs/MacJobDashboard").glob(
            "local.macjobs.developer-to-onedrive-*.out.log"
        )
    )
    try:
        path = max(
            (p for p in files if not p.is_symlink() and p.is_file()),
            key=lambda p: p.stat().st_mtime,
        )
        with path.open("rb") as log:
            log.seek(max(0, os.fstat(log.fileno()).st_size - 65536))
            lines = log.read().decode(errors="replace").splitlines()
        for line in reversed(lines):
            match = re.match(
                r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d) (SUCCESS local mirror|Attempt \d+ failed|Scanning )",
                line,
            )
            if match:
                return match[1] + " · " + match[2].strip()
    except (ValueError, OSError):
        pass
    return "No recent readable local result"


def storage(home):
    rows = ["Local mirror · " + mirror(home)]
    status, data = run("/usr/bin/tmutil", "latestbackup", "-t")
    latest = re.findall(r"\d{4}-\d\d-\d\d-\d{6}", data)
    rows.append(
        "Time Machine · "
        + (max(latest) if status == 0 and latest else "latest backup unverified")
    )
    code, info = run("/usr/bin/tmutil", "status")
    rows.append(
        "Backup activity · "
        + (
            "running"
            if "Running = 1" in info
            else "idle"
            if "Running = 0" in info
            else "unavailable"
        )
    )
    for label, rel in [
        ("Derived Data", "Developer/Xcode/DerivedData"),
        ("Archives", "Developer/Xcode/Archives"),
        ("Simulator data", "Developer/CoreSimulator/Devices"),
        ("Xcode cache", "Caches/com.apple.dt.Xcode"),
        ("Docker data", "Containers/com.docker.docker/Data/vms"),
    ]:
        folder = home / "Library" / rel
        status, text = (
            run("/usr/bin/du", "-sk", folder, timeout=12)
            if folder.is_dir()
            else (None, "")
        )
        size = (
            f"{int(text.split()[0]) / 1048576:.2f} GiB"
            if status == 0 and text.split()
            else "unavailable"
        )
        rows.append(label + " · " + size)
    status, devices = run("/usr/bin/xcrun", "simctl", "list", "devices", timeout=10)
    rows.append(
        f"Simulators · {devices.count('(Booted)')} booted · {devices.count('(Shutdown)')} shut down"
        if status == 0
        else "Simulator status unavailable"
    )
    return rows


def inventory(home):
    root = home / "Developer"
    names = {
        ".env",
        ".npmrc",
        ".netrc",
        "credentials.json",
        "id_ed25519",
        "id_rsa",
        "auth.token",
        "queue.sqlite3",
    }
    folders = {".private", ".runtime", ".ssh", ".aws"}
    start = time.monotonic()
    large = []
    sensitive = []
    count = 0
    errors = []
    if not root.is_symlink():
        for base, dirs, files in os.walk(root, onerror=errors.append):
            if time.monotonic() - start > 18 or count >= 300000:
                errors.append("limit")
                break
            for name in files + [d for d in dirs if d in folders]:
                path = Path(base) / name
                try:
                    meta = path.lstat()
                except OSError as e:
                    errors.append(e)
                    continue
                count += 1
                if stat.S_ISLNK(meta.st_mode):
                    continue
                if (
                    name in names | folders
                    or name.startswith(".env.")
                    or name.endswith((".p12", ".key", ".pfx", ".pem"))
                ):
                    sensitive.append(str(path.relative_to(root)))
                if stat.S_ISREG(meta.st_mode) and meta.st_size >= 100 * 1024**2:
                    large.append((meta.st_size, str(path.relative_to(root))))
    rows = [
        f"{count:,} entries checked · {len(sensitive)} sensitive name matches · {len(large)} files ≥ 100 MiB"
        + (" · partial scan" if errors or not count else "")
    ]
    rows.extend(
        f"{size / 1024**3:.2f} GiB  ·  {path}"
        for size, path in sorted(large, reverse=True)[:15]
    )
    return rows + ["Review  ·  " + path for path in sorted(sensitive)[:60]]


def diagnostics(request):
    home = Path.home()
    task = request.get("task")
    if task in ("flows", "atlas"):
        code, raw = run("/usr/sbin/lsof", "-nP", "-iTCP", "-iUDP", "-FpcPn")
        if code != 0:
            raise ValueError("Network snapshot unavailable")
        if task == "atlas":
            return atlas(raw, home / ".local/share/mac-job-dashboard/regions.sqlite")
        return flows(raw)
    if task == "cloud":
        return cloud_inventory(home)
    if task == "signature":
        return trust(request["app"], home, True)
    if task == "trust":
        return trust(request["app"], home)
    if task == "resources":
        return resources()
    if task == "inventory":
        return inventory(home)
    if task == "storage":
        return storage(home)
    raise ValueError("Unknown diagnostic.")


def flows(raw):
    import ipaddress
    from collections import Counter

    counts = Counter()
    name = ""
    protocol = ""
    for line in raw.splitlines():
        if line.startswith("c"):
            name = "".join(c for c in line[1:60] if c.isprintable())
        elif line.startswith("P"):
            protocol = line[1:]
        elif (
            name
            and protocol in ("TCP", "UDP")
            and line.startswith("n")
            and "->" in line
        ):
            addr, _, port = line.split("->")[-1].rpartition(":")
            try:
                ip = ipaddress.ip_address(addr.strip("[]").split("%")[0])
                ip = getattr(ip, "ipv4_mapped", None) or ip
                if ip.is_loopback or not port.isdigit():
                    continue
                counts[
                    (name, "external" if ip.is_global else "local", protocol, port)
                ] += 1
            except ValueError:
                continue
    return [
        f"{app}  ·  {scope}  ·  {proto} {port}  ·  {count}"
        for (app, scope, proto, port), count in sorted(counts.items())[:300]
    ]


def cloud_inventory(home):
    # Metadata only. A matching local file-provider entry does not prove remote upload.
    source = home / "Developer"
    target = home / "Library/CloudStorage/OneDrive-Personal/Developer"
    if source.is_symlink() or target.is_symlink() or not target.is_dir():
        return ["OneDrive Developer location unavailable."]
    started = time.monotonic()
    totals = dict(checked=0, matched=0, changed=0, missing=0, sensitive=0)
    errors = []
    examples = []
    for base, folders, names in os.walk(source, onerror=errors.append):
        if time.monotonic() - started > 25 or totals["checked"] >= 150000:
            errors.append("limit")
            break
        relative = Path(base).relative_to(source)
        remote = target / relative
        if remote.is_symlink():
            folders.clear()
            errors.append("link")
            continue
        for name in names:
            local = Path(base) / name
            try:
                item = local.lstat()
                if not stat.S_ISREG(item.st_mode):
                    continue
                totals["checked"] += 1
                try:
                    other = (remote / name).lstat()
                    flag = (
                        "matched"
                        if stat.S_ISREG(other.st_mode) and other.st_size == item.st_size
                        else "changed"
                    )
                except FileNotFoundError:
                    flag = "missing"
                totals[flag] += 1
                if flag == "matched" and (
                    name
                    in {
                        "auth.token",
                        ".env",
                        ".npmrc",
                        ".netrc",
                        "credentials.json",
                        "id_ed25519",
                        "id_rsa",
                        "queue.sqlite3",
                    }
                    or name.endswith((".p12", ".key", ".pfx", ".pem"))
                    or name.startswith(".env.")
                ):
                    totals["sensitive"] += 1
                    if len(examples) < 20:
                        examples.append(str(relative / name))
            except OSError as e:
                errors.append(e)
    return [
        f"{totals['checked']:,} checked · {totals['matched']:,} equal size · {totals['changed']:,} changed · {totals['missing']:,} missing"
        + (" · partial" if errors else ""),
        f"{totals['sensitive']} sensitive filenames with matching OneDrive entries. Compare remote metadata before inferring upload.",
    ] + examples


def grants(bundle):
    """Respect TCC and show only records for the explicitly selected app."""
    try:
        import sqlite3
    except ImportError:
        return ["Grants unavailable. Review in Privacy & Security."]
    if not re.fullmatch(r"[\w.-]{1,180}", bundle):
        return []
    result = []
    for base, scope in [(Path.home(), "User"), (Path("/"), "System")]:
        db = base / "Library/Application Support/com.apple.TCC/TCC.db"
        try:
            with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1) as con:
                rows = con.execute(
                    "SELECT DISTINCT service,auth_value FROM access WHERE client=? AND client_type=0",
                    (bundle,),
                ).fetchall()
                if not rows:
                    result.append(scope + " grants · no visible records")
                for service, flag in rows:
                    result.append(
                        scope
                        + " · "
                        + service.removeprefix("kTCCService")
                        + " · "
                        + {0: "denied", 2: "allowed", 3: "limited"}.get(flag, "unknown")
                    )
        except sqlite3.Error:
            result.append(
                scope + " grants · protected by macOS. Review in Privacy & Security."
            )
    return result


def atlas(raw, index):
    """Return aggregate counts only. Never save or emit peer addresses."""
    import ipaddress
    import sqlite3
    from collections import Counter

    peers = Counter()
    for line in raw.splitlines():
        if not line.startswith("n") or "->" not in line:
            continue
        host, _, port = line.rsplit("->", 1)[1].rpartition(":")
        try:
            ip = ipaddress.ip_address(host.strip("[]").split("%")[0])
        except ValueError:
            continue
        ip = getattr(ip, "ipv4_mapped", None) or ip
        if port.isdigit() and ip.is_global and not ip.is_multicast:
            peers[ip] += 1
    total = sum(peers.values())
    regions = Counter()
    if not index.is_file() or index.is_symlink():
        return [f"{total} external · no offline index · all unmapped"]
    db = sqlite3.connect(index.as_uri() + "?mode=ro&immutable=1", uri=True)
    try:
        db.execute("PRAGMA trusted_schema=OFF")
        bits = sorted((b for b, in db.execute("SELECT DISTINCT bits FROM regions")), reverse=True)
        for ip, count in peers.items():
            for prefix in bits:
                if not 0 <= prefix <= ip.max_prefixlen:
                    continue
                network = ipaddress.ip_network((ip, prefix), strict=False)
                row = db.execute(
                    "SELECT lat,lon FROM regions WHERE network=? AND bits=?",
                    (network.network_address.packed, prefix),
                ).fetchone()
                if row:
                    regions[row] += count
                    break
    finally:
        db.close()
    unknown = total - sum(regions.values())
    return [f"{total} external · {len(regions)} regions · {unknown} unmapped"] + [
        f"{lat},{lon},{count}" for (lat, lon), count in regions.most_common()
    ]
