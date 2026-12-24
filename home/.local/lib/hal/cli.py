"""Command-line argument parsing and dispatch for hal."""

from __future__ import annotations

import difflib
import json
import sys
from typing import Any

from hal.completions import ZSH_COMPLETION, _complete_topic
from hal.fmt import _print_result
from hal.help_fmt import Style, _render_list, _render_main_help, _render_target_help
from hal.ipc import VERSION, HalError, hypr_eval
from hal.mcp import run_mcp_stdio
from hal.ops_shell import (
    op_audio,
    op_brightness,
    op_health,
    op_media,
    op_mode,
    op_notif,
    op_panel,
    op_state,
)
from hal.ops_sys import (
    op_app,
    op_cloud,
    op_cmd,
    op_debug,
    op_keys,
    op_look,
    op_net,
    op_power,
    op_prefs,
    op_reload,
    op_sys,
    op_weather,
)
from hal.ops_wm import (
    op_capture,
    op_clipboard,
    op_events,
    op_monitor,
    op_window,
    op_workspace,
)
from hal.spec import COMMAND_BY_NAME, MODE_SHORTHANDS, _resolve_command

def _extract_flags(argv: list[str]) -> tuple[list[str], bool, bool, dict[str, str]]:
    pos: list[str] = []
    as_json = False
    confirm = False
    opts: dict[str, str] = {}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in {"-j", "--json"}:
            as_json = True
        elif a == "--confirm":
            confirm = True
        elif a == "--clipboard":
            opts["clipboard"] = "1"
        elif a == "--list":
            opts["list"] = "1"
        elif a == "--window":
            if i + 1 < len(argv) and not argv[i + 1].startswith("-"):
                opts["window"] = argv[i + 1]
                i += 1
            else:
                opts["window"] = ""
        elif a in {"--geom", "--monitor", "--output", "--lang", "--count", "--color"} and i + 1 < len(argv):
            opts[a[2:]] = argv[i + 1]
            i += 1
        elif a.startswith(("--geom=", "--monitor=", "--output=", "--lang=", "--count=", "--color=", "--window=")):
            k, v = a[2:].split("=", 1)
            opts[k] = v
        else:
            pos.append(a)
        i += 1
    return pos, as_json, confirm, opts


