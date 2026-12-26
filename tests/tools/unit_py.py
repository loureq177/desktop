#!/usr/bin/env python3
"""Unit tests for the repository's Python tools and libraries.

Covers apply-ui, apply-apps, clipboard, and dictation-model.py in isolated
temporary directories without touching the live session.
"""

import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True

REPO = Path(__file__).resolve().parents[2]
LIB_DIR = REPO / "home/.local/lib/dotfiles"
HAL_LIB_DIR = REPO / "home/.local/lib"
BIN_DIR = REPO / "home/.local/bin"
LIBEXEC_DIR = REPO / "home/.local/libexec/hal"


def load_module(name: str, path: Path):
    if str(LIB_DIR) not in sys.path:
        sys.path.insert(0, str(LIB_DIR))
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestDictationModel(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dm = load_module("dictation_model", LIB_DIR / "dictation-model.py")

    def test_wav_data_offset_handles_standard_and_extra_chunks(self):
        # Standard 44-byte PCM WAV header
        fmt = b"fmt " + (16).to_bytes(4, "little") + b"\x00" * 16
        std = b"RIFF" + (36).to_bytes(4, "little") + b"WAVE" + fmt + b"data" + (0).to_bytes(4, "little")
        self.assertEqual(self.dm.wav_data_offset(std), 44)
        # WAV with an odd-sized LIST metadata chunk before data (1-byte RIFF pad)
        extra = b"LIST" + (5).to_bytes(4, "little") + b"12345\x00"
        with_list = b"RIFF" + (50).to_bytes(4, "little") + b"WAVE" + fmt + extra + b"data" + (0).to_bytes(4, "little")
        self.assertEqual(self.dm.wav_data_offset(with_list), 12 + len(fmt) + len(extra) + 8)
        self.assertIsNone(self.dm.wav_data_offset(b"NOT_A_WAV"))

    def _run_watch_on_samples(self, samples, quiet: float = 4.0) -> list[str]:
        import array
        import wave

        with tempfile.TemporaryDirectory(prefix="test-dict-watch-") as td:
            wav_path = Path(td) / "rec.wav"
            pid_path = Path(td) / "pid"
            bands_path = Path(td) / "bands"
            pid_path.write_text("99999", encoding="utf-8")
            with wave.open(str(wav_path), "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(16000)
                w.writeframes(array.array("h", samples).tobytes())

            triggered: list[str] = []

            class ExecStop(BaseException):
                pass

            def fake_execv(_me, argv):
                triggered.extend(argv)
                raise ExecStop()

            sleeps = [0]

            def fast_sleep(_sec):
                sleeps[0] += 1
                if sleeps[0] > 2:
                    pid_path.unlink(missing_ok=True)

            with mock.patch.object(self.dm, "BANDS_FILE", str(bands_path)), \
                 mock.patch.object(self.dm.os, "kill", return_value=None), \
                 mock.patch.object(self.dm.os, "execv", side_effect=fake_execv), \
                 mock.patch.object(self.dm.time, "sleep", side_effect=fast_sleep), \
                 contextlib.suppress(ExecStop):
                self.dm.watch(str(wav_path), str(pid_path), "99999", quiet, "/fake/dictation")
            return triggered

    def test_watch_cancels_when_recorder_pid_dies(self):
        with tempfile.TemporaryDirectory(prefix="test-dict-dead-") as td:
            wav_path = Path(td) / "rec.wav"
            pid_path = Path(td) / "pid"
            bands_path = Path(td) / "bands"
            pid_path.write_text("99999", encoding="utf-8")
            bands_path.write_text("1 0.1\n", encoding="utf-8")
            triggered: list[str] = []

            class ExecStop(BaseException):
                pass

            def fake_execv(_me, argv):
                triggered.extend(argv)
                raise ExecStop()

            with mock.patch.object(self.dm, "BANDS_FILE", str(bands_path)), \
                 mock.patch.object(self.dm.os, "kill", side_effect=ProcessLookupError), \
                 mock.patch.object(self.dm.os, "execv", side_effect=fake_execv), \
                 contextlib.suppress(ExecStop):
                self.dm.watch(str(wav_path), str(pid_path), "99999", 4.0, "/fake/dictation")

            self.assertEqual(triggered, ["/fake/dictation", "cancel"])
            self.assertFalse(bands_path.exists())

    def test_watch_does_not_stop_during_continuous_speech_without_silent_prelude(self):
        import math

        sr = 16000
        # 8 s of continuous soft/normal syllable-modulated voice (~750 RMS, formants 270 + 740 Hz)
        # starting immediately at t=0 (no silent prelude to seed a noise floor).
        samples = []
        for i in range(sr * 8):
            t = i / sr
            env = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(2.0 * math.pi * 3.5 * t))
            sig = 0.65 * math.sin(2.0 * math.pi * 270.0 * t) + 0.35 * math.sin(2.0 * math.pi * 740.0 * t)
            samples.append(int(1200 * env * sig))
        self.assertEqual(self._run_watch_on_samples(samples, quiet=4.0), [])

    def test_watch_stops_after_speech_then_silence_and_cancels_on_subsonic_rumble(self):
        import math

        sr = 16000
        # 2 s of voice followed by 5 s of low-frequency (25 Hz) laptop rumble -> must stop (not cancel).
        samples = []
        for i in range(sr * 2):
            t = i / sr
            env = 0.3 + 0.7 * (0.5 + 0.5 * math.sin(2.0 * math.pi * 4.0 * t))
            sig = 0.65 * math.sin(2.0 * math.pi * 270.0 * t) + 0.35 * math.sin(2.0 * math.pi * 740.0 * t)
            samples.append(int(2000 * env * sig))
        for i in range(sr * 5):
            t = i / sr
            samples.append(int(900 * math.sin(2.0 * math.pi * 25.0 * t)))
        self.assertEqual(self._run_watch_on_samples(samples, quiet=4.0), ["/fake/dictation", "stop"])

        # Pure 6 s of 25 Hz rumble + initial DC offset pop -> must cancel (no speech).
        rumble = []
        for i in range(sr * 6):
            t = i / sr
            dc_pop = 8000 * math.exp(-t / 0.3)
            rumble.append(int(max(-32000, min(32000, dc_pop + 900 * math.sin(2.0 * math.pi * 25.0 * t)))))
        self.assertEqual(self._run_watch_on_samples(rumble, quiet=4.0), ["/fake/dictation", "cancel"])

    def test_voice_level_scales_monotonically_from_silence_to_speech(self):
        import math

        rate = self.dm.SAMPLE_RATE
        n = 800
        self.assertEqual(self.dm.voice_level([0] * n), 0.0)
        # Sub-noise-floor hum stays gated at zero.
        hum = [int(40 * math.sin(2 * math.pi * 120 * i / rate)) for i in range(n)]
        self.assertEqual(self.dm.voice_level(hum), 0.0)
        # Soft speech < normal speech < loud peak, all clamped in [0, 1].
        soft = [int(900 * math.sin(2 * math.pi * 270 * i / rate)) for i in range(n)]
        normal = [int(3500 * math.sin(2 * math.pi * 270 * i / rate)) for i in range(n)]
        loud = [int(14000 * math.sin(2 * math.pi * 270 * i / rate)) for i in range(n)]
        s_lvl = self.dm.voice_level(soft)
        n_lvl = self.dm.voice_level(normal)
        l_lvl = self.dm.voice_level(loud)
        self.assertGreater(s_lvl, 0.1)
        self.assertGreater(n_lvl, s_lvl)
        self.assertGreater(l_lvl, n_lvl)
        self.assertLessEqual(l_lvl, 1.0)


class TestClipboard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ch = load_module("clipboard_tool", LIBEXEC_DIR / "clipboard")

    def test_snippets_handles_text_and_images(self):
        tmp = Path(tempfile.mkdtemp(prefix="test-clip-"))
        try:
            def fake_run(cmd, **_kwargs):
                entry = cmd[2]
                if entry == "1":
                    return subprocess.CompletedProcess(cmd, 0, stdout=b"hello\nworld\n", stderr=b"")
                if entry == "2":
                    return subprocess.CompletedProcess(cmd, 0, stdout=b"\x89PNGdata", stderr=b"")
                return subprocess.CompletedProcess(cmd, 1, stdout=b"", stderr=b"")

            with mock.patch.object(self.ch.subprocess, "run", side_effect=fake_run):
                out = self.ch.snippets(tmp, ["1", "i2", "3"])
            self.assertEqual(out["1"], {"text": "hello\nworld\n", "lines": 2, "chars": 12})
            self.assertEqual(out["2"], {"image": True})
            self.assertEqual((tmp / "2").read_bytes(), b"\x89PNGdata")
            self.assertEqual(out["3"], {"text": "", "lines": 0, "chars": 0})
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_decode_to_and_replace_id_and_stdin_insert(self):
        with tempfile.TemporaryDirectory() as td:
            dest = Path(td) / "preview"
            calls: list[tuple[list[str], object]] = []

            def fake_run(cmd, **kwargs):
                calls.append((cmd, kwargs.get("input")))
                if cmd[:2] == ["cliphist", "decode"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout=b"hello world", stderr=b"")
                if cmd[:2] == ["hyprctl", "activewindow"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout='{"class": "firefox"}', stderr="")
                return subprocess.CompletedProcess(cmd, 0, stdout=b"", stderr=b"")

            with mock.patch.object(self.ch.subprocess, "run", side_effect=fake_run), mock.patch.object(
                self.ch.time, "sleep"
            ):
                self.assertEqual(self.ch.decode_to("42", dest), 0)
                self.assertEqual(dest.read_bytes(), b"hello world")

                self.assertEqual(self.ch.replace_id("42", b"edited"), 0)
                self.assertIn((["cliphist", "-max-items", "500", "store"], b"edited"), calls)
                self.assertIn((["cliphist", "delete"], "42\n"), calls)

                fake_stdin = mock.Mock()
                fake_stdin.buffer = mock.Mock(read=mock.Mock(return_value=b"pasted"))
                with mock.patch.object(self.ch.sys, "stdin", fake_stdin):
                    self.assertEqual(self.ch.insert("-"), 0)
                self.assertIn((["wl-copy"], b"pasted"), calls)

    def test_type_text_copies_and_pastes_by_window_class(self):
        for cls, expected_mods in (
            ("webapp-example", "CTRL"),
            ("com.mitchellh.ghostty", "CTRL SHIFT"),
        ):
            calls: list[tuple[list[str], object]] = []

            def fake_run(cmd, *, _calls=calls, _cls=cls, **kwargs):
                _calls.append((cmd, kwargs.get("input")))
                if cmd[:2] == ["hyprctl", "activewindow"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps({"class": _cls}), stderr="")
                return subprocess.CompletedProcess(cmd, 0, stdout=b"", stderr=b"")

            with mock.patch.object(self.ch.subprocess, "run", side_effect=fake_run), mock.patch.object(
                self.ch.time, "sleep"
            ):
                self.assertEqual(self.ch.type_text("🔥"), 0)

            self.assertIn((["wl-copy"], "🔥".encode()), calls)
            self.assertIn(
                (
                    ["hyprctl", "eval", f'hl.dispatch(hl.dsp.send_shortcut({{ mods = "{expected_mods}", key = "V" }}))'],
                    None,
                ),
                calls,
            )
            self.assertFalse(any(cmd[0] == "wtype" for cmd, _ in calls))

    def test_prune_stamps_new_preserves_recent_deletes_old_and_drops_stale(self):
        day = 86400
        t0 = 1_700_000_000
        with tempfile.TemporaryDirectory(prefix="test-clip-prune-") as td:
            state = Path(td) / "cliphist/seen.json"
            deleted: list[str] = []
            listed = ["10\tfirst item", "11\tsecond item"]

            def fake_run(cmd, **kwargs):
                if cmd == ["cliphist", "list"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout="\n".join(listed) + "\n", stderr="")
                if cmd == ["cliphist", "delete"]:
                    deleted.append(kwargs["input"])
                    return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")
                raise AssertionError(f"unexpected call {cmd}")

            with mock.patch.object(self.ch.subprocess, "run", side_effect=fake_run):
                # First run: stamps unseen IDs without deleting anything.
                self.assertEqual(self.ch.prune(days=7, state_path=state, now=t0), 0)
                self.assertEqual(deleted, [])
                self.assertEqual(json.loads(state.read_text(encoding="utf-8")), {"10": t0, "11": t0})

                # 6 days later: preserves entries under 7 days, stamps new ID 12, drops stale ID 11.
                listed = ["12\tnewest item", "10\tfirst item"]
                self.assertEqual(self.ch.prune(days=7, state_path=state, now=t0 + 6 * day), 0)
                self.assertEqual(deleted, [])
                self.assertEqual(
                    json.loads(state.read_text(encoding="utf-8")),
                    {"10": t0, "12": t0 + 6 * day},
                )

                # 8 days after t0: ID 10 (> 7 days) is deleted; ID 12 (2 days old) is kept.
                self.assertEqual(self.ch.prune(days=7, state_path=state, now=t0 + 8 * day), 1)
                self.assertEqual(deleted, ["10\tfirst item\n"])
                self.assertEqual(json.loads(state.read_text(encoding="utf-8")), {"12": t0 + 6 * day})

    def test_prune_handles_empty_cliphist_db_and_cli_args(self):
        with tempfile.TemporaryDirectory(prefix="test-clip-empty-") as td:
            state = Path(td) / "cliphist/seen.json"
            missing = subprocess.CompletedProcess(
                ["cliphist", "list"], 1, stdout="", stderr="opening db: please store something first\n"
            )
            with mock.patch.object(self.ch.subprocess, "run", return_value=missing):
                self.assertEqual(self.ch.prune(days=7, state_path=state, now=1_700_000_000), 0)
            self.assertFalse(state.exists())

            self.assertEqual(self.ch._parse_prune_days([]), 7)
            self.assertEqual(self.ch._parse_prune_days(["--days", "14"]), 14.0)
            self.assertEqual(self.ch._parse_prune_days(["--days=3"]), 3.0)
            with self.assertRaises(SystemExit):
                self.ch._parse_prune_days(["--days", "-1"])
            with self.assertRaises(SystemExit):
                self.ch._parse_prune_days(["--unknown"])

    def test_paste_active_handles_null_activewindow(self):
        calls: list[list[str]] = []

        def fake_run(argv, **_kw):
            calls.append(argv)
            if argv[:2] == ["hyprctl", "activewindow"]:
                return subprocess.CompletedProcess(argv, 0, stdout="null", stderr="")
            return subprocess.CompletedProcess(argv, 0, stdout="", stderr="")

        with mock.patch.object(self.ch.subprocess, "run", side_effect=fake_run):
            self.ch._paste_active()
        self.assertEqual(len(calls), 2)
        self.assertIn('mods = "CTRL"', calls[1][2])

    def test_insert_propagates_decode_failure(self):
        with mock.patch.object(self.ch.subprocess, "run", return_value=subprocess.CompletedProcess([], 3, stdout=b"")):
            self.assertEqual(self.ch.insert("42"), 3)


class TestApplyUi(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="test-apply-ui-"))
        self.cfg = self.tmp / "config"
        self.state = self.tmp / "state"
        shutil.copytree(REPO / "home/.config/ui", self.cfg / "ui")
        self.env = {
            **os.environ,
            "XDG_CONFIG_HOME": str(self.cfg),
            "XDG_STATE_HOME": str(self.state),
        }
        self.env.pop("ARDIA_CONFIG_HOME", None)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_apply_ui(self, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(LIBEXEC_DIR / "apply-ui"), *args],
            env=self.env if env is None else env,
            capture_output=True,
            text=True,
        )

    def _make_stub_bin(self, *, with_ardia: bool = False) -> tuple[Path, Path]:
        fakebin = self.tmp / f"bin-{'ardia' if with_ardia else 'no-ardia'}"
        fakebin.mkdir(exist_ok=True)
        log = self.tmp / "ardia.log"
        # Stub out live desktop binaries so reload-path tests stay isolated from the host session.
        for name, code in (("pgrep", 1), ("pkill", 1), ("dconf", 0), ("hyprctl", 0)):
            stub = fakebin / name
            stub.write_text(f"#!/bin/sh\nexit {code}\n", encoding="utf-8")
            stub.chmod(0o755)
        if with_ardia:
            ardia = fakebin / "ardia"
            ardia.write_text(
                f"""#!{sys.executable}
import json, pathlib, sys
log = pathlib.Path({str(log)!r})
with log.open("a", encoding="utf-8") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
if sys.argv[1:3] == ["call", "profiles.list"]:
    print(json.dumps([{{"id": "default", "name": "Personal"}}, {{"id": "work", "name": "Work"}}]))
""",
                encoding="utf-8",
            )
            ardia.chmod(0o755)
        return fakebin, log

    def test_dump_returns_valid_json_with_expected_sections(self):
        r = self.run_apply_ui("--dump")
        self.assertEqual(r.returncode, 0, r.stderr)
        data = json.loads(r.stdout)
        self.assertIn("values", data)
        sections = {entry["section"] for entry in data["values"]}
        for section in ("colors", "spacing", "rounding", "border", "opacity", "animation", "font", "theme"):
            self.assertIn(section, sections)
        themes = data["choices"]["theme.name"]
        self.assertGreaterEqual(len(themes), 8)
        for theme in themes:
            self.assertEqual(len(theme["palette"]), 7)
            self.assertTrue(theme["wallpaper"])

        r_fast = self.run_apply_ui("--dump-values")
        self.assertEqual(r_fast.returncode, 0, r_fast.stderr)
        fast = json.loads(r_fast.stdout)
        self.assertEqual(fast["values"], data["values"])
        self.assertEqual(fast["accents"], data["choices"]["accents"])
        self.assertNotIn("choices", fast)

    def test_all_themes_define_full_color_palette(self):
        valid_accents = {"blue", "teal", "green", "yellow", "orange", "red", "pink", "purple", "slate"}
        wall_stems = {p.stem for p in (REPO / "home/.config/hypr/wallpapers").iterdir() if p.is_file()}
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            required = set(tomllib.load(f)["colors"])
        for path in sorted((self.cfg / "ui/themes").glob("*.toml")):
            with path.open("rb") as f:
                parsed = tomllib.load(f)
            self.assertTrue(parsed.get("name"), f"{path.name} missing name")
            self.assertIn(parsed.get("wallpaper"), wall_stems, f"{path.name} wallpaper missing from repo")
            self.assertIn(parsed.get("accent"), valid_accents, f"{path.name} invalid GTK accent")
            missing = required - set(parsed.get("colors", {}))
            self.assertFalse(missing, f"{path.name} missing colors: {sorted(missing)}")

    def test_set_and_reset_roundtrip_updates_toml_and_before_json(self):
        r1 = self.run_apply_ui("--no-reload", "--set=spacing.gaps_in=12")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            parsed = tomllib.load(f)
        self.assertEqual(parsed["spacing"]["gaps_in"], 12)

        before = json.loads((self.state / "ui/before.json").read_text(encoding="utf-8"))
        self.assertIn("spacing.gaps_in", before)

        r2 = self.run_apply_ui("--no-reload", "--reset=spacing.gaps_in")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            restored = tomllib.load(f)
        self.assertEqual(restored["spacing"]["gaps_in"], before["spacing.gaps_in"])

    def test_theme_switch_and_reset_all(self):
        r1 = self.run_apply_ui("--no-reload", "--set=theme.name=gruvbox")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            switched = tomllib.load(f)
        self.assertEqual(switched["theme"]["name"], "gruvbox")
        ui_json = json.loads((self.cfg / "quickshell/ui.json").read_text(encoding="utf-8"))
        self.assertEqual(ui_json["theme"]["name"], "gruvbox")
        nvim_lua = (self.cfg / "nvim/after/plugin/ui.lua").read_text(encoding="utf-8")
        self.assertIn('local theme = "gruvbox"', nvim_lua)

        r2 = self.run_apply_ui("--no-reload", "--reset-all")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            restored = tomllib.load(f)
        self.assertEqual(restored["theme"]["name"], "github")
        nvim_lua = (self.cfg / "nvim/after/plugin/ui.lua").read_text(encoding="utf-8")
        self.assertIn('local theme = "github"', nvim_lua)
        before_path = self.state / "ui/before.json"
        if before_path.exists():
            self.assertEqual(json.loads(before_path.read_text(encoding="utf-8")), {})

    def test_reset_all_prunes_stale_keys_missing_from_ui_toml(self):
        r1 = self.run_apply_ui("--no-reload", "--set=spacing.gaps_in=14")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        before_path = self.state / "ui/before.json"
        before = json.loads(before_path.read_text(encoding="utf-8"))
        orig_gaps = before["spacing.gaps_in"]
        before_path.write_text(json.dumps({"theme.mode": "dark", **before}), encoding="utf-8")

        r2 = self.run_apply_ui("--no-reload", "--reset-all")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            restored = tomllib.load(f)
        self.assertEqual(restored["spacing"]["gaps_in"], orig_gaps)
        self.assertEqual(json.loads(before_path.read_text(encoding="utf-8")), {})

    def test_rejects_unknown_flags_and_invalid_numbers(self):
        r_bad_flag = self.run_apply_ui("--no-such-flag")
        self.assertNotEqual(r_bad_flag.returncode, 0)
        r_nan = self.run_apply_ui("--no-reload", "--set=opacity.active=nan")
        self.assertNotEqual(r_nan.returncode, 0)
        r_abc = self.run_apply_ui("--no-reload", "--set=spacing.gaps_in=abc")
        self.assertNotEqual(r_abc.returncode, 0)

    def test_set_value_handles_backslashes(self):
        r = self.run_apply_ui("--no-reload", r"--set=font.family=Foo\1Bar")
        self.assertEqual(r.returncode, 0, r.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            parsed = tomllib.load(f)
        self.assertEqual(parsed["font"]["family"], r"Foo\1Bar")

    def test_theme_switch_replaces_symlinks_without_dirtying_target(self):
        repo_target = self.tmp / "repo_ui.toml"
        repo_target.write_text((self.cfg / "ui/ui.toml").read_text(encoding="utf-8"), encoding="utf-8")
        orig = repo_target.read_text(encoding="utf-8")
        (self.cfg / "ui/ui.toml").unlink()
        (self.cfg / "ui/ui.toml").symlink_to(repo_target)

        r = self.run_apply_ui("--no-reload", "--set=theme.name=nord")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse((self.cfg / "ui/ui.toml").is_symlink())
        self.assertEqual(repo_target.read_text(encoding="utf-8"), orig)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            self.assertEqual(tomllib.load(f)["theme"]["name"], "nord")

    def test_preview_and_restore_leave_ui_toml_untouched(self):
        orig_toml = (self.cfg / "ui/ui.toml").read_text(encoding="utf-8")
        r1 = self.run_apply_ui("--no-reload", "--preview=kanagawa")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        self.assertEqual((self.cfg / "ui/ui.toml").read_text(encoding="utf-8"), orig_toml)
        self.assertIn('local theme = "kanagawa"', (self.cfg / "nvim/after/plugin/ui.lua").read_text(encoding="utf-8"))
        self.assertIn("background = #1f1f28", (self.cfg / "ghostty/ui.conf").read_text(encoding="utf-8"))

        r2 = self.run_apply_ui("--no-reload", "--preview-restore")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertIn('local theme = "github"', (self.cfg / "nvim/after/plugin/ui.lua").read_text(encoding="utf-8"))
        self.assertIn("background = #0d1117", (self.cfg / "ghostty/ui.conf").read_text(encoding="utf-8"))

    def test_edge_gaps_toggle_controls_effective_gaps_out(self):
        r1 = self.run_apply_ui("--no-reload", "--set=spacing.edge_gaps=false", "--set=spacing.gaps_out=20")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        ui_json = json.loads((self.cfg / "quickshell/ui.json").read_text(encoding="utf-8"))
        self.assertEqual(ui_json["derived"]["gaps_out"], 0)
        self.assertIn("gaps_out = 0,", (self.cfg / "hypr/ui.lua").read_text(encoding="utf-8"))

        r2 = self.run_apply_ui("--no-reload", "--set=spacing.edge_gaps=true")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        ui_json = json.loads((self.cfg / "quickshell/ui.json").read_text(encoding="utf-8"))
        self.assertEqual(ui_json["derived"]["gaps_out"], 20)
        self.assertIn("gaps_out = 20,", (self.cfg / "hypr/ui.lua").read_text(encoding="utf-8"))

    def test_apply_gtk_hides_hidden_files_in_gtk3_and_gtk4(self):
        apply_ui = load_module("apply_ui_unit", LIBEXEC_DIR / "apply-ui")
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            cfg = tomllib.load(f)
        calls: list[tuple[list[str], str]] = []

        def fake_run(cmd, **kwargs):
            calls.append((cmd, kwargs.get("input", "")))
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        with mock.patch.object(apply_ui, "THEMES_DIR", self.cfg / "ui/themes"), mock.patch.object(
            apply_ui.subprocess, "run", side_effect=fake_run
        ):
            apply_ui.apply_gtk(cfg)

        self.assertEqual(len(calls), 1)
        cmd, blob = calls[0]
        self.assertEqual(cmd, ["dconf", "load", "/"])
        sections: dict[str, dict[str, str]] = {}
        current = None
        for line in blob.splitlines():
            if line.startswith("[") and line.endswith("]"):
                current = line[1:-1]
                sections[current] = {}
            elif "=" in line and current is not None:
                k, v = line.split("=", 1)
                sections[current][k] = v
        for schema in ("org/gtk/settings/file-chooser", "org/gtk/gtk4/settings/file-chooser"):
            self.assertEqual(sections[schema]["show-hidden"], "false")

    def test_ardia_sync_writes_theme_preserves_config_and_updates_profiles(self):
        fakebin, log = self._make_stub_bin(with_ardia=True)
        ardia_cfg_dir = self.cfg / "ardia" / "config"
        ardia_cfg_dir.mkdir(parents=True)
        (ardia_cfg_dir / "config.json").write_text(
            json.dumps({"sidebarSide": "right", "shortcuts": {"newTab": "ctrl+t"}}),
            encoding="utf-8",
        )
        env = {**self.env, "PATH": str(fakebin)}

        r = self.run_apply_ui("--set=theme.name=gruvbox", env=env)
        self.assertEqual(r.returncode, 0, r.stderr)

        theme = json.loads((ardia_cfg_dir / "themes" / "hal.json").read_text(encoding="utf-8"))
        for invalid_role in ("surface", "ink", "border"):
            self.assertNotIn(invalid_role, theme["dark"])
        self.assertEqual(theme["dark"]["panel"], "#282828")
        self.assertEqual(theme["dark"]["popoverFill"], "#3c3836")
        self.assertEqual(theme["dark"]["accent"], "#83a598")
        self.assertEqual(theme["dark"]["textPrimary"], "#ebdbb2")
        self.assertEqual(theme["dark"]["panelBorder"], "#665c54")
        self.assertEqual(theme["dark"]["destructive"], "#fb4934")

        cfg = json.loads((ardia_cfg_dir / "config.json").read_text(encoding="utf-8"))
        self.assertEqual(cfg, {"sidebarSide": "right", "shortcuts": {"newTab": "ctrl+t"}, "theme": "hal"})

        calls = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(calls[0][:3], ["call", "profiles.list", "--json"])
        look_params = [json.loads(c[c.index("--params") + 1]) for c in calls[1:] if c[:2] == ["call", "profiles.setLook"]]
        self.assertEqual(
            look_params,
            [{"profile": "default", "theme": "#282828"}, {"profile": "work", "theme": "#282828"}],
        )

    def test_ardia_preview_and_restore_sync_and_respect_no_reload(self):
        fakebin, log = self._make_stub_bin(with_ardia=True)
        env = {**self.env, "PATH": str(fakebin)}

        r_skip = self.run_apply_ui("--no-reload", "--set=theme.name=gruvbox", env=env)
        self.assertEqual(r_skip.returncode, 0, r_skip.stderr)
        self.assertFalse(log.exists())
        self.assertFalse((self.cfg / "ardia").exists())

        r_prev = self.run_apply_ui("--preview=nord", env=env)
        self.assertEqual(r_prev.returncode, 0, r_prev.stderr)
        theme = json.loads((self.cfg / "ardia/config/themes/hal.json").read_text(encoding="utf-8"))
        self.assertEqual(theme["dark"]["accent"], "#88c0d0")

        r_rest = self.run_apply_ui("--preview-restore", env=env)
        self.assertEqual(r_rest.returncode, 0, r_rest.stderr)
        theme = json.loads((self.cfg / "ardia/config/themes/hal.json").read_text(encoding="utf-8"))
        self.assertEqual(theme["dark"]["accent"], "#83a598")

    def test_ardia_sync_noops_when_missing_and_preserves_malformed_config(self):
        fakebin_missing, _ = self._make_stub_bin(with_ardia=False)
        r_missing = self.run_apply_ui("--set=theme.name=nord", env={**self.env, "PATH": str(fakebin_missing)})
        self.assertEqual(r_missing.returncode, 0, r_missing.stderr)
        self.assertFalse((self.cfg / "ardia").exists())

        fakebin_ardia, _ = self._make_stub_bin(with_ardia=True)
        ardia_cfg_dir = self.cfg / "ardia" / "config"
        ardia_cfg_dir.mkdir(parents=True)
        (ardia_cfg_dir / "config.json").write_text("{broken json", encoding="utf-8")

        r_bad = self.run_apply_ui("--set=theme.name=catppuccin", env={**self.env, "PATH": str(fakebin_ardia)})
        self.assertEqual(r_bad.returncode, 0, r_bad.stderr)
        self.assertEqual((ardia_cfg_dir / "config.json").read_text(encoding="utf-8"), "{broken json")
        theme = json.loads((ardia_cfg_dir / "themes" / "hal.json").read_text(encoding="utf-8"))
        self.assertEqual(theme["dark"]["panel"], "#1e1e2e")


class TestApplyApps(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="test-apply-apps-"))
        self.cfg = self.tmp / "config"
        self.cfg.mkdir(parents=True)
        shutil.copytree(REPO / "home/.config/apps", self.cfg / "apps")
        self.old_xdg = os.environ.get("XDG_CONFIG_HOME")
        os.environ["XDG_CONFIG_HOME"] = str(self.cfg)
        self.apps = load_module("apply_apps_unit", LIBEXEC_DIR / "apply-apps")

    def tearDown(self):
        if self.old_xdg is None:
            os.environ.pop("XDG_CONFIG_HOME", None)
        else:
            os.environ["XDG_CONFIG_HOME"] = self.old_xdg
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_save_and_load_choices_roundtrip(self):
        with (self.cfg / "apps/catalog.toml").open("rb") as f:
            catalog = tomllib.load(f)
        choices = {
            "browser": catalog["browsers"][0]["id"],
            "special": [
                self.apps.special(catalog["category"][0], catalog["category"][0]["apps"][0], catalog["category"][0]["key"])
            ],
        }
        self.apps.save(choices)
        loaded = self.apps.load_choices(catalog)
        self.assertEqual(loaded["browser"], choices["browser"])
        self.assertEqual(len(loaded["special"]), 1)
        self.assertEqual(loaded["special"][0]["name"], choices["special"][0]["name"])

    def test_rendered_exes_reads_apps_json(self):
        with (self.cfg / "apps/catalog.toml").open("rb") as f:
            catalog = tomllib.load(f)
        choices = {
            "browser": catalog["browsers"][0]["id"],
            "special": self.apps.standard(catalog) + [
                {"name": "calendar", "key": "C", "title": "Calendar", "app": "Google Calendar", "url": "https://calendar.google.com", "icon": "googlecalendar", "app_icon": "icons/google-calendar.svg"},
            ],
        }
        self.apps.render(catalog, choices)
        exes = self.apps.rendered_exes()
        self.assertEqual(set(exes), {s["name"] for s in choices["special"]})
        self.assertTrue(all(isinstance(v, str) and v for v in exes.values()))
        data = json.loads((self.cfg / "apps/apps.json").read_text(encoding="utf-8"))
        by_name = {s["name"]: s for s in data["specials"]}
        self.assertEqual(by_name["calendar"]["host"], "calendar.google.com")
        self.assertEqual(by_name["calendar"]["icon"], "calendar")
        self.assertEqual(by_name["calendar"]["appIcon"], "")
        self.assertNotIn("host", by_name["files"])
        self.assertIn("application/pdf=", (self.cfg / "hyprland-mimeapps.list").read_text(encoding="utf-8"))

    def test_render_preserves_user_pdf_default_in_mimeapps(self):
        with (self.cfg / "apps/catalog.toml").open("rb") as f:
            catalog = tomllib.load(f)
        choices = {"browser": catalog["browsers"][0]["id"], "special": self.apps.standard(catalog)}
        (self.cfg / "mimeapps.list").write_text(
            "[Default Applications]\napplication/pdf=org.kde.okular.desktop\n",
            encoding="utf-8",
        )
        self.apps.render(catalog, choices)
        hypr_mime = (self.cfg / "hyprland-mimeapps.list").read_text(encoding="utf-8")
        self.assertNotIn("application/pdf=", hypr_mime)
        self.assertIn("text/html=", hypr_mime)

    def test_terminal_special_starts_in_its_dir_only_when_it_exists(self):
        browser = {"engine": "chromium", "exec": "chromium"}
        there = {"name": "ai", "key": "A", "title": "AI", "app": "Agent", "term": "agent", "dir": str(self.tmp)}
        self.assertEqual(self.apps.hypr_special(there, browser)["exe"], f"ghostty +new-window --working-directory={self.tmp} -e agent")
        gone = {**there, "dir": str(self.tmp / "missing")}
        self.assertEqual(self.apps.hypr_special(gone, browser)["exe"], "ghostty +new-window -e agent")

    def test_desktop_entry_handles_leading_comments_and_empty_command(self):
        data_dir = self.tmp / "data"
        apps_dir = data_dir / "applications"
        apps_dir.mkdir(parents=True)
        (apps_dir / "sample-app.desktop").write_text(
            "# leading comment\n[Desktop Entry]\nName=Sample\nExec=/usr/bin/sample-app %u\nIcon=sample-icon\nStartupWMClass=SampleClass\n",
            encoding="utf-8",
        )
        old_data = os.environ.get("XDG_DATA_HOME")
        os.environ["XDG_DATA_HOME"] = str(data_dir)
        try:
            self.assertEqual(self.apps.desktop_entry(""), {})
            found = self.apps.desktop_entry("sample-app")
            self.assertEqual(found["desktop"], "sample-app")
            self.assertEqual(found["app_icon"], "sample-icon")
            self.assertEqual(found["class"], "SampleClass")
        finally:
            if old_data is None:
                os.environ.pop("XDG_DATA_HOME", None)
            else:
                os.environ["XDG_DATA_HOME"] = old_data

    def run_apply_apps(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(LIBEXEC_DIR / "apply-apps"), *args],
            env={**os.environ, "XDG_CONFIG_HOME": str(self.cfg)},
            capture_output=True,
            text=True,
        )

    def test_cli_add_rebind_switch_app_and_remove_preserves_browser_and_custom_specials(self):
        # Seed apps.toml with a non-default browser and a custom hand-written special.
        self.apps.save(
            {
                "browser": "firefox",
                "special": [
                    {"name": "calendar", "key": "C", "title": "Calendar", "app": "Google Calendar", "url": "https://calendar.google.com", "icon": "googlecalendar"},
                    {"name": "scratch", "key": "Z", "title": "Scratch", "app": "MyTool", "exec": "mytool", "class": "MyTool", "icon": "terminal"},
                ],
            }
        )

        # --dump reports configured specials (including fixed activity), free keys, and unadded catalog presets.
        r_dump = self.run_apply_apps("--dump")
        self.assertEqual(r_dump.returncode, 0, r_dump.stderr)
        dump = json.loads(r_dump.stdout)
        self.assertEqual(dump["browser"], "firefox")
        by_name = {s["name"]: s for s in dump["specials"]}
        self.assertEqual(by_name["calendar"]["key"], "C")
        self.assertFalse(by_name["calendar"]["fixed"])
        self.assertTrue(by_name["activity"]["fixed"])
        self.assertNotIn("C", dump["freeKeys"])
        self.assertNotIn("Z", dump["freeKeys"])
        self.assertNotIn("R", dump["freeKeys"])  # fixed activity key
        self.assertNotIn("B", dump["freeKeys"])  # reserved browser key
        avail_ids = {c["id"] for c in dump["available"]}
        self.assertIn("files", avail_ids)
        self.assertNotIn("calendar", avail_ids)
        self.assertNotIn("activity", avail_ids)

        # --add-special adds a catalog preset with explicit app and default free key.
        r_add = self.run_apply_apps("--no-reload", "--add-special", "files", "--app", "Yazi")
        self.assertEqual(r_add.returncode, 0, r_add.stderr)
        with (self.cfg / "apps/apps.toml").open("rb") as f:
            toml_after_add = tomllib.load(f)
        self.assertEqual(toml_after_add["browser"], "firefox")
        names_after_add = {s["name"]: s for s in toml_after_add["special"]}
        self.assertEqual(names_after_add["files"]["app"], "Yazi")
        self.assertEqual(names_after_add["files"]["key"], "F")
        self.assertEqual(names_after_add["scratch"]["exec"], "mytool")

        # --set-key rebinds lowercase input to uppercase and re-renders apps.lua + apps.json.
        r_key = self.run_apply_apps("--no-reload", "--set-key", "files", "u")
        self.assertEqual(r_key.returncode, 0, r_key.stderr)
        apps_json = json.loads((self.cfg / "apps/apps.json").read_text(encoding="utf-8"))
        json_by_name = {s["name"]: s for s in apps_json["specials"]}
        self.assertEqual(json_by_name["files"]["key"], "U")
        apps_lua = (self.cfg / "apps/apps.lua").read_text(encoding="utf-8")
        self.assertIn('key = "U"', apps_lua)
        if shutil.which("luac"):
            self.assertEqual(subprocess.run(["luac", "-p", str(self.cfg / "apps/apps.lua")], capture_output=True).returncode, 0)

        # --set-app switches a category's app while keeping its custom key.
        r_app = self.run_apply_apps("--no-reload", "--set-app", "files", "Nautilus")
        self.assertEqual(r_app.returncode, 0, r_app.stderr)
        with (self.cfg / "apps/apps.toml").open("rb") as f:
            toml_after_app = tomllib.load(f)
        files_entry = next(s for s in toml_after_app["special"] if s["name"] == "files")
        self.assertEqual(files_entry["app"], "Nautilus")
        self.assertEqual(files_entry["key"], "U")

        # --remove-special drops only the target while preserving browser and remaining specials.
        r_rm = self.run_apply_apps("--no-reload", "--remove-special", "files")
        self.assertEqual(r_rm.returncode, 0, r_rm.stderr)
        with (self.cfg / "apps/apps.toml").open("rb") as f:
            toml_after_rm = tomllib.load(f)
        self.assertEqual(toml_after_rm["browser"], "firefox")
        self.assertEqual([s["name"] for s in toml_after_rm["special"]], ["calendar", "scratch"])
        apps_json_after_rm = json.loads((self.cfg / "apps/apps.json").read_text(encoding="utf-8"))
        self.assertNotIn("files", {s["name"] for s in apps_json_after_rm["specials"]})

    def test_cli_validation_rejects_duplicate_reserved_fixed_and_unknown_inputs(self):
        self.apps.save(
            {
                "browser": "ardia",
                "special": [
                    {"name": "calendar", "key": "C", "title": "Calendar", "app": "Google Calendar", "url": "https://calendar.google.com"},
                    {"name": "mail", "key": "E", "title": "Mail", "app": "Gmail", "url": "https://mail.google.com"},
                ],
            }
        )
        orig_toml = (self.cfg / "apps/apps.toml").read_text(encoding="utf-8")

        for bad_args in (
            ("--no-reload", "--set-key", "calendar", "E"),       # duplicate key
            ("--no-reload", "--set-key", "calendar", "B"),       # reserved key
            ("--no-reload", "--set-key", "calendar", "R"),       # fixed category key
            ("--no-reload", "--set-key", "calendar", "1"),       # non-letter
            ("--no-reload", "--set-key", "activity", "T"),       # fixed special
            ("--no-reload", "--set-key", "missing", "T"),        # unknown special
            ("--no-reload", "--add-special", "calendar"),        # duplicate name
            ("--no-reload", "--add-special", "activity"),        # fixed category
            ("--no-reload", "--add-special", "nonexistent"),     # unknown category
            ("--no-reload", "--add-special", "tasks", "--key", "C"),  # duplicate explicit key
            ("--no-reload", "--add-special", "tasks", "--app", "NoSuchApp"),
            ("--no-reload", "--remove-special", "activity"),     # fixed special
            ("--no-reload", "--remove-special", "nonexistent"),  # unknown special
            ("--no-reload", "--app", "Linear"),                  # --app without --add-special
        ):
            r = self.run_apply_apps(*bad_args)
            self.assertNotEqual(r.returncode, 0, f"expected failure for {bad_args}")
            self.assertEqual((self.cfg / "apps/apps.toml").read_text(encoding="utf-8"), orig_toml)

    def test_add_special_falls_back_to_free_key_when_catalog_default_taken_and_writes_atomically(self):
        # Occupy Files' default key "F" with calendar, and symlink apps.toml to verify symlink replacement.
        repo_target = self.tmp / "orig_apps.toml"
        repo_target.write_text(
            'browser = "ardia"\n\n[[special]]\nname = "calendar"\nkey = "F"\ntitle = "Calendar"\napp = "Google Calendar"\nurl = "https://calendar.google.com"\n',
            encoding="utf-8",
        )
        orig = repo_target.read_text(encoding="utf-8")
        (self.cfg / "apps/apps.toml").symlink_to(repo_target)

        r = self.run_apply_apps("--no-reload", "--add-special", "files")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse((self.cfg / "apps/apps.toml").is_symlink())
        self.assertEqual(repo_target.read_text(encoding="utf-8"), orig)
        with (self.cfg / "apps/apps.toml").open("rb") as f:
            parsed = tomllib.load(f)
        files_entry = next(s for s in parsed["special"] if s["name"] == "files")
        self.assertNotEqual(files_entry["key"], "F")
        self.assertRegex(files_entry["key"], r"^[A-Z]$")

    def test_add_desktop_pins_installed_app_or_pwa_with_native_icon(self):
        data_dir = self.tmp / "data"
        apps_dir = data_dir / "applications"
        apps_dir.mkdir(parents=True)
        (apps_dir / "pwa-linear.desktop").write_text(
            "[Desktop Entry]\nName=Linear\nExec=ardia --app=https://linear.app %U\nIcon=linear-pwa\nStartupWMClass=chrome-linear.app__-Default\n",
            encoding="utf-8",
        )
        self.apps.save({"browser": "ardia", "special": []})
        r = subprocess.run(
            [sys.executable, str(LIBEXEC_DIR / "apply-apps"), "--no-reload", "--add-desktop", "pwa-linear"],
            env={**os.environ, "XDG_CONFIG_HOME": str(self.cfg), "XDG_DATA_HOME": str(data_dir)},
            capture_output=True,
            text=True,
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        with (self.cfg / "apps/apps.toml").open("rb") as f:
            parsed = tomllib.load(f)
        added = next(s for s in parsed["special"] if s["name"] == "linear")
        self.assertEqual(added["desktop"], "pwa-linear")
        self.assertEqual(added["app_icon"], "linear-pwa")
        self.assertEqual(added["exec"], "ardia --app=https://linear.app")
        self.assertIn("chrome-linear", added["class"])
        # Duplicate pin is rejected cleanly.
        r2 = subprocess.run(
            [sys.executable, str(LIBEXEC_DIR / "apply-apps"), "--no-reload", "--add-desktop", "pwa-linear"],
            env={**os.environ, "XDG_CONFIG_HOME": str(self.cfg), "XDG_DATA_HOME": str(data_dir)},
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(r2.returncode, 0)


class TestBtAgent(unittest.TestCase):
    def test_rejects_pairing_when_adapter_not_pairable_and_locks_adapter(self):
        try:
            bt = load_module("bt_agent_unit", LIBEXEC_DIR / "bt-agent")
        except ImportError:
            self.skipTest("requires python-dbus and python-gobject")

        set_calls: list[tuple[str, str, object]] = []

        class FakeProps:
            def __init__(self, values):
                self.values = values

            def Get(self, iface, prop):
                return self.values[(iface, prop)]

            def Set(self, iface, prop, val):
                set_calls.append((iface, prop, val))
                self.values[(iface, prop)] = val

        adapter = FakeProps({("org.bluez.Adapter1", "Pairable"): False})
        bt.lock_adapter(adapter)
        self.assertIn(("org.bluez.Adapter1", "Discoverable", False), set_calls)
        self.assertIn(("org.bluez.Adapter1", "Pairable", False), set_calls)

        class FakeBus:
            def __init__(self, pairable: bool):
                self.objects = {
                    "/org/bluez/hci0/dev_AA": FakeProps({("org.bluez.Device1", "Adapter"): "/org/bluez/hci0"}),
                    "/org/bluez/hci0": FakeProps({("org.bluez.Adapter1", "Pairable"): pairable}),
                }

            def get_object(self, _service, path):
                return self.objects[path]

        with mock.patch.object(bt.dbus, "Interface", side_effect=lambda obj, _iface: obj):
            with self.assertRaises(bt.Rejected):
                bt.check_pairable(FakeBus(False), "/org/bluez/hci0/dev_AA")
            bt.check_pairable(FakeBus(True), "/org/bluez/hci0/dev_AA")


def load_gi_module(test: unittest.TestCase, name: str, path: Path, reason: str):
    # Packages like at-spi2-core ship gi/overrides/ without python-gobject, leaving
    # an implicit PEP 420 namespace package whose `import gi` succeeds without require_version.
    try:
        import gi
    except ImportError:
        test.skipTest(reason)
    if not hasattr(gi, "require_version"):
        test.skipTest(reason)
    try:
        return load_module(name, path)
    except (ImportError, ValueError):
        test.skipTest(reason)


class TestWebcamOverlay(unittest.TestCase):
    def test_edge_at_detects_edges_corners_and_center(self):
        cam = load_gi_module(
            self, "webcam_overlay", LIB_DIR / "webcam-overlay.py", "GTK4/GStreamer bindings not available"
        )
        Gdk = cam.Gdk
        self.assertEqual(cam.edge_at(4, 4, 300, 200), (Gdk.SurfaceEdge.NORTH_WEST, "nwse-resize"))
        self.assertEqual(cam.edge_at(296, 4, 300, 200), (Gdk.SurfaceEdge.NORTH_EAST, "nesw-resize"))
        self.assertEqual(cam.edge_at(4, 196, 300, 200), (Gdk.SurfaceEdge.SOUTH_WEST, "nesw-resize"))
        self.assertEqual(cam.edge_at(296, 196, 300, 200), (Gdk.SurfaceEdge.SOUTH_EAST, "nwse-resize"))
        self.assertEqual(cam.edge_at(4, 100, 300, 200), (Gdk.SurfaceEdge.WEST, "ew-resize"))
        self.assertEqual(cam.edge_at(150, 196, 300, 200), (Gdk.SurfaceEdge.SOUTH, "ns-resize"))
        self.assertEqual(cam.edge_at(150, 100, 300, 200), (None, "grab"))


class TestRecordPortal(unittest.TestCase):
    def test_pipeline_builder_includes_pipewire_and_optional_audio(self):
        rp = load_gi_module(
            self, "record_portal", LIB_DIR / "record-portal.py", "GStreamer/Gio bindings not available"
        )
        rp.Gst.init(None)
        no_audio = rp.build_pipeline_desc(7, 42, "/tmp/out.mp4", "", "x264")
        self.assertIn("pipewiresrc fd=7 path=42", no_audio)
        self.assertIn("videocrop name=evencrop", no_audio)
        self.assertIn("x264enc", no_audio)
        self.assertNotIn("pulsesrc", no_audio)
        with_audio = rp.build_pipeline_desc(7, 42, "/tmp/out.mp4", "record_mix.monitor", "x264")
        self.assertIn('pulsesrc device="record_mix.monitor"', with_audio)
        self.assertIn("audioconvert ! audioresample ! audio/x-raw,rate=48000,channels=2", with_audio)
        self.assertIn("avenc_aac", with_audio)

    def test_vaapi_encoder_selection_uses_nv12_and_falls_back_to_x264(self):
        rp = load_gi_module(
            self, "record_portal", LIB_DIR / "record-portal.py", "GStreamer/Gio bindings not available"
        )
        rp.Gst.init(None)
        orig_find = rp.Gst.ElementFactory.find
        try:
            rp.Gst.ElementFactory.find = lambda name: object() if name == "vah264enc" else None
            desc = rp.build_pipeline_desc(7, 42, "/tmp/out.mp4", "", "vaapi")
            self.assertIn("vah264enc", desc)
            self.assertIn("video/x-raw,format=NV12", desc)

            rp.Gst.ElementFactory.find = lambda name: object() if name == "vaapih264enc" else None
            desc2 = rp.build_pipeline_desc(7, 42, "/tmp/out.mp4", "", "vaapi")
            self.assertIn("vaapih264enc", desc2)
            self.assertIn("video/x-raw,format=NV12", desc2)

            rp.Gst.ElementFactory.find = lambda _name: None
            fallback = rp.build_pipeline_desc(7, 42, "/tmp/out.mp4", "", "vaapi")
            self.assertIn("x264enc", fallback)
            self.assertIn("video/x-raw,format=I420", fallback)
        finally:
            rp.Gst.ElementFactory.find = orig_find

    def test_even_crop_probe_encodes_odd_dimensions_with_x264(self):
        rp = load_gi_module(
            self, "record_portal", LIB_DIR / "record-portal.py", "GStreamer/Gio bindings not available"
        )
        rp.Gst.init(None)
        if rp.Gst.ElementFactory.find("x264enc") is None or rp.Gst.ElementFactory.find("videocrop") is None:
            self.skipTest("x264enc/videocrop not installed")
        with tempfile.TemporaryDirectory(prefix="test-rec-portal-") as td:
            out = Path(td) / "odd.mp4"
            desc = (
                "videotestsrc num-buffers=10 ! video/x-raw,format=BGRx,width=321,height=243,framerate=30/1 "
                "! videocrop name=evencrop ! videoconvert ! video/x-raw,format=I420 "
                "! x264enc speed-preset=ultrafast tune=zerolatency ! h264parse ! queue ! mux. "
                f'mp4mux name=mux faststart=true ! filesink location="{out}"'
            )
            pipeline = rp.Gst.parse_launch(desc)
            assert isinstance(pipeline, rp.Gst.Pipeline)
            rp.attach_even_crop_probe(pipeline)
            loop = rp.GLib.MainLoop()
            errors: list[str] = []

            def on_msg(_bus, msg):
                if msg.type == rp.Gst.MessageType.EOS:
                    loop.quit()
                elif msg.type == rp.Gst.MessageType.ERROR:
                    err, _dbg = msg.parse_error()
                    errors.append(str(err))
                    loop.quit()

            bus = pipeline.get_bus()
            assert bus is not None
            bus.add_signal_watch()
            bus.connect("message", on_msg)
            self.assertNotEqual(pipeline.set_state(rp.Gst.State.PLAYING), rp.Gst.StateChangeReturn.FAILURE)
            loop.run()
            bus.remove_signal_watch()
            pipeline.set_state(rp.Gst.State.NULL)
            self.assertEqual(errors, [])
            self.assertTrue(out.exists() and out.stat().st_size > 0)


class TestCloudDrive(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cd = load_module("cloud_drive", LIBEXEC_DIR / "cloud-drive")

    def test_google_credentials_validation(self):
        self.assertIsNone(
            self.cd.validate_google_credentials(
                "123456-abc9xyz.apps.googleusercontent.com",
                "GOCSPX-secretValue123",
            )
        )
        self.assertIsNotNone(self.cd.validate_google_credentials("bad-id", "GOCSPX-123"))
        self.assertIsNotNone(
            self.cd.validate_google_credentials("123456-abc9xyz.apps.googleusercontent.com", "has space")
        )

    def test_nextcloud_webdav_url(self):
        self.assertEqual(
            self.cd.nextcloud_webdav_url("cloud.example.com", "alice"),
            "https://cloud.example.com/remote.php/dav/files/alice/",
        )
        self.assertEqual(
            self.cd.nextcloud_webdav_url("https://cloud.example.com/", "alice"),
            "https://cloud.example.com/remote.php/dav/files/alice/",
        )
        self.assertEqual(
            self.cd.nextcloud_webdav_url("https://dav.example.com/dav/personal", "alice"),
            "https://dav.example.com/dav/personal/",
        )

    def test_alias_resolution_shared_client_and_save_client(self):
        cfg = {
            "gdrive": {"type": "drive"},
            "Cloud": {"type": "alias", "remote": "gdrive:Docs"},
            "own": {"type": "drive", "client_id": "1-a.apps.googleusercontent.com", "client_secret": "GOCSPX-x"},
        }
        self.assertEqual(self.cd.base_of("Cloud", cfg), "gdrive")
        self.assertTrue(self.cd.shared_client("Cloud", cfg))
        self.assertFalse(self.cd.shared_client("own", cfg))
        with tempfile.TemporaryDirectory(prefix="test-cloud-client-") as td:
            cf = Path(td) / "google-client"
            self.assertEqual(self.cd.own_client(cfg, cf), ("1-a.apps.googleusercontent.com", "GOCSPX-x"))
            self.cd.save_client("2-b.apps.googleusercontent.com", "GOCSPX-y", cf)
            self.assertEqual(self.cd.own_client({}, cf), ("2-b.apps.googleusercontent.com", "GOCSPX-y"))
            self.assertEqual(cf.stat().st_mode & 0o777, 0o600)

    def test_bad_name_checks_characters_and_nonempty_folder(self):
        with tempfile.TemporaryDirectory(prefix="test-cloud-home-") as td:
            home = Path(td)
            (home / "Occupied").mkdir()
            (home / "Occupied" / "file.txt").write_text("hi", encoding="utf-8")
            (home / "Empty").mkdir()
            (home / "RegularFile").write_text("hi", encoding="utf-8")
            with mock.patch.object(self.cd, "systemctl", return_value=False):
                self.assertIsNotNone(self.cd.bad_name("bad name", {}, home))
                self.assertIsNotNone(self.cd.bad_name("Occupied", {}, home))
                self.assertIsNotNone(self.cd.bad_name("RegularFile", {}, home))
                self.assertIsNone(self.cd.bad_name("Empty", {}, home))
                self.assertIsNone(self.cd.bad_name("GoogleDrive", {}, home))


class TestNetwork(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.net = load_module("network_unit", LIBEXEC_DIR / "network")

    def test_parse_connections_handles_escaped_colons_and_primary(self):
        sample = (
            "u1:Office\\:5G:802-11-wireless:yes:wlan0\n"
            "u2:tailscale0:tun:yes:tailscale0\n"
            "u3:Work VPN:vpn:no:\n"
            "u4:WG Tunnel:wireguard:yes:wg0\n"
            "u5:tun0:tun:yes:tun0\n"
        )
        conns = self.net.parse_connections(sample)
        self.assertEqual(conns[0]["name"], "Office:5G")
        primary = self.net.active_primary_connection(conns)
        self.assertEqual(primary["uuid"], "u1")

        vpns = self.net.list_vpns(conns)
        self.assertEqual([(v["name"], v["type"], v["active"], v["source"]) for v in vpns], [
            ("WG Tunnel", "WireGuard", True, "nm"),
            ("tun0", "Tunnel", True, "external"),
            ("Work VPN", "VPN", False, "nm"),
        ])

    def test_detect_dns_preset(self):
        self.assertEqual(self.net.detect_dns_preset(False, "1.1.1.1"), "auto")
        self.assertEqual(self.net.detect_dns_preset(True, ""), "auto")
        self.assertEqual(self.net.detect_dns_preset(True, "1.1.1.1,1.0.0.1"), "cloudflare")
        self.assertEqual(self.net.detect_dns_preset(True, "9.9.9.9 149.112.112.112"), "quad9")
        self.assertEqual(self.net.detect_dns_preset(True, "194.242.2.2"), "mullvad")
        self.assertEqual(self.net.detect_dns_preset(True, "8.8.8.8 8.8.4.4"), "google")
        self.assertEqual(self.net.detect_dns_preset(True, "10.0.0.53"), "custom")


class TestDefaultApps(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.da = load_module("default_apps_unit", LIBEXEC_DIR / "default-apps")

    def test_scan_dump_and_set_preserves_symlink_target(self):
        with tempfile.TemporaryDirectory(prefix="test-default-apps-") as td:
            root = Path(td)
            apps_dir = root / "apps"
            apps_dir.mkdir()
            (apps_dir / "browser.desktop").write_text(
                "[Desktop Entry]\nName=Browser\nMimeType=text/html;x-scheme-handler/http;application/pdf;\n",
                encoding="utf-8",
            )
            (apps_dir / "reader.desktop").write_text(
                "[Desktop Entry]\nName=Reader\nMimeType=application/pdf;\n",
                encoding="utf-8",
            )
            entries = self.da.scan_desktop_entries([apps_dir])
            roles = self.da.dump_roles(entries, query_fn=lambda m: "browser.desktop" if m == "application/pdf" else "")
            pdf = next(r for r in roles if r["role"] == "pdf")
            self.assertEqual(pdf["value"], "browser.desktop")
            self.assertEqual([c["value"] for c in pdf["choices"]], ["browser.desktop", "reader.desktop"])

            repo_mime = root / "repo-mimeapps.list"
            repo_mime.write_text("[Default Applications]\napplication/pdf=browser.desktop\n", encoding="utf-8")
            user_mime = root / "mimeapps.list"
            user_mime.symlink_to(repo_mime)
            hypr_mime = root / "hyprland-mimeapps.list"
            hypr_mime.write_text("[Default Applications]\napplication/pdf=browser.desktop\n", encoding="utf-8")

            self.da.set_role("pdf", "reader.desktop", mimeapps_path=user_mime, hypr_mimeapps_path=hypr_mime)
            self.assertFalse(user_mime.is_symlink())
            self.assertIn("application/pdf=browser.desktop", repo_mime.read_text(encoding="utf-8"))
            self.assertIn("application/pdf=reader.desktop", user_mime.read_text(encoding="utf-8"))
            self.assertIn("application/pdf=reader.desktop", hypr_mime.read_text(encoding="utf-8"))


class TestShellDebug(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sd = load_module("shell_debug_unit", LIBEXEC_DIR / "shell-debug")

    def test_quickshell_parser_classifies_and_filters_noise(self):
        ev = self.sd.parse_quickshell_line(
            "\x1b[33mWARN\x1b[0m scene: @views/actionmenu/SoundSubView.qml[634:-1]: "
            "TypeError: Cannot read property 'length' of null"
        )
        self.assertIsNotNone(ev)
        self.assertEqual(ev["severity"], "error")
        self.assertEqual(ev["location"], "views/actionmenu/SoundSubView.qml:634")
        self.assertEqual(ev["message"], "TypeError: Cannot read property 'length' of null")

        warn = self.sd.parse_quickshell_line(
            "  WARN scene: @Audio.qml[30:2]: Unable to assign [undefined] to double"
        )
        self.assertIsNotNone(warn)
        self.assertEqual(warn["severity"], "warn")
        self.assertEqual(warn["location"], "Audio.qml:30")

        # Known benign third-party noise is ignored.
        self.assertIsNone(
            self.sd.parse_quickshell_line(
                "WARN scene: QML QQuickImage* at @widgets/NotificationCard.qml[267:3]: "
                "Cannot open: file:///tmp/org.chromium.Chromium.scoped_dir.abc/icon.png"
            )
        )
        self.assertIsNone(
            self.sd.parse_quickshell_line(
                "WARN quickshell.dbus.properties: Error updating property org.kde.StatusNotifierItem:IconName"
            )
        )

    def test_hyprland_and_systemd_parsers(self):
        hev = self.sd.parse_hyprland_line(
            "[ERR] lua error: hyprland/workspaces.lua:412: attempt to index a nil value (local 'ws')"
        )
        self.assertIsNotNone(hev)
        self.assertEqual(hev["source"], "hyprland")
        self.assertEqual(hev["location"], "hyprland/workspaces.lua:412")

        self.assertIsNone(
            self.sd.parse_hyprland_line("ERR from aquamarine ]: drm: Cannot commit when a page-flip is awaiting")
        )

        # Skips self/quickshell, PAM .scope failures, and test probe cleanTimersEv coredumps.
        self.assertIsNone(self.sd.parse_systemd_journal_entry({"_SYSTEMD_USER_UNIT": "quickshell.service", "MESSAGE": "x"}))
        self.assertIsNone(self.sd.parse_systemd_journal_entry({"_SYSTEMD_USER_UNIT": "shell-debug.service", "MESSAGE": "x"}))
        self.assertIsNone(
            self.sd.parse_systemd_journal_entry(
                {"_SYSTEMD_USER_UNIT": "app-ghostty.scope", "MESSAGE": "pam_unix(sudo:auth): conversation failed"}
            )
        )
        self.assertIsNone(
            self.sd.parse_systemd_journal_entry(
                {
                    "SYSLOG_IDENTIFIER": "systemd-coredump",
                    "MESSAGE": "Process 123 (Hyprland) dumped core\n#1 _ZN6Config3Lua14CConfigManager11cleanTimersEv",
                }
            )
        )
        dump = self.sd.parse_systemd_journal_entry(
            {
                "SYSLOG_IDENTIFIER": "systemd-coredump",
                "PRIORITY": "2",
                "MESSAGE": "Process 999 (waybar) of user 1000 dumped core.\nStack trace...",
            }
        )
        self.assertIsNotNone(dump)
        self.assertEqual(dump["message"], "Process (waybar) dumped core")

    def test_event_store_dedup_cooldown_and_clear(self):
        with tempfile.TemporaryDirectory(prefix="test-shell-debug-") as td:
            store = self.sd.EventStore(Path(td), cooldown_sec=60.0)
            ev1 = self.sd.parse_quickshell_line(
                "WARN scene: @views/launcher/Arrangement.qml[160:-1]: "
                "TypeError: Property 'follow' of object QQuickRectangle(0x7f112233) is not a function"
            )
            ev2 = self.sd.parse_quickshell_line(
                "WARN scene: @views/launcher/Arrangement.qml[160:-1]: "
                "TypeError: Property 'follow' of object QQuickRectangle(0x7faabbcc) is not a function"
            )
            self.assertEqual(ev1["fingerprint"], ev2["fingerprint"])

            notify1, count1 = store.record(ev1, now_mono=100.0)
            notify2, count2 = store.record(ev2, now_mono=110.0)
            notify3, count3 = store.record(ev2, now_mono=165.0)
            self.assertTrue(notify1)
            self.assertFalse(notify2)
            self.assertTrue(notify3)
            self.assertEqual((count1, count2, count3), (1, 2, 3))

            summary = json.loads((Path(td) / "summary.json").read_text(encoding="utf-8"))
            self.assertEqual(summary["errors"], 3)
            self.assertEqual(summary["unique"], 1)

            store.clear()
            cleared = json.loads((Path(td) / "summary.json").read_text(encoding="utf-8"))
            self.assertEqual(cleared["total"], 0)
            self.assertEqual(cleared["unique"], 0)

    def test_quickshell_assembler_coalesces_caused_by_and_resolves_on_reload(self):
        asm = self.sd.QuickshellLogAssembler(flush_sec=0.15)
        lines = [
            " ERROR: Failed to load configuration",
            " ERROR:   caused by @shell.qml[10:2]: Type WallpaperView unavailable",
            " ERROR:   caused by @views/WallpaperView.qml[-1:-1]: Type Audio unavailable",
            " ERROR:   caused by @Audio.qml[7:1]: Script qs:@/qs/AudioModel.js unavailable",
            " ERROR:   caused by @AudioModel.js[-1:-1]: File not found",
        ]
        emitted: list[dict] = []
        for idx, line in enumerate(lines):
            evs, reloaded = asm.feed(line, now_mono=10.0 + idx * 0.01)
            emitted.extend(evs)
            self.assertFalse(reloaded)
        self.assertEqual(emitted, [])
        self.assertEqual(asm.flush(now_mono=10.10), [])
        emitted.extend(asm.flush(now_mono=10.25))
        self.assertEqual(len(emitted), 1)
        self.assertEqual(emitted[0]["location"], "AudioModel.js")
        self.assertEqual(emitted[0]["message"], "Failed to load configuration: File not found")
        self.assertTrue(emitted[0]["reload_error"])

        # Clean reload signal is detected and resolves only reload errors, preserving runtime warnings.
        with tempfile.TemporaryDirectory(prefix="test-shell-debug-reload-") as td:
            store = self.sd.EventStore(Path(td), cooldown_sec=60.0)
            store.record(emitted[0], now_mono=10.25)
            runtime_warn = self.sd.parse_quickshell_line(
                "  WARN scene: @Bar.qml[42:2]: Binding loop detected for property \"width\""
            )
            store.record(runtime_warn, now_mono=10.30)

            evs2, reloaded = asm.feed("  INFO: Configuration Loaded", now_mono=11.0)
            self.assertEqual(evs2, [])
            self.assertTrue(reloaded)
            removed = store.resolve_reload_errors()
            self.assertEqual(removed, 1)
            summary = json.loads((Path(td) / "summary.json").read_text(encoding="utf-8"))
            self.assertEqual(summary["errors"], 0)
            self.assertEqual(summary["warnings"], 1)
            self.assertEqual(summary["unique"], 1)

    def test_notification_batcher_coalesces_bursts_and_formats_summary(self):
        batcher = self.sd.NotificationBatcher(batch_sec=0.5, max_wait_sec=1.5)
        e1 = self.sd.parse_quickshell_line("  WARN scene: @Audio.qml[34:2]: Unable to assign [undefined] to double")
        e2 = self.sd.parse_quickshell_line("  ERROR: @Bar.qml[12:2]: TypeError: Cannot read property 'x' of null")
        batcher.add(e1, 1, now_mono=100.0)
        batcher.add(e2, 2, now_mono=100.2)
        self.assertEqual(batcher.pop_ready(now_mono=100.5), [])

        ready = batcher.pop_ready(now_mono=100.75)
        self.assertEqual(len(ready), 2)
        urgency, title, body, snippet = self.sd.format_batch_notification(ready, Path("/tmp/errors.jsonl"))
        self.assertEqual(urgency, "critical")
        self.assertIn("1 error, 1 warning", title)
        self.assertIn("Audio.qml:34", body)
        self.assertIn("Bar.qml:12 ×2", body)
        self.assertIn("[quickshell:warn] Audio.qml:34", snippet)
        self.assertIn("[quickshell:error] Bar.qml:12", snippet)

        # Single-item batch keeps the concise single-event title format.
        u1, t1, b1, _ = self.sd.format_batch_notification([(e1, 3)], Path("/tmp/errors.jsonl"))
        self.assertEqual(u1, "normal")
        self.assertEqual(t1, "Debug · quickshell: Audio.qml:34 (×3)")
        self.assertIn("Unable to assign", b1)

    def test_teardown_undefined_grace_and_external_clear_sync(self):
        asm = self.sd.QuickshellLogAssembler(flush_sec=0.15, teardown_grace_sec=2.0)
        _, reloaded = asm.feed("  INFO: Configuration Loaded", now_mono=50.0)
        self.assertTrue(reloaded)
        # Dead-context `Unable to assign [undefined]` right after reload is suppressed...
        evs_teardown, _ = asm.feed("  WARN scene: @System.qml[89:2]: Unable to assign [undefined] to int", now_mono=50.8)
        self.assertEqual(evs_teardown, [])
        # ...while real errors at reload time and runtime undefined warnings after the window are kept.
        evs_err, _ = asm.feed("  WARN scene: @Bar.qml[12:2]: TypeError: Cannot read property 'x' of null", now_mono=50.9)
        self.assertEqual(len(evs_err), 1)
        evs_late, _ = asm.feed("  WARN scene: @System.qml[89:2]: Unable to assign [undefined] to int", now_mono=53.0)
        self.assertEqual(len(evs_late), 1)

        # External `shell-debug clear` resets a long-running watcher's in-memory EventStore.
        with tempfile.TemporaryDirectory(prefix="test-shell-debug-sync-") as td:
            watcher = self.sd.EventStore(Path(td), cooldown_sec=60.0)
            watcher.record(evs_err[0], now_mono=100.0)
            self.sd.EventStore(Path(td)).clear()
            watcher.record(evs_late[0], now_mono=105.0)
            summary = json.loads((Path(td) / "summary.json").read_text(encoding="utf-8"))
            self.assertEqual(summary["total"], 1)
            self.assertEqual(summary["errors"], 0)
            self.assertEqual(summary["warnings"], 1)

    def test_reload_toast_grace_delay_and_snappy_runtime_errors(self):
        batcher = self.sd.NotificationBatcher(batch_sec=0.5, max_wait_sec=1.5, reload_grace_sec=2.5)
        reload_events = [
            self.sd.parse_quickshell_line(" ERROR: Failed to load configuration"),
            self.sd.parse_quickshell_line(" WARN scene: @views/Bar.qml[12:2]: AudioView is not a type"),
            self.sd.parse_quickshell_line(" ERROR: @shell.qml[10:2]: Type WallpaperView unavailable"),
        ]
        for ev in reload_events:
            self.assertIsNotNone(ev)
            self.assertTrue(self.sd.is_reload_error_event(ev))

        runtime_err = self.sd.parse_quickshell_line(
            " WARN scene: @Bar.qml[18:2]: TypeError: Cannot read property 'x' of null"
        )
        self.assertIsNotNone(runtime_err)
        self.assertFalse(self.sd.is_reload_error_event(runtime_err))

        # Reload error stays buffered past the normal 0.5s/1.5s windows while runtime errors still toast fast.
        batcher.add(reload_events[0], 1, now_mono=100.0)
        batcher.add(runtime_err, 1, now_mono=100.1)
        self.assertEqual(batcher.pop_ready(now_mono=100.5), [])

        ready_runtime = batcher.pop_ready(now_mono=100.65)
        self.assertEqual([ev for ev, _ in ready_runtime], [runtime_err])
        self.assertTrue(batcher.has_pending)
        self.assertEqual(batcher.pop_ready(now_mono=102.0), [])

        # `INFO: Configuration Loaded` within the grace window cancels pending reload toasts cleanly.
        batcher.drop_reload_errors()
        self.assertFalse(batcher.has_pending)
        self.assertEqual(batcher.pop_ready(now_mono=103.0), [])

        # Without a clean reload, the reload error toasts once the grace window elapses.
        batcher.add(reload_events[1], 1, now_mono=200.0)
        self.assertEqual(batcher.pop_ready(now_mono=202.4), [])
        ready_reload = batcher.pop_ready(now_mono=202.5)
        self.assertEqual([ev for ev, _ in ready_reload], [reload_events[1]])

    def test_systemd_filters_bluez_teardown_hypr_no_coredump_and_terminal_scopes(self):
        # HAL-124: PipeWire BlueZ node teardown race on Bluetooth disconnect is ignored...
        for node in ("bluez_output.AA_BB_CC_DD_EE_FF.1-82", "bluez_input.AA_BB_CC_DD_EE_FF.0-83"):
            self.assertIsNone(
                self.sd.parse_systemd_journal_entry(
                    {
                        "_SYSTEMD_USER_UNIT": "pipewire.service",
                        "PRIORITY": "3",
                        "MESSAGE": f"pw.node: ({node}) running -> error (Received error event)",
                    }
                )
            )
        # ...while real PipeWire errors still alert.
        pw_real = self.sd.parse_systemd_journal_entry(
            {
                "_SYSTEMD_USER_UNIT": "pipewire.service",
                "PRIORITY": "3",
                "MESSAGE": "pw.node: (alsa_output.pci-0000_00_1f.3.analog-stereo-42) running -> error (Received error event)",
            }
        )
        self.assertIsNotNone(pw_real)
        self.assertEqual(pw_real["location"], "pipewire.service")

        # HAL-125: Hyprland --verify-config abnormal exit without coredump is ignored...
        self.assertIsNone(
            self.sd.parse_systemd_journal_entry(
                {
                    "SYSLOG_IDENTIFIER": "systemd-coredump",
                    "PRIORITY": "2",
                    "MESSAGE": "Process 4123 (Hyprland) of user 1000 terminated abnormally without generating a coredump.",
                }
            )
        )
        # ...while real Hyprland coredumps and other services' abnormal exits still alert.
        hypr_real = self.sd.parse_systemd_journal_entry(
            {
                "SYSLOG_IDENTIFIER": "systemd-coredump",
                "PRIORITY": "2",
                "MESSAGE": "Process 4123 (Hyprland) of user 1000 dumped core.\n#0 real_crash",
            }
        )
        self.assertIsNotNone(hypr_real)
        self.assertEqual(hypr_real["message"], "Process (Hyprland) dumped core")
        waybar_no_dump = self.sd.parse_systemd_journal_entry(
            {
                "SYSLOG_IDENTIFIER": "systemd-coredump",
                "PRIORITY": "2",
                "MESSAGE": "Process 999 (waybar) of user 1000 terminated abnormally without generating a coredump.",
            }
        )
        self.assertIsNotNone(waybar_no_dump)

        # HAL-140: Transient interactive terminal scopes are ignored...
        for scope in (
            "app-ghostty-surface-transient-42.scope",
            "app-com.mitchellh.ghostty-12345.scope",
            "app-kitty-999.scope",
        ):
            self.assertIsNone(
                self.sd.parse_systemd_journal_entry(
                    {
                        "_SYSTEMD_USER_UNIT": scope,
                        "SYSLOG_IDENTIFIER": "pipewire",
                        "PRIORITY": "3",
                        "MESSAGE": "pw.conf: can't load config pipewire.conf",
                    }
                )
            )
        # ...while the terminal service unit itself and non-terminal app scopes still alert.
        ghostty_svc = self.sd.parse_systemd_journal_entry(
            {
                "_SYSTEMD_USER_UNIT": "app-com.mitchellh.ghostty.service",
                "PRIORITY": "3",
                "MESSAGE": "fatal renderer error",
            }
        )
        self.assertIsNotNone(ghostty_svc)
        firefox_scope = self.sd.parse_systemd_journal_entry(
            {
                "_SYSTEMD_USER_UNIT": "app-firefox-1234.scope",
                "PRIORITY": "3",
                "MESSAGE": "fatal sandbox crash",
            }
        )
        self.assertIsNotNone(firefox_scope)


class TestAudioDevices(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ad = load_module("audio_devices_unit", LIB_DIR / "audio-devices.py")

    def test_port_availability_and_icon_classification(self):
        unplugged_mic = {
            "description": "Dock USB Audio Mono",
            "active_port": "analog-input-mic",
            "ports": [{"name": "analog-input-mic", "type": "Mic", "availability": "not available"}],
            "properties": {},
        }
        self.assertFalse(self.ad.is_port_available(unplugged_mic))
        self.assertEqual(self.ad.classify_icon(unplugged_mic, is_sink=False), "mic")

        usb_headphones = {
            "description": "USB Headphones",
            "active_port": "analog-output",
            "ports": [{"name": "analog-output", "type": "Analog", "availability": "availability unknown"}],
            "properties": {},
        }
        self.assertTrue(self.ad.is_port_available(usb_headphones))
        self.assertEqual(self.ad.classify_icon(usb_headphones, is_sink=True), "headphones")

        hdmi_sink = {
            "description": "GPU Digital Stereo",
            "active_port": "hdmi-output-0",
            "ports": [{"name": "hdmi-output-0", "type": "HDMI", "availability": "available"}],
            "properties": {},
        }
        self.assertEqual(self.ad.classify_icon(hdmi_sink, is_sink=True), "monitor")

        webcam_src = {
            "description": "Integrated Camera",
            "active_port": "",
            "ports": [],
            "properties": {"device.form_factor": "webcam"},
        }
        self.assertEqual(self.ad.classify_icon(webcam_src, is_sink=False), "webcam")


class TestHal(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if str(HAL_LIB_DIR) not in sys.path:
            sys.path.insert(0, str(HAL_LIB_DIR))
        import hal
        from hal import cli, health, hypr, ipc, shell, system
        from hal import help as hal_help

        cls.hal_pkg = hal
        cls.cli = cli
        cls.health = health
        cls.hal_help = hal_help
        cls.hypr = hypr
        cls.ipc = ipc
        cls.shell = shell
        cls.system = system

    def test_monitors_valid_catches_overlaps_and_gaps(self):
        a = {"name": "eDP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        b = {"name": "DP-6", "x": 1920, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        overlap = {"name": "DP-6", "x": 100, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        gap = {"name": "DP-6", "x": 2200, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        parked = {"name": "eDP-1", "x": -20000, "y": -20000, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        self.assertTrue(self.ipc.monitors_valid([a, b])["valid"])
        self.assertFalse(self.ipc.monitors_valid([a, overlap])["valid"])
        self.assertFalse(self.ipc.monitors_valid([a, gap])["valid"])
        self.assertTrue(self.ipc.monitors_valid([parked, b])["valid"])

    def test_power_destructive_requires_confirm(self):
        with self.assertRaises(self.hal_pkg.HalError) as ctx:
            self.system.op_power("reboot", confirm=False)
        self.assertEqual(ctx.exception.code, 2)
        self.assertIn("--confirm", str(ctx.exception))

    def test_cli_flags_route_inline_and_spaced_options_to_capture(self):
        with mock.patch.object(self.system, "op_capture", return_value={"text": "ok"}) as cap:
            rc, out, _ = self._run_cli(
                ["--json", "capture", "ocr", "--geom", "0,0 100x50", "--lang=pol+eng", "--clipboard"]
            )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {"text": "ok"})
        cap.assert_called_once_with(
            "ocr",
            geom="0,0 100x50",
            monitor=None,
            window=None,
            output=None,
            lang="pol+eng",
            to_clipboard=True,
        )

    def _run_cli(self, argv: list[str]) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            rc = self.cli.main(argv)
        return rc, out.getvalue(), err.getvalue()

    def test_cli_public_contract_help_completions_aliases_and_json_errors(self):
        rc, out, _ = self._run_cli(["--help"])
        self.assertEqual(rc, 0)
        self.assertIn("Usage: hal [OPTIONS] [COMMAND]", out)
        self.assertIn("Commands:", out)

        for argv, expected in (
            (["help", "lock"], "Usage: hal power"),
            (["--help", "lock"], "Usage: hal power"),
            (["help", "battery-care"], "Usage: hal mode"),
            (["help", "record"], "Usage: hal mode"),
            (["help", "audio"], "Aliases: a"),
            (["help", "update"], "Usage: hal update"),
            (["help", "screenshot"], "libexec/hal/screenshot"),
            (["help", "help"], "Commands:"),
        ):
            rc, out, _ = self._run_cli(argv)
            self.assertEqual(rc, 0, argv)
            self.assertIn(expected, out)

        # Committed zsh completion stays in sync with `hal completions zsh` and covers every command.
        rc, comp_out, _ = self._run_cli(["completions", "zsh"])
        self.assertEqual(rc, 0)
        self.assertEqual((REPO / "home/.local/share/zsh/completions/_hal").read_text(), comp_out)
        rc, listed, _ = self._run_cli(["_complete", "commands"])
        self.assertEqual(rc, 0)
        cmd_names = {ln.split(":", 1)[0] for ln in listed.splitlines() if ln.strip()}
        self.assertTrue({"window", "workspace", "panel", "mode", "audio", "mcp", "update", "clean", "lock", "help"} <= cmd_names)
        for name in cmd_names:
            self.assertIn(f"    '{name}:", comp_out)

        # Missing option value fails loudly with code 2.
        rc, _, err = self._run_cli(["--color=never", "capture", "region", "--geom"])
        self.assertEqual(rc, 2)
        self.assertIn("--geom", err)

        # Unknown command gives structured JSON error under --json and typo suggestion in plain mode.
        rc, out, _ = self._run_cli(["--json", "windwo"])
        self.assertEqual(rc, 2)
        self.assertEqual(json.loads(out)["ok"], False)
        rc, _, err = self._run_cli(["--color=never", "windwo"])
        self.assertEqual(rc, 2)
        self.assertIn("window", err)

    def test_cli_state_health_and_aliases_through_main(self):
        fake_mon = {"name": "eDP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0, "focused": True, "dpmsStatus": True, "activeWorkspace": {"name": "1"}}
        with mock.patch.object(self.ipc, "hypr_json", side_effect=lambda c, **_kw: [fake_mon] if c == "monitors" else []), \
             mock.patch.object(self.ipc, "qs_hal", return_value={"panel": "none"}):
            rc, out, _ = self._run_cli(["state", "--json"])
            self.assertEqual(rc, 0)
            snap = json.loads(out)
            self.assertEqual(snap["hyprland"]["monitors"][0]["name"], "eDP-1")
            rc_alias, out_alias, _ = self._run_cli(["w", "list", "--json"])
            self.assertEqual(rc_alias, 0)
            self.assertEqual(json.loads(out_alias), [])

        with mock.patch.object(self.health, "op_health", return_value={"healthy": True, "issues": []}):
            rc, out, _ = self._run_cli(["health", "--json"])
            self.assertEqual(rc, 0)
            self.assertTrue(json.loads(out)["healthy"])
        with mock.patch.object(self.health, "op_health", return_value={"healthy": False, "issues": ["quickshell hal IPC unavailable"]}):
            rc, out, _ = self._run_cli(["health", "--json"])
            self.assertEqual(rc, 1)
            self.assertFalse(json.loads(out)["healthy"])

    def test_op_health_folds_shell_debug_live_errors_from_daemon_and_scan_fallback(self):
        fake_mon = {"name": "eDP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0}
        with tempfile.TemporaryDirectory(prefix="test-hal-health-") as td:
            sd_dir = Path(td) / "shell-debug"
            sd_dir.mkdir(parents=True)
            (sd_dir / "summary.json").write_text(json.dumps({"errors": 2, "warnings": 1, "unique": 2}), encoding="utf-8")
            (sd_dir / "errors.jsonl").write_text(
                "\n".join(
                    json.dumps(e)
                    for e in [
                        {"fingerprint": "fp1", "severity": "error", "source": "quickshell", "location": "Audio.qml:42", "message": "TypeError: boom"},
                        {"fingerprint": "fp1", "severity": "error", "source": "quickshell", "location": "Audio.qml:42", "message": "TypeError: boom"},
                        {"fingerprint": "fp2", "severity": "warning", "source": "quickshell", "location": "Bar.qml:10", "message": "Binding loop"},
                        {"fingerprint": "fp3", "severity": "error", "source": "systemd", "location": "foo.service", "message": "unit failed"},
                    ]
                )
                + "\n",
                encoding="utf-8",
            )

            def fake_run(argv, **_kw):
                if argv[:3] == ["systemctl", "--user", "is-active"]:
                    return subprocess.CompletedProcess(argv, 0, stdout=b"", stderr=b"")
                if argv[:3] == ["systemctl", "--user", "--failed"]:
                    return subprocess.CompletedProcess(argv, 0, stdout=b"foo.service loaded failed\n", stderr=b"")
                return subprocess.CompletedProcess(argv, 0, stdout=b"", stderr=b"")

            with mock.patch.object(self.ipc, "state_dir", return_value=Path(td)), \
                 mock.patch.object(self.ipc, "run", side_effect=fake_run), \
                 mock.patch.object(self.ipc, "find_bin", side_effect=lambda n: n), \
                 mock.patch.object(self.ipc, "qs_hal", return_value={"active": ""}), \
                 mock.patch.object(self.ipc, "hypr_json", return_value=[fake_mon]):
                res = self.health.op_health()

            self.assertFalse(res["healthy"])
            self.assertEqual(res["runtimeErrors"]["source"], "daemon")
            self.assertTrue(any("Audio.qml:42" in i and "×2" in i for i in res["issues"]), res["issues"])
            # Failed systemd unit is reported once (not duplicated via runtimeErrors).
            self.assertEqual(sum("foo.service" in i for i in res["issues"]), 1)

            # Fallback to `shell-debug scan --json` when daemon is inactive, even with >15 prior warnings.
            warnings = [
                {"severity": "warning", "source": "quickshell", "location": f"W{i}.qml:1", "message": "warn", "count": 1}
                for i in range(20)
            ]
            scan_payload = json.dumps({
                "items": warnings + [{"severity": "error", "source": "quickshell", "location": "LookView.qml:9", "message": "ReferenceError: x", "count": 1}]
            }).encode("utf-8")

            def fake_run_scan(argv, **_kw):
                if argv[:3] == ["systemctl", "--user", "is-active"]:
                    return subprocess.CompletedProcess(argv, 3, stdout=b"", stderr=b"")
                if len(argv) >= 2 and argv[1] == "scan":
                    return subprocess.CompletedProcess(argv, 0, stdout=scan_payload, stderr=b"")
                return subprocess.CompletedProcess(argv, 0, stdout=b"", stderr=b"")

            with mock.patch.object(self.ipc, "state_dir", return_value=Path(td) / "missing"), \
                 mock.patch.object(self.ipc, "run", side_effect=fake_run_scan), \
                 mock.patch.object(self.ipc, "find_bin", side_effect=lambda n: n), \
                 mock.patch.object(self.ipc, "libexec", return_value="shell-debug"), \
                 mock.patch.object(self.ipc, "qs_hal", return_value={"active": ""}), \
                 mock.patch.object(self.ipc, "hypr_json", return_value=[fake_mon]):
                res_scan = self.health.op_health()

            self.assertFalse(res_scan["healthy"])
            self.assertEqual(res_scan["runtimeErrors"]["source"], "scan")
            self.assertTrue(any("LookView.qml:9" in i for i in res_scan["issues"]))

            # Scan failures must surface as unhealthy rather than silently green.
            def fake_run_scan_fail(argv, **_kw):
                if argv[:3] == ["systemctl", "--user", "is-active"]:
                    return subprocess.CompletedProcess(argv, 3, stdout=b"", stderr=b"")
                if len(argv) >= 2 and argv[1] == "scan":
                    return subprocess.CompletedProcess(argv, 1, stdout=b"", stderr=b"journalctl failed")
                return subprocess.CompletedProcess(argv, 0, stdout=b"", stderr=b"")

            with mock.patch.object(self.ipc, "state_dir", return_value=Path(td) / "missing"), \
                 mock.patch.object(self.ipc, "run", side_effect=fake_run_scan_fail), \
                 mock.patch.object(self.ipc, "find_bin", side_effect=lambda n: n), \
                 mock.patch.object(self.ipc, "libexec", return_value="shell-debug"), \
                 mock.patch.object(self.ipc, "qs_hal", return_value={"active": ""}), \
                 mock.patch.object(self.ipc, "hypr_json", return_value=[fake_mon]):
                res_fail = self.health.op_health()

            self.assertFalse(res_fail["healthy"])
            self.assertEqual(res_fail["runtimeErrors"]["source"], "error")
            self.assertTrue(any("shell-debug scan failed" in i for i in res_fail["issues"]))

    def test_fastmcp_server_instructions_schemas_annotations_and_dispatch(self):
        mcp_py = Path(os.environ.get("HAL_MCP_PYTHON") or (Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "hal/mcp-venv/bin/python"))
        if not mcp_py.is_file():
            self.skipTest("FastMCP venv not installed in this environment")
        probe = r"""
import asyncio, json, sys
from pathlib import Path
from unittest import mock

sys.path.insert(0, sys.argv[1])
from fastmcp.exceptions import ToolError
from hal import health, hypr, ipc, mcp_server, shell, system

srv = mcp_server.create_server()
assert srv.instructions and "hal_health" in srv.instructions and "confirm=true" in srv.instructions

async def run():
    tools = await srv.list_tools()
    by_name = {t.name: t for t in tools}
    expected = {"hal_state", "hal_health", "hal_window", "hal_workspace", "hal_panel", "hal_mode", "hal_audio", "hal_notifications", "hal_system", "hal_power", "hal_capture"}
    assert set(by_name) == expected, sorted(by_name)
    assert by_name["hal_health"].annotations.readOnlyHint is True
    assert by_name["hal_system"].annotations.destructiveHint is False
    assert by_name["hal_power"].annotations.destructiveHint is True
    sys_sub = by_name["hal_system"].parameters["properties"]["subsystem"]["enum"]
    assert "eval" not in sys_sub and "power" not in sys_sub
    assert "eval" not in (by_name["hal_system"].description or "").lower()

    resources = await srv.list_resources()
    assert {str(r.uri) for r in resources} == {"hal://state", "hal://health"}

    with mock.patch.object(health, "op_state", return_value={"shell": {"panel": "none"}}), \
         mock.patch.object(health, "op_health", return_value={"healthy": True, "issues": [], "runtimeErrors": {"source": "daemon", "errors": 0}}), \
         mock.patch.object(shell, "op_panel", return_value={"active": "none"}):
        res_state = await srv.read_resource("hal://state")
        assert json.loads(res_state.contents[0].content)["shell"]["panel"] == "none"
        res_health = await srv.call_tool("hal_health", {})
        assert json.loads(res_health.content[0].text)["healthy"] is True
        res_panel = await srv.call_tool("hal_panel", {"action": "status"})
        assert json.loads(res_panel.content[0].text)["active"] == "none"

        # Destructive poweroff without confirm=True must raise ToolError with HAL quote.
        try:
            await srv.call_tool("hal_power", {"action": "poweroff"})
            raise AssertionError("expected ToolError for unconfirmed poweroff")
        except ToolError as exc:
            assert "I'm sorry" in str(exc)

        # vpn with empty target must fail rather than toggling a vpn named 'status'.
        try:
            await srv.call_tool("hal_system", {"subsystem": "net", "action": "vpn", "target": ""})
            raise AssertionError("expected ToolError for missing vpn id")
        except ToolError as exc:
            assert "vpn id required" in str(exc)

        # Every advertised hal_system subsystem dispatches cleanly.
        with mock.patch.object(shell, "op_look", return_value={}), \
             mock.patch.object(system, "op_net", return_value={}), \
             mock.patch.object(shell, "op_prefs", return_value={}), \
             mock.patch.object(system, "op_clipboard", return_value={}), \
             mock.patch.object(shell, "op_weather", return_value={}), \
             mock.patch.object(health, "op_debug", return_value={}), \
             mock.patch.object(shell, "op_keys", return_value={}), \
             mock.patch.object(shell, "op_cmd", return_value={}), \
             mock.patch.object(shell, "op_app", return_value={}), \
             mock.patch.object(system, "op_cloud", return_value={}), \
             mock.patch.object(system, "op_sys", return_value={}):
            for sub in sys_sub:
                await srv.call_tool("hal_system", {"subsystem": sub, "action": "status"})

asyncio.run(run())
"""
        proc = subprocess.run([str(mcp_py), "-B", "-c", probe, str(HAL_LIB_DIR)], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr or proc.stdout)

    def test_numeric_arg_validation(self):
        with self.assertRaises(self.hal_pkg.HalError) as ctx:
            self.hypr.op_window("resize", "abc", "100")
        self.assertEqual(ctx.exception.code, 2)

        err_buf = io.StringIO()
        with contextlib.redirect_stderr(err_buf):
            rc = self.cli.main(["events", "--count", "abc"])
        self.assertEqual(rc, 2)
        self.assertIn("--count", err_buf.getvalue())

    def test_window_float_accepts_mode_before_or_after_selector(self):
        dispatched: list[str] = []
        with mock.patch.object(self.hypr, "_resolve_window_address", side_effect=lambda s: f"address:{s or 'active'}"), \
             mock.patch.object(self.ipc, "hypr_dispatch", side_effect=dispatched.append):
            self.assertEqual(self.hypr.op_window("float", "on", "firefox")["float"], "enable")
            self.assertEqual(self.hypr.op_window("float", "on", "firefox")["window"], "address:firefox")
            self.assertEqual(self.hypr.op_window("float", "firefox", "off")["float"], "disable")
            self.assertEqual(self.hypr.op_window("float", "firefox", "off")["window"], "address:firefox")
            self.assertEqual(self.hypr.op_window("float", "firefox")["float"], "toggle")
            self.assertEqual(self.hypr.op_window("float", "on")["window"], "address:active")
            with self.assertRaises(self.hal_pkg.HalError):
                self.hypr.op_window("float", "bogus", "firefox")

    def test_op_sys_updates_queries_checkupdates_and_pacdiff(self):
        def fake_run(argv, **_kw):
            if argv == ["checkupdates"]:
                return subprocess.CompletedProcess(argv, 0, stdout=b"linux 6.12-1 -> 6.12-2\n", stderr=b"")
            if argv == ["pacdiff", "-o"]:
                return subprocess.CompletedProcess(argv, 0, stdout=b"/etc/foo.conf.pacnew\n", stderr=b"")
            raise AssertionError(f"unexpected call {argv}")

        with mock.patch.object(self.system.shutil, "which", side_effect=lambda c: f"/usr/bin/{c}"), \
             mock.patch.object(self.ipc, "run", side_effect=fake_run):
            res = self.system.op_sys("updates")
        self.assertEqual(res["count"], 1)
        self.assertEqual(res["pacnew"], 1)
        self.assertEqual(res["packages"], ["linux 6.12-1 -> 6.12-2"])

    def test_op_net_tailscale_status_reads_without_toggling(self):
        seen: list[list[str]] = []

        def fake_run(argv, **_kw):
            seen.append(argv)
            return subprocess.CompletedProcess(argv, 0, stdout=b'{"tailscale": {"connected": true}}\n', stderr=b"")

        with mock.patch.object(self.ipc, "libexec", return_value="/libexec/network"), \
             mock.patch.object(self.ipc, "run", side_effect=fake_run):
            res = self.system.op_net("tailscale", "status")
        self.assertEqual(seen, [["/libexec/network", "status"]])
        self.assertTrue(res["tailscale"]["connected"])

    def test_op_clipboard_list_widens_preview_before_subcommand(self):
        long_text = "x" * 250
        seen_argv: list[list[str]] = []

        def fake_run(argv, **_kw):
            seen_argv.append(argv)
            return subprocess.CompletedProcess(argv, 0, stdout=f"7\t{long_text}\n".encode(), stderr=b"")

        with mock.patch.object(self.ipc.shutil, "which", side_effect=lambda c: f"/usr/bin/{c}"), \
             mock.patch.object(self.ipc, "run", side_effect=fake_run):
            res = self.system.op_clipboard("list", "5")
        self.assertEqual(seen_argv, [["/usr/bin/cliphist", "-preview-width", "500", "list"]])
        self.assertEqual(res["items"], [{"id": "7", "preview": long_text}])


class TestClipboardRegressions(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cb = load_module("clipboard_cli", LIBEXEC_DIR / "clipboard")

    def test_copy_path_decodes_to_retained_dir_and_copies_without_newline(self):
        with tempfile.TemporaryDirectory(prefix="test-clip-path-") as td:
            calls: list[tuple[list[str], object]] = []
            payloads = {
                "42": b"\x89PNG\r\n\x1a\npng-bytes",
                "43": b"RIFF\x00\x00\x00\x00WEBPwebp-bytes",
                "44": b"\xff\xd8\xff\xe0jpeg-bytes",
            }

            def fake_run(cmd, **kwargs):
                calls.append((cmd, kwargs.get("input")))
                if cmd[:2] == ["cliphist", "decode"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout=payloads[cmd[2]], stderr=b"")
                return subprocess.CompletedProcess(cmd, 0, stdout=b"", stderr=b"")

            with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": td}), mock.patch.object(
                self.cb.subprocess, "run", side_effect=fake_run
            ):
                self.assertEqual(self.cb.copy_path("42", "PNG"), 0)
                self.assertEqual(self.cb.copy_path("43"), 0)
                self.assertEqual(self.cb.copy_path("44"), 0)

            out_dir = Path(td) / "hal-clipboard"
            for entry_id, ext in (("42", "png"), ("43", "webp"), ("44", "jpg")):
                expected = out_dir / f"{entry_id}.{ext}"
                self.assertEqual(expected.read_bytes(), payloads[entry_id])
                self.assertIn((["wl-copy"], str(expected).encode()), calls)

        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": ""}, clear=False):
            self.assertEqual(self.cb._retained_dir(), Path("/tmp/hal-clipboard"))

    def test_copy_path_rejects_bad_inputs_and_propagates_failures(self):
        with mock.patch.object(self.cb.subprocess, "run") as run_mock:
            self.assertNotEqual(self.cb.copy_path("../bad", "png"), 0)
            self.assertNotEqual(self.cb.copy_path("42", "../png"), 0)
            run_mock.assert_not_called()

        with tempfile.TemporaryDirectory(prefix="test-clip-path-fail-") as td:
            with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": td}), mock.patch.object(
                self.cb.subprocess,
                "run",
                return_value=subprocess.CompletedProcess(["cliphist", "decode", "42"], 3, stdout=b""),
            ):
                self.assertEqual(self.cb.copy_path("42", "png"), 3)
                self.assertFalse((Path(td) / "hal-clipboard" / "42.png").exists())

            def fail_copy(cmd, **_kwargs):
                if cmd[:2] == ["cliphist", "decode"]:
                    return subprocess.CompletedProcess(cmd, 0, stdout=b"\x89PNG\r\n\x1a\n", stderr=b"")
                return subprocess.CompletedProcess(cmd, 5, stdout=b"", stderr=b"")

            with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": td}), mock.patch.object(
                self.cb.subprocess, "run", side_effect=fail_copy
            ):
                self.assertEqual(self.cb.copy_path("42", "png"), 5)
if __name__ == "__main__":
    unittest.main()
