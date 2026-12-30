"""Create a metadata-free source archive from a reviewed list of paths."""

import hashlib
import os
from pathlib import Path
import re
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
LIST = ROOT / "scripts/release.files"
OUTPUT = ROOT.parent / "Jobdeck-source.zip"
SKIP = {
    ".git",
    ".DS_Store",
    "dist",
    "build",
    "__pycache__",
    ".ruff_cache",
    "xcuserdata",
    "DerivedData",
}
CHECKS = {
    "absolute home": r"/Users/[\w.-]+/",
    "private key": r"-----BEGIN (?:[\w ]+ )?PRIVATE KEY-----",
    "access token": r"\b(?:gh[pousr]_|github_pat_|sk-(?:proj-)?|xox[baprs]-|AKIA)[A-Za-z0-9_-]{16,}",
    "phone": r"(?<!\w)\+(?!1\d{3}55501\d{2}\b)[1-9]\d{7,14}\b",
    "email": r"[\w.+-]+@(?!example\.(?:org|com|net)\b)[\w.-]+\.[a-zA-Z]{2,}",
    "project signing team": r"\bDEVELOPMENT_TEAM\s*=\s*\w+",
}


def review(name, data):
    if name.endswith(".png"):
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise SystemExit(f"Expected a PNG at {name}")
        offset = 8
        while offset < len(data):
            length = int.from_bytes(data[offset : offset + 4], "big")
            kind = data[offset + 4 : offset + 8]
            chunk = data[offset + 8 : offset + 8 + length]
            # Accept only dimensions with an optional standard sRGB tag from CoreGraphics.
            if kind == b"eXIf":
                width, height = data[16:20], data[20:24]
                header = bytes.fromhex("4d4d002a00000008000187690004000000010000001a00000000")
                dimensions = (
                    bytes.fromhex("a002000400000001")
                    + width
                    + bytes.fromhex("a003000400000001")
                    + height
                    + bytes(4)
                )
                srgb = bytes.fromhex("a00100030000000100010000")
                if chunk not in (
                    header + bytes.fromhex("0002") + dimensions,
                    header + bytes.fromhex("0003") + srgb + dimensions,
                ):
                    raise SystemExit(f"Review EXIF tags in {name}")
            elif kind not in (
                b"IHDR",
                b"IDAT",
                b"IEND",
                b"sRGB",
                b"pHYs",
                b"gAMA",
                b"cHRM",
            ):
                raise SystemExit(f"Review extra image metadata in {name}")
            offset += length + 12
        if offset != len(data) or not data.endswith(b"IEND\xaeB\x60\x82"):
            raise SystemExit(f"Invalid PNG at {name}")
        return
    text = data.decode("utf-8")
    if "\x00" in text:
        raise SystemExit(f"Unexpected binary file at {name}")
    for reason, pattern in CHECKS.items():
        if re.search(pattern, text):
            raise SystemExit(f"Review {reason} in {name}")


def main():
    if LIST.is_symlink() or OUTPUT.is_symlink():
        raise SystemExit("Use regular paths for the file list and archive.")
    allowed = set(LIST.read_text().splitlines())
    found = set()
    for directory, dirs, files in os.walk(ROOT):
        for item in dirs + files:
            p = Path(directory) / item
            if p.is_symlink():
                raise SystemExit(f"Refusing symlink at {p.relative_to(ROOT)}")
        dirs[:] = [d for d in dirs if d not in SKIP]
        for item in files:
            if item not in SKIP:
                found.add((Path(directory) / item).relative_to(ROOT).as_posix())
    if found != allowed:
        raise SystemExit(
            f"Review file list changes before packaging: {sorted(found ^ allowed)}"
        )
    with tempfile.TemporaryDirectory(dir=OUTPUT.parent) as tmp:
        archive = Path(tmp) / OUTPUT.name
        with zipfile.ZipFile(archive, "w") as out:
            for name in sorted(allowed):
                path = ROOT / name
                if (
                    not path.is_file()
                    or path.resolve() != path
                    or path.stat().st_nlink != 1
                ):
                    raise SystemExit(f"Expected an independent source file at {name}")
                data = path.read_bytes()
                review(name, data)
                info = zipfile.ZipInfo("Jobdeck/" + name)
                info.create_system = 3
                info.external_attr = (
                    0o100755 if name.endswith(".sh") else 0o100644
                ) << 16
                out.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
        with zipfile.ZipFile(archive) as z:
            if z.testzip() or len(z.namelist()) != len(allowed):
                raise SystemExit("Archive integrity check failed")
        archive.replace(OUTPUT)
    print(
        f"{OUTPUT.name} · {len(allowed)} files · SHA-256 {hashlib.sha256(OUTPUT.read_bytes()).hexdigest()}"
    )


if __name__ == "__main__":
    main()
