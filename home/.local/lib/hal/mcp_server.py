"""Decoupled, self-steering FastMCP stdio server for the HAL desktop."""

from __future__ import annotations

import json
from typing import Any, Literal

from fastmcp import FastMCP
from fastmcp.exceptions import ToolError
from mcp.types import ToolAnnotations

from hal import VERSION, HalError, health, hypr, shell, system

MCP_INSTRUCTIONS = """\
You are connected to HAL, a live Hyprland + Quickshell Linux desktop control and diagnostics server.

Workflow:
- Start with `hal_state` for a full live desktop snapshot, or `hal_health` for one-shot diagnostics
  (Hyprland config errors, Lua callback errors, Quickshell IPC, live QML/JS runtime errors folded
  from shell-debug, monitor overlap/gap validity, and failed user systemd units).
- Prefer these structured `hal_*` tools over shelling out to `hyprctl`, `qs`, `pactl`, `playerctl`,
  `grim`, or `cliphist`.
- Read-only live snapshots are also exposed as resources: `hal://state` and `hal://health`.

Rules & Conventions:
- Window selectors accept a `0x...` hex address, a window class substring, or a title substring;
  pass an empty string to target the currently focused window.
- Never pass `confirm=true` on destructive `hal_power` actions (`suspend`, `logout`, `reboot`,
  `poweroff`) unless the user explicitly asked for that action.
- For visual or UI verification: open/toggle panels with `hal_panel`, capture PNGs or OCR text
  with `hal_capture`, and confirm zero runtime/Lua/QML regressions with `hal_health`.
- Privacy: `hal_capture` captures the live desktop (clipboard, Wi-Fi SSID, notifications, background
  windows, hardware serials, running processes). Keep `hal_capture` outputs strictly local — never
  upload them to public PRs, issues, or gists. Use `tests/sandbox` for public PR visual proofs.
"""

_READ_ONLY = ToolAnnotations(readOnlyHint=True, destructiveHint=False, idempotentHint=True, openWorldHint=False)
_MUTATING = ToolAnnotations(readOnlyHint=False, destructiveHint=False, openWorldHint=False)
_DESTRUCTIVE = ToolAnnotations(readOnlyHint=False, destructiveHint=True, openWorldHint=False)

mcp = FastMCP(name="hal", instructions=MCP_INSTRUCTIONS, version=VERSION)


def _call(fn: Any, *args: Any, **kwargs: Any) -> Any:
    try:
        return fn(*args, **kwargs)
    except (HalError, ValueError, OSError, KeyError, TypeError, json.JSONDecodeError) as exc:
        raise ToolError(str(exc)) from exc


@mcp.resource("hal://state", name="Desktop State", mime_type="application/json")
def resource_state() -> str:
    """Live JSON snapshot of Quickshell and Hyprland desktop state."""
    return json.dumps(_call(health.op_state), indent=2)


@mcp.resource("hal://health", name="Desktop Health", mime_type="application/json")
def resource_health() -> str:
    """Live health diagnostic across Hyprland, Lua, Quickshell IPC, live runtime errors, monitors, and systemd."""
    return json.dumps(_call(health.op_health), indent=2)


@mcp.tool(annotations=_READ_ONLY)
def hal_state() -> dict[str, Any]:
    """Return a unified live JSON snapshot of Quickshell (panel, modes, audio, media, brightness, battery, net, notifs, theme, weather) and Hyprland (monitors, workspaces, active window)."""
    return _call(health.op_state)


@mcp.tool(annotations=_READ_ONLY)
def hal_health() -> dict[str, Any]:
    """Run a one-shot health diagnostic across Hyprland config/Lua errors, monitor layout validity, Quickshell IPC, failed user systemd units, and live shell-debug QML/JS runtime errors."""
    return _call(health.op_health)


@mcp.tool(annotations=_MUTATING)
def hal_window(
    action: Literal["list", "active", "focus", "close", "float", "pin", "center", "swap", "fullscreen", "move", "resize"] = "list",
    target: str = "",
    value: str = "",
    extra: str = "",
) -> Any:
    """Inspect and control Hyprland windows. Selectors accept 0x address, class substring, or title substring (empty string = active window)."""
    return _call(hypr.op_window, action, target, value, extra)


@mcp.tool(annotations=_MUTATING)
def hal_workspace(
    kind: Literal["workspace", "monitor"] = "workspace",
    action: str = "list",
    target: str = "",
    extra: str = "",
) -> Any:
    """Inspect and control Hyprland workspaces (list, focus, step left/right, special) and monitors (kind='monitor': list, layout, dpms on/off, reload)."""
    return _call(hypr.op_monitor if kind == "monitor" else hypr.op_workspace, action, target, extra)


