"""Network, screen capture/OCR, clipboard, cloud drives, system info, and power."""

from __future__ import annotations

import json
import os
import shutil
import tempfile
from datetime import datetime
from pathlib import Path
from typing import Any

from hal import DESTRUCTIVE_POWER, HalError, health, hypr, ipc


def _network_status() -> Any:
    proc = ipc.run([ipc.libexec("network"), "status"], check=True)
    return json.loads(proc.stdout.decode(errors="replace"))


def op_net(domain: str = "status", action: str = "status", target: str = "") -> Any:
    dom = domain.lower()
    if dom in {"status", "wifi", "bt", "bluetooth"}:
        return ipc.qs_hal("net", dom, action or "status", target)
    if dom in {"dns", "tailscale", "vpn"}:
        if dom in {"dns", "tailscale"} and (not action or action == "status"):
            return _network_status()
        argv = [ipc.libexec("network"), dom]
        if dom == "vpn":
            if not action:
                raise HalError("vpn id required")
            argv.extend(["toggle", action])
        else:
            argv.append(action)
        proc = ipc.run(argv, check=True)
        txt = proc.stdout.decode(errors="replace").strip()
        try:
            return json.loads(txt)
        except json.JSONDecodeError:
            return {"output": txt or "ok"}
    raise HalError(f"unknown net domain: {domain}")


def _grim_args(base: list[str], geom: str | None, monitor: str | None, dest: str) -> list[str]:
    cmd = list(base)
    if geom:
        cmd.extend(["-g", geom])
    elif monitor:
        cmd.extend(["-o", monitor])
    cmd.append(dest)
    return cmd


def _capture_ocr(
    geom: str | None,
    monitor: str | None,
    lang: str | None,
    to_clipboard: bool,
    win_meta: dict[str, Any] | None,
) -> dict[str, Any]:
    img = ipc.run(_grim_args([ipc.find_bin("grim")], geom, monitor, "-"), check=True).stdout
    ocr_lang = lang or os.environ.get("OCR_LANG") or "eng"
    tess = ipc.run(
        [ipc.find_bin("tesseract"), "stdin", "stdout", "-l", ocr_lang, "-c", "preserve_interword_spaces=1"],
        input_bytes=img,
        timeout=15.0,
        check=True,
    )
    text = tess.stdout.decode(errors="replace").strip()
    if to_clipboard and text:
        ipc.run([ipc.find_bin("wl-copy")], input_bytes=text.encode())
    res: dict[str, Any] = {"text": text, "lang": ocr_lang, "chars": len(text)}
    if win_meta:
        res["window"] = win_meta.get("class")
    return res


def _resolve_capture_path(output: str | None) -> Path:
    if output:
        out_path = Path(output).expanduser()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        return out_path
    shots = Path.home() / "Pictures/Screenshots"
    shots.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    out_path = shots / f"hal_{stamp}.png"
    if out_path.exists():
        fd, tmp = tempfile.mkstemp(prefix=f"hal_{stamp}_", suffix=".png", dir=shots)
        os.close(fd)
        return Path(tmp)
    return out_path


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
    capture_kind = kind.lower()
    if capture_kind not in {"screen", "region", "window", "ocr"}:
        raise HalError(f"unknown capture kind: {kind} (expected screen|window|region|ocr)")
    win_meta: dict[str, Any] | None = None
    if capture_kind == "window":
        geom, win_meta = hypr.window_geometry(window or "")
    elif capture_kind == "ocr" and window is not None:
        geom, win_meta = hypr.window_geometry(window)
    elif capture_kind == "region" and not geom:
        raise HalError("region capture requires --geom 'X,Y WxH'")

    if capture_kind == "ocr":
        return _capture_ocr(geom, monitor, lang, to_clipboard, win_meta)

    out_path = _resolve_capture_path(output)
    ipc.run(_grim_args([ipc.find_bin("grim"), "-l", "1"], geom, monitor, str(out_path)), check=True)
    if to_clipboard:
        ipc.run([ipc.find_bin("wl-copy"), "--type", "image/png"], input_bytes=out_path.read_bytes())
    res: dict[str, Any] = {"path": str(out_path), "bytes": out_path.stat().st_size}
    if win_meta:
        res["window"] = win_meta.get("class")
        res["geom"] = geom
    return res


