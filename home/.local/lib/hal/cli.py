"""Command-line argument parsing and dispatch for hal."""

from __future__ import annotations

import difflib
import json
import sys
from collections.abc import Callable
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

_VALUE_FLAGS = {"--geom", "--monitor", "--output", "--lang", "--count", "--color"}
_INLINE_VALUE_PREFIXES = tuple(f"{f}=" for f in (*_VALUE_FLAGS, "--window"))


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
        elif a in {"--clipboard", "--list"}:
            opts[a[2:]] = "1"
        elif a == "--window":
            if i + 1 < len(argv) and not argv[i + 1].startswith("-"):
                opts["window"] = argv[i + 1]
                i += 1
            else:
                opts["window"] = ""
        elif a in _VALUE_FLAGS and i + 1 < len(argv):
            opts[a[2:]] = argv[i + 1]
            i += 1
        elif a.startswith(_INLINE_VALUE_PREFIXES):
            k, v = a[2:].split("=", 1)
            opts[k] = v
        else:
            pos.append(a)
        i += 1
    return pos, as_json, confirm, opts


def _arg(rest: list[str], idx: int, default: str = "") -> str:
    return rest[idx] if idx < len(rest) else default


def _dispatch_audio(rest: list[str]) -> Any:
    if _arg(rest, 0) != "stream" or len(rest) < 3:
        return op_audio(_arg(rest, 0, "status"), _arg(rest, 1), _arg(rest, 2))
    sub = rest[2].lower()
    if sub in {"mute", "on", "off", "toggle"}:
        return op_audio("stream-mute", rest[1], _arg(rest, 3) if sub == "mute" else sub)
    if sub == "focus":
        return op_audio("stream-focus", rest[1], "")
    if sub in {"vol", "volume"}:
        return op_audio("stream-volume", rest[1], _arg(rest, 3))
    if sub.lstrip("+-").isdigit():
        return op_audio("stream-volume", rest[1], sub)
    raise HalError(f"unknown stream action: {rest[2]} (expected <pct|±N>|mute|focus)", code=2)


def _dispatch_capture(rest: list[str], opts: dict[str, str]) -> Any:
    kind = _arg(rest, 0, "screen")
    win_sel = opts.get("window") if "window" in opts else (_arg(rest, 1) if kind == "window" else None)
    return op_capture(
        kind,
        geom=opts.get("geom"),
        monitor=opts.get("monitor"),
        window=win_sel,
        output=opts.get("output"),
        lang=opts.get("lang"),
        to_clipboard="clipboard" in opts,
    )


def _dispatch_power(rest: list[str], confirm: bool) -> Any:
    if not rest:
        raise HalError(
            "power requires an action: lock|screensaver|suspend|logout|reboot|poweroff",
            code=2,
            tip="run 'hal help power' to see available actions",
        )
    return op_power(rest[0], confirm=confirm)


def _dispatch_eval(rest: list[str]) -> Any:
    if not rest:
        raise HalError("eval requires a Lua expression", code=2)
    return {"output": hypr_eval(" ".join(rest))}


_Handler = Callable[[list[str], dict[str, str], bool], Any]

