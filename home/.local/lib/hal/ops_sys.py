"""Look, network, prefs, weather, keys, commands, apps, debug, cloud, reload, sys, and power ops."""

from __future__ import annotations

import json
import shutil
import time
from typing import Any

from hal.ipc import (
    DESTRUCTIVE_POWER,
    HalError,
    _bin,
    _run,
    _state_dir,
    qs_hal,
)

def op_look(action: str = "status", value: str = "") -> Any:
    act = action.lower()
    if act == "status":
        return qs_hal("look", "status", "")
    if act == "dump":
        p = _run([_bin("apply-ui"), "--dump"], check=True)
        return json.loads(p.stdout.decode(errors="replace"))
    if act == "themes":
        p = _run([_bin("apply-ui"), "--dump"], check=True)
        data = json.loads(p.stdout.decode(errors="replace"))
        raw = (data.get("choices") or {}).get("theme.name", [])
        themes = [
            {"value": t["value"], "label": t.get("label", t["value"]), "swatch": t.get("swatch", ""), "wallpaper": t.get("wallpaper", "")}
            if isinstance(t, dict)
            else {"value": str(t), "label": str(t), "swatch": "", "wallpaper": ""}
            for t in raw
        ]
        return {"themes": themes, "current": qs_hal("look", "status", "").get("theme")}
    if act == "theme":
        if not value:
            raise HalError("theme name required")
        _run([_bin("apply-ui"), f"--set=theme.name={value}"], check=True)
        return {"theme": value}
    if act == "accent":
        if not value:
            p = _run([_bin("apply-ui"), "--dump"], check=True)
            data = json.loads(p.stdout.decode(errors="replace"))
            cur = next(
                (v.get("value", "") for v in (data.get("values") or []) if v.get("section") == "colors" and v.get("key") == "accent_blue"),
                "",
            )
            choices = [
                {"hex": c[0], "label": c[1]} if isinstance(c, list) and len(c) >= 2 else {"hex": str(c), "label": str(c)}
                for c in (data.get("choices") or {}).get("accents", [])
            ]
            return {"current": cur, "choices": choices}
        if value == "reset":
            _run([_bin("apply-ui"), "--reset=colors.accent_blue"], check=True)
            return {"accent": "default"}
        _run([_bin("apply-ui"), f"--set=colors.accent_blue={value}"], check=True)
        return {"accent": value}
    if act == "wallpapers":
        p = _run([_bin("wallpaper"), "list"], check=True)
        items = [ln.strip() for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        return {"wallpapers": items, "current": qs_hal("look", "status", "").get("wallpaper")}
    if act == "wallpaper":
        if not value:
            raise HalError("wallpaper path or name required")
        _run([_bin("wallpaper"), "set", value], check=True)
        return {"wallpaper": value}
    if act == "set":
        if "=" not in value:
            raise HalError("set expects section.key=value")
        _run([_bin("apply-ui"), f"--set={value}"], check=True)
        return {"set": value}
    if act == "reset":
        if not value:
            raise HalError("reset expects section.key")
        _run([_bin("apply-ui"), f"--reset={value}"], check=True)
        return {"reset": value}
    raise HalError(f"unknown look action: {action}")


def op_net(domain: str = "status", action: str = "status", target: str = "") -> Any:
    dom = domain.lower()
    if dom in {"status", "wifi", "bt", "bluetooth"}:
        return qs_hal("net", dom, action, target)
    if dom in {"dns", "tailscale", "vpn"}:
        argv = [_bin("network"), dom]
        if dom == "dns":
            if not action or action == "status":
                p = _run([_bin("network"), "status"], check=True)
                return json.loads(p.stdout.decode(errors="replace"))
            argv.append(action)
        elif dom == "tailscale":
            argv.append("toggle" if action in {"", "status", "toggle"} else action)
        elif dom == "vpn":
            if not action:
                raise HalError("vpn id required")
            argv.extend(["toggle", action])
        p = _run(argv, check=True)
        txt = p.stdout.decode(errors="replace").strip()
        try:
            return json.loads(txt)
        except json.JSONDecodeError:
            return {"output": txt or "ok"}
    raise HalError(f"unknown net domain: {domain}")



def op_prefs(action: str = "list", key: str = "", value: str = "") -> Any:
    return qs_hal("prefs", action, key, value)


def op_weather(action: str = "status") -> Any:
    return qs_hal("weather", action)


def op_keys(filter_text: str = "") -> Any:
    return qs_hal("keybinds", filter_text)


def op_cmd(action: str = "list", target: str = "") -> Any:
    return qs_hal("commands", action, target)


def op_app(action: str = "list", target: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act in {"list", "launch"}:
        return qs_hal("apps", act, target)
    if act == "defaults":
        p = _run([_bin("default-apps"), "dump"], check=True)
        return json.loads(p.stdout.decode(errors="replace"))
    if act == "default":
        if not target or not extra:
            raise HalError("default expects <role> <app.desktop>")
        _run([_bin("default-apps"), "set", target, extra], check=True)
        return {"role": target, "desktop": extra}
    raise HalError(f"unknown app action: {action} (expected list|launch|defaults|default)")


def op_debug(action: str = "status") -> Any:
    act = action.lower()
    if act == "status":
        summary_path = _state_dir() / "shell-debug/summary.json"
        summary = json.loads(summary_path.read_text()) if summary_path.is_file() else {}
        is_on = _run(["systemctl", "--user", "is-active", "--quiet", "shell-debug.service"]).returncode == 0
        return {"active": is_on, "summary": summary}
    if act in {"on", "off", "toggle", "clear"}:
        p = _run([_bin("shell-debug"), act], check=True)
        return {"action": act, "output": p.stdout.decode(errors="replace").strip() or "ok"}
    if act in {"log", "scan"}:
        p = _run([_bin("shell-debug"), act], timeout=15.0)
        return {"action": act, "output": p.stdout.decode(errors="replace").strip(), "exitCode": p.returncode}
    raise HalError(f"unknown debug action: {action} (expected status|on|off|toggle|log|scan|clear)")


def op_cloud(action: str = "list", name: str = "", extra: str = "") -> Any:
    act = action.lower()
    if act == "list":
        p = _run([_bin("cloud-drive")], check=True)
        lines = [ln.strip() for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        return {"output": lines}
    if act == "add":
        argv = [_bin("cloud-drive"), "add"]
        if name:
            argv.append(name)
        if extra:
            argv.append(extra)
        p = _run(argv, timeout=30.0, check=True)
        return {"action": "add", "output": p.stdout.decode(errors="replace").strip()}
    if act == "remove":
        if not name:
            raise HalError("cloud remove requires mount name")
        p = _run([_bin("cloud-drive"), "remove", name], check=True)
        return {"action": "remove", "name": name, "output": p.stdout.decode(errors="replace").strip()}
    raise HalError(f"unknown cloud action: {action} (expected list|add|remove)")


def _wait_hal_ipc(timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            qs_hal("panel", "status", "", "", timeout=1.0)
            return True
        except HalError:
            time.sleep(0.15)
    return False


def op_reload(target: str = "quickshell") -> dict[str, Any]:
    what = (target or "quickshell").lower()
    if what in {"hypr", "hyprland"}:
        _run([_bin("hyprctl"), "reload"], check=True)
        return {"reloaded": ["hyprland"]}
    if what in {"qs", "quickshell", "shell", "hal"}:
        _run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        _run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["quickshell"], "ipcReady": _wait_hal_ipc()}
    if what == "all":
        _run([_bin("hyprctl"), "reload"], check=True)
        _run(["systemctl", "--user", "reset-failed", "quickshell.service"], check=False)
        _run(["systemctl", "--user", "restart", "quickshell.service"], check=True)
        return {"reloaded": ["hyprland", "quickshell"], "ipcReady": _wait_hal_ipc()}
    raise HalError(f"unknown reload target: {what} (expected quickshell|hyprland|all)")


def op_sys(action: str = "info", target: str = "") -> Any:
    act = action.lower()
    if act == "info":
        st = qs_hal("state")
        return {
            "battery": st.get("battery"),
            "system": st.get("system"),
            "brightness": st.get("brightness"),
            "look": st.get("look"),
        }
    if act == "battery":
        st = qs_hal("state")
        return st.get("battery") or {}
    if act == "updates":
        if not shutil.which("checkupdates"):
            raise HalError("checkupdates not found (install pacman-contrib)")
        p = _run(["checkupdates"], timeout=25.0)
        if p.returncode not in (0, 2):
            raise HalError(f"checkupdates failed (exit {p.returncode})")
        packages = [ln.strip() for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        pacnew: list[str] = []
        if shutil.which("pacdiff"):
            pd = _run(["pacdiff", "-o"], timeout=10.0)
            if pd.returncode == 0:
                pacnew = [ln.strip() for ln in pd.stdout.decode(errors="replace").splitlines() if ln.strip()]
        return {"count": len(packages), "packages": packages, "pacnew": len(pacnew), "lines": packages}
    if act == "reload":
        return op_reload(target or "hyprland")
    raise HalError(f"unknown sys action: {action} (expected info|battery|updates|reload)")


def op_power(action: str, *, confirm: bool = False) -> dict[str, Any]:
    act = action.lower()
    if act == "lock":
        return qs_hal("panel", "lock", "", "")
    if act == "screensaver":
        return qs_hal("panel", "screensaver", "", "")
    if act in DESTRUCTIVE_POWER:
        if not confirm:
            raise HalError(
                "I'm sorry, I'm afraid I can't do that. Pass --confirm to proceed.",
                code=2,
                tip=f"run 'hal power {act} --confirm' if you really want to {act}",
            )
        if act == "suspend":
            _run(["systemctl", "suspend"], check=True)
        elif act == "reboot":
            _run(["systemctl", "reboot"], check=True)
        elif act == "poweroff":
            _run(["systemctl", "poweroff"], check=True)
        elif act == "logout":
            _run([_bin("hyprctl"), "dispatch", "exit"], check=True)
        return {"power": act, "executed": True}
    raise HalError(f"unknown power action: {action} (expected lock|screensaver|suspend|logout|reboot|poweroff)")

