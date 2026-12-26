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


def op_net(domain: str = "status", action: str = "status", target: str = "") -> Any:
    dom = domain.lower()
    if dom in {"status", "wifi", "bt", "bluetooth"}:
        return ipc.qs_hal("net", dom, action, target)
    if dom in {"dns", "tailscale", "vpn"}:
        argv = [ipc._libexec("network"), dom]
        if dom == "dns":
            if not action or action == "status":
                p = ipc._run([ipc._libexec("network"), "status"], check=True)
                return json.loads(p.stdout.decode(errors="replace"))
            argv.append(action)
        elif dom == "tailscale":
            argv.append("toggle" if action in {"", "status", "toggle"} else action)
        elif dom == "vpn":
            if not action:
                raise HalError("vpn id required")
            argv.extend(["toggle", action])
        p = ipc._run(argv, check=True)
        txt = p.stdout.decode(errors="replace").strip()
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
    img = ipc._run(_grim_args([ipc._bin("grim")], geom, monitor, "-"), check=True).stdout
    ocr_lang = lang or os.environ.get("OCR_LANG") or "eng"
    tess = ipc._run(
        [ipc._bin("tesseract"), "stdin", "stdout", "-l", ocr_lang, "-c", "preserve_interword_spaces=1"],
        input_bytes=img,
        timeout=15.0,
        check=True,
    )
    text = tess.stdout.decode(errors="replace").strip()
    if to_clipboard and text:
        ipc._run([ipc._bin("wl-copy")], input_bytes=text.encode())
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
    k = kind.lower()
    if k not in {"screen", "region", "window", "ocr"}:
        raise HalError(f"unknown capture kind: {kind} (expected screen|window|region|ocr)")
    win_meta: dict[str, Any] | None = None
    if k == "window":
        geom, win_meta = hypr._window_geometry(window or "")
    elif k == "ocr" and window is not None:
        geom, win_meta = hypr._window_geometry(window)
    elif k == "region" and not geom:
        raise HalError("region capture requires --geom 'X,Y WxH'")

    if k == "ocr":
        return _capture_ocr(geom, monitor, lang, to_clipboard, win_meta)

    out_path = _resolve_capture_path(output)
    ipc._run(_grim_args([ipc._bin("grim"), "-l", "1"], geom, monitor, str(out_path)), check=True)
    if to_clipboard:
        ipc._run([ipc._bin("wl-copy"), "--type", "image/png"], input_bytes=out_path.read_bytes())
    res: dict[str, Any] = {"path": str(out_path), "bytes": out_path.stat().st_size}
    if win_meta:
        res["window"] = win_meta.get("class")
        res["geom"] = geom
    return res


def op_clipboard(action: str = "list", arg: str = "") -> Any:
    act = action.lower()
    if act == "list":
        limit = int(arg) if arg.isdigit() else 20
        p = ipc._run([ipc._bin("cliphist"), "-preview-width", "500", "list"], check=True)
        items = []
        for ln in p.stdout.decode(errors="replace").splitlines()[:limit]:
            if "\t" in ln:
                cid, preview = ln.split("\t", 1)
                items.append({"id": cid, "preview": preview})
        return {"count": len(items), "items": items}
    if act == "get":
        if not arg:
            p = ipc._run([ipc._bin("wl-paste"), "--no-newline"])
            return {"text": p.stdout.decode(errors="replace")}
        p = ipc._run([ipc._bin("cliphist"), "decode", arg], check=True)
        return {"id": arg, "text": p.stdout.decode(errors="replace")}
    if act == "copy":
        ipc._run([ipc._bin("wl-copy")], input_bytes=arg.encode(), check=True)
        return {"copied": len(arg)}
    if act == "wipe":
        ipc._run([ipc._bin("cliphist"), "wipe"], check=True)
        return {"wiped": True}
    raise HalError(f"unknown clipboard action: {action}")


def op_cloud(action: str = "list", name: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        p = ipc._run([ipc._libexec("cloud-drive")], check=True)
        lines = [ln.strip() for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        return {"output": lines}
    if act == "add":
        argv = [ipc._libexec("cloud-drive"), "add"]
        if name:
            argv.append(name)
        if extra:
            argv.append(extra)
        p = ipc._run(argv, timeout=30.0, check=True)
        return {"action": "add", "output": p.stdout.decode(errors="replace").strip()}
    if act == "remove":
        if not name:
            raise HalError("cloud remove requires mount name")
        p = ipc._run([ipc._libexec("cloud-drive"), "remove", name], check=True)
        return {"action": "remove", "name": name, "output": p.stdout.decode(errors="replace").strip()}
    raise HalError(f"unknown cloud action: {action} (expected list|add|remove)")


def op_sys(action: str = "info", target: str = "") -> Any:
    act = action.lower()
    if act == "info":
        st = ipc.qs_hal("state")
        return {
            "battery": st.get("battery"),
            "system": st.get("system"),
            "brightness": st.get("brightness"),
            "look": st.get("look"),
        }
    if act == "battery":
        st = ipc.qs_hal("state")
        return st.get("battery") or {}
    if act == "updates":
        if not shutil.which("checkupdates"):
            raise HalError("checkupdates not found (install pacman-contrib)")
        p = ipc._run(["checkupdates"], timeout=25.0)
        if p.returncode not in (0, 2):
            raise HalError(f"checkupdates failed (exit {p.returncode})")
        packages = [ln.strip() for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        pacnew: list[str] = []
        if shutil.which("pacdiff"):
            pd = ipc._run(["pacdiff", "-o"], timeout=10.0)
            if pd.returncode == 0:
                pacnew = [ln.strip() for ln in pd.stdout.decode(errors="replace").splitlines() if ln.strip()]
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
            ipc._run(["systemctl", "suspend"], check=True)
        elif act == "reboot":
            ipc._run(["systemctl", "reboot"], check=True)
        elif act == "poweroff":
            ipc._run(["systemctl", "poweroff"], check=True)
        elif act == "logout":
            ipc._run([ipc._bin("hyprctl"), "dispatch", "exit"], check=True)
        return {"power": act, "executed": True}
    raise HalError(f"unknown power action: {action} (expected lock|screensaver|suspend|logout|reboot|poweroff)")
