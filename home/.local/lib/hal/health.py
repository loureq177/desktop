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


def _summarize_monitors(monitors: Any) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    if not isinstance(monitors, list):
        return [], {"valid": True, "overlaps": [], "connected": True}
    summary = [
        {
            "name": mon.get("name"),
            "x": mon.get("x"),
            "y": mon.get("y"),
            "width": mon.get("width"),
            "height": mon.get("height"),
            "scale": mon.get("scale"),
            "focused": bool(mon.get("focused")),
            "dpms": bool(mon.get("dpmsStatus")),
            "workspace": (mon.get("activeWorkspace") or {}).get("name"),
        }
        for mon in monitors
    ]
    return summary, ipc.monitors_valid(monitors)


def _summarize_workspaces(workspaces: Any) -> list[dict[str, Any]]:
    if not isinstance(workspaces, list):
        return []
    return [
        {
            "id": ws.get("id"),
            "name": ws.get("name"),
            "monitor": ws.get("monitor"),
            "windows": ws.get("windows"),
            "fullscreen": bool(ws.get("hasfullscreen")),
        }
        for ws in workspaces
    ]


def _summarize_active_window(active: Any) -> dict[str, Any] | None:
    if not isinstance(active, dict) or not active.get("address"):
        return None
    return {
        "address": active.get("address"),
        "class": active.get("class"),
        "title": active.get("title"),
        "workspace": (active.get("workspace") or {}).get("name"),
        "floating": bool(active.get("floating")),
        "fullscreen": active.get("fullscreen"),
    }


