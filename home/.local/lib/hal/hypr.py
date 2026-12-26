"""Hyprland window, workspace, and monitor operations."""

from __future__ import annotations

from typing import Any

from hal import HalError, ipc

_FLOAT_MODES = {"on": "enable", "enable": "enable", "off": "disable", "disable": "disable", "toggle": "toggle", "": "toggle"}
_SWAP_DIRS = {"left": "l", "right": "r", "up": "u", "down": "d", "l": "l", "r": "r", "u": "u", "d": "d"}


def _find_window(selector: str) -> dict[str, Any]:
    if not selector:
        active = ipc.hypr_json("activewindow") or {}
        if not active.get("address"):
            raise HalError("no active window")
        return active
    clients = ipc.hypr_json("clients") or []
    sel = selector[8:] if selector.startswith("address:") else selector
    if sel.startswith("0x"):
        for client in clients:
            if str(client.get("address") or "").lower() == sel.lower():
                return client
        raise HalError(f"window not found: {selector}")
    needle = sel.lower()
    for client in clients:
        if needle in str(client.get("class") or "").lower() or needle in str(client.get("title") or "").lower():
            return client
    raise HalError(f"window not found: {selector}")


def _resolve_window_address(selector: str) -> str:
    if selector.startswith("address:"):
        return selector
    if selector.startswith("0x"):
        return f"address:{selector}"
    return f"address:{_find_window(selector)['address']}"


def window_geometry(selector: str) -> tuple[str, dict[str, Any]]:
    win = _find_window(selector)
    at = win.get("at") or [0, 0]
    size = win.get("size") or [0, 0]
    if len(at) < 2 or len(size) < 2 or size[0] <= 0 or size[1] <= 0:
        raise HalError(f"invalid geometry for window: {win.get('class') or win.get('address')}")
    return f"{int(at[0])},{int(at[1])} {int(size[0])}x{int(size[1])}", win


def _window_list() -> list[dict[str, Any]]:
    clients = ipc.hypr_json("clients") or []
    return [
        {
            "address": client.get("address"),
            "class": client.get("class"),
            "title": client.get("title"),
            "workspace": (client.get("workspace") or {}).get("name"),
            "monitor": client.get("monitor"),
            "floating": bool(client.get("floating")),
            "pinned": bool(client.get("pinned")),
            "fullscreen": client.get("fullscreen"),
            "at": client.get("at"),
            "size": client.get("size"),
            "pid": client.get("pid"),
        }
        for client in clients
        if client.get("mapped")
    ]


def _window_float(target: str, value: str, extra: str) -> dict[str, Any]:
    t_low, v_low = target.lower(), value.lower()
    if t_low in _FLOAT_MODES and value:
        mode, sel = _FLOAT_MODES[t_low], value
    elif v_low in _FLOAT_MODES and value:
        mode, sel = _FLOAT_MODES[v_low], target
    elif t_low in _FLOAT_MODES and not value:
        mode, sel = _FLOAT_MODES[t_low], extra
    elif not value:
        mode, sel = "toggle", target
    else:
        raise HalError("float expects on|off|toggle")
    addr = _resolve_window_address(sel)
    ipc.hypr_dispatch(f"hl.dsp.window.float({{ action = {ipc.lua_quote(mode)}, window = {ipc.lua_quote(addr)} }})")
    return {"window": addr, "float": mode}


def _window_move(target: str, value: str) -> dict[str, Any]:
    if not target:
        raise HalError("target workspace id required")
    ws_arg = target if target.isdigit() else ipc.lua_quote(target)
    addr = _resolve_window_address(value)
    ipc.hypr_dispatch(f"hl.dsp.window.move({{ workspace = {ws_arg}, window = {ipc.lua_quote(addr)} }})")
    return {"window": addr, "workspace": target}


def _window_resize(target: str, value: str, extra: str) -> dict[str, Any]:
    if not target or not value:
        raise HalError("resize requires width and height")
    try:
        width, height = int(target), int(value)
    except ValueError as err:
        raise HalError("resize width and height must be integers", code=2) from err
    addr = _resolve_window_address(extra)
    ipc.hypr_dispatch(
        f"hl.dsp.window.resize({{ x = {width}, y = {height}, relative = false, window = {ipc.lua_quote(addr)} }})"
    )
    return {"window": addr, "width": width, "height": height}


def _window_focus_then(target: str, lua_cmd: str, result: dict[str, Any]) -> dict[str, Any]:
    if target:
        addr = _resolve_window_address(target)
        ipc.hypr_dispatch(f"hl.dsp.focus({{ window = {ipc.lua_quote(addr)} }})")
    ipc.hypr_dispatch(lua_cmd)
    return result


def _window_simple(act: str, target: str) -> dict[str, Any]:
    if act == "focus":
        if not target:
            raise HalError("window selector required (address, class, or title substring)")
        addr = _resolve_window_address(target)
        ipc.hypr_dispatch(f"hl.dsp.focus({{ window = {ipc.lua_quote(addr)} }})")
        return {"focused": addr}
    if act == "close":
        addr = _resolve_window_address(target)
        ipc.hypr_dispatch(f"hl.dsp.window.close({{ window = {ipc.lua_quote(addr)} }})")
        return {"closed": addr}
    if act == "pin":
        addr = _resolve_window_address(target)
        ipc.hypr_dispatch(f"hl.dsp.window.pin({{ window = {ipc.lua_quote(addr)} }})")
        return {"window": addr, "toggled": "pin"}
    direction = _SWAP_DIRS.get(target.lower())
    if not direction:
        raise HalError("swap expects left|right|up|down")
    ipc.hypr_dispatch(f"hl.dsp.window.swap({{ dir = {ipc.lua_quote(direction)} }})")
    return {"swapped": target.lower()}


