"""Low-level IPC helpers for Quickshell (`qs ipc`) and Hyprland (`hyprctl`)."""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
from typing import Any

VERSION = "0.2.0"
DESTRUCTIVE_POWER = {"suspend", "logout", "reboot", "poweroff"}


class HalError(Exception):
    def __init__(self, message: str, code: int = 1, tip: str = "") -> None:
        super().__init__(message)
        self.code = code
        self.tip = tip


# --- Low-level bridges -------------------------------------------------------


def _runtime_dir() -> Path:
    return Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")


def _state_dir() -> Path:
    return Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")


def _bin(name: str) -> str:
    sibling = Path(__file__).resolve().parent.parent.parent / "bin" / name
    if sibling.is_file() and os.access(sibling, os.X_OK):
        return str(sibling)
    found = shutil.which(name)
    if found:
        return found
    raise HalError(f"required program not found: {name}")


def _run(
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
    proc = _run([_bin("qs"), "ipc", "call", "hal", fn, *args], timeout=timeout)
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
    proc = _run([_bin("hyprctl"), cmd, "-j"], timeout=timeout, check=True)
    text = proc.stdout.decode(errors="replace").strip()
    return json.loads(text) if text else None


def hypr_dispatch(lua_expr: str) -> str:
    proc = _run([_bin("hyprctl"), "dispatch", lua_expr], timeout=5.0)
    out = proc.stdout.decode(errors="replace").strip()
    if proc.returncode != 0 or (out and out != "ok"):
        raise HalError(out or proc.stderr.decode(errors="replace").strip() or "hyprctl dispatch failed")
    return out or "ok"


def hypr_eval(lua_expr: str) -> str:
    proc = _run([_bin("hyprctl"), "eval", lua_expr], timeout=5.0)
    out = proc.stdout.decode(errors="replace").strip()
    if proc.returncode != 0:
        raise HalError(out or proc.stderr.decode(errors="replace").strip() or "hyprctl eval failed")
    return out


def _lua_quote(text: str) -> str:
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


# --- Geometry helpers --------------------------------------------------------


def _monitors_valid(monitors: list[dict[str, Any]]) -> dict[str, Any]:
    active = []
    for m in monitors:
        if m.get("name") == "FALLBACK" or m.get("disabled") or m.get("x", 0) <= -10000:
            continue
        scale = float(m.get("scale") or 1) or 1.0
        turned = int(m.get("transform") or 0) % 2 == 1
        w = round((m["height"] if turned else m["width"]) / scale)
        h = round((m["width"] if turned else m["height"]) / scale)
        active.append({"name": m["name"], "x": int(m["x"]), "y": int(m["y"]), "w": w, "h": h})

    overlaps: list[tuple[str, str]] = []
    for i in range(len(active)):
        a = active[i]
        for j in range(i + 1, len(active)):
            b = active[j]
            if a["x"] < b["x"] + b["w"] and b["x"] < a["x"] + a["w"] and a["y"] < b["y"] + b["h"] and b["y"] < a["y"] + a["h"]:
                overlaps.append((a["name"], b["name"]))

    def touches(a: dict[str, Any], b: dict[str, Any]) -> bool:
        side = (a["x"] + a["w"] == b["x"] or b["x"] + b["w"] == a["x"]) and a["y"] < b["y"] + b["h"] and b["y"] < a["y"] + a["h"]
        stacked = (a["y"] + a["h"] == b["y"] or b["y"] + b["h"] == a["y"]) and a["x"] < b["x"] + b["w"] and b["x"] < a["x"] + a["w"]
        return side or stacked

    connected = True
    if len(active) > 1:
        seen = {0}
        queue = [0]
        while queue:
            cur = queue.pop(0)
            for j in range(len(active)):
                if j not in seen and touches(active[cur], active[j]):
                    seen.add(j)
                    queue.append(j)
        connected = len(seen) == len(active)
    return {"valid": not overlaps and connected, "overlaps": overlaps, "connected": connected}

