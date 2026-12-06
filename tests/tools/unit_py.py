#!/usr/bin/env python3
"""Unit tests for the repository's Python tools and libraries.

Covers apply-ui, apply-apps, tui.py, and dictation-model.py in isolated
temporary directories without touching the live session.
"""

import importlib.machinery
import importlib.util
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
BIN_DIR = REPO / "home/.local/bin"


def load_module(name: str, path: Path):
    if str(LIB_DIR) not in sys.path:
        sys.path.insert(0, str(LIB_DIR))
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestTui(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tui = load_module("dotfiles_tui", LIB_DIR / "tui.py")

    def test_fit_clips_ansi_aware_width(self):
        rst = self.tui.RESET
        self.assertEqual(self.tui.fit("hello", 10), f"hello{rst}")
        self.assertEqual(self.tui.fit("hello world", 5), f"hello{rst}")
        self.assertEqual(self.tui.fit("\x1b[32mhello world\x1b[0m", 5), f"\x1b[32mhello\x1b[0m{rst}")
        self.assertEqual(self.tui.fit("hello", 0), rst)

    def test_scrolled_keeps_cursor_in_window(self):
        rows = list(range(20))
        top, vis = self.tui.scrolled(rows, cursor=0, room=5)
        self.assertEqual(top, 0)
        self.assertEqual(vis, [0, 1, 2, 3, 4])

        top, vis = self.tui.scrolled(rows, cursor=19, room=5)
        self.assertIn(19, vis)
        self.assertGreater(top, 0)
        self.assertEqual(len(vis), 5)


class TestDictationModel(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dm = load_module("dictation_model", LIB_DIR / "dictation-model.py")

    def test_cores_returns_positive_int(self):
        c = self.dm.cores()
        self.assertIsInstance(c, int)
        self.assertGreaterEqual(c, 1)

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


class TestClipboard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ch = load_module("clipboard_tool", BIN_DIR / "clipboard")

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

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_apply_ui(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(BIN_DIR / "apply-ui"), *args],
            env=self.env,
            capture_output=True,
            text=True,
        )

    def test_dump_returns_valid_json_with_expected_sections(self):
        r = self.run_apply_ui("--dump")
        self.assertEqual(r.returncode, 0, r.stderr)
        data = json.loads(r.stdout)
        self.assertIn("values", data)
        sections = {entry["section"] for entry in data["values"]}
        for section in ("colors", "spacing", "rounding", "border", "opacity", "font", "theme"):
            self.assertIn(section, sections)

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

        r2 = self.run_apply_ui("--no-reload", "--reset-all")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        with (self.cfg / "ui/ui.toml").open("rb") as f:
            restored = tomllib.load(f)
        self.assertEqual(restored["theme"]["name"], "github")
        before_path = self.state / "ui/before.json"
        if before_path.exists():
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


class TestApplyApps(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="test-apply-apps-"))
        self.cfg = self.tmp / "config"
        self.cfg.mkdir(parents=True)
        shutil.copytree(REPO / "home/.config/apps", self.cfg / "apps")
        self.old_xdg = os.environ.get("XDG_CONFIG_HOME")
        os.environ["XDG_CONFIG_HOME"] = str(self.cfg)
        self.apps = load_module("apply_apps_unit", BIN_DIR / "apply-apps")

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
        choices = {"browser": catalog["browsers"][0]["id"], "special": self.apps.standard(catalog)}
        self.apps.render(catalog, choices)
        exes = self.apps.rendered_exes()
        self.assertEqual(set(exes), {s["name"] for s in choices["special"]})
        self.assertTrue(all(isinstance(v, str) and v for v in exes.values()))

    def test_slug_and_target_of(self):
        self.assertEqual(self.apps.slug("Google Calendar!"), "google-calendar")
        self.assertEqual(self.apps.target_of("https://example.com/app"), {"url": "https://example.com/app"})
        self.assertEqual(self.apps.target_of("example.com"), {"url": "https://example.com"})
        self.assertEqual(self.apps.target_of("spotify"), {"exec": "spotify"})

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


if __name__ == "__main__":
    unittest.main()