def op_window(action: str = "list", target: str = "", value: str = "", extra: str = "") -> Any:
    act = action.lower()
    handlers: dict[str, Any] = {
        "list": _window_list,
        "active": lambda: ipc.hypr_json("activewindow"),
        "focus": lambda: _window_simple("focus", target),
        "close": lambda: _window_simple("close", target),
        "pin": lambda: _window_simple("pin", target),
        "swap": lambda: _window_simple("swap", target),
        "float": lambda: _window_float(target, value, extra),
        "center": lambda: _window_focus_then(target, "hl.dsp.window.center()", {"centered": True}),
        "fullscreen": lambda: _window_focus_then(target, "hl.dsp.window.fullscreen()", {"toggled": "fullscreen"}),
        "move": lambda: _window_move(target, value),
        "resize": lambda: _window_resize(target, value, extra),
    }
    handler = handlers.get(act)
    if handler is None:
        raise HalError(f"unknown window action: {action}")
    return handler()


def op_workspace(action: str = "list", target: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        return ipc.hypr_json("workspaces") or []
    if act == "focus":
        if not target:
            raise HalError("workspace id or direction required")
        if target in {"left", "right", "up", "down"}:
            ipc.hypr_dispatch(f'function() require("hyprland.workspaces").focus({ipc.lua_quote(target)}) end')
        elif target.isdigit():
            ipc.hypr_dispatch(f"hl.dsp.focus({{ workspace = {int(target)} }})")
        else:
            ipc.hypr_dispatch(f"hl.dsp.focus({{ workspace = {ipc.lua_quote(target)} }})")
        return {"focused": target}
    if act == "step":
        if target not in {"left", "right"}:
            raise HalError("step expects left or right")
        mon_arg = f", {ipc.lua_quote(extra)}" if extra else ""
        ipc.hypr_dispatch(f'function() require("hyprland.workspaces").step({ipc.lua_quote(target)}{mon_arg}) end')
        return {"stepped": target, "monitor": extra or None}
    if act == "special":
        return ipc.qs_hal("special", target or "list", extra, "")
    raise HalError(f"unknown workspace action: {action}")


def _resolve_monitor(target: str) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    if not target:
        raise HalError("monitor name required")
    mons = [m for m in (ipc.hypr_json("monitors all") or []) if m.get("name") != "FALLBACK"]
    needle = target.lower()
    for m in mons:
        name = str(m.get("name") or "")
        desc = str(m.get("description") or "")
        if needle in {name.lower(), desc.lower(), f"desc:{desc}".lower()}:
            return m, mons
    raise HalError(f"monitor not found: {target}")


def _monitor_output(mon: dict[str, Any]) -> str:
    desc = str(mon.get("description") or "")
    return f"desc:{desc}" if desc else str(mon.get("name") or "")


def op_monitor(action: str = "list", target: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act in {"list", "layout"}:
        mons = ipc.hypr_json("monitors") or []
        return {"monitors": mons, "layout": ipc.monitors_valid(mons)}
    if act == "dpms":
        if target not in {"on", "off"}:
            raise HalError("dpms expects on or off")
        mon_part = f", monitor = {ipc.lua_quote(extra)}" if extra else ""
        ipc.hypr_dispatch(f"hl.dsp.dpms({{ action = {ipc.lua_quote(target)}{mon_part} }})")
        return {"dpms": target, "monitor": extra or "all"}
    if act == "disable":
        mon, mons = _resolve_monitor(target)
        active = [m for m in mons if not m.get("disabled") and m.get("x", 0) > -10000]
        if not mon.get("disabled") and len(active) <= 1:
            raise HalError("cannot disable the only active display")
        out = _monitor_output(mon)
        ipc.hypr_dispatch(f"function() hl.monitor({{ output = {ipc.lua_quote(out)}, disabled = true }}) end")
        return {"monitor": mon.get("name"), "disabled": True}
    if act == "enable":
        mon, _ = _resolve_monitor(target)
        out = _monitor_output(mon)
        w, h, hz = mon.get("width") or 0, mon.get("height") or 0, mon.get("refreshRate") or 0
        mode = f"{w}x{h}@{hz:.2f}" if w > 0 and h > 0 and hz > 0 else "preferred"
        scale = mon.get("scale") or 1
        ipc.hypr_dispatch(
            f"function() hl.monitor({{ output = {ipc.lua_quote(out)}, mode = {ipc.lua_quote(mode)}, "
            f'position = "auto", scale = {scale}, disabled = false }}) end'
        )
        return {"monitor": mon.get("name"), "disabled": False}
    if act == "reload":
        ipc.run([ipc.find_bin("hyprctl"), "reload"], check=True)
        return {"reloaded": True}
    raise HalError(f"unknown monitor action: {action}")
