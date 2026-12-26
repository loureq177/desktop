"""Live state snapshot, one-shot health diagnostics, debug tracking, reload, and events."""

from __future__ import annotations

import json
import os
import socket
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path
from typing import Any

from hal import HalError, ipc

HEALTH_SCAN_SINCE = "15 minutes ago"
MAX_HEALTH_RUNTIME_ITEMS = 15


def op_state() -> dict[str, Any]:
    def safe(fn: Any, *args: Any) -> Any:
        try:
            return fn(*args)
        except Exception as exc:
            return {"error": str(exc)}

    with ThreadPoolExecutor(max_workers=5) as pool:
        f_shell = pool.submit(safe, ipc.qs_hal, "state")
        f_mons = pool.submit(safe, ipc.hypr_json, "monitors")
        f_ws = pool.submit(safe, ipc.hypr_json, "workspaces")
        f_win = pool.submit(safe, ipc.hypr_json, "activewindow")
        f_clients = pool.submit(safe, ipc.hypr_json, "clients")
        shell = f_shell.result()
        mons = f_mons.result()
        wss = f_ws.result()
        awin = f_win.result()
        clients = f_clients.result()

    mon_summary = []
    layout_info = {"valid": True, "overlaps": [], "connected": True}
    if isinstance(mons, list):
        layout_info = ipc._monitors_valid(mons)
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


