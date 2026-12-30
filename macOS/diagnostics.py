"""Fixed local diagnostics for Nexus. Content comparisons are limited to selected duplicates and backup samples."""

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


def storage(home, status_only=False):
    rows = ["Local mirror · " + mirror(home)]
    status, data = run("/usr/bin/tmutil", "latestbackup", "-t")
    latest = re.findall(r"\d{4}-\d\d-\d\d-\d{6}", data)
    rows.append(
        "Time Machine · "
        + (max(latest) if status == 0 and latest else "latest backup unverified")
    )
    if status_only:
        return rows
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
    if task == "inspection":
        if __package__:
            from .inspections import inspect
        else:
            from inspections import inspect
        return inspect(request["folder"], request["mode"])
    if task == "dns_timing":
        begin = time.monotonic()
        code, output = run("/usr/bin/dscacheutil", "-q", "host", "-a", "name", "www.apple.com", timeout=4)
        return [str(round((time.monotonic()-begin)*1000, 1)) if not code and "address:" in output else "-1"]
    if task in ("care", "watch", "sensitive", "cleanup"):
        import json
        data = (care_snapshot(home, request.get("bundle", ""), request.get("probe") is True)
                if task == "care" else selected_tree(request.get("folder"), task))
        return [json.dumps(data)]
    if task == "restore_sample":
        return [restore_probe(request["file"])]
    if task == "cleanup_inventory":
        return cleanup_inventory(home)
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
    if task in ("storage", "backup_status"):
        return storage(home, status_only=task == "backup_status")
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


