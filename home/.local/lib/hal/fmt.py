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
            enabled = True
        elif mode == "never" or os.environ.get("NO_COLOR"):
            enabled = False
        else:
            enabled = bool(getattr(target, "isatty", lambda: False)())
        self.enabled = enabled
        self.bold = "\033[1m" if enabled else ""
        self.dim = "\033[2m" if enabled else ""
        self.green = "\033[32m" if enabled else ""
        self.yellow = "\033[33m" if enabled else ""
        self.red = "\033[31m" if enabled else ""
        self.cyan = "\033[36m" if enabled else ""
        self.header = "\033[1;32m" if enabled else ""
        self.literal = "\033[1;36m" if enabled else ""
        self.error = "\033[1;31m" if enabled else ""
        self.ok = "\033[1;32m" if enabled else ""
        self.reset = "\033[0m" if enabled else ""

    def bar(self, percent: int | float, width: int = 10, *, muted: bool = False) -> str:
        filled = round(max(0, min(100, round(percent))) / 100 * width)
        color = self.dim if muted else self.cyan
        return f"{color}{'━' * filled}{self.dim}{'─' * (width - filled)}{self.reset}"


def _active_mode_labels(modes: dict[str, Any]) -> list[str]:
    entries = (
        (modes.get("focus"), "focus"),
        (modes.get("nightLight"), f"nightlight({modes.get('nightLightKelvin')}K)"),
        (modes.get("awake"), "awake"),
        (modes.get("batteryCare"), "battery-care"),
        (modes.get("timerActive"), f"timer({modes.get('timerLeft')}s)"),
        (modes.get("recording"), "recording"),
        (modes.get("dictation"), f"dictation({modes.get('dictation')})"),
        (modes.get("debug"), "debug"),
    )
    return [label for flag, label in entries if flag]


def _fmt_shell_state(shell_data: dict[str, Any], style: Style) -> list[str]:
    panel = shell_data.get("panel") or {}
    modes = shell_data.get("modes") or {}
    audio = shell_data.get("audio") or {}
    brightness = shell_data.get("brightness") or {}
    battery = shell_data.get("battery") or {}
    net = (shell_data.get("system") or {}).get("net") or {}
    look = shell_data.get("look") or {}
    notifs = shell_data.get("notifications") or {}

    active_panel = panel.get("active") or "none"
    mode_suffix = f" ({panel['mode']})" if panel.get("active") and panel.get("mode") else ""
    active_modes = _active_mode_labels(modes)
    volume = audio.get("volume", 0)
    lines = [
        f"{style.literal}panel{style.reset}      {active_panel}{mode_suffix}{' [locked]' if panel.get('locked') else ''}",
        f"{style.literal}modes{style.reset}      {', '.join(active_modes) if active_modes else 'default'}",
        (
            f"{style.literal}audio{style.reset}      {style.bar(volume, muted=bool(audio.get('muted')))} "
            f"{volume}%{' (muted)' if audio.get('muted') else ''}"
            f" · mic {audio.get('inputVolume', '?')}%{' (muted)' if audio.get('inputMuted') else ''}"
        ),
    ]
    if brightness.get("available"):
        lines.append(
            f"{style.literal}display{style.reset}    {style.bar(brightness.get('percent', 0))} "
            f"{brightness.get('percent')}% · {style.bold}{look.get('theme') or '?'}{style.reset} · {look.get('wallpaperName') or ''}"
        )
    if battery.get("present"):
        lines.append(
            f"{style.literal}battery{style.reset}    {style.bar(battery.get('percent', 0))} "
            f"{battery.get('percent')}% ({battery.get('status')})"
        )
    bt = (
        ", ".join(d.get("name", "") for d in (net.get("btConnected") or []))
        or net.get("btStatus")
        or ("on" if net.get("btEnabled") else "off")
    )
    lines.append(f"{style.literal}net{style.reset}        wifi {net.get('wifiStatus')} · bt {bt}")
    lines.append(f"{style.literal}notifs{style.reset}     {notifs.get('count', 0)} in history ({notifs.get('toastsCount', 0)} active)")
    return lines


