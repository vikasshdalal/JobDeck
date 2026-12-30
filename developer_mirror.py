"""One-way Developer mirror for Jobdeck. Never traverse source or target links."""

import fcntl
import os
from pathlib import Path
import shutil
import stat
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

HOME = Path.home()
SOURCE = HOME / "Developer"
CLOUD = HOME / "Library/CloudStorage/OneDrive-Personal"
TARGET = HOME / "OneDrive/Developer"


def log(message):
    print(datetime.now().isoformat(timespec="seconds"), message, flush=True)


def equal_bytes(a, b):
    with open(a, "rb") as left, open(b, "rb") as right:
        while True:
            chunk = left.read(1024 * 1024)
            if chunk != right.read(1024 * 1024):
                return False
            if not chunk:
                return True


def kind(path):
    try:
        return stat.S_IFMT(os.lstat(path).st_mode)
    except FileNotFoundError:
        return None


def remove(path):
    if kind(path) == stat.S_IFDIR:
        shutil.rmtree(path)
    else:
        os.unlink(path)


def transfer(pair):
    try:
        return copy_verified(pair)
    except FileNotFoundError:
        if kind(pair[0]) is not None:
            raise
        # Temporary files may disappear between enumeration and copying.
        # The second pass reconciles their parent directories.
        return 0


def copy_verified(pair):
    src, dst = pair
    for attempt in range(4):
        before = os.lstat(src)
        if not stat.S_ISREG(before.st_mode):
            raise RuntimeError(f"Source changed type: {src}")
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst), prefix=".jobdeck-")
        os.close(fd)
        try:
            shutil.copyfile(src, tmp, follow_symlinks=False)
            if kind(tmp) != stat.S_IFREG or not equal_bytes(src, tmp):
                continue
            after = os.lstat(src)
            if before.st_ctime_ns != after.st_ctime_ns or before.st_ino != after.st_ino:
                continue
            os.chmod(tmp, stat.S_IMODE(before.st_mode) & 0o777)
            os.utime(tmp, ns=(before.st_atime_ns, before.st_mtime_ns))
            os.replace(tmp, dst)
            return before.st_size
        finally:
            if os.path.lexists(tmp):
                os.unlink(tmp)
    raise RuntimeError(f"Could not verify copy: {src}")


def scan(src, dst, pending, stale, counts, audit=False):
    if kind(src) != stat.S_IFDIR or kind(dst) != stat.S_IFDIR:
        raise RuntimeError(f"Expected real directories: {src}, {dst}")
    extras = set(os.listdir(dst))
    with os.scandir(src) as entries:
        for entry in entries:
            name, a = entry.name, entry.path
            b = os.path.join(dst, name)
            info = entry.stat(follow_symlinks=False)
            mode = stat.S_IFMT(info.st_mode)
            current = kind(b)
            if current and name not in extras:
                # A case-only rename resolves to the previous spelling on APFS.
                old = next((n for n in extras if n.casefold() == name.casefold()), None)
                if old is not None:
                    if audit:
                        raise RuntimeError(f"Name mismatch: {b}")
                    os.rename(os.path.join(dst, old), b)
                    extras.remove(old)
            extras.discard(name)
            if current and mode != current:
                if audit:
                    raise RuntimeError(f"Type mismatch: {b}")
                remove(b)
                current = None
            if mode == stat.S_IFDIR:
                if not current:
                    os.mkdir(b, 0o700)
                scan(a, b, pending, stale, counts, audit)
            elif mode == stat.S_IFLNK:
                counts[1] += 1
                link = os.readlink(a)
                if not current or os.readlink(b) != link:
                    if audit:
                        raise RuntimeError(f"Link mismatch: {b}")
                    if current:
                        os.unlink(b)
                    os.symlink(link, b)
            elif mode == stat.S_IFREG:
                counts[0] += 1
                counts[2] += info.st_size
                other = os.lstat(b) if current else None
                if not other or (info.st_size, info.st_mtime_ns) != (
                    other.st_size,
                    other.st_mtime_ns,
                ):
                    if audit:
                        transfer((a, b))
                    pending.append((a, b))
            else:
                raise RuntimeError(f"Unsupported file: {a}")
    for name in extras:
        if kind(os.path.join(src, name)) is None:
            stale.append((os.path.join(src, name), os.path.join(dst, name)))


def mirror(src, dst):
    if kind(src) != stat.S_IFDIR or not os.listdir(src) or kind(dst) != stat.S_IFDIR:
        raise RuntimeError("Missing, empty or unsafe mirror roots")
    identity = [(p, os.lstat(p).st_ino) for p in (src, dst)]
    pending, stale = [], []
    scan(src, dst, pending, stale, [0, 0, 0])
    log(f"{len(pending)} files to copy and verify, {len(stale)} obsolete entries")
    total = 0
    with ThreadPoolExecutor(max_workers=6) as pool:
        for start in range(0, len(pending), 5000):
            batch = pending[start : start + 5000]
            total += sum(pool.map(transfer, batch))
            log(f"Verified {start + len(batch)}/{len(pending)} files, {total:,} bytes")
    cleanup(src, dst, identity, stale)
    counts, remaining, extra = [0, 0, 0], [], []
    scan(src, dst, remaining, extra, counts, audit=True)
    cleanup(src, dst, identity, extra)
    if remaining or extra:
        log(
            f"Reconciled changes during scan: {len(remaining)} files, {len(extra)} extras"
        )
    log(
        f"SUCCESS local mirror: {counts[0]:,} files, {counts[1]:,} links, {counts[2]:,} bytes"
    )


def cleanup(src, dst, identity, stale):
    for p, inode in identity:
        if (
            kind(p) != stat.S_IFDIR
            or os.lstat(p).st_ino != inode
            or not os.listdir(src)
        ):
            raise RuntimeError("Mirror root changed, skipping cleanup")
    for a, b in stale:
        root = os.path.realpath(dst)
        if os.path.commonpath([root, os.path.realpath(os.path.dirname(b))]) != root:
            raise RuntimeError(f"Unsafe cleanup path: {b}")
        if kind(a) is None:
            remove(b)


def main():
    import argparse

    parser = argparse.ArgumentParser(
        description="Mirror all Developer files, including hidden data. Deletes destination-only entries."
    )
    parser.add_argument(
        "--confirm-mirror-and-deletions", action="store_true", required=True
    )
    parser.parse_args()
    (HOME / "Library/Logs/MacJobDashboard").mkdir(
        parents=True, exist_ok=True, mode=0o700
    )
    os.umask(0o077)
    with (HOME / "Library/Logs/MacJobDashboard/developer-mirror.lock").open(
        "a"
    ) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for attempt in range(3):
            try:
                if (
                    TARGET.parent.resolve(strict=True) != CLOUD
                    or kind(CLOUD) != stat.S_IFDIR
                ):
                    raise RuntimeError("OneDrive Personal unavailable")
                TARGET.mkdir(exist_ok=True)
                log(f"Scanning {SOURCE} -> {TARGET}")
                mirror(SOURCE, TARGET)
                return
            except (OSError, RuntimeError) as error:
                log(f"Attempt {attempt + 1} failed: {error}")
                if attempt == 2:
                    raise
                time.sleep(3)


if __name__ == "__main__":
    main()