def _read_json_dict(path: Path) -> dict[str, Any] | None:
    if not path.is_file():
        return None
    try:
        parsed = json.loads(path.read_text(encoding="utf-8"))
        return parsed if isinstance(parsed, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def _read_jsonl_records(path: Path) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    records: list[dict[str, Any]] = []
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return []
    for line in lines:
        if not line.strip():
            continue
        try:
            ev = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(ev, dict):
            records.append(ev)
    return records


def _read_daemon_errors(state_root: Path) -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
    summary = _read_json_dict(state_root / "shell-debug/summary.json")
    grouped: OrderedDict[str, dict[str, Any]] = OrderedDict()
    for ev in _read_jsonl_records(state_root / "shell-debug/errors.jsonl"):
        fp = str(ev.get("fingerprint") or f"{ev.get('source')}:{ev.get('location')}:{ev.get('message')}")
        if fp in grouped:
            grouped[fp]["count"] += 1
            grouped.move_to_end(fp)
        else:
            grouped[fp] = {
                "severity": str(ev.get("severity") or "error"),
                "source": str(ev.get("source") or "unknown"),
                "location": str(ev.get("location") or ""),
                "message": str(ev.get("message") or ""),
                "count": 1,
            }
    return summary, list(grouped.values())[-MAX_HEALTH_RUNTIME_ITEMS:]


def _collect_runtime_errors() -> tuple[dict[str, Any] | None, dict[str, Any]]:
    """Collect live shell-debug errors from the active daemon or a bounded one-shot scan."""
    state_root = ipc._state_dir()
    watcher_active = (
        ipc._run(["systemctl", "--user", "is-active", "--quiet", "shell-debug.service"], timeout=2.0).returncode == 0
    )
    summary, daemon_recent = _read_daemon_errors(state_root)
    if watcher_active and summary is not None:
        return summary, {
            "watcherActive": True,
            "source": "daemon",
            "errors": int(summary.get("errors") or 0),
            "warnings": int(summary.get("warnings") or 0),
            "recent": daemon_recent,
        }

    # Daemon is off (or has no summary yet): run a bounded scan so live QML/Hyprland errors still surface.
    try:
        proc = ipc._run([ipc._libexec("shell-debug"), "scan", "--since", HEALTH_SCAN_SINCE, "--json"], timeout=4.0)
        if proc.returncode == 0 and proc.stdout.strip():
            scanned = json.loads(proc.stdout.decode(errors="replace"))
            items = scanned.get("items") if isinstance(scanned, dict) else []
            recent = [
                {
                    "severity": str(r.get("severity") or "error"),
                    "source": str(r.get("source") or "unknown"),
                    "location": str(r.get("location") or ""),
                    "message": str(r.get("message") or ""),
                    "count": int(r.get("count") or 1),
                }
                for r in (items or [])
                if isinstance(r, dict)
            ]
            err_count = sum(1 for r in recent if r["severity"] == "error")
            warn_count = sum(1 for r in recent if r["severity"] == "warning")
            return summary, {
                "watcherActive": watcher_active,
                "source": "scan",
                "since": HEALTH_SCAN_SINCE,
                "errors": err_count,
                "warnings": warn_count,
                "recent": recent[:MAX_HEALTH_RUNTIME_ITEMS],
            }
    except (HalError, json.JSONDecodeError, OSError):
        pass

    return summary, {
        "watcherActive": watcher_active,
        "source": "none",
        "errors": 0,
        "warnings": 0,
        "recent": [],
    }


def _check_configerrors() -> list[str]:
    p = ipc._run([ipc._bin("hyprctl"), "configerrors"], timeout=4.0)
    return [ln for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]


def _check_lua_errors() -> list[str]:
    code = (
        'local out = {}; local e = debug and debug.getregistry and debug.getregistry()["hl_lua_callback_errors"]; '
        'if type(e) == "table" then for _, m in pairs(e) do for msg in pairs(m) do table.insert(out, tostring(msg)) end end end; '
        'error("HAL_LUA_ERRS:" .. table.concat(out, "\\n"))'
    )
    p = ipc._run([ipc._bin("hyprctl"), "eval", code], timeout=4.0)
    raw = p.stdout.decode(errors="replace")
    marker = "HAL_LUA_ERRS:"
    if marker not in raw:
        return []
    return [ln for ln in raw.split(marker, 1)[1].strip().splitlines() if ln.strip()]


def _check_deprecated() -> list[str]:
    p = ipc._run([ipc._bin("hyprctl"), "deprecated-config"], timeout=4.0)
    txt = p.stdout.decode(errors="replace").strip()
    if not txt or txt == "all good!":
        return []
    return [ln for ln in txt.splitlines() if ln.strip()]


def _check_systemd_failed() -> list[str]:
    p = ipc._run(["systemctl", "--user", "--failed", "--no-legend", "--plain"], timeout=4.0)
    return [ln.split()[0] for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]


def _check_qs() -> bool:
    try:
        ipc.qs_hal("panel", "status", "", "")
        return True
    except HalError:
        return False


def _check_monitors() -> dict[str, Any]:
    try:
        return ipc._monitors_valid(ipc.hypr_json("monitors") or [])
    except HalError:
        return {"valid": False, "overlaps": [], "connected": False}


def _runtime_issue_lines(runtime_errs: dict[str, Any], failed_units: list[str], cfg_errs: list[str]) -> list[str]:
    failed_set = set(failed_units)
    lines: list[str] = []
    for item in runtime_errs.get("recent") or []:
        if item.get("severity") != "error":
            continue
        if item.get("source") == "systemd" and item.get("location") in failed_set:
            continue
        if item.get("source") == "hyprland" and item.get("location") == "hyprland.conf" and cfg_errs:
            continue
        loc = f" @ {item['location']}" if item.get("location") else ""
        cnt = f" (×{item['count']})" if item.get("count", 1) > 1 else ""
        lines.append(f"runtime ({item.get('source', 'shell')}{loc}): {item.get('message', '')}{cnt}")
    return lines


def op_health() -> dict[str, Any]:
    with ThreadPoolExecutor(max_workers=7) as pool:
        f_cfg = pool.submit(_check_configerrors)
        f_lua = pool.submit(_check_lua_errors)
        f_dep = pool.submit(_check_deprecated)
        f_sys = pool.submit(_check_systemd_failed)
        f_qs = pool.submit(_check_qs)
        f_mon = pool.submit(_check_monitors)
        f_rt = pool.submit(_collect_runtime_errors)
        cfg_errs = f_cfg.result()
        lua_errs = f_lua.result()
        dep_warns = f_dep.result()
        failed_units = f_sys.result()
        qs_alive = f_qs.result()
        mon_layout = f_mon.result()
        shell_dbg, runtime_errs = f_rt.result()

    issues: list[str] = []
    if not qs_alive:
        issues.append("quickshell hal IPC unavailable")
    issues.extend(f"configerror: {e}" for e in cfg_errs)
    issues.extend(f"lua: {e}" for e in lua_errs)
    issues.extend(f"deprecated: {e}" for e in dep_warns)
    issues.extend(f"systemd failed: {u}" for u in failed_units)
    if not mon_layout.get("valid", True):
        issues.append(f"monitor layout invalid: {mon_layout}")
    issues.extend(_runtime_issue_lines(runtime_errs, failed_units, cfg_errs))

    return {
        "healthy": len(issues) == 0,
        "issues": issues,
        "quickshellIpc": qs_alive,
        "configErrors": cfg_errs,
        "luaCallbackErrors": lua_errs,
        "deprecatedConfig": dep_warns,
        "failedUserUnits": failed_units,
        "monitorLayout": mon_layout,
        "runtimeErrors": runtime_errs,
        "shellDebug": shell_dbg,
    }


def op_debug(action: str = "status") -> Any:
    act = action.lower()
    if act == "status":
        summary_path = ipc._state_dir() / "shell-debug/summary.json"
        summary = json.loads(summary_path.read_text()) if summary_path.is_file() else {}
        is_on = ipc._run(["systemctl", "--user", "is-active", "--quiet", "shell-debug.service"]).returncode == 0
        return {"active": is_on, "summary": summary}
    if act in {"on", "off", "toggle", "clear"}:
        p = ipc._run([ipc._libexec("shell-debug"), act], check=True)
        return {"action": act, "output": p.stdout.decode(errors="replace").strip() or "ok"}
    if act in {"log", "scan"}:
        p = ipc._run([ipc._libexec("shell-debug"), act], timeout=15.0)
        return {"action": act, "output": p.stdout.decode(errors="replace").strip(), "exitCode": p.returncode}
    raise HalError(f"unknown debug action: {action} (expected status|on|off|toggle|log|scan|clear)")


def _wait_hal_ipc(timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            ipc.qs_hal("panel", "status", "", "", timeout=1.0)
            return True
        except HalError:
            time.sleep(0.15)
    return False


def op_reload(target: str = "quickshell") -> dict[str, Any]:
    what = (target or "quickshell").lower()
    if what in {"hypr", "hyprland"}:
        ipc._run([ipc._bin("hyprctl"), "reload"], check=True)
        return {"reloaded": ["hyprland"]}
    if what in {"qs", "quickshell", "shell", "hal"}:
        ipc._run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        ipc._run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["quickshell"], "ipcReady": _wait_hal_ipc()}
    if what == "all":
        ipc._run([ipc._bin("hyprctl"), "reload"], check=True)
        ipc._run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        ipc._run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["hyprland", "quickshell"], "ipcReady": _wait_hal_ipc()}
    raise HalError(f"unknown reload target: {what} (expected quickshell|hyprland|all)")


def op_events(count: int = 0) -> None:
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig:
        raise HalError("HYPRLAND_INSTANCE_SIGNATURE not set")
    sock_path = ipc._runtime_dir() / "hypr" / sig / ".socket2.sock"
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
