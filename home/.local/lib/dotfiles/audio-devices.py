#!/usr/bin/env python3
"""Inspect PipeWire audio sinks/sources for port availability and device icons."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
from typing import Any

sys.dont_write_bytecode = True


def active_port(node: dict[str, Any]) -> dict[str, Any] | None:
    ports = node.get("ports") or []
    active_name = node.get("active_port")
    if active_name:
        for p in ports:
            if p.get("name") == active_name:
                return p
    return ports[0] if ports else None


def is_port_available(node: dict[str, Any]) -> bool:
    """Return False when PipeWire/ALSA explicitly reports the active port (or all ports) unplugged."""
    ports = node.get("ports") or []
    if not ports:
        return True
    port = active_port(node)
    if port is not None:
        return str(port.get("availability", "")).lower() != "not available"
    return any(str(p.get("availability", "")).lower() != "not available" for p in ports)


def classify_icon(node: dict[str, Any], is_sink: bool) -> str:
    """Choose a LineIcons.js icon name from PipeWire port/form-factor/icon metadata."""
    props = node.get("properties") or {}
    port = active_port(node) or {}
    port_type = str(port.get("type") or "").lower()
    port_name = str(port.get("name") or "").lower()
    form_factor = str(props.get("device.form_factor") or props.get("device.form-factor") or "").lower()
    icon_name = str(props.get("device.icon_name") or props.get("device.icon-name") or "").lower()
    desc = str(node.get("description") or "").lower()

    if is_sink:
        if (
            port_type in ("headphones", "headset", "handsfree")
            or "headphone" in port_name
            or "headset" in port_name
            or form_factor in ("headphone", "headset", "hands-free")
            or "headphone" in icon_name
            or "headset" in icon_name
            or re.search(r"headphone|headset|earbud|airpod", desc)
        ):
            return "headphones"
        if (
            port_type in ("hdmi", "tv", "displayport")
            or "hdmi" in port_name
            or form_factor == "tv"
            or "display" in icon_name
        ):
            return "monitor"
        return "speaker"

    if (
        form_factor == "webcam"
        or "camera" in icon_name
        or "webcam" in icon_name
        or re.search(r"\b(webcam|camera)\b", desc)
    ):
        return "webcam"
    if port_type in ("headset", "handsfree") or form_factor in ("headset", "hands-free") or "headset" in icon_name:
        return "headphones"
    return "mic"


def pactl_json(kind: str) -> list[dict[str, Any]]:
    if not shutil.which("pactl"):
        return []
    try:
        res = subprocess.run(["pactl", "-f", "json", "list", kind], capture_output=True, text=True, timeout=3)
    except (OSError, subprocess.SubprocessError):
        return []
    if res.returncode != 0 or not res.stdout.strip():
        return []
    try:
        data = json.loads(res.stdout)
    except json.JSONDecodeError:
        return []
    return data if isinstance(data, list) else []


def inspect_devices() -> dict[str, dict[str, Any]]:
    result: dict[str, dict[str, Any]] = {}
    for is_sink, kind in ((True, "sinks"), (False, "sources")):
        for node in pactl_json(kind):
            name = str(node.get("name") or "")
            if not name or (not is_sink and name.endswith(".monitor")):
                continue
            result[name] = {"icon": classify_icon(node, is_sink=is_sink), "available": is_port_available(node)}
    return result


def main() -> int:
    print(json.dumps(inspect_devices()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
