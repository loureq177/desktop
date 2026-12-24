"""Cargo-inspired ANSI styling and help text rendering for hal."""

from __future__ import annotations

import os
import sys
from typing import Any

from hal.spec import COMMAND_BY_NAME, COMMANDS, MODE_SHORTHANDS, _resolve_command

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
        self.hdr = "\033[1;32m" if on else ""  # Cargo bold green headers
        self.lit = "\033[1;36m" if on else ""  # Cargo bold cyan commands & flags
        self.ph = "\033[36m" if on else ""  # Cargo cyan placeholders
        self.err = "\033[1;31m" if on else ""  # Cargo bold red error:
        self.ok = "\033[1;32m" if on else ""
        self.z = "\033[0m" if on else ""

    def bar(self, pct: int | float, width: int = 12, *, muted: bool = False) -> str:
        clamped = max(0, min(100, round(pct)))
        filled = round(clamped / 100 * width)
        col = self.d if muted else self.c
        return f"{col}{'━' * filled}{self.d}{'─' * (width - filled)}{self.z}"



def _colorize_usage(text: str, s: Style) -> str:
    if not s.on:
        return text
    parts = text.split()
    out: list[str] = []
    for i, tok in enumerate(parts):
        if i <= 1 and not tok.startswith(("[", "<", "-")):
            out.append(f"{s.lit}{tok}{s.z}")
        elif tok.startswith(("[", "<")):
            out.append(f"{s.ph}{tok}{s.z}")
        elif tok.startswith("-"):
            out.append(f"{s.lit}{tok}{s.z}")
        else:
            out.append(f"{s.lit}{tok}{s.z}")
    return " ".join(out)


def _colorize_spec(spec: str, s: Style) -> str:
    if not s.on:
        return spec
    out: list[str] = []
    for tok in spec.split():
        if tok == "|":
            out.append(f"{s.d}|{s.z}")
        elif tok.startswith(("<", "[")) or tok.endswith((">", "]")):
            out.append(f"{s.ph}{tok}{s.z}")
        else:
            out.append(f"{s.lit}{tok}{s.z}")
    return " ".join(out)


def _render_main_help(s: Style) -> str:
    lines: list[str] = [
        "Unified CLI & MCP server for your Hyprland + Quickshell desktop",
        "",
        f"{s.hdr}Usage:{s.z} {s.lit}hal{s.z} {s.ph}[OPTIONS] [COMMAND]{s.z}",
        "",
        f"{s.hdr}Options:{s.z}",
    ]
    opts = [
        ("-j, --json", "Output raw JSON instead of formatted text"),
        ("    --color <WHEN>", "Coloring [possible values: auto, always, never]"),
        ("    --list", "List all available commands and aliases"),
        ("-V, --version", "Print version info and exit"),
        ("-h, --help", "Print help (see more with 'hal help <command>')"),
    ]
    col = 22
    for flag, desc in opts:
        lead = " " * (len(flag) - len(flag.lstrip()))
        colored = _colorize_spec(flag.lstrip(), s)
        pad = " " * max(2, col - len(flag))
        lines.append(f"  {lead}{colored}{pad}{desc}")

    lines.append("")
    lines.append(f"{s.hdr}Commands:{s.z}")
    for c in COMMANDS:
        label = ", ".join([c["name"], *c["aliases"]])
        pad = " " * max(2, col - len(label))
        colored = f"{s.lit}{label}{s.z}"
        lines.append(f"  {colored}{pad}{c['summary']}")

    lines.append("")
    lines.append(
        f"See '{s.lit}hal help{s.z} {s.ph}<command>{s.z}' for more information on a specific command."
    )
    return "\n".join(lines) + "\n"


def _render_cmd_help(cmd_name: str, s: Style) -> str:
    c = COMMAND_BY_NAME[cmd_name]
    lines = [c["summary"], "", f"{s.hdr}Usage:{s.z} {_colorize_usage(c['usage'], s)}"]
    if c["aliases"]:
        aliases = ", ".join(f"{s.lit}{a}{s.z}" for a in c["aliases"])
        lines.append(f"{s.hdr}Aliases:{s.z} {aliases}")
    actions = c.get("actions") or []
    if actions:
        lines.extend(["", f"{s.hdr}Actions:{s.z}"])
        col = max(22, max(len(a[0]) for a in actions) + 2)
        for spec, desc in actions:
            pad = " " * max(2, col - len(spec))
            lines.append(f"  {_colorize_spec(spec, s)}{pad}{desc}")
    options = [*(c.get("options") or []), ("-j, --json", "Output raw JSON"), ("-h, --help", "Print help")]
    lines.extend(["", f"{s.hdr}Options:{s.z}"])
    col = max(22, max(len(o[0]) for o in options) + 2)
    for flag, desc in options:
        pad = " " * max(2, col - len(flag))
        lines.append(f"  {_colorize_spec(flag, s)}{pad}{desc}")
    examples = c.get("examples") or []
    if examples:
        lines.extend(["", f"{s.hdr}Examples:{s.z}"])
        col = max(28, max(len(e[0]) for e in examples) + 2)
        for ex, desc in examples:
            pad = " " * max(2, col - len(ex))
            lines.append(f"  {s.lit}{ex}{s.z}{pad}{s.d}# {desc}{s.z}")
    return "\n".join(lines) + "\n"


def _render_target_help(raw: str, s: Style) -> str | None:
    target = _resolve_command(raw)
    if target in COMMAND_BY_NAME:
        return _render_cmd_help(target, s)
    if target in MODE_SHORTHANDS:
        return _render_cmd_help("mode", s)
    if target == "lock":
        return _render_cmd_help("power", s)
    if target == "help":
        return _render_main_help(s)
    return None


def _render_list(s: Style) -> str:
    lines = [f"{s.hdr}Installed Commands:{s.z}"]
    for c in COMMANDS:
        label = ", ".join([c["name"], *c["aliases"]])
        pad = " " * max(2, 22 - len(label))
        lines.append(f"  {s.lit}{label}{s.z}{pad}{c['summary']}")
    lines.append("")
    lines.append(f"{s.hdr}Mode Shorthands:{s.z} {', '.join(f'{s.lit}{m}{s.z}' for m in sorted(MODE_SHORTHANDS))}, {s.lit}lock{s.z}")
    return "\n".join(lines) + "\n"

