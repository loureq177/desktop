"""Human-readable terminal formatters for hal command results."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from hal.help_fmt import Style

def _fmt_mmss(secs: int | float) -> str:
    total = max(0, int(secs))
    return f"{total // 60}:{total % 60:02d}"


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
            for flag, label in [
                (modes.get("focus"), f"focus({modes.get('focusLeft', 0)}s)" if modes.get("focusLeft") else "focus"),
                (modes.get("nightLight"), f"nightlight({modes.get('nightLightKelvin')}K)"),
                (modes.get("awake"), "awake"),
                (modes.get("batteryCare"), "battery-care"),
                (modes.get("timerActive"), f"timer({modes.get('timerLeft')}s)"),
                (modes.get("recording"), "recording"),
                (modes.get("dictation"), f"dictation({modes.get('dictation')})"),
                (modes.get("debug"), "debug"),
            ]
            if flag
        ]
        active_panel = panel.get("active") or "none"
        panel_mode = f" ({panel['mode']})" if panel.get("active") and panel.get("mode") else ""
        lines.append(f"{s.lit}panel{s.z}      {active_panel}{panel_mode}{' [locked]' if panel.get('locked') else ''}")
        lines.append(f"{s.lit}modes{s.z}      {', '.join(active_modes) if active_modes else 'default'}")
        vol = audio.get("volume", 0)
        vol_bar = s.bar(vol, 10, muted=bool(audio.get("muted")))
        vol_str = f"{vol_bar} {vol}%{' (muted)' if audio.get('muted') else ''}"
        mic_str = f"mic {audio.get('inputVolume', '?')}%{' (muted)' if audio.get('inputMuted') else ''}"
        lines.append(f"{s.lit}audio{s.z}      {vol_str} · {mic_str} · {len(audio.get('streams') or [])} stream(s)")
        players = audio.get("players") or []
        if players:
            p0 = players[0]
            dot = f"{s.g}▶{s.z}" if p0.get("playing") else f"{s.d}⏸{s.z}"
            artist = f" — {p0['artist']}" if p0.get("artist") else ""
            lines.append(f"{s.lit}media{s.z}      {dot} {p0.get('title') or p0.get('identity')}{artist} {s.d}({p0.get('identity')}){s.z}")
        if bri.get("available"):
            lines.append(
                f"{s.lit}display{s.z}    {s.bar(bri.get('percent', 0), 10)} {bri.get('percent')}% · theme {s.b}{look.get('theme') or '?'}{s.z} · {look.get('wallpaperName') or ''}"
            )
        if bat.get("present"):
            lines.append(f"{s.lit}battery{s.z}    {s.bar(bat.get('percent', 0), 10)} {bat.get('percent')}% ({bat.get('status')})")
        bt_names = ", ".join(d.get("name", "") for d in (net.get("btConnected") or [])) or net.get("btStatus") or ("on" if net.get("btEnabled") else "off")
        lines.append(f"{s.lit}net{s.z}        wifi {net.get('wifiStatus')} · bt {bt_names}")
        lines.append(f"{s.lit}notifs{s.z}     {notif.get('count', 0)} in history ({notif.get('toastsCount', 0)} active)")

    awin = hl.get("activeWindow")
    if awin:
        lines.append(f"{s.lit}window{s.z}     {awin.get('class')} — {str(awin.get('title') or '')[:64]} {s.d}[ws {awin.get('workspace')}]{s.z}")
    mons = hl.get("monitors") or []
    if mons:
        mon_txt = ", ".join(
            f"{m['name']}@{m['x']}x{m['y']}{'*' if m.get('focused') else ''}{'(off)' if not m.get('dpms') else ''}"
            for m in mons
        )
        ok_badge = f"{s.g}ok{s.z}" if (hl.get("monitorLayout") or {}).get("valid") else f"{s.r}invalid{s.z}"
        lines.append(f"{s.lit}monitors{s.z}   {mon_txt} [{ok_badge}]")
    return "\n".join(lines)


def _fmt_health(data: dict[str, Any], s: Style) -> str:
    if data.get("healthy"):
        dbg = data.get("shellDebug") or {}
        extra = f" {s.d}(shell-debug: {dbg.get('errors', 0)} err, {dbg.get('warnings', 0)} warn){s.z}" if dbg else ""
        return f"{s.ok}✓ healthy{s.z} — Hyprland, Lua, Quickshell IPC, monitors, and user units clean{extra}"
    lines = [f"{s.err}✗ {len(data.get('issues') or [])} issue(s):{s.z}"]
    lines.extend(f"  • {issue}" for issue in (data.get("issues") or []))
    return "\n".join(lines)


def _fmt_audio(data: dict[str, Any], s: Style) -> str:
    if "sinks" not in data:
        return _fmt_kv(data, s)
    lines = [
        f"{s.hdr}Audio{s.z}",
        f"  {s.lit}output{s.z}  {s.bar(data.get('volume', 0), muted=bool(data.get('muted')))} {data.get('volume', 0)}%{' (muted)' if data.get('muted') else ''}",
        f"  {s.lit}mic{s.z}     {s.bar(data.get('inputVolume', 0), muted=bool(data.get('inputMuted')))} {data.get('inputVolume', 0)}%{' (muted)' if data.get('inputMuted') else ''}",
    ]
    players = data.get("players") or []
    if players:
        lines.append(f"\n{s.hdr}Media{s.z}")
        for p in players:
            dot = f"{s.g}▶{s.z}" if p.get("playing") else f"{s.d}⏸{s.z}"
            pos = f" {s.d}[{_fmt_mmss(p['position'])}/{_fmt_mmss(p['length'])}]{s.z}" if p.get("length") else ""
            artist = f" · {p['artist']}" if p.get("artist") else ""
            lines.append(f"  {dot} {s.b}{p.get('title') or p.get('identity')}{s.z}{artist}{pos} {s.d}({p.get('identity')}){s.z}")
    streams = data.get("streams") or []
    if streams:
        lines.append(f"\n{s.hdr}Apps{s.z}")
        for st in streams:
            dot = f"{s.g}●{s.z}" if st.get("playing") else f"{s.d}○{s.z}"
            sub = f" {s.d}· {st['subtitle']}{s.z}" if st.get("subtitle") else ""
            lines.append(f"  {dot} {s.lit}{st.get('title')}{s.z} {s.bar(st.get('volume', 0), 10, muted=bool(st.get('muted')))} {st.get('volume', 0)}%{sub} {s.d}#{st.get('id')}{s.z}")
    lines.append(f"\n{s.hdr}Devices{s.z}")
    for sk in data.get("sinks") or []:
        mark = f"{s.g}✓{s.z}" if sk.get("active") else " "
        lines.append(f"  {mark} {s.d}out{s.z} {sk.get('label')} {s.d}#{sk.get('id')}{s.z}")
    for src in data.get("sources") or []:
        mark = f"{s.g}✓{s.z}" if src.get("active") else " "
        lines.append(f"  {mark} {s.d}in {s.z} {src.get('label')} {s.d}#{src.get('id')}{s.z}")
    return "\n".join(lines)


def _fmt_media(data: dict[str, Any], s: Style) -> str:
    if "players" not in data:
        return _fmt_kv(data, s)
    players = data.get("players") or []
    if not players:
        return f"{s.d}No active MPRIS media players.{s.z}"
    lines = []
    for p in players:
        dot = f"{s.g}▶{s.z}" if p.get("playing") else f"{s.d}⏸{s.z}"
        artist = f" — {p['artist']}" if p.get("artist") else ""
        prog = ""
        if p.get("length"):
            pct = (p.get("position", 0) / p["length"]) * 100
            prog = f"\n    {s.bar(pct, 20)} {_fmt_mmss(p.get('position', 0))} / {_fmt_mmss(p['length'])}"
        lines.append(f"{dot} {s.b}{p.get('title') or p.get('identity')}{s.z}{artist} {s.d}({p.get('identity')}){s.z}{prog}")
    return "\n".join(lines)


def _fmt_windows(data: Any, s: Style) -> str:
    if isinstance(data, list):
        if not data:
            return f"{s.d}No open windows.{s.z}"
        lines = [f"{s.hdr}Windows ({len(data)}){s.z}"]
        for w in data:
            flags = []
            if w.get("floating"):
                flags.append("float")
            if w.get("pinned"):
                flags.append("pin")
            if w.get("fullscreen"):
                flags.append("full")
            fl = f" {s.y}[{','.join(flags)}]{s.z}" if flags else ""
            cls = str(w.get("class") or "?")
            cls_disp = cls if len(cls) <= 26 else cls[:25] + "…"
            title = str(w.get("title") or "")[:52]
            ws = str(w.get("workspace") or "?")
            ws_disp = ws if len(ws) <= 16 else ws[:15] + "…"
            lines.append(f"  {s.lit}{ws_disp:<16}{s.z} {s.b}{cls_disp:<26}{s.z} {title}{fl} {s.d}{w.get('address')}{s.z}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_workspaces(data: Any, s: Style) -> str:
    if isinstance(data, list):
        lines = [f"{s.hdr}Workspaces ({len(data)}){s.z}"]
        for w in sorted(data, key=lambda x: (str(x.get("monitor") or ""), str(x.get("name") or ""))):
            name = str(w.get("name") or w.get("id"))
            mon = str(w.get("monitor") or "?")
            cnt = w.get("windows", 0)
            lines.append(f"  {s.lit}{name:<18}{s.z} {mon:<10} {cnt} window(s)")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_monitors(data: dict[str, Any], s: Style) -> str:
    if "monitors" not in data:
        return _fmt_kv(data, s)
    layout = data.get("layout") or {}
    badge = f"{s.ok}✓ layout valid{s.z}" if layout.get("valid") else f"{s.err}✗ layout invalid{s.z}"
    lines = [f"{s.hdr}Monitors{s.z}  {badge}"]
    for m in data.get("monitors") or []:
        star = f"{s.g}*{s.z}" if m.get("focused") else " "
        dpms = f"{s.g}on{s.z}" if m.get("dpmsStatus") else f"{s.r}off{s.z}"
        ws = (m.get("activeWorkspace") or {}).get("name") or "-"
        res = f"{m.get('width')}x{m.get('height')}@{m.get('refreshRate', 0):.0f}Hz"
        pos = f"{m.get('x')},{m.get('y')} scale {m.get('scale')}"
        lines.append(f" {star} {s.lit}{m.get('name'):<10}{s.z} {res:<18} {pos:<22} ws {ws:<6} dpms {dpms}")
    return "\n".join(lines)


def _fmt_notifs(data: dict[str, Any], s: Style) -> str:
    if "items" not in data:
        return _fmt_kv(data, s)
    items = data.get("items") or []
    if not items:
        return f"{s.d}No notifications in history.{s.z}"
    lines = [f"{s.hdr}Notifications ({len(items)}){s.z}"]
    for n in items:
        body = f" — {str(n.get('body') or '').splitlines()[0][:64]}" if n.get("body") else ""
        lines.append(f"  {s.d}#{n.get('id'):<4}{s.z} {s.lit}{n.get('app') or '?'}{s.z}  {s.b}{n.get('summary') or ''}{s.z}{s.d}{body}{s.z}")
    return "\n".join(lines)


def _fmt_keys(data: dict[str, Any], s: Style) -> str:
    items = data.get("items") or []
    if not items:
        return f"{s.d}No matching keybinds.{s.z}"
    lines: list[str] = []
    cur_cat = None
    for e in items:
        cat = e.get("category") or "General"
        if cat != cur_cat:
            if lines:
                lines.append("")
            lines.append(f"{s.hdr}{cat}{s.z}")
            cur_cat = cat
        chord = str(e.get("chord") or "")
        lines.append(f"  {s.lit}{chord:<26}{s.z} {e.get('action') or ''}")
    return "\n".join(lines)


def _fmt_cmds(data: dict[str, Any], s: Style) -> str:
    if "items" not in data:
        return _fmt_kv(data, s)
    lines = [f"{s.hdr}Launcher Commands ({data.get('count', 0)}){s.z}"]
    for c in data.get("items") or []:
        dot = f"{s.g}●{s.z} " if c.get("active") else "  "
        desc = f" {s.d}— {c['desc']}{s.z}" if c.get("desc") else ""
        lines.append(f"  {dot}{s.lit}{c.get('id'):<18}{s.z} {c.get('name')}{desc}")
    return "\n".join(lines)


def _fmt_apps(data: Any, s: Style) -> str:
    if isinstance(data, dict) and "items" in data:
        items = data.get("items") or []
        if not items:
            return f"{s.d}No matching applications.{s.z}"
        lines = [f"{s.hdr}Applications ({len(items)}){s.z}"]
        for a in items:
            hid = f" {s.d}[hidden]{s.z}" if a.get("hidden") else ""
            lines.append(f"  {s.lit}{a.get('name'):<26}{s.z} {s.d}{a.get('id')}{s.z}{hid}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_net(data: dict[str, Any], s: Style) -> str:
    if "networks" in data:
        lines = [f"{s.hdr}Wi-Fi{s.z}  {data.get('status') or ('on' if data.get('enabled') else 'off')}"]
        for n in sorted(data.get("networks") or [], key=lambda x: (-int(bool(x.get("connected"))), -int(x.get("signal") or 0))):
            mark = f"{s.g}✓{s.z}" if n.get("connected") else " "
            known = f" {s.d}(saved){s.z}" if n.get("known") and not n.get("connected") else ""
            lines.append(f"  {mark} {s.lit}{n.get('ssid') or '<hidden>':<28}{s.z} {s.bar(n.get('signal', 0), 8)} {n.get('signal', 0)}%{known}")
        return "\n".join(lines)
    if "devices" in data:
        lines = [f"{s.hdr}Bluetooth{s.z}  {'on' if data.get('enabled') else 'off'}"]
        for d in data.get("devices") or []:
            mark = f"{s.g}✓{s.z}" if d.get("connected") else (f"{s.d}•{s.z}" if d.get("paired") else " ")
            bat = f" {s.g}{d['battery']}%{s.z}" if isinstance(d.get("battery"), int) and d["battery"] >= 0 else ""
            lines.append(f"  {mark} {s.lit}{d.get('name') or d.get('address'):<26}{s.z} {s.d}{d.get('address')}{s.z}{bat}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _swatch(hex_col: str, s: Style) -> str:
    if not s.on or not hex_col.startswith("#") or len(hex_col) != 7:
        return "●"
    try:
        r, g, b = int(hex_col[1:3], 16), int(hex_col[3:5], 16), int(hex_col[5:7], 16)
        return f"\033[38;2;{r};{g};{b}m●{s.z}"
    except ValueError:
        return "●"


def _fmt_look(data: dict[str, Any], s: Style) -> str:
    if "themes" in data:
        cur = data.get("current")
        lines = [f"{s.hdr}Themes{s.z}"]
        for t in data.get("themes") or []:
            val = t["value"] if isinstance(t, dict) else str(t)
            lbl = t.get("label", val) if isinstance(t, dict) else val
            sw = _swatch(t.get("swatch", ""), s) if isinstance(t, dict) else "●"
            mark = f"{s.g}✓{s.z}" if val == cur else " "
            lines.append(f"  {mark} {sw} {s.lit if val == cur else ''}{val:<16}{s.z} {s.d}{lbl}{s.z}")
        return "\n".join(lines)
    if "choices" in data and "current" in data:
        cur = str(data.get("current") or "").lower()
        lines = [f"{s.hdr}Accent Colors{s.z}"]
        for c in data.get("choices") or []:
            hx = c.get("hex", "") if isinstance(c, dict) else str(c)
            lbl = c.get("label", hx) if isinstance(c, dict) else hx
            mark = f"{s.g}✓{s.z}" if hx.lower() == cur else " "
            lines.append(f"  {mark} {_swatch(hx, s)} {s.lit if hx.lower() == cur else ''}{hx:<10}{s.z} {lbl}")
        return "\n".join(lines)
    if "wallpapers" in data:
        cur = str(data.get("current") or "")
        lines = [f"{s.hdr}Wallpapers ({len(data.get('wallpapers') or [])}){s.z}"]
        for w in data.get("wallpapers") or []:
            name = Path(w).name
            mark = f"{s.g}✓{s.z}" if w == cur or name == Path(cur).name else " "
            lines.append(f"  {mark} {s.lit if mark.strip() else ''}{name}{s.z} {s.d}{w}{s.z}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_debug(data: dict[str, Any], s: Style) -> str:
    if "summary" in data:
        active = f"{s.g}on{s.z}" if data.get("active") else f"{s.d}off{s.z}"
        sm = data.get("summary") or {}
        errs = sm.get("errors", 0)
        warns = sm.get("warnings", 0)
        err_col = s.r if errs else s.g
        warn_col = s.y if warns else s.d
        lines = [
            f"{s.hdr}Debug{s.z}  watcher {active}",
            f"  {s.lit}errors{s.z}     {err_col}{errs}{s.z}",
            f"  {s.lit}warnings{s.z}   {warn_col}{warns}{s.z}",
        ]
        if sm.get("updated"):
            lines.append(f"  {s.lit}updated{s.z}    {s.d}{sm['updated']}{s.z}")
        if sm.get("log"):
            lines.append(f"  {s.lit}log{s.z}        {s.d}{sm['log']}{s.z}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_reload(data: dict[str, Any], s: Style) -> str:
    reloaded = data.get("reloaded")
    targets = ", ".join(reloaded) if isinstance(reloaded, list) else str(reloaded or "")
    suffix = ""
    if "ipcReady" in data:
        suffix = f" {s.d}(IPC ready){s.z}" if data["ipcReady"] else f" {s.y}(IPC not ready yet){s.z}"
    return f"{s.ok}✓{s.z} reloaded {s.lit}{targets}{s.z}{suffix}"


def _fmt_sys(data: dict[str, Any], s: Style) -> str:
    if "reloaded" in data:
        return _fmt_reload(data, s)
    if "lines" in data and "count" in data:
        cnt = data["count"]
        if cnt == 0:
            return f"{s.ok}✓ up to date{s.z} — no pending updates"
        lines = [f"{s.hdr}Pending Updates ({cnt}){s.z}"]
        lines.extend(f"  {ln}" for ln in (data.get("lines") or []))
        return "\n".join(lines)
    if "battery" in data and "system" in data:
        bat = data.get("battery") or {}
        sysd = data.get("system") or {}
        bri = data.get("brightness") or {}
        look = data.get("look") or {}
        lines = [f"{s.hdr}System{s.z}"]
        if bat.get("present"):
            lines.append(f"  {s.lit}battery{s.z}    {s.bar(bat.get('percent', 0), 12)} {bat.get('percent')}% ({bat.get('status')})")
        lines.append(f"  {s.lit}memory{s.z}     {s.bar(sysd.get('memoryPercent', 0), 12)} {sysd.get('memoryPercent')}%")
        if bri.get("available"):
            lines.append(f"  {s.lit}brightness{s.z} {s.bar(bri.get('percent', 0), 12)} {bri.get('percent')}%")
        lines.append(f"  {s.lit}theme{s.z}      {look.get('theme') or '?'} · {look.get('wallpaperName') or ''}")
        return "\n".join(lines)
    return _fmt_kv(data, s)


def _fmt_clipboard(data: dict[str, Any], s: Style) -> str:
    if "items" in data:
        items = data.get("items") or []
        if not items:
            return f"{s.d}Clipboard history is empty.{s.z}"
        lines = [f"{s.hdr}Clipboard ({len(items)}){s.z}"]
        for it in items:
            lines.append(f"  {s.lit}{it.get('id'):<8}{s.z} {str(it.get('preview') or '')[:88]}")
        return "\n".join(lines)
    if "text" in data:
        return str(data["text"])
    return _fmt_kv(data, s)


def _fmt_weather(data: dict[str, Any], s: Style) -> str:
    cur = data.get("current") or {}
    today = data.get("today") or {}
    loc = data.get("location") or "?"
    lines = [
        f"{s.hdr}{loc}{s.z}  {s.b}{cur.get('tempNum', '?')}°C{s.z} {s.d}(feels {cur.get('feelsLike', '?')} · ↑{today.get('high', '?')} ↓{today.get('low', '?')}){s.z}",
        f"  {s.lit}wind{s.z} {cur.get('wind', '?')}  ·  {s.lit}humidity{s.z} {cur.get('humidity', '?')}  ·  {cur.get('icon', '')}",
    ]
    if data.get("lastError"):
        lines.append(f"  {s.y}warning:{s.z} {data['lastError']}")
    return "\n".join(lines)


def _fmt_kv(data: Any, s: Style) -> str:
    if isinstance(data, dict):
        if "output" in data and len(data) <= 2 and isinstance(data["output"], str):
            return data["output"]
        if "text" in data and "lang" in data:
            return str(data["text"])
        if "path" in data and "bytes" in data:
            kb = data["bytes"] / 1024
            extra = f" ({data['window']})" if data.get("window") else ""
            return f"{s.ok}✓{s.z} saved {s.lit}{data['path']}{s.z} {s.d}({kb:.1f} KiB){extra}{s.z}"
        if "percent" in data and set(data.keys()) <= {"available", "percent"}:
            return f"{s.lit}brightness{s.z}  {s.bar(data['percent'])} {data['percent']}%"
        lines = []
        width = max((len(str(k)) for k in data), default=10) + 2
        for k, v in data.items():
            if isinstance(v, (dict, list)):
                val = json.dumps(v)
            elif isinstance(v, bool):
                val = f"{s.g}on{s.z}" if v else f"{s.d}off{s.z}"
            else:
                val = str(v)
            lines.append(f"{s.lit}{k:<{width}}{s.z}{val}")
        return "\n".join(lines)
    if isinstance(data, list):
        return "\n".join(str(x) for x in data)
    return str(data)


def _print_result(cmd: str, data: Any, as_json: bool, color_mode: str = "auto") -> None:
    if as_json:
        print(json.dumps(data, indent=2))
        return
    s = Style(color_mode)
    if cmd == "state" and isinstance(data, dict):
        print(_fmt_state(data, s))
    elif cmd == "health" and isinstance(data, dict):
        print(_fmt_health(data, s))
    elif cmd == "audio" and isinstance(data, dict):
        print(_fmt_audio(data, s))
    elif cmd == "media" and isinstance(data, dict):
        print(_fmt_media(data, s))
    elif cmd == "window":
        print(_fmt_windows(data, s))
    elif cmd == "workspace":
        print(_fmt_workspaces(data, s))
    elif cmd == "monitor" and isinstance(data, dict):
        print(_fmt_monitors(data, s))
    elif cmd == "notif" and isinstance(data, dict):
        print(_fmt_notifs(data, s))
    elif cmd == "keys" and isinstance(data, dict):
        print(_fmt_keys(data, s))
    elif cmd == "cmd" and isinstance(data, dict):
        print(_fmt_cmds(data, s))
    elif cmd == "app":
        print(_fmt_apps(data, s))
    elif cmd == "net" and isinstance(data, dict):
        print(_fmt_net(data, s))
    elif cmd == "look" and isinstance(data, dict):
        print(_fmt_look(data, s))
    elif cmd == "clipboard" and isinstance(data, dict):
        print(_fmt_clipboard(data, s))
    elif cmd == "weather" and isinstance(data, dict):
        print(_fmt_weather(data, s))
    elif cmd == "debug" and isinstance(data, dict):
        print(_fmt_debug(data, s))
    elif cmd == "sys" and isinstance(data, dict):
        print(_fmt_sys(data, s))
    elif cmd == "reload" and isinstance(data, dict):
        print(_fmt_reload(data, s))
    else:
        print(_fmt_kv(data, s))

