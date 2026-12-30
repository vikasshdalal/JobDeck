"""Bounded, user-initiated read-only checks. Never execute project code or echo matches."""
from collections import Counter
import os
from pathlib import Path
import re
import stat
import time

RISK = {
    "private material": rb"-----BEGIN (?:\w+ )?PRIVATE KEY-----",
    "token": rb"(?:gh[pousr]_|github_pat_|sk-(?:proj-)?|xox[baprs]-|AKIA)[A-Za-z0-9_-]{16,}",
    "credential assignment": rb"""(?im)\b(?:password|api[_-]?key|secret|access_token)\b\s*[:=]\s*['"]?[\w./+=-]{8,}""",
    "authorization header": rb"(?i)\bauthorization\s*:\s*(?:bearer|basic)\s+[^\s]{8,}",
    "embedded credentials": rb"(?i)\b(?:https?|postgres(?:ql)?|mysql|mongodb(?:\+srv)?)://[^/\s:@]{1,128}:[^/\s@]{1,256}@",
    "email": rb"[\w.+-]{1,64}@[\w.-]{1,190}\.[A-Za-z]{2,}",
    "absolute home": rb"/Users/[A-Za-z0-9._-]+/",
    "possible phone": rb"(?<![0-9])\+[1-9][0-9]{8,14}\b",
    "signing team": rb"DEVELOPMENT_TEAM\s*=\s*\w+",
}
RULES = [(label, re.compile(pattern)) for label, pattern in RISK.items()]
SECRET = re.compile(r"(^\.env(?:\.|$)|^id_(?:rsa|ed25519|ecdsa|dsa)|^\.(?:netrc|npmrc|pypirc|git-credentials)$|credential|secret|password|"
                    r"\.(?:key|pem|p12|pfx|kdbx|mobileprovision|sqlite3?|db|log)$)", re.I)
MANIFESTS = {"package.json": ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "npm-shrinkwrap.json"],
             "pyproject.toml": ["uv.lock", "poetry.lock", "pdm.lock"],
             "Package.swift": ["Package.resolved"], "Cargo.toml": ["Cargo.lock"],
             "Pipfile": ["Pipfile.lock"], "composer.json": ["composer.lock"],
             "Gemfile": ["Gemfile.lock"], "go.mod": ["go.sum"]}
EXTENSIONS = {
    ".dmg": "Installers", ".pkg": "Installers", ".zip": "Archives", ".gz": "Archives",
    ".mov": "Video", ".mp4": "Video", ".png": "Images", ".jpg": "Images",
    ".pdf": "Documents", ".docx": "Documents", ".csv": "Data", ".xlsx": "Data",
}


def read_small(path, ceiling):
    if path.resolve() != path:
        raise ValueError("linked")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size > ceiling:
            raise ValueError("unsupported")
        data = stream.read(ceiling + 1)
        if len(data) > ceiling or len(data) != info.st_size:
            raise ValueError("changed")
        return data


