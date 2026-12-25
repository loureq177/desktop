"""Collector and terminal renderer for `hal fetch`."""

from __future__ import annotations

import getpass
import json
import os
import platform
import re
import shutil
import socket
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

CORE_UNITS = (
    "quickshell.service",
    "hypridle.service",
    "cliphist-text.service",
    "cliphist-image.service",
    "oom-notify.service",
    "wl-clip-persist.service",
)
GENERATED_FILES = {"ui.json", "ui.lua", "ui.sh", "apps.lua", "apps.json"}
SOURCE_DIRS = (
    ".config/quickshell",
    ".config/hypr",
    ".local/bin",
    ".local/lib",
    ".config/systemd/user",
)
PALETTE_KEYS = (
    "bg_main",
    "bg_card",
    "border",
    "accent_blue",
    "accent_purple",
    "accent_green",
    "warning",
    "critical",
)


def collect_fetch(
    *,
    version: str,
    hal_script: Path,
    command_count: int,
    mcp_tool_count: int,
    get_state: Any,
    get_health: Any,
) -> dict[str, Any]:
    """Gather system, live shell, health, codebase, and palette metrics concurrently."""
    home_root = _resolve_home_root(hal_script)
    with ThreadPoolExecutor(max_workers=6) as pool:
        f_state = pool.submit(_safe_call, get_state)
        f_health = pool.submit(_safe_call, get_health)
        f_versions = pool.submit(_collect_versions)
        f_services = pool.submit(_collect_services)
        f_code = pool.submit(_collect_codebase, home_root)
        f_sys = pool.submit(_collect_system)
        state = f_state.result() or {}
        health = f_health.result() or {}
        versions = f_versions.result()
        services = f_services.result()
        codebase = f_code.result()
        system = f_sys.result()

    ui_cfg = _load_ui_config(home_root)
    return {
        "host": {"user": getpass.getuser(), "hostname": socket.gethostname()},
        "hal": {
            "version": version,
            "commands": command_count,
            "mcpTools": mcp_tool_count,
            "healthy": bool(health.get("healthy")),
            "issues": list(health.get("issues") or []),
            "shellDebug": health.get("shellDebug"),
        },
        "system": system,
        "compositor": versions,
        "services": services,
        "codebase": codebase,
        "state": state,
        "ui": ui_cfg,
    }


