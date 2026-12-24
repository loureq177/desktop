"""Window, workspace, monitor, capture, clipboard, and Hyprland event stream operations."""

from __future__ import annotations

from datetime import datetime
import json
import os
from pathlib import Path
import socket
import tempfile
from typing import Any

from hal.ipc import (
    HalError,
    _bin,
    _lua_quote,
    _monitors_valid,
    _run,
    _runtime_dir,
    hypr_dispatch,
    hypr_json,
    qs_hal,
)

def _find_window(selector: str) -> dict[str, Any]:
    if not selector:
        aw = hypr_json("activewindow") or {}
        if not aw.get("address"):
            raise HalError("no active window")
        return aw
    clients = hypr_json("clients") or []
    sel = selector[8:] if selector.startswith("address:") else selector
    if sel.startswith("0x"):
        for c in clients:
            if str(c.get("address") or "").lower() == sel.lower():
                return c
        raise HalError(f"window not found: {selector}")
    needle = sel.lower()
    for c in clients:
        if needle in str(c.get("class") or "").lower() or needle in str(c.get("title") or "").lower():
            return c
    raise HalError(f"window not found: {selector}")


def _resolve_window_address(selector: str) -> str:
    if selector.startswith("address:"):
        return selector
    if selector.startswith("0x"):
        return f"address:{selector}"
    return f"address:{_find_window(selector)['address']}"


