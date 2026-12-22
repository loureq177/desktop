# Dictation's speech model, loaded while you speak and kept a minute (2 s to load, 0.3 to transcribe).
# On onnx-asr's own Python, which `dictation` takes from onnx-asr's shebang.
#
#   serve                         load it and answer on $XDG_RUNTIME_DIR/dictation.sock until a minute unasked
#   ask WAV                       print WAV's text; exit 1 when no model answers
#   watch WAV PIDFILE PID QUIET ME  stop/cancel ME once WAV stays quiet for QUIET seconds

import array
import contextlib
import math
import os
import signal
import socket
import sys
import time

RUN_DIR = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
SOCKET = os.path.join(RUN_DIR, "dictation.sock")
BANDS_FILE = os.path.join(RUN_DIR, "dictation_bands")
DATA = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
MODEL = os.path.join(DATA, "parakeet", "parakeet-tdt-0.6b-v3-onnx")
VAD = os.path.join(DATA, "parakeet", "silero-vad")
IDLE = 60

# 13 logarithmically-spaced voice frequency bands (fundamental pitch -> F1/F2 vowels -> F3/F4 sibilants).
SAMPLE_RATE = 16000
SPECTRUM_WINDOW = 512
BAND_FREQS = (130, 190, 270, 380, 530, 740, 1020, 1400, 1900, 2550, 3350, 4300, 5400)
_HANN = tuple(0.5 * (1.0 - math.cos(2.0 * math.pi * i / (SPECTRUM_WINDOW - 1))) for i in range(SPECTRUM_WINDOW))
_GOERTZEL_COEFFS = tuple(2.0 * math.cos(2.0 * math.pi * f / SAMPLE_RATE) for f in BAND_FREQS)


# One thread a core: the SMT siblings made it slower (0.50 s against 0.37 for 11 s of speech).
def cores() -> int:
    base = "/sys/devices/system/cpu"
    seen = set()
    for cpu in os.listdir(base):
        try:
            with open(f"{base}/{cpu}/topology/core_cpus_list") as f:
                seen.add(f.read().strip())
        except OSError:
            pass
    return len(seen) or os.cpu_count() or 4


def bind() -> socket.socket | None:
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.bind(SOCKET)
    except OSError:
        # One answers already (or is loading), or a dead one left its socket behind.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as probe:
            try:
                probe.connect(SOCKET)
                sock.close()
                return None
            except OSError:
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(SOCKET)
                try:
                    sock.bind(SOCKET)
                except OSError:
                    sock.close()
                    return None
    sock.listen(4)
    return sock


def serve() -> None:
    sock = bind()
    if sock is None:
        return
    # Stopped (logout, pkill): the socket goes with it.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    mine = os.stat(SOCKET).st_ino
    try:
        import onnx_asr
        import onnxruntime

        options = onnxruntime.SessionOptions()
        options.intra_op_num_threads = cores()
        # 1.0 GB held instead of 1.3, as fast.
        options.enable_cpu_mem_arena = False
        model = onnx_asr.load_model("nemo-parakeet-tdt-0.6b-v3", MODEL, quantization="int8", sess_options=options)
        use_vad = os.path.isfile(os.path.join(VAD, "silero_vad.onnx"))
        if use_vad:
            vad_opts = onnxruntime.SessionOptions()
            vad_opts.intra_op_num_threads = 1
            model = model.with_vad(onnx_asr.load_vad("silero", VAD, sess_options=vad_opts))
        sock.settimeout(IDLE)
        while True:
            try:
                conn, _ = sock.accept()
            except TimeoutError:
                break
            with conn:
                conn.settimeout(10)
                try:
                    path = conn.makefile("r", encoding="utf-8").readline().strip()
                except (OSError, TimeoutError):
                    continue
                # An empty line is another `serve` checking that one runs.
                if not path:
                    continue
                try:
                    if use_vad:
                        text = " ".join(s.text.strip() for s in model.recognize(path) if s.text.strip())
                    else:
                        text = model.recognize(path)
                    reply = "ok\n" + text
                except Exception as e:  # a bad file must not take the model down
                    reply = f"error\n{e}"
                with contextlib.suppress(OSError):
                    conn.sendall(reply.encode())
    finally:
        try:
            if os.stat(SOCKET).st_ino == mine:
                os.unlink(SOCKET)
        except OSError:
            pass
        sock.close()


def ask(path: str) -> int:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        # Loading takes 2 s; a long recording's transcription a few more.
        sock.settimeout(120)
        try:
            sock.connect(SOCKET)
            sock.sendall((os.path.abspath(path) + "\n").encode())
            sock.shutdown(socket.SHUT_WR)
            reply = b""
            while chunk := sock.recv(65536):
                reply += chunk
        except OSError:
            return 1
    status, _, text = reply.decode(errors="replace").partition("\n")
    if status != "ok":
        print(text, file=sys.stderr)
        return 1
    print(text)
    return 0


