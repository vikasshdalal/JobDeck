"""Install the optional English voice pack once, independently of the Mac app."""
from pathlib import Path
import argparse
import json
import os
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from neural_voice import FILES, check_files

BASE = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/"
DEST = Path.home() / ".local/share/mac-job-dashboard/voices/kokoro-1"


def test(folder):
    message = json.dumps(dict(text="Ready when you are.", voice="af_heart", speed=1.0))
    data = subprocess.check_output(
        [folder / "runtime/bin/python", "-I", "-B", "-u", HERE / "neural_voice.py"],
        input=(message + "\n").encode(), cwd=folder, timeout=45,
    )
    if len(data) < 5000 or struct.unpack(">I", data[:4])[0] != len(data) - 4 or data[4:8] != b"RIFF":
        raise RuntimeError("The voice pack failed its offline speech check.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--assets", type=Path, help="Folder with both pre-downloaded model files")
    args = parser.parse_args()
    if sys.version_info[:2] != (3, 11) or platform.machine() != "arm64" or sys.platform != "darwin":
        sys.exit("Use macOS on Apple silicon with the Python 3.11 used by Jobdeck.")
    os.umask(0o077)
    if DEST.resolve() != DEST:
        sys.exit("Expected a private local voice folder without symbolic links.")
    if DEST.exists():
        check_files(DEST)
        test(DEST)
        print("Local neural speech is already installed.")
        return
    DEST.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=DEST.parent) as temp:
        stage = Path(temp) / "voice"
        stage.mkdir(mode=0o700)
        for filename in FILES:
            print("Preparing", filename, flush=True)
            if args.assets:
                shutil.copyfile(args.assets / filename, stage / filename)
            else:
                with urllib.request.urlopen(BASE + filename, timeout=120) as response, (stage / filename).open("xb") as out:
                    shutil.copyfileobj(response, out)
        check_files(stage)
        subprocess.run([sys.executable, "-I", "-m", "venv", "--copies", "--without-pip", stage / "runtime"], check=True)
        subprocess.run([sys.executable, "-I", "-m", "pip", "--python", stage / "runtime/bin/python",
                        "--disable-pip-version-check", "install", "--only-binary=:all:",
                        "--require-hashes", "--no-cache-dir", "-r", HERE / "voice-requirements.txt"], check=True)
        test(stage)
        stage.rename(DEST)
    test(DEST)
    print("Kokoro is ready. Open Briefing → Voice to preview it.")


if __name__ == "__main__":
    main()