def op_clipboard(action: str = "list", arg: str = "") -> Any:
    act = action.lower()
    if act == "list":
        limit = int(arg) if arg.isdigit() else 20
        proc = ipc.run([ipc.find_bin("cliphist"), "-preview-width", "500", "list"], check=True)
        items = []
        for line in proc.stdout.decode(errors="replace").splitlines()[:limit]:
            if "\t" in line:
                cid, preview = line.split("\t", 1)
                items.append({"id": cid, "preview": preview})
        return {"count": len(items), "items": items}
    if act == "get":
        if not arg:
            proc = ipc.run([ipc.find_bin("wl-paste"), "--no-newline"])
            return {"text": proc.stdout.decode(errors="replace")}
        proc = ipc.run([ipc.find_bin("cliphist"), "decode", arg], check=True)
        return {"id": arg, "text": proc.stdout.decode(errors="replace")}
    if act == "copy":
        ipc.run([ipc.find_bin("wl-copy")], input_bytes=arg.encode(), check=True)
        return {"copied": len(arg)}
    if act == "wipe":
        ipc.run([ipc.find_bin("cliphist"), "wipe"], check=True)
        return {"wiped": True}
    raise HalError(f"unknown clipboard action: {action}")


def op_cloud(action: str = "list", name: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        proc = ipc.run([ipc.libexec("cloud-drive")], check=True)
        lines = [line.strip() for line in proc.stdout.decode(errors="replace").splitlines() if line.strip()]
        return {"output": lines}
    if act == "add":
        argv = [ipc.libexec("cloud-drive"), "add"]
        if name:
            argv.append(name)
        if extra:
            argv.append(extra)
        proc = ipc.run(argv, timeout=30.0, check=True)
        return {"action": "add", "output": proc.stdout.decode(errors="replace").strip()}
    if act == "remove":
        if not name:
            raise HalError("cloud remove requires mount name")
        proc = ipc.run([ipc.libexec("cloud-drive"), "remove", name], check=True)
        return {"action": "remove", "name": name, "output": proc.stdout.decode(errors="replace").strip()}
    raise HalError(f"unknown cloud action: {action} (expected list|add|remove)")


def op_sys(action: str = "info", target: str = "") -> Any:
    act = action.lower()
    if act == "info":
        state = ipc.qs_hal("state")
        return {
            "battery": state.get("battery"),
            "system": state.get("system"),
            "brightness": state.get("brightness"),
            "look": state.get("look"),
        }
    if act == "battery":
        state = ipc.qs_hal("state")
        return state.get("battery") or {}
    if act == "updates":
        if not shutil.which("checkupdates"):
            raise HalError("checkupdates not found (install pacman-contrib)")
        proc = ipc.run(["checkupdates"], timeout=25.0)
        if proc.returncode not in (0, 2):
            raise HalError(f"checkupdates failed (exit {proc.returncode})")
        packages = [line.strip() for line in proc.stdout.decode(errors="replace").splitlines() if line.strip()]
        pacnew: list[str] = []
        if shutil.which("pacdiff"):
            pd = ipc.run(["pacdiff", "-o"], timeout=10.0)
            if pd.returncode == 0:
                pacnew = [line.strip() for line in pd.stdout.decode(errors="replace").splitlines() if line.strip()]
        return {"count": len(packages), "packages": packages, "pacnew": len(pacnew), "lines": packages}
    if act == "reload":
        return health.op_reload(target or "hyprland")
    raise HalError(f"unknown sys action: {action} (expected info|battery|updates|reload)")


def op_power(action: str, *, confirm: bool = False) -> dict[str, Any]:
    act = action.lower()
    if act == "lock":
        return ipc.qs_hal("panel", "lock", "", "")
    if act == "screensaver":
        return ipc.qs_hal("panel", "screensaver", "", "")
    if act in DESTRUCTIVE_POWER:
        if not confirm:
            raise HalError(
                "I'm sorry, I'm afraid I can't do that. Pass --confirm to proceed.",
                code=2,
                tip=f"run 'hal power {act} --confirm' if you really want to {act}",
            )
        if act == "suspend":
            ipc.run(["systemctl", "suspend"], check=True)
        elif act == "reboot":
            ipc.run(["systemctl", "reboot"], check=True)
        elif act == "poweroff":
            ipc.run(["systemctl", "poweroff"], check=True)
        elif act == "logout":
            ipc.run([ipc.find_bin("hyprctl"), "dispatch", "exit"], check=True)
        return {"power": act, "executed": True}
    raise HalError(f"unknown power action: {action} (expected lock|screensaver|suspend|logout|reboot|poweroff)")