def format_fetch(data: dict[str, Any], style: Any) -> str:
    """Render side-by-side HAL 9000 eye art and shell status breakdown."""
    art = _hal_art(style)
    info = _build_info_lines(data, style)
    art_width = 25
    gap = "   "
    rows = max(len(art), len(info))
    top_pad = max(0, (len(art) - len(info)) // 2)
    out: list[str] = []
    for idx in range(rows):
        left = art[idx] if idx < len(art) else " " * art_width
        info_idx = idx - top_pad
        right = info[info_idx] if 0 <= info_idx < len(info) else ""
        out.append(f"{left}{gap}{right}".rstrip())
    return "\n".join(out)


# --- Collectors --------------------------------------------------------------


def _safe_call(fn: Any) -> Any:
    try:
        return fn()
    except Exception as exc:
        return {"error": str(exc)}


def _resolve_home_root(hal_script: Path) -> Path:
    resolved = hal_script.resolve()
    candidate = resolved.parent.parent.parent
    if (candidate / ".config/quickshell").is_dir():
        return candidate
    return Path.home()


def _collect_system() -> dict[str, Any]:
    return {
        "os": _read_os_name(),
        "kernel": platform.release(),
        "uptimeSeconds": _read_uptime_seconds(),
        "cpu": _read_cpu_model(),
        "memory": _read_memory_gib(),
    }


def _read_os_name() -> str:
    try:
        text = Path("/etc/os-release").read_text(encoding="utf-8")
    except OSError:
        return platform.system()
    for line in text.splitlines():
        if line.startswith("PRETTY_NAME="):
            return line.split("=", 1)[1].strip().strip('"')
    return platform.system()


def _read_uptime_seconds() -> int:
    try:
        raw = Path("/proc/uptime").read_text(encoding="utf-8").split()[0]
        return max(0, int(float(raw)))
    except (OSError, ValueError, IndexError):
        return 0


def _read_cpu_model() -> str:
    try:
        text = Path("/proc/cpuinfo").read_text(encoding="utf-8")
    except OSError:
        return platform.processor() or "unknown"
    for line in text.splitlines():
        if line.startswith("model name"):
            raw = line.split(":", 1)[1].strip()
            return _shorten_cpu(raw)
    return "unknown"


def _shorten_cpu(raw: str) -> str:
    cleaned = re.sub(r"\s+with\s+.*$", "", raw)
    cleaned = re.sub(r"\b(AMD|Intel\(R\)|Core\(TM\)|CPU|Processor|Radeon|Graphics)\b", "", cleaned)
    return re.sub(r"\s+", " ", cleaned).strip() or raw


def _read_memory_gib() -> dict[str, float]:
    values: dict[str, int] = {}
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            parts = line.split()
            if len(parts) >= 2 and parts[0] in {"MemTotal:", "MemAvailable:"}:
                values[parts[0][:-1]] = int(parts[1])
    except (OSError, ValueError):
        return {"usedGiB": 0.0, "totalGiB": 0.0, "percent": 0.0}
    total_kb = values.get("MemTotal", 0)
    avail_kb = values.get("MemAvailable", 0)
    if total_kb <= 0:
        return {"usedGiB": 0.0, "totalGiB": 0.0, "percent": 0.0}
    used_kb = max(0, total_kb - avail_kb)
    mib_to_gib = 1024 * 1024
    return {
        "usedGiB": round(used_kb / mib_to_gib, 1),
        "totalGiB": round(total_kb / mib_to_gib, 1),
        "percent": round(used_kb * 100.0 / total_kb, 1),
    }


def _collect_versions() -> dict[str, str]:
    return {
        "hyprland": _cmd_version(["hyprctl", "version"], r"Hyprland\s+([\d.]+)"),
        "quickshell": _cmd_version(["qs", "--version"], r"quickshell\s+([\d.]+(?:-[\w.]+)?)"),
    }


def _cmd_version(argv: list[str], pattern: str) -> str:
    if not shutil.which(argv[0]):
        return ""
    try:
        proc = subprocess.run(argv, capture_output=True, text=True, timeout=2.0)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    match = re.search(pattern, proc.stdout + "\n" + proc.stderr, re.IGNORECASE)
    return match.group(1) if match else ""


def _collect_services() -> dict[str, Any]:
    if not shutil.which("systemctl"):
        return {"units": {}, "active": 0, "total": len(CORE_UNITS)}
    try:
        proc = subprocess.run(
            ["systemctl", "--user", "is-active", *CORE_UNITS],
            capture_output=True,
            text=True,
            timeout=2.0,
        )
    except (OSError, subprocess.TimeoutExpired):
        return {"units": {}, "active": 0, "total": len(CORE_UNITS)}
    statuses = [line.strip() for line in proc.stdout.splitlines()]
    units = {
        unit.removesuffix(".service"): (statuses[idx] if idx < len(statuses) else "unknown")
        for idx, unit in enumerate(CORE_UNITS)
    }
    active = sum(1 for state in units.values() if state == "active")
    return {"units": units, "active": active, "total": len(CORE_UNITS)}


def _collect_codebase(home_root: Path) -> dict[str, Any]:
    buckets: dict[str, dict[str, int]] = {
        lang: {"files": 0, "lines": 0} for lang in ("qml", "lua", "python", "shell", "js")
    }
    for rel in SOURCE_DIRS:
        root = home_root / rel
        if not root.is_dir():
            continue
        _scan_tree(root, buckets)
    total_files = sum(item["files"] for item in buckets.values())
    total_lines = sum(item["lines"] for item in buckets.values())
    return {"totalFiles": total_files, "totalLines": total_lines, "byLanguage": buckets}


def _scan_tree(root: Path, buckets: dict[str, dict[str, int]]) -> None:
    for path in root.rglob("*"):
        if not path.is_file() or "__pycache__" in path.parts or path.name in GENERATED_FILES:
            continue
        lang = _classify_language(path)
        if not lang:
            continue
        lines = _count_non_blank_lines(path)
        buckets[lang]["files"] += 1
        buckets[lang]["lines"] += lines


def _classify_language(path: Path) -> str | None:
    ext_map = {".qml": "qml", ".lua": "lua", ".py": "python", ".sh": "shell", ".js": "js"}
    if path.suffix in ext_map:
        return ext_map[path.suffix]
    if path.suffix != "":
        return None
    try:
        with path.open("r", encoding="utf-8", errors="ignore") as handle:
            first = handle.readline(128)
    except OSError:
        return None
    if "python" in first:
        return "python"
    if "bash" in first or "sh" in first:
        return "shell"
    return None


def _count_non_blank_lines(path: Path) -> int:
    try:
        with path.open("r", encoding="utf-8", errors="ignore") as handle:
            return sum(1 for line in handle if line.strip())
    except OSError:
        return 0


def _load_ui_config(home_root: Path) -> dict[str, Any]:
    candidates = [
        Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "quickshell" / "ui.json",
        home_root / ".config/quickshell/ui.json",
    ]
    for path in candidates:
        if not path.is_file():
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if isinstance(data, dict) and isinstance(data.get("colors"), dict):
            return data
    return {}


# --- Rendering ---------------------------------------------------------------


def _fg(hex_color: str, on: bool) -> str:
    if not on or not hex_color.startswith("#") or len(hex_color) != 7:
        return ""
    r, g, b = int(hex_color[1:3], 16), int(hex_color[3:5], 16), int(hex_color[5:7], 16)
    return f"\033[38;2;{r};{g};{b}m"


def _bg(hex_color: str, on: bool) -> str:
    if not on or not hex_color.startswith("#") or len(hex_color) != 7:
        return ""
    r, g, b = int(hex_color[1:3], 16), int(hex_color[3:5], 16), int(hex_color[5:7], 16)
    return f"\033[48;2;{r};{g};{b}m"


def _hal_art(style: Any) -> list[str]:
    on = bool(style.on)
    z = style.z
    f = _fg("#64748b", on)  # brushed steel frame
    r = _fg("#94a3b8", on)  # lens chrome bezel
    d = _fg("#7f1d1d", on)  # deep crimson outer ring
    m = _fg("#dc2626", on)  # bright HAL red mid ring
    h = _fg("#ef4444", on)  # glowing red-orange field
    o = _fg("#f97316", on)  # hot amber iris
    y = _fg("#fde047", on)  # solar yellow inner flare
    w = f"\033[1m{_fg('#fffbeb', on)}" if on else ""  # white-hot specular core
    g = _fg("#334155", on)  # speaker grille
    badge_hal = f"{_bg('#1d4ed8', on)}{w} H A L {z}" if on else " H A L "
    badge_num = f"{_bg('#0f172a', on)}{w}  9000  {z}" if on else "  9000  "
    return [
        f"{f}╭───────────────────────╮{z}",
        f"{f}│   ╭───────────────╮   │{z}",
        f"{f}│   │{z}{badge_hal}{badge_num}{f}│   │{z}",
        f"{f}│   ╰───────────────╯   │{z}",
        f"{f}│       {r}▄▄█████▄▄{f}       │{z}",
        f"{f}│     {r}▄█{d}▓▓{m}▒▒▒▒▒{d}▓▓{r}█▄{f}     │{z}",
        f"{f}│    {r}█{d}▓{m}▒{h}░░░░░░░░░{m}▒{d}▓{r}█{f}    │{z}",
        f"{f}│   {r}█{d}▓{m}▒{h}░░░{o}▄▄█▄▄{h}░░░{m}▒{d}▓{r}█{f}   │{z}",
        f"{f}│   {r}█{d}▓{m}▒{h}░░{o}▄█{y}▀▀▀{o}█▄{h}░░{m}▒{d}▓{r}█{f}   │{z}",
        f"{f}│   {r}█{d}▓{m}▒{h}░░{o}█{y}▀ {w}●{y} ▀{o}█{h}░░{m}▒{d}▓{r}█{f}   │{z}",
        f"{f}│   {r}█{d}▓{m}▒{h}░░{o}▀█{y}▄▄▄{o}█▀{h}░░{m}▒{d}▓{r}█{f}   │{z}",
        f"{f}│   {r}█{d}▓{m}▒{h}░░░{o}▀▀█▀▀{h}░░░{m}▒{d}▓{r}█{f}   │{z}",
        f"{f}│    {r}█{d}▓{m}▒{h}░░░░░░░░░{m}▒{d}▓{r}█{f}    │{z}",
        f"{f}│     {r}▀█{d}▓▓{m}▒▒▒▒▒{d}▓▓{r}█▀{f}     │{z}",
        f"{f}│       {r}▀▀█████▀▀{f}       │{z}",
        f"{f}│  {g}░░░░░░░░░░░░░░░░░░░{f}  │{z}",
        f"{f}╰───────────────────────╯{z}",
    ]


def _build_info_lines(data: dict[str, Any], style: Any) -> list[str]:
    host = data.get("host") or {}
    hal_info = data.get("hal") or {}
    sys_info = data.get("system") or {}
    comp = data.get("compositor") or {}
    state = data.get("state") or {}
    shell = state.get("shell") if isinstance(state.get("shell"), dict) else {}
    hypr = state.get("hyprland") if isinstance(state.get("hyprland"), dict) else {}
    ui = data.get("ui") or {}
    colors = ui.get("colors") or {}

    accent = _fg(colors.get("accent_blue", ""), style.on) or style.lit
    key_col = f"\033[1m{accent}" if style.on else ""

    def label(key: str) -> str:
        return f"{key_col}{key:<10}{style.z}"

    title_left = f"{host.get('user', '?')}@{host.get('hostname', '?')}"
    badge = _format_health_badge(hal_info, style)
    lines = [
        f"{style.b}{accent}{title_left}{style.z}  {style.d}hal {hal_info.get('version', '')}{style.z}  {badge}",
        f"{style.d}{'─' * 44}{style.z}",
        f"{label('OS')}{sys_info.get('os', 'Linux')} · {sys_info.get('kernel', '?')} · up {_fmt_uptime(sys_info.get('uptimeSeconds', 0))}",
        f"{label('Stack')}{_format_stack(comp)}",
        f"{label('Displays')}{_format_displays(hypr, style)}",
        f"{label('Hardware')}{_format_hardware(sys_info, shell, style)}",
        f"{label('Theme')}{_format_theme(shell, ui, style)}",
        f"{label('Desktop')}{_format_desktop(shell, hypr, style)}",
        f"{label('Modes')}{_format_modes(shell, style)}",
        f"{label('Audio')}{_format_audio(shell, style)}",
        f"{label('Network')}{_format_network(shell)}",
        f"{label('Units')}{_format_units(data.get('services') or {}, hal_info, style)}",
        f"{label('Codebase')}{_format_codebase(data.get('codebase') or {})}",
        f"{label('Control')}{hal_info.get('commands', 0)} CLI cmds · {hal_info.get('mcpTools', 0)} MCP tools",
        "",
        _format_palette(colors, style),
    ]
    return lines


def _format_health_badge(hal_info: dict[str, Any], style: Any) -> str:
    if hal_info.get("healthy"):
        return f"{style.g}● nominal{style.z}"
    count = len(hal_info.get("issues") or [])
    return f"{style.r}✗ {count} issue(s){style.z}"


def _fmt_uptime(seconds: int) -> str:
    mins = max(0, int(seconds)) // 60
    days, rem = divmod(mins, 24 * 60)
    hours, mins = divmod(rem, 60)
    parts: list[str] = []
    if days:
        parts.append(f"{days}d")
    if hours:
        parts.append(f"{hours}h")
    parts.append(f"{mins}m")
    return " ".join(parts)


def _format_stack(comp: dict[str, str]) -> str:
    hypr = f"Hyprland {comp['hyprland']} (Lua)" if comp.get("hyprland") else "Hyprland (Lua)"
    qs = f"Quickshell {comp['quickshell']}" if comp.get("quickshell") else "Quickshell"
    return f"{hypr} · {qs}"


def _format_displays(hypr: dict[str, Any], style: Any) -> str:
    monitors = [m for m in (hypr.get("monitors") or []) if m.get("name") != "FALLBACK"]
    if not monitors:
        return f"{style.d}unavailable{style.z}"
    parts = []
    for mon in monitors:
        scale = mon.get("scale")
        scale_txt = f"@{scale:g}x" if isinstance(scale, (int, float)) and abs(scale - 1.0) > 0.01 else ""
        parts.append(f"{mon.get('name')} {mon.get('height', '?')}p{scale_txt}")
    valid = (hypr.get("monitorLayout") or {}).get("valid", True)
    tag = f"{style.g}ok{style.z}" if valid else f"{style.r}invalid{style.z}"
    return f"{len(monitors)} ({', '.join(parts)}) [{tag}]"


def _format_hardware(sys_info: dict[str, Any], shell: dict[str, Any], style: Any) -> str:
    mem = sys_info.get("memory") or {}
    parts = [sys_info.get("cpu", "unknown")]
    if mem.get("totalGiB"):
        parts.append(f"RAM {mem['usedGiB']:.1f}/{mem['totalGiB']:.0f} GiB")
    bat = shell.get("battery") if isinstance(shell.get("battery"), dict) else {}
    if bat.get("present"):
        status = str(bat.get("status") or "").lower()
        suffix = f" ({status})" if status else ""
        parts.append(f"BAT {bat.get('percent', '?')}%{suffix}")
    return " · ".join(parts)


def _format_theme(shell: dict[str, Any], ui: dict[str, Any], style: Any) -> str:
    look = shell.get("look") if isinstance(shell.get("look"), dict) else {}
    name = look.get("theme") or (ui.get("theme") or {}).get("name") or "?"
    wall = look.get("wallpaperName") or ""
    accent = (ui.get("colors") or {}).get("accent_blue", "")
    dot = f"{_fg(accent, style.on)}●{style.z} " if accent and style.on else ""
    gaps = (ui.get("derived") or {}).get("gaps_out", (ui.get("spacing") or {}).get("gaps_out"))
    radius = (ui.get("rounding") or {}).get("window")
    tail = [t for t in (wall, f"gaps {gaps}px" if gaps is not None else "", f"r {radius}px" if radius is not None else "") if t]
    return f"{dot}{name}" + (f" · {' · '.join(tail)}" if tail else "")


def _format_desktop(shell: dict[str, Any], hypr: dict[str, Any], style: Any) -> str:
    ws_count = len(hypr.get("workspaces") or [])
    win_count = int(hypr.get("windowCount") or 0)
    panel = (shell.get("panel") or {}).get("active") if isinstance(shell.get("panel"), dict) else None
    notif_count = (shell.get("notifications") or {}).get("count", 0) if isinstance(shell.get("notifications"), dict) else 0
    parts = [f"{win_count} win · {ws_count} ws", f"notifs {notif_count}"]
    if panel:
        parts.append(f"panel {panel}")
    return " · ".join(parts)


def _format_modes(shell: dict[str, Any], style: Any) -> str:
    modes = shell.get("modes") if isinstance(shell.get("modes"), dict) else {}
    active = [
        label
        for flag, label in (
            (modes.get("focus"), "focus"),
            (modes.get("nightLight"), f"nightlight {modes.get('nightLightKelvin', '')}K".strip()),
            (modes.get("awake"), "awake"),
            (modes.get("batteryCare"), "battery-care"),
            (modes.get("recording"), "recording"),
            (modes.get("dictation"), f"dictation:{modes.get('dictation')}"),
            (modes.get("debug"), "debug"),
        )
        if flag
    ]
    return ", ".join(active) if active else f"{style.d}default{style.z}"


def _format_audio(shell: dict[str, Any], style: Any) -> str:
    audio = shell.get("audio") if isinstance(shell.get("audio"), dict) else {}
    if not audio:
        return f"{style.d}unavailable{style.z}"
    vol = audio.get("volume", 0)
    bar = style.bar(vol, 8, muted=bool(audio.get("muted")))
    muted = " muted" if audio.get("muted") else ""
    mic = f"mic {audio.get('inputVolume', '?')}%{' muted' if audio.get('inputMuted') else ''}"
    players = audio.get("players") or []
    playing = next((p for p in players if p.get("playing")), None)
    track = f" · ▶ {str(playing.get('title') or playing.get('identity'))[:24]}" if playing else ""
    return f"{bar} {vol}%{muted} · {mic}{track}"


def _format_network(shell: dict[str, Any]) -> str:
    net = ((shell.get("system") or {}).get("net") or {}) if isinstance(shell.get("system"), dict) else {}
    wifi = net.get("wifiStatus") or "off"
    bt_devs = [str(d.get("name") or "") for d in (net.get("btConnected") or []) if d.get("name")]
    bt = ", ".join(bt_devs) if bt_devs else (net.get("btStatus") or ("on" if net.get("btEnabled") else "off"))
    return f"wifi {wifi} · bt {bt}"


def _format_units(services: dict[str, Any], hal_info: dict[str, Any], style: Any) -> str:
    units = services.get("units") or {}
    active = int(services.get("active") or 0)
    total = int(services.get("total") or len(CORE_UNITS))
    down = [name for name, st in units.items() if st != "active"]
    ratio = f"{style.g}{active}/{total} active{style.z}" if not down else f"{style.y}{active}/{total} active{style.z}"
    down_txt = f" ({style.d}off: {', '.join(down)}{style.z})" if down else ""
    dbg = hal_info.get("shellDebug") or {}
    dbg_txt = f" · dbg {dbg.get('errors', 0)}e/{dbg.get('warnings', 0)}w" if isinstance(dbg, dict) and dbg else ""
    return f"{ratio}{down_txt}{dbg_txt}"


def _format_codebase(codebase: dict[str, Any]) -> str:
    total = int(codebase.get("totalLines") or 0)
    by_lang = codebase.get("byLanguage") or {}
    short = f"{total / 1000:.1f}k LOC" if total >= 1000 else f"{total} LOC"
    parts = [
        f"{by_lang[k]['files']} {lbl}"
        for k, lbl in (("qml", "QML"), ("lua", "Lua"), ("python", "Py"), ("shell", "Sh"), ("js", "JS"))
        if (by_lang.get(k) or {}).get("files", 0) > 0
    ]
    return f"{short} ({' · '.join(parts)})" if parts else short


def _format_palette(colors: dict[str, str], style: Any) -> str:
    swatches = [colors[k] for k in PALETTE_KEYS if isinstance(colors.get(k), str)]
    if not swatches:
        return ""
    if not style.on:
        return " ".join(swatches[:6])
    return " ".join(f"{_fg(hx, True)}███{style.z}" for hx in swatches)
