"""Shell state, health, panels, modes, audio, media, brightness, and notification operations."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import json
import subprocess
import threading
from typing import Any

from hal.ipc import (
    HalError,
    _bin,
    _monitors_valid,
    _run,
    _runtime_dir,
    _state_dir,
    hypr_json,
    qs_hal,
)
from hal.ops_sys import op_debug

def op_state() -> dict[str, Any]:
    def safe(fn: Any, *args: Any) -> Any:
        try:
            return fn(*args)
        except Exception as exc:
            return {"error": str(exc)}

    with ThreadPoolExecutor(max_workers=5) as pool:
        f_shell = pool.submit(safe, qs_hal, "state")
        f_mons = pool.submit(safe, hypr_json, "monitors")
        f_ws = pool.submit(safe, hypr_json, "workspaces")
        f_win = pool.submit(safe, hypr_json, "activewindow")
        f_clients = pool.submit(safe, hypr_json, "clients")
        shell = f_shell.result()
        mons = f_mons.result()
        wss = f_ws.result()
        awin = f_win.result()
        clients = f_clients.result()

    mon_summary = []
    layout_info = {"valid": True, "overlaps": [], "connected": True}
    if isinstance(mons, list):
        layout_info = _monitors_valid(mons)
        for m in mons:
            mon_summary.append(
                {
                    "name": m.get("name"),
                    "x": m.get("x"),
                    "y": m.get("y"),
                    "width": m.get("width"),
                    "height": m.get("height"),
                    "scale": m.get("scale"),
                    "focused": bool(m.get("focused")),
                    "dpms": bool(m.get("dpmsStatus")),
                    "workspace": (m.get("activeWorkspace") or {}).get("name"),
                }
            )
    ws_summary = []
    if isinstance(wss, list):
        for w in wss:
            ws_summary.append(
                {
                    "id": w.get("id"),
                    "name": w.get("name"),
                    "monitor": w.get("monitor"),
                    "windows": w.get("windows"),
                    "fullscreen": bool(w.get("hasfullscreen")),
                }
            )
    active_win = None
    if isinstance(awin, dict) and awin.get("address"):
        active_win = {
            "address": awin.get("address"),
            "class": awin.get("class"),
            "title": awin.get("title"),
            "workspace": (awin.get("workspace") or {}).get("name"),
            "floating": bool(awin.get("floating")),
            "fullscreen": awin.get("fullscreen"),
        }

    return {
        "shell": shell,
        "hyprland": {
            "activeWindow": active_win,
            "windowCount": len(clients) if isinstance(clients, list) else 0,
            "monitors": mon_summary,
            "monitorLayout": layout_info,
            "workspaces": ws_summary,
        },
    }


def op_health() -> dict[str, Any]:
    def check_configerrors() -> list[str]:
        p = _run([_bin("hyprctl"), "configerrors"], timeout=4.0)
        return [ln for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]

    def check_lua_errors() -> list[str]:
        code = (
            'local out = {}; local e = debug and debug.getregistry and debug.getregistry()["hl_lua_callback_errors"]; '
            'if type(e) == "table" then for _, m in pairs(e) do for msg in pairs(m) do table.insert(out, tostring(msg)) end end end; '
            'error("HAL_LUA_ERRS:" .. table.concat(out, "\\n"))'
        )
        p = _run([_bin("hyprctl"), "eval", code], timeout=4.0)
        raw = p.stdout.decode(errors="replace")
        marker = "HAL_LUA_ERRS:"
        if marker not in raw:
            return []
        body = raw.split(marker, 1)[1].strip()
        return [ln for ln in body.splitlines() if ln.strip()]

    def check_deprecated() -> list[str]:
        p = _run([_bin("hyprctl"), "deprecated-config"], timeout=4.0)
        txt = p.stdout.decode(errors="replace").strip()
        if not txt or txt == "all good!":
            return []
        return [ln for ln in txt.splitlines() if ln.strip()]

    def check_systemd_failed() -> list[str]:
        p = _run(["systemctl", "--user", "--failed", "--no-legend", "--plain"], timeout=4.0)
        return [ln.split()[0] for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]

    def check_qs() -> bool:
        try:
            qs_hal("panel", "status", "", "")
            return True
        except HalError:
            return False

    def check_monitors() -> dict[str, Any]:
        try:
            return _monitors_valid(hypr_json("monitors") or [])
        except HalError:
            return {"valid": False, "overlaps": [], "connected": False}

    def read_shell_debug() -> dict[str, Any] | None:
        path = _state_dir() / "shell-debug/summary.json"
        if not path.is_file():
            return None
        try:
            return json.loads(path.read_text())
        except Exception:
            return None

    with ThreadPoolExecutor(max_workers=6) as pool:
        f_cfg = pool.submit(check_configerrors)
        f_lua = pool.submit(check_lua_errors)
        f_dep = pool.submit(check_deprecated)
        f_sys = pool.submit(check_systemd_failed)
        f_qs = pool.submit(check_qs)
        f_mon = pool.submit(check_monitors)
        cfg_errs = f_cfg.result()
        lua_errs = f_lua.result()
        dep_warns = f_dep.result()
        failed_units = f_sys.result()
        qs_alive = f_qs.result()
        mon_layout = f_mon.result()

    shell_dbg = read_shell_debug()
    issues: list[str] = []
    if not qs_alive:
        issues.append("quickshell hal IPC unavailable")
    issues.extend(f"configerror: {e}" for e in cfg_errs)
    issues.extend(f"lua: {e}" for e in lua_errs)
    issues.extend(f"deprecated: {e}" for e in dep_warns)
    issues.extend(f"systemd failed: {u}" for u in failed_units)
    if not mon_layout.get("valid", True):
        issues.append(f"monitor layout invalid: {mon_layout}")
    return {
        "healthy": len(issues) == 0,
        "issues": issues,
        "quickshellIpc": qs_alive,
        "configErrors": cfg_errs,
        "luaCallbackErrors": lua_errs,
        "deprecatedConfig": dep_warns,
        "failedUserUnits": failed_units,
        "monitorLayout": mon_layout,
        "shellDebug": shell_dbg,
    }


def op_panel(action: str = "status", name: str = "", mode: str = "") -> Any:
    return qs_hal("panel", action, name, mode)


def op_mode(domain: str = "status", action: str = "status", value: str = "") -> Any:
    dom = domain.lower()
    act = action.lower()
    if dom in {"status", "focus", "dnd", "nightlight", "record", "recording"}:
        return qs_hal("mode", dom, act, value)
    if dom == "debug":
        return op_debug(act)
    if dom == "awake":
        is_on = _run(["systemctl", "--user", "is-active", "--quiet", "awake-inhibit.service"]).returncode == 0
        if act == "status":
            return {"awake": is_on}
        want = True if act == "on" else False if act == "off" else (not is_on if act == "toggle" else None)
        if want is None:
            raise HalError(f"unknown awake action: {act}")
        if want != is_on:
            _run([_bin("awake-toggle")], check=True)
        now_on = _run(["systemctl", "--user", "is-active", "--quiet", "awake-inhibit.service"]).returncode == 0
        return {"awake": now_on}
    if dom == "battery-care":
        cur = qs_hal("mode", "status", "", "")
        is_on = bool(cur.get("batteryCare"))
        if act == "status":
            return {"batteryCare": is_on, "supported": bool(cur.get("batteryCareSupported"))}
        want = True if act == "on" else False if act == "off" else (not is_on if act == "toggle" else None)
        if want is None:
            raise HalError(f"unknown battery-care action: {act}")
        if want != is_on:
            _run([_bin("battery-care"), "on" if want else "off"], check=True)
        return {"batteryCare": want}
    if dom == "timer":
        state_file = _runtime_dir() / "timer"
        if act == "status":
            cur = qs_hal("mode", "status", "", "")
            return {
                "active": bool(cur.get("timerActive")),
                "secondsLeft": int(cur.get("timerLeft") or 0),
                "raw": state_file.read_text().strip() if state_file.is_file() else "",
            }
        if act == "stop":
            _run([_bin("timer"), "stop"], check=True)
            return {"active": False}
        spec = value if act == "set" else action
        if not spec:
            raise HalError("timer duration required (e.g. 25m, 90s, 1h30m)")
        _run([_bin("timer"), spec], check=True)
        return {"active": True, "spec": spec}
    if dom == "dictation":
        state_file = _runtime_dir() / "dictation"
        if act == "status":
            return {"state": state_file.read_text().strip() if state_file.is_file() else "idle"}
        if act not in {"toggle", "stop", "cancel"}:
            raise HalError(f"unknown dictation action: {act}")
        args = [] if act == "toggle" else [act]
        proc = subprocess.Popen(
            [_bin("dictation"), *args],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        threading.Thread(target=proc.wait, daemon=True).start()
        return {"action": act}
    raise HalError(f"unknown mode domain: {domain}")


def op_audio(action: str = "status", target: str = "", value: str = "") -> Any:
    act = action.strip()
    if act and act.lstrip("+-").isdigit():
        return qs_hal("audio", "vol", act, "")
    return qs_hal("audio", act or "status", target, value)


def op_media(action: str = "status", value: str = "") -> Any:
    return qs_hal("audio", "media", action or "status", value)


def op_brightness(action: str = "status", value: str = "") -> Any:
    act = action.strip()
    if act and act.lstrip("+-").isdigit():
        return qs_hal("brightness", "step" if act[0] in "+-" else "set", act)
    return qs_hal("brightness", act or "status", value)


def op_notif(action: str = "list", target: str = "", arg: str = "") -> Any:
    return qs_hal("notifications", action, target, arg)

