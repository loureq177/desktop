"""Model Context Protocol (MCP) JSON-RPC 2.0 stdio server for hal."""

from __future__ import annotations

import json
import sys
from typing import Any

from hal.ipc import VERSION, HalError
from hal.ops_shell import (
    op_audio,
    op_brightness,
    op_health,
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
    op_sys,
    op_weather,
)
from hal.ops_wm import op_capture, op_clipboard, op_monitor, op_window, op_workspace

MCP_TOOLS: list[dict[str, Any]] = [
    {
        "name": "hal_state",
        "description": "Return a unified live JSON snapshot of the user's Linux desktop: active Quickshell panel, modes (focus/DND, nightlight, awake, timer, recording, dictation), audio (master, mic, per-app streams, MPRIS players, output/input devices), brightness, battery, Wi-Fi/Bluetooth, notifications count, theme/wallpaper, weather, and Hyprland monitors/workspaces/active window.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "hal_health",
        "description": "Run a one-shot health diagnostic across Hyprland (configerrors, live Lua callback errors, deprecated config, monitor overlap/gap validity), Quickshell IPC liveness, failed systemd user units, and shell-debug error counts.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "hal_window",
        "description": "Inspect and control Hyprland windows (list, active, focus, close, float, pin, center, swap, fullscreen, move to workspace, resize). Window selectors accept 0x address, class substring, or title substring.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["list", "active", "focus", "close", "float", "pin", "center", "swap", "fullscreen", "move", "resize"]},
                "target": {"type": "string", "description": "Window selector (for focus/close/pin/center/fullscreen), direction (for swap), workspace id (for move), width (for resize), or on|off|toggle (for float)."},
                "value": {"type": "string", "description": "Optional value: window selector (for move), height (for resize), or on|off|toggle (for float)."},
                "extra": {"type": "string", "description": "Optional window selector for resize or float."},
            },
            "required": ["action"],
        },
    },
    {
        "name": "hal_workspace",
        "description": "Manage Hyprland workspaces, special workspaces, and monitors (list, focus id/direction, step left/right, special list/show/toggle/close, monitor list/dpms/reload).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["workspace", "monitor"], "default": "workspace"},
                "action": {"type": "string", "description": "workspace: list|focus|step|special; monitor: list|layout|dpms|reload"},
                "target": {"type": "string"},
                "extra": {"type": "string"},
            },
            "required": ["action"],
        },
    },
    {
        "name": "hal_panel",
        "description": "Inspect, open, close, back, or toggle Quickshell panels (launcher [apps|clipboard|emoji|keys|settings], actions [main|sound|network|bluetooth|nightlight|focus|record], notifications, weather, look [theme|wallpaper|accent], power).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "open", "close", "toggle", "back"]},
                "name": {"type": "string"},
                "mode": {"type": "string"},
            },
            "required": ["action"],
        },
    },
    {
        "name": "hal_mode",
        "description": "Control desktop modes idempotently: focus/dnd (on/off/toggle/dim/wallpaper + optional minutes), nightlight (on/off/toggle/kelvin/schedule), awake (status/on/off/toggle), battery-care (status/on/off/toggle), timer (status/set/stop + duration like 25m), record (status/start/stop/audio/mic/cam), dictation (status/toggle/stop/cancel), debug (status/on/off/toggle/clear).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "domain": {"type": "string", "enum": ["status", "focus", "dnd", "nightlight", "awake", "battery-care", "timer", "record", "dictation", "debug"]},
                "action": {"type": "string", "default": "status"},
                "value": {"type": "string", "default": ""},
            },
            "required": ["domain"],
        },
    },
    {
        "name": "hal_audio",
        "description": "Control audio (master vol/mute, mic vol/mute, call-mute, per-app stream-volume/stream-mute/stream-focus, output sink/input source switching, MPRIS media status/play-pause/play/pause/next/prev/seek) and display brightness.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["audio", "brightness"], "default": "audio"},
                "action": {"type": "string", "description": "audio: status|vol|mute|mic|mic-mute|call-mute|stream-volume|stream-mute|stream-focus|sink|source|media; brightness: status|set|step"},
                "target": {"type": "string", "default": ""},
                "value": {"type": "string", "default": ""},
            },
            "required": ["action"],
        },
    },
    {
        "name": "hal_notifications",
        "description": "Read and act on desktop notifications (list history, dismiss id, dismiss-app name, activate id, invoke id + action, clear all).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["list", "dismiss", "dismiss-app", "activate", "invoke", "clear"]},
                "target": {"type": "string", "default": ""},
                "arg": {"type": "string", "default": ""},
            },
            "required": ["action"],
        },
    },
    {
        "name": "hal_system",
        "description": "Control look (status/dump/themes/theme/accent/wallpapers/wallpaper/set/reset), network/Bluetooth (status/wifi/bt/dns/tailscale/vpn), shell prefs (list/get/set/reset/hidden-apps/hide-app/unhide-app), clipboard (list/get/copy/wipe), weather (status/refresh), debug (status/on/off/toggle/log/scan/clear), keys (filter), cmd (list/run), app (list/launch/defaults/default), cloud (list/add/remove), sys (info/battery/updates/reload), Hyprland Lua eval, and power (lock/screensaver; suspend/logout/reboot/poweroff require confirm=true).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "subsystem": {"type": "string", "enum": ["look", "net", "prefs", "clipboard", "weather", "debug", "keys", "cmd", "app", "cloud", "sys", "power"]},
                "action": {"type": "string", "default": "status"},
                "target": {"type": "string", "default": ""},
                "value": {"type": "string", "default": ""},
                "confirm": {"type": "boolean", "default": False},
            },
            "required": ["subsystem"],
        },
    },
    {
        "name": "hal_capture",
        "description": "Non-blocking screenshot (screen, window, or region) or OCR (extract text from screen/monitor/window/region via grim + tesseract). Returns file path or extracted text.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["screen", "window", "region", "ocr"], "default": "screen"},
                "geom": {"type": "string", "description": "Region geometry 'X,Y WxH'"},
                "monitor": {"type": "string", "description": "Monitor name (e.g. DP-5)"},
                "window": {"type": "string", "description": "Window selector (0x address, class, or title; empty string for active window)"},
                "output": {"type": "string", "description": "Optional output PNG path"},
                "lang": {"type": "string", "description": "Tesseract language(s), e.g. pol+eng"},
                "clipboard": {"type": "boolean", "default": False},
            },
        },
    },
]

