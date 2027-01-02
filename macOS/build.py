"""Build a relocatable Apple Silicon app with the standalone CPython 3.11 distribution."""

import os
import forms
import plistlib
import shutil
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "macOS"
DIST = ROOT / "dist"
PY = Path(
    os.getenv(
        "JOBDECK_PYTHON", "~/.local/share/uv/python/cpython-3.11-macos-aarch64-none"
    )
).expanduser()
LIB = PY / "lib/python3.11"
os.environ["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
os.environ.setdefault("CLANG_MODULE_CACHE_PATH", "/private/tmp/jobdeck-module-cache")


def run(*args):
    subprocess.run(args, check=True)


def sign(path):
    run("codesign", "--force", "--sign", "-", "--timestamp=none", path)


def build(tmp):
    app = tmp / "Jobdeck.app"
    if DIST.is_symlink():
        raise ValueError("Use a local dist directory")
    contents = app / "Contents"
    res = contents / "Resources"
    binaries = contents / "MacOS"
    frameworks = contents / "Frameworks"
    for folder in (binaries, frameworks, res / "engine"):
        folder.mkdir(parents=True)
    (contents / "Info.plist").write_bytes(
        plistlib.dumps(
            dict(
                CFBundleIdentifier="local.jobdeck.mac",
                CFBundleExecutable="Jobdeck",
                CFBundleDisplayName="Jobdeck",
                CFBundleName="Jobdeck",
                CFBundleIconFile="Jobdeck",
                CFBundleURLTypes=[
                    dict(
                        CFBundleURLName="local.jobdeck.open",
                        CFBundleURLSchemes=["jobdeck"],
                        CFBundleTypeRole="Viewer",
                    )
                ],
                CFBundleVersion="47",
                CFBundleShortVersionString="10.0.1",
                NSCalendarsFullAccessUsageDescription="Read today and tomorrow for timing. Optional meeting preparation uses titles on this Mac. Jobdeck does not edit your calendar.",
                NSRemindersFullAccessUsageDescription="Count due reminders and save reminders you explicitly approve.",
                NSAppleEventsUsageDescription="Read unread counts locally. Read selected Mail excerpts or flagged Mail and Outlook subjects only when requested. Jobdeck does not send mail.",
                CFBundlePackageType="APPL",
                NSCameraUsageDescription="Check camera availability and recognize hand gestures locally while you enable Orbit gestures. No video is saved.",
                NSMicrophoneUsageDescription="Listen locally for your question or wake phrase while you enable hands-free Briefing.",
                NSSpeechRecognitionUsageDescription="Transcribe your question or a selected voice note on this Mac.",
                NSBluetoothAlwaysUsageDescription="Detect the optional Pocket proximity signal to conceal the display.",
                NSLocalNetworkUsageDescription="Connect to your paired Jobdeck companion and your chosen Home Assistant server.",
                NSBonjourServices=["_jobdeck5._tcp"],
                NSHighResolutionCapable=True,
                NSPrincipalClass="NSApplication",
                LSMinimumSystemVersion="14.0",
                LSApplicationCategoryType="public.app-category.utilities",
                NSHumanReadableCopyright="Jobdeck • Developed by Vikassh Dalal",
            )
        )
    )
    saver = res / "Jobdeck Orbit.saver"
    saverbase = saver / "Contents"
    (saverbase / "MacOS").mkdir(parents=True)
    (saverbase / "Info.plist").write_bytes(
        plistlib.dumps(
            dict(
                CFBundleIdentifier="local.jobdeck.orbit",
                CFBundleExecutable="JobdeckOrbit",
                CFBundleDisplayName="Jobdeck Orbit",
                CFBundleName="Jobdeck Orbit",
                CFBundlePackageType="BNDL",
                CFBundleShortVersionString="10.0.1",
                CFBundleVersion="47",
                NSPrincipalClass="JobdeckOrbitSaver",
                LSMinimumSystemVersion="14.0",
            )
        )
    )
    run(
        "xcrun",
        "swiftc",
        "-swift-version",
        "5",
        "-O",
        "-D",
        "SAVER",
        "-Xlinker",
        "-bundle",
        "-emit-library",
        "-module-name",
        "JobdeckOrbit",
        SRC / "Saver/Saver.swift",
        *[
            SRC / "App" / file
            for file in (
                "Hardware.swift",
                "Readout.swift",
                "OrbitSignals.swift",
                "Orbit.swift",
            )
        ],
        "-o",
        saverbase / "MacOS/JobdeckOrbit",
    )
    sign(saver)
    forms.package(res)
    shutil.copyfile(SRC / "neural_voice.py", res / "neural_voice.py")
    shutil.copyfile(SRC / "learner.py", res / "learner.py")
    # The standalone distribution has all required extension modules compiled in.
    dylib = frameworks / "libpython3.11.dylib"
    shutil.copyfile(PY / "lib" / dylib.name, dylib)
    sign(dylib)
    shutil.copyfile(LIB / "LICENSE.txt", res / "Python-LICENSE.txt")
    with zipfile.ZipFile(res / "python311.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for f in LIB.rglob("*.py"):
            # uv rewrites CPython build flags with the installing user's path.
            # The embedded engine never compiles extensions or installs packages.
            if f.name.startswith("_sysconfigdata_") or f.name in {
                "sitecustomize.py",
                "usercustomize.py",
            }:
                continue
            rel = f.relative_to(LIB)
            if len(rel.parts) == 1 or rel.parts[0] in (
                "encodings",
                "importlib",
                "collections",
                "re",
                "json",
                "urllib",
                "xml",
                "concurrent",
                "logging",
                "sqlite3",
                "email",
                "http",
                "html",
            ):
                if f.is_symlink() or LIB.resolve() not in f.resolve().parents:
                    raise ValueError(f"Unexpected Python source link: {rel}")
                data = f.read_bytes()
                if b"/Users/" in data or os.fsencode(PY.resolve()) in data:
                    raise ValueError(f"Local installation path in {rel}")
                archive.writestr(rel.as_posix(), data)
    for f in [
        ROOT / n for n in ("job_manager.py", "cron_runner.py", "process_state.py")
    ] + [SRC / "desktop.py", SRC / "sentinel.py", SRC / "diagnostics.py", SRC / "inspections.py"]:
        shutil.copyfile(f, res / "engine" / f.name)
    engine = binaries / "JobdeckEngine"
    run(
        "xcrun",
        "clang",
        "-O2",
        "-I",
        PY / "include/python3.11",
        SRC / "engine.c",
        dylib,
        "-Wl,-rpath,@executable_path/../Frameworks",
        "-o",
        engine,
    )
    sign(engine)
    # An invalid operation exercises all imports without touching real jobs.
    check = subprocess.run(
        [engine],
        input='{"operation":"probe"}',
        text=True,
        capture_output=True,
        env={**os.environ, "HOME": str(tmp)},
    )
    if "Unknown request." not in check.stdout:
        raise RuntimeError(check.stderr + check.stdout)
    run("xcrun", "swift", SRC / "icon.swift", tmp)

    def chunk(tag, body):
        return tag.encode() + struct.pack(">I", len(body) + 8) + body

    icons = b""
    for size, tags in [
        (16, ("icp4", "ic11")),
        (32, ("icp5", "ic12")),
        (128, ("ic07", "ic13")),
        (256, ("ic08", "ic14")),
        (512, ("ic09", "ic10")),
    ]:
        for tag, suffix in zip(tags, ("", "@2x")):
            icons += chunk(
                tag,
                (
                    tmp / "Jobdeck.iconset" / f"icon_{size}x{size}{suffix}.png"
                ).read_bytes(),
            )
    (res / "Jobdeck.icns").write_bytes(chunk("icns", icons))
    run(
        "xcrun",
        "swiftc",
        "-swift-version",
        "5",
        "-O",
        "-parse-as-library",
        *sorted((SRC / "App").glob("*.swift")),
        "-o",
        binaries / "Jobdeck",
    )
    helper = binaries / "JobdeckExchange"
    run("xcrun", "swiftc", "-O", SRC / "Exchange.swift", "-o", helper)
    sign(helper)
    sign(app)
    run("codesign", "--verify", "--deep", "--strict", app)
    DIST.mkdir(exist_ok=True)
    if (DIST / app.name).exists():
        shutil.rmtree(DIST / app.name)
    shutil.move(app, DIST / app.name)
    run(
        "ditto",
        "-c",
        "-k",
        "--norsrc",
        "--noextattr",
        "--keepParent",
        DIST / app.name,
        DIST / "Jobdeck-Mac.zip",
    )
    image = tmp / "installer"
    image.mkdir()
    run("ditto", DIST / app.name, image / app.name)
    run(
        "ditto",
        DIST / app.name / "Contents/Resources/Jobdeck Orbit.saver",
        image / "Jobdeck Orbit.saver",
    )
    (image / "Applications").symlink_to("/Applications", target_is_directory=True)
    (image / "Read Me.txt").write_text(
        "Jobdeck 10.0.1 for Apple silicon • macOS 14+\n\n"
        "Drag Jobdeck to Applications, then open it there. Keep the app in that location "
        "so cron jobs can use its built-in runner. The job manager includes Python. Optional WhatsApp services require separate setup with scripts/whatsapp.py. See the Jobdeck README.\n\n"
        "Optional screen saver · open Jobdeck Orbit.saver and select it in Wallpaper settings.\n\n"
        "This local build is ad-hoc signed and has not been notarized. "
        "Your existing jobs remain on your Mac. They still need their own scripts and programs.\n"
    )
    dmg = DIST / "Jobdeck.dmg"
    run(
        "hdiutil",
        "create",
        "-ov",
        "-format",
        "UDZO",
        "-volname",
        "Jobdeck",
        "-fs",
        "HFS+",
        "-srcfolder",
        image,
        dmg,
    )
    run("hdiutil", "verify", dmg)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="jobdeck-build-") as temp:
        build(Path(temp))
