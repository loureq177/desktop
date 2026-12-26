"""Low-level bridges to Quickshell IPC, Hyprland, libexec helpers, and geometry checks."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path
from typing import Any

from hal import HalError


def runtime_dir() -> Path:
    return Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")


def state_dir() -> Path:
    return Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")


def _libexec_dir() -> Path:
    # Works both from a repo checkout and stowed $HOME prefix.
    sibling = Path(__file__).resolve().parents[2] / "libexec/hal"
    if sibling.is_dir():
        return sibling
    return Path.home() / ".local/libexec/hal"


def libexec(name: str) -> str:
    candidate = _libexec_dir() / name
    if candidate.is_file() and os.access(candidate, os.X_OK):
        return str(candidate)
    fallback = Path.home() / ".local/libexec/hal" / name
    if fallback.is_file() and os.access(fallback, os.X_OK):
        return str(fallback)
    found = shutil.which(name)
    if found:
        return found
    raise HalError(f"required helper not found: {name}")


def find_bin(name: str) -> str:
    found = shutil.which(name)
    if found:
        return found
    candidate = _libexec_dir() / name
    if candidate.is_file() and os.access(candidate, os.X_OK):
        return str(candidate)
    raise HalError(f"required program not found: {name}")


def run(
    argv: list[str],
    *,
    input_bytes: bytes | None = None,
    timeout: float = 10.0,
    check: bool = False,
) -> subprocess.CompletedProcess[bytes]:
    try:
        proc = subprocess.run(argv, input=input_bytes, capture_output=True, timeout=timeout)
    except FileNotFoundError as exc:
        raise HalError(f"program not found: {argv[0]}") from exc
    except subprocess.TimeoutExpired as exc:
        raise HalError(f"command timed out: {' '.join(argv)}") from exc
    if check and proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).decode(errors="replace").strip()
        raise HalError(detail or f"command failed ({proc.returncode}): {' '.join(argv)}")
    return proc


def qs_hal(fn: str, *args: str, timeout: float = 6.0) -> Any:
    proc = run([find_bin("qs"), "ipc", "call", "hal", fn, *args], timeout=timeout)
    out = proc.stdout.decode(errors="replace").strip()
    if proc.returncode != 0 or not out:
        err = proc.stderr.decode(errors="replace").strip()
        raise HalError(err or f"quickshell IPC unavailable (hal.{fn})")
    try:
        payload = json.loads(out)
    except json.JSONDecodeError as exc:
        raise HalError(f"malformed IPC response from hal.{fn}: {out[:160]}") from exc
    if not payload.get("ok"):
        raise HalError(str(payload.get("error") or f"hal.{fn} failed"))
    return payload.get("data")


def hypr_json(cmd: str, *, timeout: float = 5.0) -> Any:
    proc = run([find_bin("hyprctl"), cmd, "-j"], timeout=timeout, check=True)
    text = proc.stdout.decode(errors="replace").strip()
    return json.loads(text) if text else None


def hypr_dispatch(lua_expr: str) -> str:
    proc = run([find_bin("hyprctl"), "dispatch", lua_expr], timeout=5.0)
    out = proc.stdout.decode(errors="replace").strip()
    if proc.returncode != 0 or (out and out != "ok"):
        raise HalError(out or proc.stderr.decode(errors="replace").strip() or "hyprctl dispatch failed")
    return out or "ok"


def hypr_eval(lua_expr: str) -> str:
    proc = run([find_bin("hyprctl"), "eval", lua_expr], timeout=5.0)
    out = proc.stdout.decode(errors="replace").strip()
    if proc.returncode != 0:
        raise HalError(out or proc.stderr.decode(errors="replace").strip() or "hyprctl eval failed")
    return out


def lua_quote(text: str) -> str:
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def _active_monitor_rects(monitors: list[dict[str, Any]]) -> list[dict[str, Any]]:
    active = []
    for m in monitors:
        if m.get("name") == "FALLBACK" or m.get("disabled") or m.get("x", 0) <= -10000:
            continue
        scale = float(m.get("scale") or 1) or 1.0
        turned = int(m.get("transform") or 0) % 2 == 1
        w = round((m["height"] if turned else m["width"]) / scale)
        h = round((m["width"] if turned else m["height"]) / scale)
        active.append({"name": m["name"], "x": int(m["x"]), "y": int(m["y"]), "w": w, "h": h})
    return active


def _rects_overlap(a: dict[str, Any], b: dict[str, Any]) -> bool:
    return a["x"] < b["x"] + b["w"] and b["x"] < a["x"] + a["w"] and a["y"] < b["y"] + b["h"] and b["y"] < a["y"] + a["h"]


def _rects_touch(a: dict[str, Any], b: dict[str, Any]) -> bool:
    side = (a["x"] + a["w"] == b["x"] or b["x"] + b["w"] == a["x"]) and a["y"] < b["y"] + b["h"] and b["y"] < a["y"] + a["h"]
    stacked = (a["y"] + a["h"] == b["y"] or b["y"] + b["h"] == a["y"]) and a["x"] < b["x"] + b["w"] and b["x"] < a["x"] + a["w"]
    return side or stacked


def monitors_valid(monitors: list[dict[str, Any]]) -> dict[str, Any]:
    active = _active_monitor_rects(monitors)
    overlaps = [
        (active[i]["name"], active[j]["name"])
        for i in range(len(active))
        for j in range(i + 1, len(active))
        if _rects_overlap(active[i], active[j])
    ]
    connected = True
    if len(active) > 1:
        seen = {0}
        queue = [0]
        while queue:
            cur = queue.pop(0)
            for j in range(len(active)):
                if j not in seen and _rects_touch(active[cur], active[j]):
                    seen.add(j)
                    queue.append(j)
        connected = len(seen) == len(active)
    return {"valid": not overlaps and connected, "overlaps": overlaps, "connected": connected}