def op_window(action: str = "list", target: str = "", value: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        clients = hypr_json("clients") or []
        return [
            {
                "address": c.get("address"),
                "class": c.get("class"),
                "title": c.get("title"),
                "workspace": (c.get("workspace") or {}).get("name"),
                "monitor": c.get("monitor"),
                "floating": bool(c.get("floating")),
                "pinned": bool(c.get("pinned")),
                "fullscreen": c.get("fullscreen"),
                "at": c.get("at"),
                "size": c.get("size"),
                "pid": c.get("pid"),
            }
            for c in clients
            if c.get("mapped")
        ]
    if act == "active":
        return hypr_json("activewindow")
    if act == "focus":
        if not target:
            raise HalError("window selector required (address, class, or title substring)")
        addr = _resolve_window_address(target)
        hypr_dispatch(f"hl.dsp.focus({{ window = {_lua_quote(addr)} }})")
        return {"focused": addr}
    if act == "close":
        addr = _resolve_window_address(target)
        hypr_dispatch(f"hl.dsp.window.close({{ window = {_lua_quote(addr)} }})")
        return {"closed": addr}
    if act == "float":
        mode_map = {"on": "enable", "enable": "enable", "off": "disable", "disable": "disable", "toggle": "toggle", "": "toggle"}
        t_low = target.lower()
        v_low = value.lower()
        if t_low in mode_map and value:
            mode = mode_map[t_low]
            sel = value
        elif v_low in mode_map and value:
            mode = mode_map[v_low]
            sel = target
        elif t_low in mode_map and not value:
            mode = mode_map[t_low]
            sel = extra
        elif not value:
            mode = "toggle"
            sel = target
        else:
            raise HalError("float expects on|off|toggle")
        addr = _resolve_window_address(sel)
        hypr_dispatch(f"hl.dsp.window.float({{ action = {_lua_quote(mode)}, window = {_lua_quote(addr)} }})")
        return {"window": addr, "float": mode}
    if act == "pin":
        addr = _resolve_window_address(target)
        hypr_dispatch(f"hl.dsp.window.pin({{ window = {_lua_quote(addr)} }})")
        return {"window": addr, "toggled": "pin"}
    if act == "center":
        if target:
            addr = _resolve_window_address(target)
            hypr_dispatch(f"hl.dsp.focus({{ window = {_lua_quote(addr)} }})")
        hypr_dispatch("hl.dsp.window.center()")
        return {"centered": True}
    if act == "swap":
        dir_map = {"left": "l", "right": "r", "up": "u", "down": "d", "l": "l", "r": "r", "u": "u", "d": "d"}
        d = dir_map.get(target.lower())
        if not d:
            raise HalError("swap expects left|right|up|down")
        hypr_dispatch(f"hl.dsp.window.swap({{ dir = {_lua_quote(d)} }})")
        return {"swapped": target.lower()}
    if act == "fullscreen":
        if target:
            addr = _resolve_window_address(target)
            hypr_dispatch(f"hl.dsp.focus({{ window = {_lua_quote(addr)} }})")
        hypr_dispatch("hl.dsp.window.fullscreen()")
        return {"toggled": "fullscreen"}
    if act == "move":
        if not target:
            raise HalError("target workspace id required")
        ws_arg = target if target.isdigit() else _lua_quote(target)
        addr = _resolve_window_address(value)
        hypr_dispatch(f"hl.dsp.window.move({{ workspace = {ws_arg}, window = {_lua_quote(addr)} }})")
        return {"window": addr, "workspace": target}
    if act == "resize":
        if not target or not value:
            raise HalError("resize requires width and height")
        try:
            w_px, h_px = int(target), int(value)
        except ValueError as exc:
            raise HalError(f"resize expects integer width and height, got {target!r} {value!r}", code=2) from exc
        addr = _resolve_window_address(extra)
        hypr_dispatch(
            f"hl.dsp.window.resize({{ x = {w_px}, y = {h_px}, relative = false, window = {_lua_quote(addr)} }})"
        )
        return {"window": addr, "width": w_px, "height": h_px}
    raise HalError(f"unknown window action: {action}")


def op_workspace(action: str = "list", target: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        return hypr_json("workspaces") or []
    if act == "focus":
        if not target:
            raise HalError("workspace id or direction required")
        if target in {"left", "right", "up", "down"}:
            hypr_dispatch(f'function() require("hyprland.workspaces").focus({_lua_quote(target)}) end')
        elif target.isdigit():
            hypr_dispatch(f"hl.dsp.focus({{ workspace = {int(target)} }})")
        else:
            hypr_dispatch(f"hl.dsp.focus({{ workspace = {_lua_quote(target)} }})")
        return {"focused": target}
    if act == "step":
        if target not in {"left", "right"}:
            raise HalError("step expects left or right")
        mon_arg = f", {_lua_quote(extra)}" if extra else ""
        hypr_dispatch(f'function() require("hyprland.workspaces").step({_lua_quote(target)}{mon_arg}) end')
        return {"stepped": target, "monitor": extra or None}
    if act == "special":
        sub = target or "list"
        return qs_hal("special", sub, extra, "")
    raise HalError(f"unknown workspace action: {action}")


def op_monitor(action: str = "list", target: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act in {"list", "layout"}:
        mons = hypr_json("monitors") or []
        return {"monitors": mons, "layout": _monitors_valid(mons)}
    if act == "dpms":
        if target not in {"on", "off"}:
            raise HalError("dpms expects on or off")
        mon_part = f", monitor = {_lua_quote(extra)}" if extra else ""
        hypr_dispatch(f"hl.dsp.dpms({{ action = {_lua_quote(target)}{mon_part} }})")
        return {"dpms": target, "monitor": extra or "all"}
    if act == "reload":
        _run([_bin("hyprctl"), "reload"], check=True)
        return {"reloaded": True}
    raise HalError(f"unknown monitor action: {action}")



def _window_geometry(selector: str) -> tuple[str, dict[str, Any]]:
    win = _find_window(selector)
    at = win.get("at") or [0, 0]
    size = win.get("size") or [0, 0]
    if len(at) < 2 or len(size) < 2 or size[0] <= 0 or size[1] <= 0:
        raise HalError(f"invalid geometry for window: {win.get('class') or win.get('address')}")
    return f"{int(at[0])},{int(at[1])} {int(size[0])}x{int(size[1])}", win


def op_capture(
    kind: str = "screen",
    *,
    geom: str | None = None,
    monitor: str | None = None,
    window: str | None = None,
    output: str | None = None,
    lang: str | None = None,
    to_clipboard: bool = False,
) -> dict[str, Any]:
    k = kind.lower()
    if k not in {"screen", "region", "window", "ocr"}:
        raise HalError(f"unknown capture kind: {kind} (expected screen|window|region|ocr)")
    win_meta: dict[str, Any] | None = None
    if k == "window":
        geom, win_meta = _window_geometry(window or "")
    elif k == "ocr" and window is not None:
        geom, win_meta = _window_geometry(window)
    elif k == "region" and not geom:
        raise HalError("region capture requires --geom 'X,Y WxH'")

    if k == "ocr":
        grim_cmd = [_bin("grim")]
        if geom:
            grim_cmd.extend(["-g", geom])
        elif monitor:
            grim_cmd.extend(["-o", monitor])
        grim_cmd.append("-")
        img = _run(grim_cmd, check=True).stdout
        ocr_lang = lang or os.environ.get("OCR_LANG") or "eng"
        tess = _run(
            [_bin("tesseract"), "stdin", "stdout", "-l", ocr_lang, "-c", "preserve_interword_spaces=1"],
            input_bytes=img,
            timeout=15.0,
            check=True,
        )
        text = tess.stdout.decode(errors="replace").strip()
        if to_clipboard and text:
            _run([_bin("wl-copy")], input_bytes=text.encode())
        res: dict[str, Any] = {"text": text, "lang": ocr_lang, "chars": len(text)}
        if win_meta:
            res["window"] = win_meta.get("class")
        return res

    if output:
        out_path = Path(output).expanduser()
        out_path.parent.mkdir(parents=True, exist_ok=True)
    else:
        shots = Path.home() / "Pictures/Screenshots"
        shots.mkdir(parents=True, exist_ok=True)
        stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
        out_path = shots / f"hal_{stamp}.png"
        if out_path.exists():
            fd, tmp = tempfile.mkstemp(prefix=f"hal_{stamp}_", suffix=".png", dir=shots)
            os.close(fd)
            out_path = Path(tmp)

    grim_cmd = [_bin("grim"), "-l", "1"]
    if geom:
        grim_cmd.extend(["-g", geom])
    elif monitor:
        grim_cmd.extend(["-o", monitor])
    grim_cmd.append(str(out_path))
    _run(grim_cmd, check=True)
    if to_clipboard:
        _run([_bin("wl-copy"), "--type", "image/png"], input_bytes=out_path.read_bytes())
    res = {"path": str(out_path), "bytes": out_path.stat().st_size}
    if win_meta:
        res["window"] = win_meta.get("class")
        res["geom"] = geom
    return res


def op_clipboard(action: str = "list", arg: str = "") -> Any:
    act = action.lower()
    if act == "list":
        limit = int(arg) if arg.isdigit() else 20
        p = _run([_bin("cliphist"), "list"], check=True)
        items = []
        for ln in p.stdout.decode(errors="replace").splitlines()[:limit]:
            if "\t" in ln:
                cid, preview = ln.split("\t", 1)
                items.append({"id": cid, "preview": preview})
        return {"count": len(items), "items": items}
    if act == "get":
        if not arg:
            p = _run([_bin("wl-paste"), "--no-newline"])
            return {"text": p.stdout.decode(errors="replace")}
        p = _run([_bin("cliphist"), "decode", arg], check=True)
        return {"id": arg, "text": p.stdout.decode(errors="replace")}
    if act == "copy":
        _run([_bin("wl-copy")], input_bytes=arg.encode(), check=True)
        return {"copied": len(arg)}
    if act == "wipe":
        _run([_bin("cliphist"), "wipe"], check=True)
        return {"wiped": True}
    raise HalError(f"unknown clipboard action: {action}")



def op_events(count: int = 0) -> None:
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig:
        raise HalError("HYPRLAND_INSTANCE_SIGNATURE not set")
    sock_path = _runtime_dir() / "hypr" / sig / ".socket2.sock"
    if not sock_path.exists():
        raise HalError(f"Hyprland event socket not found: {sock_path}")
    emitted = 0
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(str(sock_path))
        f = s.makefile("r", encoding="utf-8", errors="replace")
        for line in f:
            line = line.rstrip("\n")
            ev, _, data = line.partition(">>")
            rec = {"ts": datetime.now().isoformat(timespec="milliseconds"), "event": ev, "data": data}
            print(json.dumps(rec), flush=True)
            emitted += 1
            if count > 0 and emitted >= count:
                break