def op_state() -> dict[str, Any]:
    def safe(fn: Any, *args: Any) -> Any:
        try:
            return fn(*args)
        except (HalError, OSError, json.JSONDecodeError) as exc:
            return {"error": str(exc)}

    with ThreadPoolExecutor(max_workers=5) as pool:
        f_shell = pool.submit(safe, ipc.qs_hal, "state")
        f_mons = pool.submit(safe, ipc.hypr_json, "monitors")
        f_ws = pool.submit(safe, ipc.hypr_json, "workspaces")
        f_win = pool.submit(safe, ipc.hypr_json, "activewindow")
        f_clients = pool.submit(safe, ipc.hypr_json, "clients")
        shell_state = f_shell.result()
        mon_summary, layout_info = _summarize_monitors(f_mons.result())
        ws_summary = _summarize_workspaces(f_ws.result())
        active_win = _summarize_active_window(f_win.result())
        clients = f_clients.result()

    return {
        "shell": shell_state,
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
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(event, dict):
            records.append(event)
    return records


def _select_recent_runtime_items(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Keep the newest errors first so high warning volume never evicts errors from health issues."""
    errors = [item for item in items if item.get("severity") == "error"]
    warnings = [item for item in items if item.get("severity") != "error"]
    kept_errors = errors[-MAX_HEALTH_RUNTIME_ITEMS:]
    remaining = MAX_HEALTH_RUNTIME_ITEMS - len(kept_errors)
    kept_warnings = warnings[-remaining:] if remaining > 0 else []
    return kept_errors + kept_warnings


def _read_daemon_errors(state_root: Path) -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
    summary = _read_json_dict(state_root / "shell-debug/summary.json")
    grouped: OrderedDict[str, dict[str, Any]] = OrderedDict()
    for event in _read_jsonl_records(state_root / "shell-debug/errors.jsonl"):
        fp = str(event.get("fingerprint") or f"{event.get('source')}:{event.get('location')}:{event.get('message')}")
        if fp in grouped:
            grouped[fp]["count"] += 1
            grouped.move_to_end(fp)
        else:
            grouped[fp] = {
                "severity": str(event.get("severity") or "error"),
                "source": str(event.get("source") or "unknown"),
                "location": str(event.get("location") or ""),
                "message": str(event.get("message") or ""),
                "count": 1,
            }
    return summary, _select_recent_runtime_items(list(grouped.values()))


def _scan_runtime_errors(watcher_active: bool) -> dict[str, Any]:
    try:
        proc = ipc.run([ipc.libexec("shell-debug"), "scan", "--since", HEALTH_SCAN_SINCE, "--json"], timeout=4.0)
        if proc.returncode != 0 or not proc.stdout.strip():
            detail = (proc.stderr or proc.stdout).decode(errors="replace").strip() or f"exit {proc.returncode}"
            return {"watcherActive": watcher_active, "source": "error", "error": f"shell-debug scan failed: {detail}", "errors": 0, "warnings": 0, "recent": []}
        scanned = json.loads(proc.stdout.decode(errors="replace"))
    except (HalError, json.JSONDecodeError, OSError) as exc:
        return {"watcherActive": watcher_active, "source": "error", "error": f"shell-debug scan failed: {exc}", "errors": 0, "warnings": 0, "recent": []}

    raw_items = scanned.get("items") if isinstance(scanned, dict) else []
    normalized = [
        {
            "severity": str(row.get("severity") or "error"),
            "source": str(row.get("source") or "unknown"),
            "location": str(row.get("location") or ""),
            "message": str(row.get("message") or ""),
            "count": int(row.get("count") or 1),
        }
        for row in (raw_items or [])
        if isinstance(row, dict)
    ]
    return {
        "watcherActive": watcher_active,
        "source": "scan",
        "since": HEALTH_SCAN_SINCE,
        "errors": sum(row["count"] for row in normalized if row["severity"] == "error"),
        "warnings": sum(row["count"] for row in normalized if row["severity"] == "warning"),
        "recent": _select_recent_runtime_items(normalized),
    }


def _collect_runtime_errors() -> tuple[dict[str, Any] | None, dict[str, Any]]:
    """Collect live shell-debug errors from the active daemon or a bounded one-shot scan."""
    state_root = ipc.state_dir()
    try:
        watcher_active = (
            ipc.run(["systemctl", "--user", "is-active", "--quiet", "shell-debug.service"], timeout=2.0).returncode == 0
        )
    except HalError:
        watcher_active = False

    summary, daemon_recent = _read_daemon_errors(state_root)
    if watcher_active and summary is not None:
        return summary, {
            "watcherActive": True,
            "source": "daemon",
            "errors": int(summary.get("errors") or 0),
            "warnings": int(summary.get("warnings") or 0),
            "recent": daemon_recent,
        }
    return summary, _scan_runtime_errors(watcher_active)


def _check_configerrors() -> list[str]:
    try:
        proc = ipc.run([ipc.find_bin("hyprctl"), "configerrors"], timeout=4.0)
    except HalError as exc:
        return [str(exc)]
    return [line for line in proc.stdout.decode(errors="replace").splitlines() if line.strip()]


def _check_lua_errors() -> list[str]:
    code = (
        'local out = {}; local e = debug and debug.getregistry and debug.getregistry()["hl_lua_callback_errors"]; '
        'if type(e) == "table" then for _, m in pairs(e) do for msg in pairs(m) do table.insert(out, tostring(msg)) end end end; '
        'error("HAL_LUA_ERRS:" .. table.concat(out, "\\n"))'
    )
    try:
        proc = ipc.run([ipc.find_bin("hyprctl"), "eval", code], timeout=4.0)
    except HalError as exc:
        return [str(exc)]
    raw = proc.stdout.decode(errors="replace")
    marker = "HAL_LUA_ERRS:"
    if marker not in raw:
        return []
    return [line for line in raw.split(marker, 1)[1].strip().splitlines() if line.strip()]


def _check_deprecated() -> list[str]:
    try:
        proc = ipc.run([ipc.find_bin("hyprctl"), "deprecated-config"], timeout=4.0)
    except HalError:
        return []
    txt = proc.stdout.decode(errors="replace").strip()
    if not txt or txt == "all good!":
        return []
    return [line for line in txt.splitlines() if line.strip()]


def _check_systemd_failed() -> list[str]:
    try:
        proc = ipc.run(["systemctl", "--user", "--failed", "--no-legend", "--plain"], timeout=4.0)
    except HalError as exc:
        return [str(exc)]
    return [line.split()[0] for line in proc.stdout.decode(errors="replace").splitlines() if line.strip()]


def _check_qs() -> bool:
    try:
        ipc.qs_hal("panel", "status", "", "")
        return True
    except HalError:
        return False


def _check_monitors() -> dict[str, Any]:
    try:
        return ipc.monitors_valid(ipc.hypr_json("monitors") or [])
    except HalError:
        return {"valid": False, "overlaps": [], "connected": False}


def _runtime_issue_lines(runtime_errs: dict[str, Any], failed_units: list[str], cfg_errs: list[str]) -> list[str]:
    failed_set = set(failed_units)
    lines: list[str] = []
    if runtime_errs.get("error"):
        lines.append(f"runtime: {runtime_errs['error']}")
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
    issues.extend(f"configerror: {err}" for err in cfg_errs)
    issues.extend(f"lua: {err}" for err in lua_errs)
    issues.extend(f"deprecated: {warn}" for warn in dep_warns)
    issues.extend(f"systemd failed: {unit}" for unit in failed_units)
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
        summary = _read_json_dict(ipc.state_dir() / "shell-debug/summary.json") or {}
        is_on = ipc.run(["systemctl", "--user", "is-active", "--quiet", "shell-debug.service"]).returncode == 0
        return {"active": is_on, "summary": summary}
    if act in {"on", "off", "toggle", "clear"}:
        proc = ipc.run([ipc.libexec("shell-debug"), act], check=True)
        return {"action": act, "output": proc.stdout.decode(errors="replace").strip() or "ok"}
    if act in {"log", "scan"}:
        proc = ipc.run([ipc.libexec("shell-debug"), act], timeout=15.0)
        return {"action": act, "output": proc.stdout.decode(errors="replace").strip(), "exitCode": proc.returncode}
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
        ipc.run([ipc.find_bin("hyprctl"), "reload"], check=True)
        return {"reloaded": ["hyprland"]}
    if what in {"qs", "quickshell", "shell", "hal"}:
        ipc.run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        ipc.run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["quickshell"], "ipcReady": _wait_hal_ipc()}
    if what == "all":
        ipc.run([ipc.find_bin("hyprctl"), "reload"], check=True)
        ipc.run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        ipc.run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["hyprland", "quickshell"], "ipcReady": _wait_hal_ipc()}
    raise HalError(f"unknown reload target: {what} (expected quickshell|hyprland|all)")


def op_events(count: int = 0) -> None:
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig:
        raise HalError("HYPRLAND_INSTANCE_SIGNATURE not set")
    sock_path = ipc.runtime_dir() / "hypr" / sig / ".socket2.sock"
    if not sock_path.exists():
        raise HalError(f"Hyprland event socket not found: {sock_path}")
    emitted = 0
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.connect(str(sock_path))
        stream = sock.makefile("r", encoding="utf-8", errors="replace")
        for line in stream:
            line = line.rstrip("\n")
            ev, _, data = line.partition(">>")
            rec = {"ts": datetime.now().isoformat(timespec="milliseconds"), "event": ev, "data": data}
            print(json.dumps(rec), flush=True)
            emitted += 1
            if count > 0 and emitted >= count:
                break
