"""CLI argument parsing and subcommand dispatch for hal."""

from __future__ import annotations

import difflib
import json
import os
import sys
from typing import Any

from hal import VERSION, HalError, health, hypr, ipc, shell, system
from hal.fmt import Style, _print_result
from hal.help import (
    COMMAND_BY_NAME,
    LIBEXEC_PASSTHROUGH,
    MODE_SHORTHANDS,
    _complete_topic,
    _render_list,
    _render_main_help,
    _render_target_help,
    _resolve_command,
    read_zsh_completion,
)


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


def _arg(rest: list[str], idx: int, default: str = "") -> str:
    return rest[idx] if idx < len(rest) else default


def _dispatch_audio(rest: list[str]) -> Any:
    if _arg(rest, 0) != "stream" or len(rest) < 3:
        return shell.op_audio(_arg(rest, 0, "status"), _arg(rest, 1), _arg(rest, 2))
    sub = rest[2].lower()
    if sub in {"mute", "on", "off", "toggle"}:
        return shell.op_audio("stream-mute", rest[1], _arg(rest, 3) if sub == "mute" else sub)
    if sub == "focus":
        return shell.op_audio("stream-focus", rest[1], "")
    if sub in {"vol", "volume"}:
        return shell.op_audio("stream-volume", rest[1], _arg(rest, 3))
    if sub.lstrip("+-").isdigit():
        return shell.op_audio("stream-volume", rest[1], sub)
    raise HalError(f"unknown stream action: {rest[2]} (expected <pct|±N>|mute|focus)", code=2)


def _dispatch_capture(rest: list[str], opts: dict[str, str]) -> Any:
    kind = _arg(rest, 0, "screen")
    win_sel = opts.get("window") if "window" in opts else (_arg(rest, 1) if kind == "window" else None)
    return system.op_capture(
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
    return system.op_power(rest[0], confirm=confirm)


def _dispatch_eval(rest: list[str]) -> Any:
    if not rest:
        raise HalError("eval requires a Lua expression", code=2)
    return {"output": ipc.hypr_eval(" ".join(rest))}


def _dispatch(cmd: str, rest: list[str], *, confirm: bool, opts: dict[str, str]) -> tuple[bool, Any]:
    if cmd in MODE_SHORTHANDS:
        return True, shell.op_mode(cmd, _arg(rest, 0, "status"), _arg(rest, 1))
    handlers: dict[str, Any] = {
        "state": health.op_state,
        "health": health.op_health,
        "panel": lambda: shell.op_panel(_arg(rest, 0, "status"), _arg(rest, 1), _arg(rest, 2)),
        "mode": lambda: shell.op_mode(_arg(rest, 0, "status"), _arg(rest, 1, "status"), _arg(rest, 2)),
        "audio": lambda: _dispatch_audio(rest),
        "media": lambda: shell.op_media(_arg(rest, 0, "status"), _arg(rest, 1)),
        "brightness": lambda: shell.op_brightness(_arg(rest, 0, "status"), _arg(rest, 1)),
        "notif": lambda: shell.op_notif(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "window": lambda: hypr.op_window(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2), _arg(rest, 3)),
        "workspace": lambda: hypr.op_workspace(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "monitor": lambda: hypr.op_monitor(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "look": lambda: shell.op_look(_arg(rest, 0, "status"), _arg(rest, 1)),
        "net": lambda: system.op_net(_arg(rest, 0, "status"), _arg(rest, 1, "status"), _arg(rest, 2)),
        "capture": lambda: _dispatch_capture(rest, opts),
        "clipboard": lambda: system.op_clipboard(_arg(rest, 0, "list"), " ".join(rest[1:]) if _arg(rest, 0) == "copy" else _arg(rest, 1)),
        "keys": lambda: shell.op_keys(" ".join(rest)),
        "cmd": lambda: shell.op_cmd(_arg(rest, 0, "list"), _arg(rest, 1)),
        "app": lambda: shell.op_app(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "debug": lambda: health.op_debug(_arg(rest, 0, "status")),
        "prefs": lambda: shell.op_prefs(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "weather": lambda: shell.op_weather(_arg(rest, 0, "status")),
        "cloud": lambda: system.op_cloud(_arg(rest, 0, "list"), _arg(rest, 1), _arg(rest, 2)),
        "sys": lambda: system.op_sys(_arg(rest, 0, "info"), _arg(rest, 1)),
        "reload": lambda: health.op_reload(_arg(rest, 0, "quickshell")),
        "power": lambda: _dispatch_power(rest, confirm),
        "lock": lambda: system.op_power("lock"),
        "eval": lambda: _dispatch_eval(rest),
    }
    fn = handlers.get(cmd)
    return (True, fn()) if fn is not None else (False, None)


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


def _handle_help_cmd(rest: list[str], color_mode: str) -> int:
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


def _handle_special(cmd: str, rest: list[str], opts: dict[str, str]) -> int | None:
    if cmd == "mcp":
        from hal.mcp_server import run_mcp_stdio

        run_mcp_stdio()
        return 0
    if cmd in LIBEXEC_PASSTHROUGH:
        script = ipc._libexec(LIBEXEC_PASSTHROUGH[cmd][0])
        os.execv(script, [script, *rest])
    if cmd == "completions":
        shell_name = (rest[0] if rest else "zsh").lower()
        if shell_name != "zsh":
            raise HalError(f"unsupported shell: {shell_name} (only 'zsh' is currently supported)", code=2)
        print(read_zsh_completion(), end="")
        return 0
    if cmd == "events":
        try:
            count = int(opts.get("count") or "0")
        except ValueError as err:
            raise HalError("--count must be an integer", code=2) from err
        health.op_events(count)
        return 0
    return None


def _print_error(exc: HalError, as_json: bool, color_mode: str) -> int:
    if as_json:
        print(json.dumps({"ok": False, "error": str(exc)}))
    else:
        s_err = Style(color_mode, stream=sys.stderr)
        print(f"{s_err.err}error:{s_err.z} {exc}", file=sys.stderr)
        if exc.tip:
            print(f"\n  {s_err.hdr}tip:{s_err.z} {exc.tip}", file=sys.stderr)
    return exc.code


def main(argv: list[str]) -> int:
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
    meta_rc = _handle_meta(pos, opts, color_mode, want_help)
    if meta_rc is not None:
        return meta_rc

    raw_cmd = pos[0] if pos else "state"
    cmd = _resolve_command(raw_cmd)
    rest = pos[1:]
    if cmd == "help":
        return _handle_help_cmd(rest, color_mode)

    try:
        special_rc = _handle_special(cmd, rest, opts)
        if special_rc is not None:
            return special_rc
        matched, res = _dispatch(cmd, rest, confirm=confirm, opts=opts)
        if not matched:
            candidates = list(COMMAND_BY_NAME.keys()) + list(LIBEXEC_PASSTHROUGH.keys()) + sorted(MODE_SHORTHANDS)
            close = difflib.get_close_matches(raw_cmd.lower(), candidates, n=1, cutoff=0.6)
            tip = f"a similar command exists: '{close[0]}'" if close else "run 'hal --help' to see available commands"
            raise HalError(f"unknown command '{raw_cmd}'", code=2, tip=tip)
        _print_result(cmd, res, as_json, color_mode)
        return 1 if (cmd == "health" and isinstance(res, dict) and not res.get("healthy")) else 0
    except HalError as exc:
        return _print_error(exc, as_json, color_mode)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