def wav_data_offset(buf: bytes) -> int | None:
    if len(buf) < 44 or buf[:4] != b"RIFF" or buf[8:12] != b"WAVE":
        return None
    pos = 12
    while pos + 8 <= len(buf):
        cid = buf[pos : pos + 4]
        size = int.from_bytes(buf[pos + 4 : pos + 8], "little")
        if cid == b"data":
            return pos + 8
        pos += 8 + size + (size & 1)
    return None


def spectrum_bands(samples: array.array | list[int], rate: int = SAMPLE_RATE) -> list[float]:
    """Compute 13 normalized perceptual voice-frequency band levels (0..1) via Goertzel DFT."""
    n = len(samples)
    if n < 32:
        return [0.0] * len(BAND_FREQS)
    if n > SPECTRUM_WINDOW:
        samples = samples[-SPECTRUM_WINDOW:]
        n = SPECTRUM_WINDOW
    mean = sum(samples) / n
    hann = _HANN if n == SPECTRUM_WINDOW else tuple(
        0.5 * (1.0 - math.cos(2.0 * math.pi * i / max(1, n - 1))) for i in range(n)
    )
    windowed = [(samples[i] - mean) * hann[i] / 32768.0 for i in range(n)]
    coeffs = _GOERTZEL_COEFFS if rate == SAMPLE_RATE else tuple(
        2.0 * math.cos(2.0 * math.pi * f / rate) for f in BAND_FREQS
    )
    scale = 2.0 / n
    out: list[float] = []
    for idx, coeff in enumerate(coeffs):
        s0 = 0.0
        s1 = 0.0
        for x in windowed:
            s2 = x + coeff * s0 - s1
            s1 = s0
            s0 = s2
        power = max(0.0, s0 * s0 + s1 * s1 - coeff * s0 * s1)
        mag = math.sqrt(power) * scale
        # Gentle high-frequency speech tilt (consonants/formants carry less raw energy than vowels).
        boost = 1.0 + 0.14 * idx
        # Perceptual cube-root compression with noise gate (~-54 dB floor).
        val = ((mag * boost) ** (1.0 / 3.0) - 0.13) / 0.42
        out.append(round(max(0.0, min(1.0, val)), 3))
    return out


def _write_bands(path: str, bands: list[float]) -> None:
    tmp = f"{path}.tmp.{os.getpid()}"
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(" ".join(f"{b:.2f}" for b in bands) + "\n")
        os.replace(tmp, path)
    except OSError:
        with contextlib.suppress(OSError):
            os.unlink(tmp)


# Reads the recording as it grows in 50 ms frames (16 kHz s16 mono): streams 13 real speech
# frequency bands for the top-bar visualizer and accumulates 0.5 s windows for silence stop.
def watch(wav: str, pidfile: str, pid: str, quiet: float, me: str) -> None:
    def ours() -> bool:
        try:
            with open(pidfile) as f:
                return f.read().strip() == pid
        except OSError:
            return False

    pos: int | None = None
    frame_bytes = 1600  # 800 s16 samples = 50 ms at 16 kHz
    win_samples = 8000  # 0.5 s window for silence detection
    buf = array.array("h")
    levels: list[float] = []
    spoke, still = False, 0.0
    try:
        while ours():
            try:
                with open(wav, "rb") as f:
                    if pos is None:
                        pos = wav_data_offset(f.read(4096))
                        if pos is None:
                            time.sleep(0.04)
                            continue
                    f.seek(pos)
                    data = f.read(frame_bytes)
            except OSError:
                data = b""
            if len(data) < frame_bytes:
                time.sleep(0.03)
                continue
            pos += frame_bytes
            frame = array.array("h", data)
            _write_bands(BANDS_FILE, spectrum_bands(frame))
            buf.extend(frame)
            if len(buf) < win_samples:
                continue
            m = sum(buf) / len(buf)
            level = math.sqrt(sum((x - m) ** 2 for x in buf) / len(buf))
            buf = array.array("h")
            levels.append(level)
            if len(levels) <= 2:
                continue
            floor = sorted(levels[2:])[len(levels[2:]) // 5]
            if level > max(4 * floor, 1000):
                spoke, still = True, 0.0
            else:
                still += 0.5
            if still >= quiet:
                with contextlib.suppress(OSError):
                    os.unlink(BANDS_FILE)
                os.execv(me, [me, "stop" if spoke else "cancel"])
    finally:
        with contextlib.suppress(OSError):
            os.unlink(BANDS_FILE)


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "serve":
        serve()
    elif len(sys.argv) == 3 and sys.argv[1] == "ask":
        sys.exit(ask(sys.argv[2]))
    elif len(sys.argv) == 7 and sys.argv[1] == "watch":
        watch(sys.argv[2], sys.argv[3], sys.argv[4], float(sys.argv[5]), sys.argv[6])
    else:
        print("usage: dictation-model.py serve | ask WAV | watch WAV PIDFILE PID QUIET ME", file=sys.stderr)
        sys.exit(2)
