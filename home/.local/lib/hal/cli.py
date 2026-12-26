"""CLI argument parsing and subcommand dispatch for hal."""

from __future__ import annotations

import difflib
import json
import os
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from hal import VERSION, HalError, health, hypr, ipc, shell, system
from hal.fmt import Style, print_result
from hal.help import (
    COMMAND_BY_NAME,
    LIBEXEC_PASSTHROUGH,
    MODE_SHORTHANDS,
    complete_topic,
    read_zsh_completion,
    render_list,
    render_main_help,
    render_target_help,
    resolve_command,
)

_VALUE_FLAGS = {"--geom", "--monitor", "--output", "--lang", "--count", "--color"}
_INLINE_PREFIXES = tuple(f"{flag}=" for flag in (*sorted(_VALUE_FLAGS), "--window"))


@dataclass
class ParsedArgs:
    positional: list[str] = field(default_factory=list)
    as_json: bool = False
    confirm: bool = False
    options: dict[str, str] = field(default_factory=dict)


def _consume_flag(argv: list[str], idx: int, parsed: ParsedArgs) -> int | None:
    arg = argv[idx]
    if arg in {"-j", "--json"}:
        parsed.as_json = True
        return 1
    if arg == "--confirm":
        parsed.confirm = True
        return 1
    if arg in {"--clipboard", "--list"}:
        parsed.options[arg[2:]] = "1"
        return 1
    if arg == "--window":
        has_val = idx + 1 < len(argv) and not argv[idx + 1].startswith("-")
        parsed.options["window"] = argv[idx + 1] if has_val else ""
        return 2 if has_val else 1
    if arg in _VALUE_FLAGS:
        if idx + 1 >= len(argv):
            raise HalError(f"option '{arg}' requires a value", code=2)
        parsed.options[arg[2:]] = argv[idx + 1]
        return 2
    if arg.startswith(_INLINE_PREFIXES):
        key, val = arg[2:].split("=", 1)
        parsed.options[key] = val
        return 1
    return None


def _extract_flags(argv: list[str]) -> ParsedArgs:
    parsed = ParsedArgs()
    idx = 0
    while idx < len(argv):
        step = _consume_flag(argv, idx, parsed)
        if step is None:
            parsed.positional.append(argv[idx])
            idx += 1
        else:
            idx += step
    return parsed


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


