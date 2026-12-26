"""Command catalog, concise help rendering, and zsh completion helpers for hal."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from hal import HalError, ipc
from hal.fmt import Style

# Direct bash-dispatched libexec tools (kept in sync with home/.local/bin/hal).
LIBEXEC_PASSTHROUGH: dict[str, tuple[str, str, list[str]]] = {
    "update": ("sysupdate", "Update Arch, AUR, Flatpak, Neovim, uv, and zsh packages", ["sysupdate"]),
    "clean": ("sysclean", "Clean package caches, orphans, logs, clipboard, and trash", ["sysclean"]),
    "screenshot": ("screenshot", "Interactive screenshot capture (region, fullscreen)", []),
    "record-screen": ("record-screen", "Screen recording capture and controls", []),
    "ocr": ("ocr", "Interactive screen OCR to clipboard", []),
    "wallpaper": ("wallpaper", "List, set, or build thumbnails for wallpapers", []),
    "wifi": ("wifi", "Join, share, or inspect Wi-Fi networks", []),
    "webapp": ("webapp", "Launch a browser web app window", []),
    "apply-ui": ("apply-ui", "Render theme and ui.toml tokens across apps", []),
    "apply-apps": ("apply-apps", "Render apps.toml browser and special workspace configs", []),
}

# (name, aliases, usage, summary)
_CMD_ROWS: tuple[tuple[str, tuple[str, ...], str, str], ...] = (
    ("state", ("s",), "hal state", "Full live snapshot of shell & Hyprland"),
    ("health", ("h",), "hal health", "Check Hyprland, Lua, Quickshell IPC, runtime logs, monitors & systemd"),
    ("panel", ("p",), "hal panel [status|open|close|toggle|back] [NAME] [MODE]", "Control Quickshell panels"),
    ("mode", (), "hal mode <status|focus|dnd|nightlight|awake|battery-care|timer|record|dictation|debug> [ACT] [VAL]", "Control desktop modes"),
    ("audio", ("a",), "hal audio [status|vol|mute|mic|mic-mute|call-mute|stream|sink|source] [ARGS...]", "Master/mic volume, streams & devices"),
    ("media", (), "hal media [status|play|pause|toggle|next|prev|seek] [SEC]", "MPRIS playback controls"),
    ("brightness", ("bri", "b"), "hal brightness [status|set|step|<PCT>|±N]", "Display backlight level"),
    ("window", ("w",), "hal window [list|active|focus|close|float|pin|center|swap|fullscreen|move|resize] [ARGS...]", "Manage Hyprland windows"),
    ("workspace", ("ws",), "hal workspace [list|focus|step|special] [ARGS...]", "Switch workspaces & specials"),
    ("monitor", ("m",), "hal monitor [list|layout|dpms|reload] [ARGS...]", "Inspect monitors & DPMS"),
    ("notif", ("n",), "hal notif [list|dismiss|dismiss-app|activate|invoke|clear] [ARGS...]", "Manage desktop notifications"),
    ("look", ("l",), "hal look [status|dump|themes|theme|accent|wallpapers|wallpaper|set|reset] [VAL]", "Themes, accents, wallpapers & ui.toml"),
    ("net", (), "hal net [status|wifi|bt|dns|tailscale|vpn] [ACT] [TARGET]", "Wi-Fi, Bluetooth, DNS, Tailscale & VPN"),
    ("capture", ("c",), "hal capture [screen|window|region|ocr] [--monitor M|--geom G|--window W|--output P|--lang L|--clipboard]", "Non-blocking screenshot & OCR"),
    ("clipboard", ("cb",), "hal clipboard [list [N]|get [ID]|copy <TEXT>|wipe]", "Clipboard history"),
    ("keys", ("k",), "hal keys [FILTER]", "Search Hyprland & shell keybinds"),
    ("cmd", (), "hal cmd [list|run <ID>]", "List or run Quickshell launcher commands"),
    ("app", (), "hal app [list|launch|defaults|default] [ARGS...]", "Desktop apps & default app roles"),
    ("debug", (), "hal debug [status|on|off|toggle|log|scan|clear]", "Track or scan shell/system runtime errors"),
    ("prefs", ("cfg",), "hal prefs [list|get|set|reset|hidden-apps|hide-app|unhide-app] [ARGS...]", "Quickshell preferences"),
    ("weather", (), "hal weather [status|refresh]", "Local weather forecast"),
    ("cloud", (), "hal cloud [list|add|remove] [ARGS...]", "Manage rclone cloud drives"),
    ("sys", (), "hal sys [info|battery|updates|reload] [TARGET]", "System info, updates & reloads"),
    ("reload", ("r",), "hal reload [quickshell|hyprland|all]", "Reload Quickshell, Hyprland, or both"),
    ("power", (), "hal power <lock|screensaver|suspend|logout|reboot|poweroff> [--confirm]", "Session & power actions"),
    ("update", ("sysupdate",), "hal update [ARGS...]", "Update Arch, AUR, Flatpak, Neovim, uv & zsh"),
    ("clean", ("sysclean",), "hal clean [--auto]", "Clean caches, orphans, logs, clipboard & trash"),
    ("events", (), "hal events [--count N]", "Stream Hyprland socket2 events as NDJSON"),
    ("eval", (), "hal eval <LUA>", "Evaluate Lua inside running Hyprland"),
    ("completions", (), "hal completions [zsh]", "Print zsh completion script"),
    ("mcp", (), "hal mcp", "Run self-steering FastMCP stdio server"),
)

COMMANDS: list[dict[str, Any]] = [
    {"name": name, "aliases": list(aliases), "usage": usage, "summary": summary}
    for name, aliases, usage, summary in _CMD_ROWS
]
COMMAND_BY_NAME: dict[str, dict[str, Any]] = {c["name"]: c for c in COMMANDS}
ALIAS_MAP: dict[str, str] = {"notifications": "notif", "bluetooth": "net"}
for _c in COMMANDS:
    ALIAS_MAP[_c["name"]] = _c["name"]
    for _a in _c["aliases"]:
        ALIAS_MAP[_a] = _c["name"]
for _cmd, (_target, _desc, _aliases) in LIBEXEC_PASSTHROUGH.items():
    ALIAS_MAP.setdefault(_cmd, _cmd)
    for _a in _aliases:
        ALIAS_MAP.setdefault(_a, _cmd)

MODE_SHORTHANDS = {"focus", "dnd", "nightlight", "awake", "battery-care", "timer", "record", "dictation"}


def _resolve_command(raw: str) -> str:
    low = raw.lower()
    if low in MODE_SHORTHANDS or low in {"lock", "help", "_complete"}:
        return low
    return ALIAS_MAP.get(low, low)


def _command_entries() -> list[tuple[str, str]]:
    entries = [(c["name"], c["summary"]) for c in COMMANDS]
    seen = {c["name"] for c in COMMANDS}
    for name, (_script, desc, _aliases) in LIBEXEC_PASSTHROUGH.items():
        if name not in seen:
            entries.append((name, desc))
            seen.add(name)
    entries.append(("help", "Show help for a command"))
    entries.extend((m, f"Shorthand for mode {m}") for m in sorted(MODE_SHORTHANDS))
    entries.append(("lock", "Shorthand for power lock"))
    return entries


def _render_main_help(s: Style) -> str:
    lines = [
        "Unified CLI & MCP server for your Hyprland + Quickshell desktop",
        "",
        f"{s.hdr}Usage:{s.z} {s.lit}hal{s.z} [OPTIONS] [COMMAND]",
        "",
        f"{s.hdr}Options:{s.z}",
        f"  {s.lit}-j, --json{s.z}          Output raw JSON",
        f"  {s.lit}    --color <WHEN>{s.z}  Coloring (auto, always, never)",
        f"  {s.lit}    --list{s.z}          List commands and aliases",
        f"  {s.lit}-V, --version{s.z}       Print version",
        f"  {s.lit}-h, --help{s.z}          Print help (or 'hal help <command>')",
        "",
        f"{s.hdr}Commands:{s.z}",
    ]
    for c in COMMANDS:
        label = ", ".join([c["name"], *c["aliases"]])
        lines.append(f"  {s.lit}{label}{s.z}{' ' * max(2, 22 - len(label))}{c['summary']}")
    return "\n".join(lines) + "\n"


def _render_target_help(raw: str, s: Style) -> str | None:
    target = _resolve_command(raw)
    if target == "help":
        return _render_main_help(s)
    if target in MODE_SHORTHANDS:
        target = "mode"
    elif target == "lock":
        target = "power"
    if target in COMMAND_BY_NAME:
        c = COMMAND_BY_NAME[target]
        lines = [c["summary"], "", f"{s.hdr}Usage:{s.z} {c['usage']}"]
        if c["aliases"]:
            lines.append(f"{s.hdr}Aliases:{s.z} {', '.join(c['aliases'])}")
        return "\n".join(lines) + "\n"
    if target in LIBEXEC_PASSTHROUGH:
        script, desc, aliases = LIBEXEC_PASSTHROUGH[target]
        extra = f"\n{s.hdr}Aliases:{s.z} {', '.join(aliases)}" if aliases else ""
        return f"{desc}\n\n{s.hdr}Usage:{s.z} hal {target} [ARGS...]{extra}\nDispatches to libexec/hal/{script}.\n"
    return None


def _render_list(s: Style) -> str:
    lines = [f"{s.hdr}Commands:{s.z}"]
    for c in COMMANDS:
        label = ", ".join([c["name"], *c["aliases"]])
        lines.append(f"  {s.lit}{label}{s.z}{' ' * max(2, 22 - len(label))}{c['summary']}")
    direct = [k for k in LIBEXEC_PASSTHROUGH if k not in COMMAND_BY_NAME]
    if direct:
        lines.append(f"\n{s.hdr}Direct Tools:{s.z} {', '.join(direct)}")
    lines.append(f"{s.hdr}Shorthands:{s.z} {', '.join(sorted(MODE_SHORTHANDS))}, lock")
    return "\n".join(lines) + "\n"


def read_zsh_completion() -> str:
    prefix = Path(__file__).resolve().parents[2]
    for candidate in (prefix / "share/zsh/completions/_hal", Path.home() / ".local/share/zsh/completions/_hal"):
        if candidate.is_file():
            return candidate.read_text(encoding="utf-8")
    raise HalError("zsh completion file not found: share/zsh/completions/_hal")


def _esc(val: str) -> str:
    return val.replace(":", r"\:").replace("\n", " ")


def _complete_audio(topic: str) -> list[str]:
    au = ipc.qs_hal("audio", "status", "", "", timeout=1.5)
    if topic == "streams":
        return [f"{_esc(str(x.get('title')))}:{x.get('volume', 0)}%" for x in (au.get("streams") or [])]
    return [f"{x.get('id')}:{_esc(str(x.get('label')))}" for x in (au.get(topic) or [])]


def _complete_apply_ui(kind: str) -> list[str]:
    data = json.loads(ipc._run([ipc._libexec("apply-ui"), "--dump"], timeout=2.0).stdout.decode(errors="replace"))
    if kind == "themes":
        raw = (data.get("choices") or {}).get("theme.name", [])
        return [f"{_esc(str(t['value']))}:{_esc(str(t.get('label', '')))}" if isinstance(t, dict) else f"{_esc(str(t))}:theme" for t in raw]
    raw = (data.get("choices") or {}).get("accents", [])
    return ["reset:Reset accent to theme default"] + [
        f"{_esc(str(a[0]))}:{_esc(str(a[1]))}" if isinstance(a, list) and len(a) >= 2 else f"{_esc(str(a))}:accent" for a in raw
    ]


_STATIC_TOPICS: dict[str, list[str]] = {
    "panels": ["launcher:Launcher", "actions:Quick settings", "notifications:Notifications", "weather:Weather", "look:Theme & wallpaper", "power:Power menu"],
    "modes": ["status:All modes", "focus:Focus / DND", "dnd:Focus alias", "nightlight:Warm light", "awake:Keep awake", "battery-care:Charge limit", "timer:Timer", "record:Recording", "dictation:Dictation", "debug:Debug watcher"],
}

_TOPIC_COMPLETERS: dict[str, Any] = {
    "commands": lambda: [f"{_esc(n)}:{_esc(d)}" for n, d in _command_entries()],
    "windows": lambda: [f"{_esc(str(c.get('class') or c.get('address')))}:{_esc(str(c.get('title') or '')[:50])}" for c in (ipc.hypr_json("clients", timeout=1.5) or []) if c.get("mapped")],
    "monitors": lambda: [f"{_esc(str(m.get('name')))}:{m.get('width')}x{m.get('height')}" for m in (ipc.hypr_json("monitors", timeout=1.5) or []) if m.get("name")],
    "workspaces": lambda: [f"{_esc(str(w.get('name')))}:monitor {w.get('monitor')}" for w in (ipc.hypr_json("workspaces", timeout=1.5) or []) if w.get("name")],
    "specials": lambda: [f"{_esc(str(sp))}:special" for sp in (ipc.qs_hal("special", "list", "", "", timeout=1.5).get("open") or [])],
    "streams": lambda: _complete_audio("streams"),
    "sinks": lambda: _complete_audio("sinks"),
    "sources": lambda: _complete_audio("sources"),
    "themes": lambda: _complete_apply_ui("themes"),
    "accents": lambda: _complete_apply_ui("accents"),
    "wallpapers": lambda: [f"{_esc(Path(ln.strip()).name)}:{_esc(ln.strip())}" for ln in ipc._run([ipc._libexec("wallpaper"), "list"], timeout=2.0).stdout.decode(errors="replace").splitlines() if ln.strip()],
    "prefs": lambda: [f"{_esc(k)}:{_esc(str(v))}" for k, v in ipc.qs_hal("prefs", "list", "", "", timeout=1.5).items()],
    "notifs": lambda: [f"{n.get('id')}:{_esc(str(n.get('app')) + ' — ' + str(n.get('summary')))}" for n in (ipc.qs_hal("notifications", "list", "", "", timeout=1.5).get("items") or [])],
    "bt": lambda: [f"{_esc(str(d.get('name') or d.get('address')))}:{_esc(str(d.get('address')))}" for d in (ipc.qs_hal("net", "bt", "list", "", timeout=1.5).get("devices") or [])],
    "launcher-cmds": lambda: [f"{_esc(str(c.get('id')))}:{_esc(str(c.get('name')))}" for c in (ipc.qs_hal("commands", "list", "", "", timeout=1.5).get("items") or [])],
    "apps": lambda: [f"{_esc(str(a.get('id')))}:{_esc(str(a.get('name')))}" for a in (ipc.qs_hal("apps", "list", "", "", timeout=1.5).get("items") or [])],
}


def _complete_topic(topic: str) -> list[str]:
    if topic in _STATIC_TOPICS:
        return list(_STATIC_TOPICS[topic])
    fn = _TOPIC_COMPLETERS.get(topic)
    if fn is None:
        return []
    try:
        return fn()
    except Exception:
        return []
