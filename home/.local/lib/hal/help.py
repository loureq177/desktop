"""Command catalog, concise help rendering, and zsh completion helpers for hal."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from hal import HalError, ipc
from hal.fmt import Style

# Direct bash-dispatched libexec tools (kept in sync with home/.local/bin/hal).
LIBEXEC_PASSTHROUGH: dict[str, tuple[str, str, list[str]]] = {
    "update": ("sysupdate", "Update Arch, Flatpak, firmware, Neovim, uv, and zsh packages", ["sysupdate"]),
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
    ("monitor", ("m",), "hal monitor [list|layout|dpms|disable|enable|reload] [ARGS...]", "Inspect monitors, disable/enable & DPMS"),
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
    ("update", ("sysupdate",), "hal update [ARGS...]", "Update Arch, Flatpak, firmware, Neovim, uv & zsh"),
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
COMMAND_BY_NAME: dict[str, dict[str, Any]] = {cmd["name"]: cmd for cmd in COMMANDS}
ALIAS_MAP: dict[str, str] = {"notifications": "notif", "bluetooth": "net"}
for _cmd_spec in COMMANDS:
    ALIAS_MAP[_cmd_spec["name"]] = _cmd_spec["name"]
    for _alias in _cmd_spec["aliases"]:
        ALIAS_MAP[_alias] = _cmd_spec["name"]
for _cmd, (_target, _desc, _aliases) in LIBEXEC_PASSTHROUGH.items():
    ALIAS_MAP.setdefault(_cmd, _cmd)
    for _alias in _aliases:
        ALIAS_MAP.setdefault(_alias, _cmd)

MODE_SHORTHANDS = {"focus", "dnd", "nightlight", "awake", "battery-care", "timer", "record", "dictation"}


def resolve_command(raw: str) -> str:
    low = raw.lower()
    if low in MODE_SHORTHANDS or low in {"lock", "help", "_complete"}:
        return low
    return ALIAS_MAP.get(low, low)


def _command_entries() -> list[tuple[str, str]]:
    entries = [(cmd["name"], cmd["summary"]) for cmd in COMMANDS]
    seen = {cmd["name"] for cmd in COMMANDS}
    for name, (_script, desc, _aliases) in LIBEXEC_PASSTHROUGH.items():
        if name not in seen:
            entries.append((name, desc))
            seen.add(name)
    entries.append(("help", "Show help for a command"))
    entries.extend((mode, f"Shorthand for mode {mode}") for mode in sorted(MODE_SHORTHANDS))
    entries.append(("lock", "Shorthand for power lock"))
    return entries


def render_main_help(style: Style) -> str:
    lines = [
        "Unified CLI & MCP server for your Hyprland + Quickshell desktop",
        "",
        f"{style.header}Usage:{style.reset} {style.literal}hal{style.reset} [OPTIONS] [COMMAND]",
        "",
        f"{style.header}Options:{style.reset}",
        f"  {style.literal}-j, --json{style.reset}          Output raw JSON",
        f"  {style.literal}    --color <WHEN>{style.reset}  Coloring (auto, always, never)",
        f"  {style.literal}    --list{style.reset}          List commands and aliases",
        f"  {style.literal}-V, --version{style.reset}       Print version",
        f"  {style.literal}-h, --help{style.reset}          Print help (or 'hal help <command>')",
        "",
        f"{style.header}Commands:{style.reset}",
    ]
    for cmd in COMMANDS:
        label = ", ".join([cmd["name"], *cmd["aliases"]])
        lines.append(f"  {style.literal}{label}{style.reset}{' ' * max(2, 22 - len(label))}{cmd['summary']}")
    return "\n".join(lines) + "\n"


def render_target_help(raw: str, style: Style) -> str | None:
    target = resolve_command(raw)
    if target == "help":
        return render_main_help(style)
    if target in MODE_SHORTHANDS:
        target = "mode"
    elif target == "lock":
        target = "power"
    if target in COMMAND_BY_NAME:
        cmd = COMMAND_BY_NAME[target]
        lines = [cmd["summary"], "", f"{style.header}Usage:{style.reset} {cmd['usage']}"]
        if cmd["aliases"]:
            lines.append(f"{style.header}Aliases:{style.reset} {', '.join(cmd['aliases'])}")
        return "\n".join(lines) + "\n"
    if target in LIBEXEC_PASSTHROUGH:
        script, desc, aliases = LIBEXEC_PASSTHROUGH[target]
        extra = f"\n{style.header}Aliases:{style.reset} {', '.join(aliases)}" if aliases else ""
        return f"{desc}\n\n{style.header}Usage:{style.reset} hal {target} [ARGS...]{extra}\nDispatches to libexec/hal/{script}.\n"
    return None


def render_list(style: Style) -> str:
    lines = [f"{style.header}Commands:{style.reset}"]
    for cmd in COMMANDS:
        label = ", ".join([cmd["name"], *cmd["aliases"]])
        lines.append(f"  {style.literal}{label}{style.reset}{' ' * max(2, 22 - len(label))}{cmd['summary']}")
    direct = [key for key in LIBEXEC_PASSTHROUGH if key not in COMMAND_BY_NAME]
    if direct:
        lines.append(f"\n{style.header}Direct Tools:{style.reset} {', '.join(direct)}")
    lines.append(f"{style.header}Shorthands:{style.reset} {', '.join(sorted(MODE_SHORTHANDS))}, lock")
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
    audio = ipc.qs_hal("audio", "status", "", "", timeout=1.5)
    if topic == "streams":
        return [f"{_esc(str(x.get('title')))}:{x.get('volume', 0)}%" for x in (audio.get("streams") or [])]
    return [f"{x.get('id')}:{_esc(str(x.get('label')))}" for x in (audio.get(topic) or [])]


def _complete_apply_ui(kind: str) -> list[str]:
    data = json.loads(ipc.run([ipc.libexec("apply-ui"), "--dump"], timeout=2.0).stdout.decode(errors="replace"))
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
    "commands": lambda: [f"{_esc(name)}:{_esc(desc)}" for name, desc in _command_entries()],
    "windows": lambda: [f"{_esc(str(c.get('class') or c.get('address')))}:{_esc(str(c.get('title') or '')[:50])}" for c in (ipc.hypr_json("clients", timeout=1.5) or []) if c.get("mapped")],
    "monitors": lambda: [f"{_esc(str(m.get('name')))}:{m.get('width')}x{m.get('height')}" for m in (ipc.hypr_json("monitors", timeout=1.5) or []) if m.get("name")],
    "workspaces": lambda: [f"{_esc(str(w.get('name')))}:monitor {w.get('monitor')}" for w in (ipc.hypr_json("workspaces", timeout=1.5) or []) if w.get("name")],
    "specials": lambda: [f"{_esc(str(sp))}:special" for sp in (ipc.qs_hal("special", "list", "", "", timeout=1.5).get("open") or [])],
    "streams": lambda: _complete_audio("streams"),
    "sinks": lambda: _complete_audio("sinks"),
    "sources": lambda: _complete_audio("sources"),
    "themes": lambda: _complete_apply_ui("themes"),
    "accents": lambda: _complete_apply_ui("accents"),
    "wallpapers": lambda: [f"{_esc(Path(line.strip()).name)}:{_esc(line.strip())}" for line in ipc.run([ipc.libexec("wallpaper"), "list"], timeout=2.0).stdout.decode(errors="replace").splitlines() if line.strip()],
    "prefs": lambda: [f"{_esc(key)}:{_esc(str(val))}" for key, val in ipc.qs_hal("prefs", "list", "", "", timeout=1.5).items()],
    "notifs": lambda: [f"{n.get('id')}:{_esc(str(n.get('app')) + ' — ' + str(n.get('summary')))}" for n in (ipc.qs_hal("notifications", "list", "", "", timeout=1.5).get("items") or [])],
    "bt": lambda: [f"{_esc(str(d.get('name') or d.get('address')))}:{_esc(str(d.get('address')))}" for d in (ipc.qs_hal("net", "bt", "list", "", timeout=1.5).get("devices") or [])],
    "launcher-cmds": lambda: [f"{_esc(str(c.get('id')))}:{_esc(str(c.get('name')))}" for c in (ipc.qs_hal("commands", "list", "", "", timeout=1.5).get("items") or [])],
    "apps": lambda: [f"{_esc(str(a.get('id')))}:{_esc(str(a.get('name')))}" for a in (ipc.qs_hal("apps", "list", "", "", timeout=1.5).get("items") or [])],
}


def complete_topic(topic: str) -> list[str]:
    if topic in _STATIC_TOPICS:
        return list(_STATIC_TOPICS[topic])
    completer = _TOPIC_COMPLETERS.get(topic)
    if completer is None:
        return []
    try:
        return completer()
    except Exception:
        return []
