"""Private stdin/stdout speech worker. Never put spoken text in a process argument."""
import hashlib
import io
import json
import math
from pathlib import Path
import struct
import sys
import wave

FILES = {
    "kokoro-v1.0.onnx": "7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5",
    "voices-v1.0.bin": "bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d",
}
VOICES = ("af_heart", "af_bella", "am_michael", "am_fenrir",
          "bf_emma", "bf_isabella", "bm_george", "bm_fable")


def check_files(root):
    for name, expected in FILES.items():
        path = root / name
        with path.open("rb") as f:
            if path.is_symlink() or hashlib.file_digest(f, "sha256").hexdigest() != expected:
                raise ValueError("Voice asset failed verification")


def engine(root):
    check_files(root)
    import onnxruntime as ort
    from kokoro_onnx import Kokoro

    options = ort.SessionOptions()
    options.intra_op_num_threads = 4
    options.inter_op_num_threads = 1
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    session = ort.InferenceSession(str(root / "kokoro-v1.0.onnx"), sess_options=options,
                                   providers=["CPUExecutionProvider"])
    return Kokoro.from_session(session, str(root / "voices-v1.0.bin"))


def render(speaker, request):
    import numpy as np

    text, voice, speed = request["text"], request["voice"], float(request["speed"])
    if not (isinstance(text, str) and 0 < len(text) <= 600 and text.strip()
            and voice in VOICES and math.isfinite(speed) and 0.75 <= speed <= 1.25):
        raise ValueError("Invalid voice request")
    samples, rate = speaker.create(
        text, voice=voice, speed=speed, lang="en-gb" if voice.startswith("b") else "en-us",
        sentence_pause=0.23, clause_pause=0.10,
    )
    if rate != 24000 or not 480 < samples.size < 24000 * 100 or not np.all(np.isfinite(samples)):
        raise ValueError("Bad audio")
    peak = float(np.max(np.abs(samples)))
    if peak < 0.001:
        raise ValueError("Silent audio")
    samples = np.clip(samples * min(1.6, 0.94 / peak), -1, 1)
    # Short fades keep interruptions and sentence boundaries free of clicks.
    fade = np.linspace(0, 1, 96)
    samples[:96] *= fade
    samples[-96:] *= fade[::-1]
    buf = io.BytesIO()
    with wave.open(buf, "wb") as output:
        output.setparams((1, 2, rate, 0, "NONE", ""))
        output.writeframes((samples * 32767).astype("<i2").tobytes())
    return buf.getvalue()


def main():
    speaker = engine(Path.cwd())
    while line := sys.stdin.buffer.readline(16385):
        if len(line) > 16384 or not line.endswith(b"\n"):
            break
        try:
            data = render(speaker, json.loads(line))
        except Exception:
            data = b""
        sys.stdout.buffer.write(struct.pack(">I", len(data)))
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
        del line, data


if __name__ == "__main__":
    main()
