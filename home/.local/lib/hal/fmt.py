"""Minimal ANSI styling and human-readable formatters for hal CLI output."""

from __future__ import annotations

import json
import os
import sys
from typing import Any


class Style:
    def __init__(self, mode: str = "auto", *, stream: Any = None) -> None:
        target = stream if stream is not None else sys.stdout
        if mode == "always":
            on = True
        elif mode == "never" or os.environ.get("NO_COLOR"):
            on = False
        else:
            on = bool(getattr(target, "isatty", lambda: False)())
        self.on = on
        self.b = "\033[1m" if on else ""
        self.d = "\033[2m" if on else ""
        self.g = "\033[32m" if on else ""
        self.y = "\033[33m" if on else ""
        self.r = "\033[31m" if on else ""
        self.c = "\033[36m" if on else ""
        self.hdr = "\033[1;32m" if on else ""
        self.lit = "\033[1;36m" if on else ""
        self.err = "\033[1;31m" if on else ""
        self.ok = "\033[1;32m" if on else ""
        self.z = "\033[0m" if on else ""

    def bar(self, pct: int | float, width: int = 10, *, muted: bool = False) -> str:
        filled = round(max(0, min(100, round(pct))) / 100 * width)
        col = self.d if muted else self.c
        return f"{col}{'━' * filled}{self.d}{'─' * (width - filled)}{self.z}"


def _fmt_state(data: dict[str, Any], s: Style) -> str:
    lines: list[str] = []
    sh = data.get("shell") or {}
    hl = data.get("hyprland") or {}
    if isinstance(sh, dict) and "error" not in sh:
        panel = sh.get("panel") or {}
        modes = sh.get("modes") or {}
        audio = sh.get("audio") or {}
        bri = sh.get("brightness") or {}
        bat = sh.get("battery") or {}
        net = (sh.get("system") or {}).get("net") or {}
        look = sh.get("look") or {}
        notif = sh.get("notifications") or {}

        active_modes = [
            label
            for flag, label in (
                (modes.get("focus"), "focus"),
                (modes.get("nightLight"), f"nightlight({modes.get('nightLightKelvin')}K)"),
                (modes.get("awake"), "awake"),
                (modes.get("batteryCare"), "battery-care"),
                (modes.get("timerActive"), f"timer({modes.get('timerLeft')}s)"),
                (modes.get("recording"), "recording"),
                (modes.get("dictation"), f"dictation({modes.get('dictation')})"),
                (modes.get("debug"), "debug"),
            )
            if flag
        ]
        active_panel = panel.get("active") or "none"
        mode_s = f" ({panel['mode']})" if panel.get("active") and panel.get("mode") else ""
        lines.append(f"{s.lit}panel{s.z}      {active_panel}{mode_s}{' [locked]' if panel.get('locked') else ''}")
        lines.append(f"{s.lit}modes{s.z}      {', '.join(active_modes) if active_modes else 'default'}")
        vol = audio.get("volume", 0)
        lines.append(
            f"{s.lit}audio{s.z}      {s.bar(vol, muted=bool(audio.get('muted')))} {vol}%{' (muted)' if audio.get('muted') else ''}"
            f" · mic {audio.get('inputVolume', '?')}%{' (muted)' if audio.get('inputMuted') else ''}"
        )
        if bri.get("available"):
            lines.append(f"{s.lit}display{s.z}    {s.bar(bri.get('percent', 0))} {bri.get('percent')}% · {s.b}{look.get('theme') or '?'}{s.z} · {look.get('wallpaperName') or ''}")
        if bat.get("present"):
            lines.append(f"{s.lit}battery{s.z}    {s.bar(bat.get('percent', 0))} {bat.get('percent')}% ({bat.get('status')})")
        bt = ", ".join(d.get("name", "") for d in (net.get("btConnected") or [])) or net.get("btStatus") or ("on" if net.get("btEnabled") else "off")
        lines.append(f"{s.lit}net{s.z}        wifi {net.get('wifiStatus')} · bt {bt}")
        lines.append(f"{s.lit}notifs{s.z}     {notif.get('count', 0)} in history ({notif.get('toastsCount', 0)} active)")

    awin = hl.get("activeWindow")
    if awin:
        lines.append(f"{s.lit}window{s.z}     {awin.get('class')} — {str(awin.get('title') or '')[:64]} {s.d}[ws {awin.get('workspace')}]{s.z}")
    mons = hl.get("monitors") or []
    if mons:
        mon_txt = ", ".join(f"{m['name']}@{m['x']}x{m['y']}{'*' if m.get('focused') else ''}{'(off)' if not m.get('dpms') else ''}" for m in mons)
        badge = f"{s.g}ok{s.z}" if (hl.get("monitorLayout") or {}).get("valid") else f"{s.r}invalid{s.z}"
        lines.append(f"{s.lit}monitors{s.z}   {mon_txt} [{badge}]")
    return "\n".join(lines)