def _fmt_state(data: dict[str, Any], style: Style) -> str:
    shell_data = data.get("shell") or {}
    hypr_data = data.get("hyprland") or {}
    lines = _fmt_shell_state(shell_data, style) if isinstance(shell_data, dict) and "error" not in shell_data else []

    active_win = hypr_data.get("activeWindow")
    if active_win:
        title = str(active_win.get("title") or "")[:64]
        lines.append(
            f"{style.literal}window{style.reset}     {active_win.get('class')} — {title} "
            f"{style.dim}[ws {active_win.get('workspace')}]{style.reset}"
        )
    monitors = hypr_data.get("monitors") or []
    if monitors:
        mon_txt = ", ".join(
            f"{m['name']}@{m['x']}x{m['y']}{'*' if m.get('focused') else ''}{'(off)' if not m.get('dpms') else ''}"
            for m in monitors
        )
        badge = f"{style.green}ok{style.reset}" if (hypr_data.get("monitorLayout") or {}).get("valid") else f"{style.red}invalid{style.reset}"
        lines.append(f"{style.literal}monitors{style.reset}   {mon_txt} [{badge}]")
    return "\n".join(lines)


def _fmt_health(data: dict[str, Any], style: Style) -> str:
    runtime = data.get("runtimeErrors") or {}
    source = runtime.get("source")
    if data.get("healthy"):
        extra = (
            f" {style.dim}(runtime {source}: {runtime.get('errors', 0)} err, {runtime.get('warnings', 0)} warn){style.reset}"
            if source and source != "none"
            else ""
        )
        return f"{style.ok}✓ healthy{style.reset} — Hyprland, Lua, Quickshell IPC, runtime logs, monitors, and user units clean{extra}"
    issues = data.get("issues") or []
    return "\n".join([f"{style.error}✗ {len(issues)} issue(s):{style.reset}", *(f"  • {issue}" for issue in issues)])


def _fmt_val(value: Any, style: Style) -> str:
    if isinstance(value, bool):
        return f"{style.green}on{style.reset}" if value else f"{style.dim}off{style.reset}"
    if isinstance(value, (dict, list)):
        return json.dumps(value, ensure_ascii=False)
    return str(value)


def _fmt_rows(rows: list[Any], style: Style) -> str:
    if not rows:
        return f"{style.dim}(none){style.reset}"
    if not all(isinstance(row, dict) for row in rows):
        return "\n".join(str(row) for row in rows)
    lines = []
    for row in rows:
        parts = [f"{style.literal}{key}{style.reset}={_fmt_val(val, style)}" for key, val in row.items() if val not in ("", None, [], {})]
        lines.append("  " + "  ".join(parts))
    return "\n".join(lines)


def _fmt_generic(data: Any, style: Style) -> str:
    if isinstance(data, list):
        return _fmt_rows(data, style)
    if not isinstance(data, dict):
        return str(data)
    if "output" in data and len(data) <= 2 and isinstance(data["output"], str):
        return data["output"]
    if "text" in data and set(data) <= {"id", "text", "lang", "chars", "window"}:
        return str(data["text"])
    if "path" in data and "bytes" in data:
        return f"{style.ok}✓{style.reset} saved {style.literal}{data['path']}{style.reset} {style.dim}({data['bytes'] / 1024:.1f} KiB){style.reset}"
    width = max((len(str(key)) for key in data), default=8) + 2
    lines: list[str] = []
    for key, val in data.items():
        if isinstance(val, list) and val and isinstance(val[0], dict):
            lines.append(f"{style.header}{key} ({len(val)}){style.reset}")
            lines.append(_fmt_rows(val, style))
        else:
            lines.append(f"{style.literal}{key:<{width}}{style.reset}{_fmt_val(val, style)}")
    return "\n".join(lines)


def print_result(cmd: str, data: Any, as_json: bool, color_mode: str = "auto") -> None:
    if as_json:
        print(json.dumps(data, indent=2))
        return
    style = Style(color_mode)
    if cmd == "state" and isinstance(data, dict):
        print(_fmt_state(data, style))
    elif cmd == "health" and isinstance(data, dict):
        print(_fmt_health(data, style))
    else:
        print(_fmt_generic(data, style))