# Operations and Shield return bounded local records over the existing stdio pipe.
def care_snapshot(home, watched, probe):
    from collections import Counter

    now = time.time()
    crashes = Counter()
    sources = []
    for base in (home / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports")):
        try:
            for item in base.iterdir():
                if item.suffix in (".ips", ".crash") and not item.is_symlink():
                    if 0 <= now - item.stat().st_mtime <= 7 * 86400:
                        crashes[re.split(r"[-_]\d{4}-", item.stem)[0][:64]] += 1
            sources.append(base.name)
        except OSError:
            continue
    status, raw = run("/bin/ps", "-A", "-o", "pcpu=,rss=,comm=")
    processes = {}
    for line in raw.splitlines() if status == 0 else []:
        try:
            cpu, rss, path = line.strip().split(None, 2)
            name = Path(path).name[:72]
            values = processes.setdefault(name, [0, 0])
            values[0] += max(0, float(cpu))
            values[1] += max(0, int(rss))
        except (ValueError, OverflowError):
            continue
    # Round after grouping. Keep the leading CPU and memory users even when
    # a different workload dominates the combined ranking.
    processes = {name: [round(cpu), rss // 1024] for name, (cpu, rss) in processes.items()}
    heavy = dict(sorted(processes.items(), key=lambda p: (-max(p[1][0], p[1][1]/20), p[0]))[:20])
    for index in (0, 1):
        heavy.update(sorted(processes.items(), key=lambda p: (-p[1][index], p[0]))[:5])
    code, text = run("/usr/sbin/ioreg", "-arc", "AppleSmartBattery")
    battery = {}
    if code == 0:
        try:
            info = plistlib.loads(text.encode())[0]
            design = int(info.get("DesignCapacity", 0))
            full = int(info.get("AppleRawMaxCapacity", info.get("NominalChargeCapacity", 0)))
            if design and 0 < full <= design * 1.3:
                battery["health"] = min(round(full * 100 / design), 100)
            for source, key in (("CycleCount","cycles"),("CurrentCapacity","charge"),
                                ("IsCharging","charging"),("ExternalConnected","plugged")):
                if isinstance(info.get(source), int):
                    battery[key] = int(info[source])
        except (IndexError, KeyError, AttributeError, TypeError, ValueError, plistlib.InvalidFileException):
            pass
    for name in ("Jobdeck", "JobdeckEngine"):
        if name in processes:
            heavy[name] = processes[name]
    result = dict(crashes=dict(crashes.most_common(20)), crashSources=len(sources),
                  resources=heavy, battery=battery, grants=grants(watched) if watched else [])
    import hashlib
    status, tree = run("/usr/sbin/ioreg", "-a", "-l", "-p", "IOUSB")
    if status == 0:
        try:
            parsed = plistlib.loads(tree.encode())
            nodes = [parsed] if isinstance(parsed, dict) else list(parsed)
            devices = {}
            while nodes:
                node = nodes.pop()
                nodes.extend(node.get("IORegistryEntryChildren", []))
                if "idVendor" in node and "idProduct" in node:
                    key = (node["idVendor"], node["idProduct"],
                           node.get("USB Serial Number") or node.get("locationID"))
                    devices[hashlib.sha256(repr(key).encode()).hexdigest()] = str(
                        node.get("USB Product Name", "USB device"))[:60]
            result["usb"] = devices
        except (AttributeError, TypeError, ValueError, plistlib.InvalidFileException):
            pass
    if probe:
        # One fixed public endpoint, no user-supplied targets.
        _, report = run("/sbin/ping", "-n", "-c", "4", "-W", "1000", "www.apple.com", timeout=9)
        loss = re.search(r"([\d.]+)% packet loss", report)
        latency = re.search(r"=\s*[\d.]+/([\d.]+)/", report)
        if loss:
            result["loss"] = float(loss[1])
        if latency:
            result["latency"] = float(latency[1])
    return result


PRIVATE_NAME = re.compile(
    r"(^\.env(?:\.|$)|^id_(?:rsa|ed25519|ecdsa)|\.(?:p12|pfx|pem|key|kdbx|mobileprovision)$|"
    r"credential|password|secret|private.key|access.token|bank.statement|tax.return|"
    r"pay.?stub|passport|social.security|credit.card|financial|medical|insurance)", re.I
)


def selected_tree(folder, mode, now=None):
    """Metadata only except explicit duplicate comparisons of ordinary files."""
    import hashlib
    if not isinstance(folder, str) or not folder or not os.path.isabs(folder):
        raise ValueError("Select an absolute folder.")
    root = Path(folder)
    if root == Path("/") or root.resolve() != root or not root.is_dir():
        raise ValueError("Select an existing folder without symbolic links.")
    now = time.time() if now is None else now
    flags, pairs, stale, stamps = [], [], [], {}
    sizes, hashed, seen = {}, {}, set()
    partial, count, budget, total = False, 0, 256 * 1024**2, 0
    errors = []
    for parent, dirs, files, fd in os.fwalk(root, follow_symlinks=False, onerror=errors.append):
        dirs[:] = sorted(d for d in dirs if d not in (".git", ".Trash") and not d.endswith(".app"))
        for name in sorted(files):
            if count >= 12000:
                partial = True
                break
            count += 1
            try:
                meta = os.stat(name, dir_fd=fd, follow_symlinks=False)
                if not stat.S_ISREG(meta.st_mode):
                    continue
                rel = os.path.relpath(os.path.join(parent, name), root)
                marker = hashlib.sha256(os.fsencode(rel)).hexdigest()[:24]
                if mode == "watch":
                    stamps[marker] = f"{meta.st_ino}:{meta.st_size}:{meta.st_mtime_ns}"
                    continue
                if PRIVATE_NAME.search(name):
                    flags.append(("Shared read bits · " if meta.st_mode & 0o044 else "Check access · ") + rel)
                    continue
                if mode != "cleanup":
                    continue
                identity = (meta.st_dev, meta.st_ino)
                if identity in seen:
                    continue
                seen.add(identity)
                if meta.st_mtime < now - 90 * 86400 and not name.startswith("."):
                    stale.append(rel)
                if meta.st_size and meta.st_size <= 32 * 1024**2 and not name.startswith("."):
                    sizes.setdefault(meta.st_size, []).append((rel, identity, meta.st_mtime_ns))
            except OSError:
                partial = True
        if count >= 12000:
            partial = True
            break
    if mode == "cleanup":
        for size, entries in sorted(sizes.items(), reverse=True):
            if len(entries) < 2:
                continue
            for rel, identity, stamp in entries:
                if size > budget:
                    partial = True
                    continue
                budget -= size
                try:
                    p = root / rel
                    if p.resolve() != p:
                        continue
                    with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
                        m = os.fstat(f.fileno())
                        if not stat.S_ISREG(m.st_mode) or (m.st_dev, m.st_ino) != identity or m.st_size != size or m.st_mtime_ns != stamp:
                            continue
                        digest = hashlib.file_digest(f, "sha256").digest()
                        if os.fstat(f.fileno()).st_mtime_ns != stamp:
                            continue
                    if digest in hashed:
                        pairs.append(f"{rel} = {hashed[digest]}")
                        total += size
                    else:
                        hashed[digest] = rel
                except OSError:
                    partial = True
    return dict(flags=flags[:60], stale=stale[:50], pairs=pairs[:40], bytes=total,
                scanned=count, partial=bool(errors) or partial, stamps=stamps)


def cleanup_inventory(home):
    """Only report last-use metadata with an actual last-used date."""
    import datetime
    rows = []
    for app in sorted(Path("/Applications").glob("*.app"))[:120]:
        if app.is_symlink():
            continue
        code, raw = run("/usr/bin/mdls", "-raw", "-name", "kMDItemLastUsedDate", str(app), timeout=2)
        try:
            used = datetime.datetime.fromisoformat(raw.strip()).timestamp()
            if code == 0 and time.time() - used > 90 * 86400:
                rows.append("No use recorded in 90 days · " + app.name)
        except (ValueError, OverflowError):
            continue
    for suffix in ("Developer/Xcode/DerivedData","Caches/com.apple.dt.Xcode",
                   "Caches/org.swift.swiftpm","Caches/Homebrew"):
        path = home / "Library" / suffix
        if path.is_dir() and not path.is_symlink():
            status, raw = run("/usr/bin/du","-sk",str(path),timeout=10)
            if status == 0 and raw.split() and raw.split()[0].isdigit():
                rows.append(f"{suffix} · {int(raw.split()[0])//1024} MiB")
    return rows or ["No old application or cache measurements available."]


def restore_probe(path):
    """Restore a selected backup sample in isolation and compare every byte."""
    import tempfile
    p = Path(path)
    if not p.is_absolute() or p.resolve() != p or not p.is_file():
        raise ValueError("Reselect a regular backup file.")
    with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as src:
        before = os.fstat(src.fileno())
        if not stat.S_ISREG(before.st_mode) or not 0 < before.st_size <= 128 * 1024**2:
            raise ValueError("Choose a nonempty backup sample up to 128 MiB.")
        with tempfile.TemporaryDirectory(prefix="jobdeck-restore-") as folder:
            with open(Path(folder) / "sample", "x+b") as copy:
                remaining = before.st_size
                while remaining:
                    chunk = src.read(min(1048576, remaining))
                    if not chunk:
                        raise ValueError("Backup sample changed during read.")
                    copy.write(chunk)
                    remaining -= len(chunk)
                copy.flush()
                os.fsync(copy.fileno())
                copy.seek(0)
                src.seek(0)
                while chunk := copy.read(1048576):
                    if src.read(len(chunk)) != chunk:
                        raise ValueError("Restore comparison failed.")
                if src.read(1) or before.st_mtime_ns != os.fstat(src.fileno()).st_mtime_ns:
                    raise ValueError("Backup sample changed during test.")
    return f"Verified {before.st_size:,} bytes in an isolated restore. Temporary copy removed."
