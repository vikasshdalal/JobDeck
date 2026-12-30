"""Bounded, user-initiated read-only checks. Never execute project code or echo matches."""
import os
from pathlib import Path
import re
import stat
import time

RISK = {
    "private material": rb"-----BEGIN (?:\w+ )?PRIVATE KEY-----",
    "token": rb"(?:gh[pousr]_|github_pat_|sk-(?:proj-)?|xox[baprs]-|AKIA)[A-Za-z0-9_-]{16,}",
    "credential assignment": rb"""(?im)\b(?:password|api[_-]?key|secret|access_token)\b\s*[:=]\s*['"]?[\w./+=-]{8,}""",
    "email": rb"[\w.+-]{1,64}@[\w.-]{1,190}\.[A-Za-z]{2,}",
    "absolute home": rb"/Users/[A-Za-z0-9._-]+/",
    "possible phone": rb"(?<![0-9])\+[1-9][0-9]{8,14}\b",
    "signing team": rb"DEVELOPMENT_TEAM\s*=\s*\w+",
}
RULES = [(label, re.compile(pattern)) for label, pattern in RISK.items()]
SECRET = re.compile(r"(^\.env(?:\.|$)|^id_(?:rsa|ed25519)|credential|secret|password|"
                    r"\.(?:key|pem|p12|pfx|kdbx|mobileprovision|sqlite3?|db|log)$)", re.I)
MANIFESTS = {"package.json": ["package-lock.json", "yarn.lock", "pnpm-lock.yaml"],
             "pyproject.toml": ["uv.lock", "poetry.lock", "pdm.lock"],
             "Package.swift": ["Package.resolved"], "Cargo.toml": ["Cargo.lock"],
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
    findings, skipped, total, checked, spent = [], 0, 0, 0, 0
    deadline = time.monotonic() + 25
    queue = [root]
    partial = False

    def flag(label, path):
        if len(findings) < 120:
            findings.append(f"{label} · {str(path.relative_to(root))[:220]}")

    while queue and not partial:
        current = queue.pop()
        try:
            if mode == "developer":
                repo = current / ".git"
                if repo.is_dir() and not repo.is_symlink():
                    try:
                        head = read_small(repo / "HEAD", 2048)
                        flag("Git branch checked out" if head.startswith(b"ref: refs/heads/")
                             else "Review detached or unusual Git HEAD", current)
                        for marker in ("MERGE_HEAD", "rebase-merge", "index.lock"):
                            if (repo / marker).exists():
                                flag("Git operation or lock present", repo / marker)
                    except (OSError, ValueError):
                        flag("Git metadata unreadable", current)
                for file, locks in MANIFESTS.items():
                    if (current / file).is_file():
                        locked = any((current / f).is_file() for f in locks)
                        flag("Dependency lock present" if locked else "No adjacent lock found", current / file)
                for log in ("build.log", "test.log"):
                    if (current / log).is_file():
                        try:
                            if re.search(rb"(?im)(build failed|error:|^failed\b)", read_small(current / log, 262144)):
                                flag("Failure cue in build or test log", current / log)
                        except (OSError, ValueError):
                            skipped += 1
            with os.scandir(current) as entries:
                for entry in entries:
                    total += 1
                    if total > 12000 or time.monotonic() > deadline or len(findings) >= 120:
                        partial = True
                        break
                    path = Path(entry.path)
                    try:
                        info = entry.stat(follow_symlinks=False)
                        if stat.S_ISLNK(info.st_mode):
                            skipped += 1
                            if mode == "release":
                                flag("Linked path excluded", path)
                            continue
                        if stat.S_ISDIR(info.st_mode):
                            if entry.name in (".git", ".ssh", ".aws", ".venv", "node_modules",
                                              "__pycache__", "DerivedData", "dist", "build") or path.suffix in (".app", ".bundle", ".photoslibrary"):
                                skipped += 1
                                if mode == "release":
                                    flag("Excluded directory · review packaging", path)
                            elif mode != "downloads":
                                queue.append(path)
                            continue
                        if not stat.S_ISREG(info.st_mode):
                            skipped += 1
                            continue
                        if mode == "developer":
                            continue
                        if mode == "downloads":
                            age = int((time.time() - info.st_mtime) // 86400)
                            if not entry.name.startswith("."):
                                label = EXTENSIONS.get(path.suffix.lower(), "Review")
                                flag(f"{'Forgotten? ' if age >= 60 else ''}{max(0,age)}d → {label}", path)
                            continue
                        if SECRET.search(entry.name):
                            flag("Sensitive filename", path)
                            skipped += 1
                            continue
                        if mode == "cloud":
                            if info.st_mode & 0o044:
                                flag("Group or other read bits", path)
                            if path.suffix.lower() in (".icloud", ".webloc", ".url"):
                                flag("Placeholder or sharing link", path)
                            checked += 1
                            continue
                        if info.st_size > 524288 or spent + info.st_size > 16 * 1024**2:
                            skipped += 1
                            continue
                        data = read_small(path, 524288)
                        spent += len(data)
                        if b"\x00" in data:
                            skipped += 1
                            continue
                        checked += 1
                        for label, pattern in RULES:
                            if pattern.search(data):
                                flag(label, path)
                    except (OSError, ValueError, RuntimeError):
                        skipped += 1
        except OSError:
            skipped += 1
    summary = f"{total} entries · {skipped} skipped · {len(findings)} observations"
    if mode in ("personal", "release"):
        summary += f" · {checked} text files read"
    return [summary + (" · limit reached" if partial else ""),
            "Review exclusions manually. No files or permissions were changed."] + findings