MCP_RESOURCES: list[dict[str, Any]] = [
    {"uri": "hal://state", "name": "Desktop State", "description": "Live JSON snapshot of Quickshell and Hyprland state.", "mimeType": "application/json"},
    {"uri": "hal://health", "name": "Desktop Health", "description": "Live health check of Hyprland, Lua, Quickshell, and user systemd units.", "mimeType": "application/json"},
]


def _mcp_dispatch_tool(name: str, args: dict[str, Any]) -> Any:
    if name == "hal_state":
        return op_state()
    if name == "hal_health":
        return op_health()
    if name == "hal_window":
        return op_window(args.get("action", "list"), str(args.get("target", "")), str(args.get("value", "")), str(args.get("extra", "")))
    if name == "hal_workspace":
        if args.get("kind") == "monitor":
            return op_monitor(args.get("action", "list"), str(args.get("target", "")), str(args.get("extra", "")))
        return op_workspace(args.get("action", "list"), str(args.get("target", "")), str(args.get("extra", "")))
    if name == "hal_panel":
        return op_panel(args.get("action", "status"), str(args.get("name", "")), str(args.get("mode", "")))
    if name == "hal_mode":
        return op_mode(args.get("domain", "status"), str(args.get("action", "status")), str(args.get("value", "")))
    if name == "hal_audio":
        if args.get("kind") == "brightness":
            return op_brightness(args.get("action", "status"), str(args.get("value", "") or args.get("target", "")))
        return op_audio(args.get("action", "status"), str(args.get("target", "")), str(args.get("value", "")))
    if name == "hal_notifications":
        return op_notif(args.get("action", "list"), str(args.get("target", "")), str(args.get("arg", "")))
    if name == "hal_system":
        sub = args.get("subsystem", "")
        act = str(args.get("action", "status"))
        tgt = str(args.get("target", ""))
        val = str(args.get("value", ""))
        if sub == "look":
            return op_look(act, val or tgt)
        if sub == "net":
            return op_net(act, tgt or "status", val)
        if sub == "prefs":
            return op_prefs(act, tgt, val)
        if sub == "clipboard":
            return op_clipboard(act, tgt or val)
        if sub == "weather":
            return op_weather(act)
        if sub == "debug":
            return op_debug(act)
        if sub == "keys":
            return op_keys(tgt or ("" if act == "status" else act))
        if sub == "cmd":
            return op_cmd("list" if act == "status" else act, tgt or val)
        if sub == "app":
            return op_app("list" if act == "status" else act, tgt, val)
        if sub == "cloud":
            return op_cloud("list" if act == "status" else act, tgt, val)
        if sub == "sys":
            return op_sys("info" if act == "status" else act, tgt)
        if sub == "power":
            return op_power(act, confirm=bool(args.get("confirm", False)))
        raise HalError(f"unknown subsystem: {sub}")
    if name == "hal_capture":
        return op_capture(
            args.get("kind", "screen"),
            geom=args.get("geom"),
            monitor=args.get("monitor"),
            window=args.get("window"),
            output=args.get("output"),
            lang=args.get("lang"),
            to_clipboard=bool(args.get("clipboard", False)),
        )
    raise HalError(f"unknown MCP tool: {name}")