def _dispatch_capture(rest: list[str], options: dict[str, str]) -> Any:
    kind = _arg(rest, 0, "screen")
    win_sel = options.get("window") if "window" in options else (_arg(rest, 1) if kind == "window" else None)
    return system.op_capture(
        kind,
        geom=options.get("geom"),
        monitor=options.get("monitor"),
        window=win_sel,
        output=options.get("output"),
        lang=options.get("lang"),
        to_clipboard="clipboard" in options,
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


def _dispatch(cmd: str, rest: list[str], *, confirm: bool, options: dict[str, str]) -> tuple[bool, Any]:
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
        "net": lambda: system.op_net(_arg(rest, 0, "status"), _arg(rest, 1), _arg(rest, 2)),
        "capture": lambda: _dispatch_capture(rest, options),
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
    handler = handlers.get(cmd)
    return (True, handler()) if handler is not None else (False, None)


def _handle_meta(positional: list[str], options: dict[str, str], color_mode: str, want_help: bool) -> int | None:
    if any(arg in {"-V", "--version"} for arg in positional):
        print(f"hal {VERSION}")
        return 0
    if "list" in options:
        print(render_list(Style(color_mode)), end="")
        return 0
    if want_help:
        style = Style(color_mode)
        rendered = render_target_help(positional[0], style) if positional else None
        print(rendered if rendered is not None else render_main_help(style), end="")
        return 0
    return None


def _handle_help_cmd(rest: list[str], color_mode: str) -> int:
    style = Style(color_mode)
    if not rest:
        print(render_main_help(style), end="")
        return 0
    rendered = render_target_help(rest[0], style)
    if rendered is not None:
        print(rendered, end="")
        return 0
    err_style = Style(color_mode, stream=sys.stderr)
    print(f"{err_style.error}error:{err_style.reset} unknown command '{rest[0]}'", file=sys.stderr)
    return 2


def _exec_mcp(rest: list[str]) -> int:
    try:
        from hal.mcp_server import run_mcp_stdio
    except ModuleNotFoundError as exc:
        data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
        mcp_python = Path(os.environ.get("HAL_MCP_PYTHON") or data_home / "hal/mcp-venv/bin/python")
        if mcp_python.is_file() and os.access(mcp_python, os.X_OK):
            os.execv(str(mcp_python), [str(mcp_python), "-m", "hal.mcp_server", *rest])
        raise HalError("HAL MCP runtime not installed (run install/user.sh or 'hal mcp')") from exc
    run_mcp_stdio()
    return 0


def _handle_special(cmd: str, rest: list[str], options: dict[str, str]) -> int | None:
    if cmd == "mcp":
        return _exec_mcp(rest)
    if cmd in LIBEXEC_PASSTHROUGH:
        script = ipc.libexec(LIBEXEC_PASSTHROUGH[cmd][0])
        os.execv(script, [script, *rest])
    if cmd == "completions":
        shell_name = (rest[0] if rest else "zsh").lower()
        if shell_name != "zsh":
            raise HalError(f"unsupported shell: {shell_name} (only 'zsh' is currently supported)", code=2)
        print(read_zsh_completion(), end="")
        return 0
    if cmd == "events":
        try:
            count = int(options.get("count") or "0")
        except ValueError as err:
            raise HalError("--count must be an integer", code=2) from err
        health.op_events(count)
        return 0
    return None


def _print_error(exc: HalError, as_json: bool, color_mode: str) -> int:
    if as_json:
        print(json.dumps({"ok": False, "error": str(exc)}))
    else:
        err_style = Style(color_mode, stream=sys.stderr)
        print(f"{err_style.error}error:{err_style.reset} {exc}", file=sys.stderr)
        if exc.tip:
            print(f"\n  {err_style.header}tip:{err_style.reset} {exc.tip}", file=sys.stderr)
    return exc.code


def main(argv: list[str]) -> int:
    if len(argv) >= 2 and argv[0] == "_complete":
        for line in complete_topic(argv[1]):
            print(line)
        return 0

    try:
        parsed = _extract_flags(argv)
    except HalError as exc:
        return _print_error(exc, "-j" in argv or "--json" in argv, "auto")

    color_mode = parsed.options.get("color", "auto")
    if color_mode not in {"auto", "always", "never"}:
        err_style = Style("auto", stream=sys.stderr)
        print(
            f"{err_style.error}error:{err_style.reset} invalid value '{color_mode}' for '--color' (expected auto|always|never)",
            file=sys.stderr,
        )
        return 2

    want_help = any(arg in {"-h", "--help"} for arg in parsed.positional)
    positional = [arg for arg in parsed.positional if arg not in {"-h", "--help"}]
    meta_rc = _handle_meta(positional, parsed.options, color_mode, want_help)
    if meta_rc is not None:
        return meta_rc

    raw_cmd = positional[0] if positional else "state"
    cmd = resolve_command(raw_cmd)
    rest = positional[1:]
    if cmd == "help":
        return _handle_help_cmd(rest, color_mode)

    try:
        special_rc = _handle_special(cmd, rest, parsed.options)
        if special_rc is not None:
            return special_rc
        matched, result = _dispatch(cmd, rest, confirm=parsed.confirm, options=parsed.options)
        if not matched:
            candidates = list(COMMAND_BY_NAME.keys()) + list(LIBEXEC_PASSTHROUGH.keys()) + sorted(MODE_SHORTHANDS)
            close = difflib.get_close_matches(raw_cmd.lower(), candidates, n=1, cutoff=0.6)
            tip = f"a similar command exists: '{close[0]}'" if close else "run 'hal --help' to see available commands"
            raise HalError(f"unknown command '{raw_cmd}'", code=2, tip=tip)
        print_result(cmd, result, parsed.as_json, color_mode)
        return 1 if (cmd == "health" and isinstance(result, dict) and not result.get("healthy")) else 0
    except HalError as exc:
        return _print_error(exc, parsed.as_json, color_mode)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