def _fmt_health(data: dict[str, Any], s: Style) -> str:
    rt = data.get("runtimeErrors") or {}
    src = rt.get("source")
    if data.get("healthy"):
        extra = f" {s.d}(runtime {src}: {rt.get('errors', 0)} err, {rt.get('warnings', 0)} warn){s.z}" if src and src != "none" else ""
        return f"{s.ok}✓ healthy{s.z} — Hyprland, Lua, Quickshell IPC, runtime logs, monitors, and user units clean{extra}"
    return "\n".join([f"{s.err}✗ {len(data.get('issues') or [])} issue(s):{s.z}", *(f"  • {i}" for i in (data.get("issues") or []))])


def _fmt_val(v: Any, s: Style) -> str:
    if isinstance(v, bool):
        return f"{s.g}on{s.z}" if v else f"{s.d}off{s.z}"
    if isinstance(v, (dict, list)):
        return json.dumps(v, ensure_ascii=False)
    return str(v)


def _fmt_rows(rows: list[Any], s: Style) -> str:
    if not rows:
        return f"{s.d}(none){s.z}"
    if not all(isinstance(r, dict) for r in rows):
        return "\n".join(str(r) for r in rows)
    lines = []
    for r in rows:
        parts = [f"{s.lit}{k}{s.z}={_fmt_val(v, s)}" for k, v in r.items() if v not in ("", None, [], {})]
        lines.append("  " + "  ".join(parts))
    return "\n".join(lines)


def _fmt_generic(data: Any, s: Style) -> str:
    if isinstance(data, list):
        return _fmt_rows(data, s)
    if not isinstance(data, dict):
        return str(data)
    if "output" in data and len(data) <= 2 and isinstance(data["output"], str):
        return data["output"]
    if "text" in data and set(data) <= {"id", "text", "lang", "chars", "window"}:
        return str(data["text"])
    if "path" in data and "bytes" in data:
        return f"{s.ok}✓{s.z} saved {s.lit}{data['path']}{s.z} {s.d}({data['bytes'] / 1024:.1f} KiB){s.z}"
    width = max((len(str(k)) for k in data), default=8) + 2
    lines: list[str] = []
    for k, v in data.items():
        if isinstance(v, list) and v and isinstance(v[0], dict):
            lines.append(f"{s.hdr}{k} ({len(v)}){s.z}")
            lines.append(_fmt_rows(v, s))
        else:
            lines.append(f"{s.lit}{k:<{width}}{s.z}{_fmt_val(v, s)}")
    return "\n".join(lines)


def _print_result(cmd: str, data: Any, as_json: bool, color_mode: str = "auto") -> None:
    if as_json:
        print(json.dumps(data, indent=2))
        return
    s = Style(color_mode)
    if cmd == "state" and isinstance(data, dict):
        print(_fmt_state(data, s))
    elif cmd == "health" and isinstance(data, dict):
        print(_fmt_health(data, s))
    else:
        print(_fmt_generic(data, s))
