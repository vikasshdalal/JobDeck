"""Install Jobdeck's optional offline model. Downloads only weights/config and binary wheels."""

import hashlib
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path.home() / ".local/share/mac-job-dashboard/learning"
MODEL = ROOT / "qwen"
REPO = "https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit/resolve/50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b/"
WEIGHTS = "2a73c6c248601ab904e035548abd8e6abb65ea27dcb5f342fb0a8910eb44173f"
FILES = "model.safetensors added_tokens.json chat_template.jinja config.json generation_config.json merges.txt model.safetensors.index.json special_tokens_map.json tokenizer.json tokenizer_config.json vocab.json".split()


def verify(f):
    if f.name.split(".part")[0] == "model.safetensors":
        with f.open("rb") as stream:
            return hashlib.file_digest(stream, "sha256").hexdigest() == WEIGHTS
    return f.is_file() and f.stat().st_size > 0


def install():
    os.umask(0o077)
    MODEL.mkdir(mode=0o700, parents=True, exist_ok=True)
    if (
        ROOT.resolve() != ROOT
        or MODEL.resolve() != MODEL
        or ROOT.stat().st_uid != os.getuid()
    ):
        raise SystemExit("Check ownership and path")
    ROOT.chmod(0o700)
    if "runtime" in sys.argv:
        subprocess.run([sys.executable, "-m", "venv", ROOT / "env"], check=True)
        subprocess.run(
            [
                ROOT / "env/bin/python",
                "-m",
                "pip",
                "install",
                "--disable-pip-version-check",
                "--only-binary=:all:",
                "mlx-lm==0.32.2",
                "mlx==0.33.0",
            ],
            check=True,
        )
        return
    for name in FILES:
        target = MODEL / name
        if target.is_file() and verify(target):
            continue
        temp = MODEL / (name + ".part")
        print("Fetching", name, flush=True)
        subprocess.run(
            [
                "/usr/bin/curl",
                "--proto",
                "=https",
                "-fsSL",
                "--retry",
                "3",
                "--max-time",
                "600",
                "-o",
                temp,
                REPO + name + "?download=true",
            ],
            check=True,
        )
        if not verify(temp):
            raise RuntimeError("Verification failed for " + name)
        temp.replace(target)
    print("Weights verified.")


if __name__ == "__main__":
    install()
