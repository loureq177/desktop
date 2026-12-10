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
DATA = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
MODEL = os.path.join(DATA, "parakeet", "parakeet-tdt-0.6b-v3-onnx")
VAD = os.path.join(DATA, "parakeet", "silero-vad")
IDLE = 60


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


# Reads the recording as it grows, in half seconds (16 kHz s16 mono). Voice: well over the
# quietest so far, offsets and the start's thump aside. Only while this recording runs.
def watch(wav: str, pidfile: str, pid: str, quiet: float, me: str) -> None:
    def ours() -> bool:
        try:
            with open(pidfile) as f:
                return f.read().strip() == pid
        except OSError:
            return False

    pos: int | None = None
    chunk, levels, spoke, still = 16000, [], False, 0.0
    while ours():
        try:
            with open(wav, "rb") as f:
                if pos is None:
                    pos = wav_data_offset(f.read(4096))
                    if pos is None:
                        time.sleep(0.1)
                        continue
                f.seek(pos)
                data = f.read(chunk)
        except OSError:
            data = b""
        if len(data) < chunk:
            time.sleep(0.1)
            continue
        pos += chunk
        a = array.array("h", data)
        m = sum(a) / len(a)
        level = math.sqrt(sum((x - m) ** 2 for x in a) / len(a))
        levels.append(level)
        if len(levels) <= 2:
            continue
        floor = sorted(levels[2:])[len(levels[2:]) // 5]
        if level > max(4 * floor, 1000):
            spoke, still = True, 0.0
        else:
            still += 0.5
        if still >= quiet:
            os.execv(me, [me, "stop" if spoke else "cancel"])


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