_DISPATCH: dict[str, _Handler] = {
    "state": lambda r, o, c: op_state(),
    "health": lambda r, o, c: op_health(),
    "panel": lambda r, o, c: op_panel(_arg(r, 0, "status"), _arg(r, 1), _arg(r, 2)),
    "mode": lambda r, o, c: op_mode(_arg(r, 0, "status"), _arg(r, 1, "status"), _arg(r, 2)),
    "audio": lambda r, o, c: _dispatch_audio(r),
    "media": lambda r, o, c: op_media(_arg(r, 0, "status"), _arg(r, 1)),
    "brightness": lambda r, o, c: op_brightness(_arg(r, 0, "status"), _arg(r, 1)),
    "notif": lambda r, o, c: op_notif(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "window": lambda r, o, c: op_window(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2), _arg(r, 3)),
    "workspace": lambda r, o, c: op_workspace(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "monitor": lambda r, o, c: op_monitor(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "look": lambda r, o, c: op_look(_arg(r, 0, "status"), _arg(r, 1)),
    "net": lambda r, o, c: op_net(_arg(r, 0, "status"), _arg(r, 1, "status"), _arg(r, 2)),
    "capture": lambda r, o, c: _dispatch_capture(r, o),
    "clipboard": lambda r, o, c: op_clipboard(_arg(r, 0, "list"), " ".join(r[1:]) if _arg(r, 0) == "copy" else _arg(r, 1)),
    "keys": lambda r, o, c: op_keys(" ".join(r)),
    "cmd": lambda r, o, c: op_cmd(_arg(r, 0, "list"), _arg(r, 1)),
    "app": lambda r, o, c: op_app(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "debug": lambda r, o, c: op_debug(_arg(r, 0, "status")),
    "prefs": lambda r, o, c: op_prefs(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "weather": lambda r, o, c: op_weather(_arg(r, 0, "status")),
    "cloud": lambda r, o, c: op_cloud(_arg(r, 0, "list"), _arg(r, 1), _arg(r, 2)),
    "sys": lambda r, o, c: op_sys(_arg(r, 0, "info"), _arg(r, 1)),
    "reload": lambda r, o, c: op_reload(_arg(r, 0, "quickshell")),
    "power": lambda r, o, c: _dispatch_power(r, c),
    "lock": lambda r, o, c: op_power("lock"),
    "eval": lambda r, o, c: _dispatch_eval(r),
}


def _handle_meta(pos: list[str], opts: dict[str, str], color_mode: str, want_help: bool) -> int | None:
    if any(a in {"-V", "--version"} for a in pos):
        print(f"hal {VERSION}")
        return 0
    if "list" in opts:
        print(_render_list(Style(color_mode)), end="")
        return 0
    if want_help:
        s = Style(color_mode)
        rendered = _render_target_help(pos[0], s) if pos else None
        print(rendered if rendered is not None else _render_main_help(s), end="")
        return 0
    return None


def _handle_help(rest: list[str], color_mode: str) -> int:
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


def _run_special_cmd(cmd: str, rest: list[str], opts: dict[str, str]) -> int | None:
    if cmd == "mcp":
        run_mcp_stdio()
        return 0
    if cmd == "completions":
        shell = _arg(rest, 0, "zsh").lower()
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
    return None


def _dispatch_cmd(cmd: str, raw_cmd: str, rest: list[str], opts: dict[str, str], confirm: bool) -> Any:
    if cmd in MODE_SHORTHANDS:
        return op_mode(cmd, _arg(rest, 0, "status"), _arg(rest, 1))
    handler = _DISPATCH.get(cmd)
    if handler is not None:
        return handler(rest, opts, confirm)
    candidates = list(COMMAND_BY_NAME.keys()) + sorted(MODE_SHORTHANDS)
    close = difflib.get_close_matches(raw_cmd.lower(), candidates, n=1, cutoff=0.6)
    tip = f"a similar command exists: '{close[0]}'" if close else "run 'hal --help' to see available commands"
    raise HalError(f"unknown command '{raw_cmd}'", code=2, tip=tip)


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
    if (meta_rc := _handle_meta(pos, opts, color_mode, want_help)) is not None:
        return meta_rc

    raw_cmd = pos[0] if pos else "state"
    cmd = _resolve_command(raw_cmd)
    rest = pos[1:]
    if cmd == "help":
        return _handle_help(rest, color_mode)

    try:
        if (special_rc := _run_special_cmd(cmd, rest, opts)) is not None:
            return special_rc
        res = _dispatch_cmd(cmd, raw_cmd, rest, opts, confirm)
        _print_result(cmd, res, as_json, color_mode)
        return 1 if cmd == "health" and isinstance(res, dict) and not res.get("healthy") else 0
    except HalError as exc:
        if as_json:
            print(json.dumps({"ok": False, "error": str(exc)}))
        else:
            s_err = Style(color_mode, stream=sys.stderr)
            print(f"{s_err.err}error:{s_err.z} {exc}", file=sys.stderr)
            if exc.tip:
                print(f"\n  {s_err.hdr}tip:{s_err.z} {exc.tip}", file=sys.stderr)
        return exc.code