def inspect(folder, mode):
    root = Path(folder)
    if mode not in ("release", "personal", "cloud", "developer", "downloads"):
        raise ValueError("Select a review type.")
    if not root.is_absolute() or root.resolve() != root or not root.is_dir() or root == Path("/"):
        raise ValueError("Choose a local folder without links.")
    findings, total, checked, spent = [], 0, 0, 0
    skipped = Counter()
    categories = Counter()
    downloads = []
    sizes = Counter()
    old_bytes = old_count = 0
    now = time.time()
    deadline = time.monotonic() + 25
    queue = [root]
    partial = False

    def flag(label, path):
        nonlocal partial
        if len(findings) >= 120:
            partial = True
            return
        categories[label] += 1
        # Keep names on one visual line. Avoid echoing credentials or identifiers
        # in names, even when there was no read of file contents.
        parts = []
        for item in path.relative_to(root).parts:
            value = "".join(c if c.isprintable() else "?" for c in item)
            if any(pattern.search(os.fsencode(item)) for _, pattern in RULES):
                value = "[redacted name]"
            parts.append(value)
        findings.append(f"{label} · {('/'.join(parts) or '.')[:220]}")

    while queue and not partial:
        current = queue.pop()
        if time.monotonic() >= deadline or total >= 12000 or len(findings) >= 120:
            partial = True
            break
        try:
            if current.resolve() != current:
                skipped["linked folders"] += 1
                continue
            if mode == "developer":
                repo = current / ".git"
                if not repo.is_symlink() and repo.is_dir():
                    try:
                        head = read_small(repo / "HEAD", 2048)
                        flag("Git branch checked out" if head.startswith(b"ref: refs/heads/")
                             else "Review detached or unusual Git HEAD", current)
                        for marker in ("MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "index.lock"):
                            if (repo / marker).exists():
                                flag("Git operation or lock present", repo / marker)
                    except (OSError, ValueError):
                        flag("Git metadata unreadable", current)
                for file, locks in MANIFESTS.items():
                    if not (current / file).is_symlink() and (current / file).is_file():
                        locked = any(not (current / f).is_symlink() and (current / f).is_file() for f in locks)
                        flag("Dependency lock present" if locked else "No adjacent lock found", current / file)
                for log in ("build.log", "test.log"):
                    if not (current / log).is_symlink() and (current / log).is_file():
                        try:
                            if re.search(rb"(?im)(build failed|error:|^failed\b)", read_small(current / log, 262144)):
                                flag("Failure cue in build or test log", current / log)
                        except (OSError, ValueError):
                            skipped["unreadable logs"] += 1
            with os.scandir(current) as entries:
                for entry in entries:
                    if total >= 12000 or time.monotonic() >= deadline or len(findings) >= 120:
                        partial = True
                        break
                    total += 1
                    path = Path(entry.path)
                    try:
                        info = entry.stat(follow_symlinks=False)
                        if stat.S_ISLNK(info.st_mode):
                            skipped["links"] += 1
                            if mode == "release":
                                flag("Linked path excluded", path)
                            continue
                        if stat.S_ISDIR(info.st_mode):
                            if entry.name in (".git", ".ssh", ".aws", ".venv", "node_modules",
                                              "__pycache__", "DerivedData", "dist", "build") or path.suffix in (".app", ".bundle", ".photoslibrary"):
                                skipped["excluded folders"] += 1
                                if mode == "release":
                                    flag("Excluded directory · review packaging", path)
                            elif mode != "downloads":
                                if mode == "cloud" and info.st_mode & 0o022:
                                    flag("Folder writable by group or others", path)
                                queue.append(path)
                            else:
                                skipped["subfolders"] += 1
                            continue
                        if not stat.S_ISREG(info.st_mode):
                            skipped["special files"] += 1
                            continue
                        if mode == "developer":
                            continue
                        if mode == "downloads":
                            if entry.name.startswith("."):
                                skipped["hidden"] += 1
                                continue
                            age = max(0, int((now - info.st_mtime) // 86400))
                            label = EXTENSIONS.get(path.suffix.lower(), "Review")
                            sizes[label] += info.st_size
                            if age >= 60:
                                old_bytes += info.st_size
                                old_count += 1
                            downloads.append((age >= 60, info.st_size, age, label, path))
                            continue
                        if SECRET.search(entry.name):
                            flag("Sensitive filename", path)
                            skipped["sensitive names"] += 1
                            continue
                        if mode == "cloud":
                            if info.st_mode & 0o022:
                                flag("File writable by group or others", path)
                            if info.st_mode & 0o044:
                                flag("Group or other read bits", path)
                            if path.suffix.lower() in (".icloud", ".webloc", ".url"):
                                flag("Placeholder or sharing link", path)
                            checked += 1
                            continue
                        if info.st_nlink != 1:
                            skipped["multiple links"] += 1
                            continue
                        if info.st_size > 524288:
                            skipped["over 512 KiB"] += 1
                            continue
                        remaining = 16 * 1024**2 - spent
                        if info.st_size > remaining:
                            skipped["read budget"] += 1
                            continue
                        data = read_small(path, min(524288, remaining))
                        spent += len(data)
                        if b"\x00" in data:
                            skipped["binary"] += 1
                            continue
                        checked += 1
                        for label, pattern in RULES:
                            if pattern.search(data):
                                flag(label, path)
                    except (OSError, ValueError, RuntimeError):
                        skipped["unreadable or changed"] += 1
        except (OSError, RuntimeError):
            skipped["unreadable folders"] += 1
    details = []
    if mode == "downloads":
        details.append(f"Files aged 60 days or more · {old_count} · {old_bytes / 2**20:.1f} MiB logical size")
        details.extend(f"{key} · {size / 2**20:.1f} MiB" for key, size in sizes.most_common())
        for _, size, age, label, path in sorted(downloads, reverse=True)[:120]:
            flag(f"{age}d · {size / 2**20:.1f} MiB → {label}", path)
        if len(downloads) > 120:
            details.append(f"Showing 120 of {len(downloads)} files, older items first, then largest.")
    elif categories:
        details.append(" · ".join(f"{key} ×{n}" for key, n in categories.most_common()))
    if skipped:
        details.append("Skipped · " + " · ".join(f"{k} {n}" for k, n in skipped.most_common()))
    summary = f"{total} entries · {sum(skipped.values())} skipped · {len(findings)} observations"
    if mode in ("personal", "release"):
        summary += f" · {checked} text files read · {spent / 2**20:.1f} of 16 MiB sampled"
    if partial:
        summary += " · limit reached"
    if not findings:
        details.append("No observations in the reviewed portion. Check coverage before relying on it.")
    return [summary, "Review exclusions manually. No files or permissions were changed."] + details + findings