@mcp.tool(annotations=_MUTATING)
def hal_panel(
    action: Literal["status", "open", "close", "toggle", "back"] = "status",
    name: str = "",
    mode: str = "",
) -> Any:
    """Inspect or control Quickshell panels: launcher, actions, notifications, weather, look, and power."""
    return _call(shell.op_panel, action, name, mode)


@mcp.tool(annotations=_MUTATING)
def hal_mode(
    domain: Literal["status", "focus", "dnd", "nightlight", "awake", "battery-care", "timer", "record", "dictation", "debug"],
    action: str = "status",
    value: str = "",
) -> Any:
    """Control desktop modes: focus/dnd, nightlight, awake, battery-care, timer, record, dictation, and debug."""
    return _call(shell.op_mode, domain, action, value)


@mcp.tool(annotations=_MUTATING)
def hal_audio(
    action: str,
    kind: Literal["audio", "brightness"] = "audio",
    target: str = "",
    value: str = "",
) -> Any:
    """Control audio (vol/mute/mic/mic-mute/call-mute/stream-*/sink/source/media) and display brightness (kind='brightness': status|set|step)."""
    if kind == "brightness":
        return _call(shell.op_brightness, action, value or target)
    return _call(shell.op_audio, action, target, value)


@mcp.tool(annotations=_MUTATING)
def hal_notifications(
    action: Literal["list", "dismiss", "dismiss-app", "activate", "invoke", "clear"],
    target: str = "",
    arg: str = "",
) -> Any:
    """Read and act on desktop notifications (list, dismiss, dismiss-app, activate, invoke, clear)."""
    return _call(shell.op_notif, action, target, arg)


@mcp.tool(annotations=_MUTATING)
def hal_system(
    subsystem: Literal["look", "net", "prefs", "clipboard", "weather", "debug", "keys", "cmd", "app", "cloud", "sys"],
    action: str = "status",
    target: str = "",
    value: str = "",
) -> Any:
    """Control look, net, prefs, clipboard, weather, debug, keys, cmd, app, cloud, and sys."""
    routes: dict[str, Any] = {
        "look": lambda: shell.op_look(action, value or target),
        "net": lambda: system.op_net(action, target, value),
        "prefs": lambda: shell.op_prefs(action, target, value),
        "clipboard": lambda: system.op_clipboard(action, target or value),
        "weather": lambda: shell.op_weather(action),
        "debug": lambda: health.op_debug(action),
        "keys": lambda: shell.op_keys(target or ("" if action == "status" else action)),
        "cmd": lambda: shell.op_cmd("list" if action == "status" else action, target or value),
        "app": lambda: shell.op_app("list" if action == "status" else action, target, value),
        "cloud": lambda: system.op_cloud("list" if action == "status" else action, target, value),
        "sys": lambda: system.op_sys("info" if action == "status" else action, target),
    }
    handler = routes.get(subsystem)
    if handler is None:
        raise ToolError(f"unknown subsystem: {subsystem}")
    return _call(handler)


@mcp.tool(annotations=_DESTRUCTIVE)
def hal_power(
    action: Literal["lock", "screensaver", "suspend", "logout", "reboot", "poweroff"],
    confirm: bool = False,
) -> dict[str, Any]:
    """Session and power actions. Destructive actions (suspend, logout, reboot, poweroff) require confirm=true."""
    return _call(system.op_power, action, confirm=confirm)


@mcp.tool(annotations=_MUTATING)
def hal_capture(
    kind: Literal["screen", "window", "region", "ocr"] = "screen",
    geom: str | None = None,
    monitor: str | None = None,
    window: str | None = None,
    output: str | None = None,
    lang: str | None = None,
    clipboard: bool = False,
) -> dict[str, Any]:
    """Local-only non-blocking screenshot (screen, window, region) or OCR via grim + tesseract. Contains live private desktop state; never upload outputs publicly (use tests/sandbox for PR proofs)."""
    return _call(system.op_capture, kind, geom=geom, monitor=monitor, window=window, output=output, lang=lang, to_clipboard=clipboard)


def create_server() -> FastMCP:
    return mcp


def run_mcp_stdio() -> None:
    mcp.run(transport="stdio", show_banner=False, log_level="WARNING")


if __name__ == "__main__":
    run_mcp_stdio()