def main(argv: list[str]) -> int:
    # Fast-path hidden completion helper before flag parsing.
    if len(argv) >= 2 and argv[0] == "_complete":
        for line in _complete_topic(argv[1]):
            print(line)
        return 0

    pos, as_json, confirm, opts = _extract_flags(argv)
    color_mode = opts.get("color", "auto")
    if color_mode not in {"auto", "always", "never"}:
        s_err = Style("auto", stream=sys.stderr)
        print(f"{s_err.err}error:{s_err.z} invalid value '{color_mode}' for '--color' (expected auto|always|never)", file=sys.stderr)
        return 2

    want_help = any(a in {"-h", "--help"} for a in pos)
    pos = [a for a in pos if a not in {"-h", "--help"}]

    if any(a in {"-V", "--version"} for a in pos):
        print(f"hal {VERSION}")
        return 0

    if "list" in opts:
        print(_render_list(Style(color_mode)), end="")
        return 0

    if want_help:
        s = Style(color_mode)
        if pos:
            rendered = _render_target_help(pos[0], s)
            if rendered is not None:
                print(rendered, end="")
                return 0
        print(_render_main_help(s), end="")
        return 0

    raw_cmd = pos[0] if pos else "state"
    cmd = _resolve_command(raw_cmd)
    rest = pos[1:]

    if cmd == "help":
        s = Style(color_mode)
        if not rest:
            print(_render_main_help(s), end="")
            return 0
        rendered = _render_target_help(rest[0], s)
        if rendered is not None:
            print(rendered, end="")
            return 0
        s_err = Style(color_mode, stream=sys.stderr)
        print(f"{s_err.err}error:{s_err.z} unknown command '{rest[0]}'", file=sys.stderr)
        return 2

    def arg(idx: int, default: str = "") -> str:
        return rest[idx] if idx < len(rest) else default

    try:
        if cmd == "mcp":
            run_mcp_stdio()
            return 0
        if cmd == "completions":
            shell = arg(0, "zsh").lower()
            if shell != "zsh":
                raise HalError(f"unsupported shell: {shell} (only 'zsh' is currently supported)", code=2)
            print(ZSH_COMPLETION, end="")
            return 0
        if cmd == "events":
            try:
                count = int(opts.get("count") or "0")
            except ValueError as exc:
                raise HalError(f"invalid --count value: {opts.get('count')!r}", code=2) from exc
            op_events(count)
            return 0
        if cmd == "state":
            res: Any = op_state()
        elif cmd == "health":
            res = op_health()
        elif cmd == "panel":
            res = op_panel(arg(0, "status"), arg(1), arg(2))
        elif cmd == "mode":
            res = op_mode(arg(0, "status"), arg(1, "status"), arg(2))
        elif cmd in MODE_SHORTHANDS:
            res = op_mode(cmd, arg(0, "status"), arg(1))
        elif cmd == "audio":
            if arg(0) == "stream" and len(rest) >= 3:
                sub = rest[2].lower()
                if sub in {"mute", "on", "off", "toggle"}:
                    res = op_audio("stream-mute", rest[1], arg(3) if sub == "mute" else sub)
                elif sub == "focus":
                    res = op_audio("stream-focus", rest[1], "")
                elif sub in {"vol", "volume"}:
                    res = op_audio("stream-volume", rest[1], arg(3))
                elif sub.lstrip("+-").isdigit():
                    res = op_audio("stream-volume", rest[1], sub)
                else:
                    raise HalError(f"unknown stream action: {rest[2]} (expected <pct|±N>|mute|focus)", code=2)
            else:
                res = op_audio(arg(0, "status"), arg(1), arg(2))
        elif cmd == "media":
            res = op_media(arg(0, "status"), arg(1))
        elif cmd == "brightness":
            res = op_brightness(arg(0, "status"), arg(1))
        elif cmd == "notif":
            res = op_notif(arg(0, "list"), arg(1), arg(2))
        elif cmd == "window":
            res = op_window(arg(0, "list"), arg(1), arg(2), arg(3))
        elif cmd == "workspace":
            res = op_workspace(arg(0, "list"), arg(1), arg(2))
        elif cmd == "monitor":
            res = op_monitor(arg(0, "list"), arg(1), arg(2))
        elif cmd == "look":
            res = op_look(arg(0, "status"), arg(1))
        elif cmd == "net":
            res = op_net(arg(0, "status"), arg(1, "status"), arg(2))
        elif cmd == "capture":
            kind = arg(0, "screen")
            win_sel = opts.get("window") if "window" in opts else (arg(1) if kind == "window" else None)
            res = op_capture(
                kind,
                geom=opts.get("geom"),
                monitor=opts.get("monitor"),
                window=win_sel,
                output=opts.get("output"),
                lang=opts.get("lang"),
                to_clipboard="clipboard" in opts,
            )
        elif cmd == "clipboard":
            res = op_clipboard(arg(0, "list"), " ".join(rest[1:]) if arg(0) == "copy" else arg(1))
        elif cmd == "keys":
            res = op_keys(" ".join(rest))
        elif cmd == "cmd":
            res = op_cmd(arg(0, "list"), arg(1))
        elif cmd == "app":
            res = op_app(arg(0, "list"), arg(1), arg(2))
        elif cmd == "debug":
            res = op_debug(arg(0, "status"))
        elif cmd == "prefs":
            res = op_prefs(arg(0, "list"), arg(1), arg(2))
        elif cmd == "weather":
            res = op_weather(arg(0, "status"))
        elif cmd == "cloud":
            res = op_cloud(arg(0, "list"), arg(1), arg(2))
        elif cmd == "sys":
            res = op_sys(arg(0, "info"), arg(1))
        elif cmd == "reload":
            res = op_reload(arg(0, "quickshell"))
        elif cmd == "power":
            if not rest:
                raise HalError(
                    "power requires an action: lock|screensaver|suspend|logout|reboot|poweroff",
                    code=2,
                    tip="run 'hal help power' to see available actions",
                )
            res = op_power(rest[0], confirm=confirm)
        elif cmd == "lock":
            res = op_power("lock")
        elif cmd == "eval":
            if not rest:
                raise HalError("eval requires a Lua expression", code=2)
            res = {"output": hypr_eval(" ".join(rest))}
        else:
            candidates = list(COMMAND_BY_NAME.keys()) + sorted(MODE_SHORTHANDS)
            close = difflib.get_close_matches(raw_cmd.lower(), candidates, n=1, cutoff=0.6)
            tip = f"a similar command exists: '{close[0]}'" if close else "run 'hal --help' to see available commands"
            raise HalError(f"unknown command '{raw_cmd}'", code=2, tip=tip)

        _print_result(cmd, res, as_json, color_mode)
        if cmd == "health" and isinstance(res, dict) and not res.get("healthy"):
            return 1
        return 0
    except HalError as exc:
        if as_json:
            print(json.dumps({"ok": False, "error": str(exc)}))
        else:
            s_err = Style(color_mode, stream=sys.stderr)
            print(f"{s_err.err}error:{s_err.z} {exc}", file=sys.stderr)
            if exc.tip:
                print(f"\n  {s_err.hdr}tip:{s_err.z} {exc.tip}", file=sys.stderr)
        return exc.code