def _mcp_handle_message(msg: dict[str, Any]) -> dict[str, Any] | None:
    req_id = msg.get("id")
    method = msg.get("method", "")
    params = msg.get("params") or {}
    if method == "notifications/initialized" or req_id is None:
        return None
    if method == "initialize":
        proto = params.get("protocolVersion") or "2025-03-26"
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": proto,
                "capabilities": {"tools": {}, "resources": {}},
                "serverInfo": {"name": "hal", "version": VERSION},
            },
        }
    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": MCP_TOOLS}}
    if method == "resources/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"resources": MCP_RESOURCES}}
    if method == "resources/read":
        uri = params.get("uri", "")
        try:
            data = op_state() if uri == "hal://state" else op_health() if uri == "hal://health" else None
            if data is None:
                raise HalError(f"unknown resource: {uri}")
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"contents": [{"uri": uri, "mimeType": "application/json", "text": json.dumps(data, indent=2)}]},
            }
        except (HalError, ValueError, OSError, KeyError, TypeError, json.JSONDecodeError) as exc:
            return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32000, "message": str(exc)}}
    if method == "tools/call":
        tname = params.get("name", "")
        targs = params.get("arguments") or {}
        if not isinstance(targs, dict):
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": json.dumps({"error": "arguments must be an object"})}], "isError": True},
            }
        try:
            res = _mcp_dispatch_tool(tname, targs)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": json.dumps(res, indent=2)}], "isError": False},
            }
        except (HalError, ValueError, OSError, KeyError, TypeError, json.JSONDecodeError) as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": json.dumps({"error": str(exc)})}], "isError": True},
            }
    return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32601, "message": f"method not found: {method}"}}


def _read_exact(stream: Any, length: int) -> bytes:
    buf = bytearray()
    while len(buf) < length:
        chunk = stream.read(length - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return bytes(buf)


def run_mcp_stdio() -> None:
    stdin = sys.stdin.buffer
    stdout = sys.stdout.buffer
    while True:
        line = stdin.readline()
        if not line:
            break
        stripped = line.strip()
        if not stripped:
            continue
        framed = False
        low = stripped.lower()
        if low.startswith((b"content-length:", b"content-type:")):
            # LSP/MCP Content-Length header block (Content-Length may follow other headers).
            headers = [stripped]
            while True:
                hdr = stdin.readline()
                if not hdr or hdr in {b"\r\n", b"\n"}:
                    break
                headers.append(hdr.strip())
            length: int | None = None
            bad_header = False
            for h in headers:
                if h.lower().startswith(b"content-length:"):
                    try:
                        length = int(h.split(b":", 1)[1].strip())
                    except ValueError:
                        bad_header = True
                    break
            if bad_header or length is None or length < 0:
                continue
            framed = True
            body = _read_exact(stdin, length)
            if len(body) < length:
                break
        else:
            body = stripped
        try:
            msg = json.loads(body.decode("utf-8"))
        except Exception:
            continue
        if not isinstance(msg, dict):
            continue
        reply = _mcp_handle_message(msg)
        if reply is None:
            continue
        encoded = (json.dumps(reply) + "\n").encode("utf-8")
        try:
            if framed:
                stdout.write(f"Content-Length: {len(encoded) - 1}\r\n\r\n".encode("ascii") + encoded[:-1])
            else:
                stdout.write(encoded)
            stdout.flush()
        except BrokenPipeError:
            break

