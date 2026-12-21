#!/usr/bin/env python3
"""Inspect PipeWire audio sinks/sources for port availability and device icons.

Combines PulseAudio/PipeWire port metadata (via `pactl -f json`) with Linux sysfs
USB Audio Class (UAC) terminal descriptors (`wTerminalType`) so headphones,
headsets, speakers, monitors, mics, and unplugged ports are classified generically
across hardware without brand-name hardcoding.
"""

from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import Any

# USB Audio Class (UAC 1.0 / 2.0) wTerminalType constants (USB-IF Audio Terminal Types).
UAC_HEADPHONE_TYPES = {
    0x0302,  # Headphones
    0x0303,  # Head Mounted Display Audio
    0x0402,  # Headset
    0x0404,  # Echo-suppressing speakerphone (bi-directional)
}
UAC_SPEAKER_TYPES = {
    0x0301,  # Speaker
    0x0304,  # Desktop speaker
    0x0305,  # Room speaker
    0x0306,  # Communication speaker
    0x0307,  # Low frequency effects speaker
    0x0403,  # Speakerphone
}
UAC_MIC_TYPES = {
    0x0201,  # Microphone
    0x0202,  # Desktop microphone
    0x0203,  # Personal microphone
    0x0204,  # Omni-directional microphone
    0x0205,  # Microphone array
    0x0206,  # Processing microphone array
}


def parse_uac_terminal_types(descriptors: bytes) -> set[int]:
    """Extract UAC Input/Output Terminal wTerminalType values from raw USB descriptors."""
    terminals: set[int] = set()
    i = 0
    n = len(descriptors)
    in_audio_control = False

    while i + 2 <= n:
        length = descriptors[i]
        if length < 2 or i + length > n:
            break
        desc_type = descriptors[i + 1]
        if desc_type == 0x04 and length >= 7:
            # Standard Interface Descriptor: bInterfaceClass (5), bInterfaceSubClass (6)
            in_audio_control = descriptors[i + 5] == 0x01 and descriptors[i + 6] == 0x01
        elif in_audio_control and desc_type == 0x24 and length >= 6:
            # CS_INTERFACE: subtype 0x02 = Input Terminal, 0x03 = Output Terminal
            subtype = descriptors[i + 2]
            if subtype in (0x02, 0x03):
                term_type = descriptors[i + 4] | (descriptors[i + 5] << 8)
                terminals.add(term_type)
        i += length
    return terminals


def read_usb_terminal_types(sysfs_path: str) -> set[int]:
    """Walk up from a sound card sysfs path to its USB device `descriptors` file."""
    if not sysfs_path:
        return set()
    path = Path("/sys") / sysfs_path.lstrip("/")
    for parent in (path, *path.parents):
        if parent == Path("/sys") or parent == Path("/"):
            break
        desc_file = parent / "descriptors"
        if desc_file.is_file():
            try:
                return parse_uac_terminal_types(desc_file.read_bytes())
            except OSError:
                return set()
    return set()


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


def classify_icon(node: dict[str, Any], is_sink: bool, uac_types: set[int] | None = None) -> str:
    """Choose a LineIcons.js icon name from PipeWire port/form-factor/icon metadata + UAC descriptors."""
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
        ):
            return "headphones"
        if (
            port_type in ("hdmi", "tv", "displayport")
            or "hdmi" in port_name
            or form_factor == "tv"
            or "display" in icon_name
        ):
            return "monitor"
        if port_type == "speaker" or "speaker" in port_name or form_factor in ("speaker", "internal") or "speakers" in icon_name:
            return "speaker"

        terms = uac_types if uac_types is not None else read_usb_terminal_types(str(props.get("sysfs.path") or ""))
        if terms & UAC_HEADPHONE_TYPES:
            return "headphones"
        if terms & UAC_SPEAKER_TYPES:
            return "speaker"

        if re.search(r"headphone|headset|earbud|airpod", desc):
            return "headphones"
        return "speaker"

    # Input / Source classification
    if (
        form_factor == "webcam"
        or "camera" in icon_name
        or "webcam" in icon_name
        or re.search(r"\b(webcam|camera)\b", desc)
    ):
        return "webcam"
    if (
        port_type in ("headset", "handsfree")
        or form_factor in ("headset", "hands-free")
        or "headset" in icon_name
    ):
        return "headphones"
    terms = uac_types if uac_types is not None else read_usb_terminal_types(str(props.get("sysfs.path") or ""))
    if (terms & UAC_HEADPHONE_TYPES) and not (terms & UAC_MIC_TYPES):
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
            result[name] = {
                "icon": classify_icon(node, is_sink=is_sink),
                "available": is_port_available(node),
            }
    return result


def main() -> int:
    print(json.dumps(inspect_devices()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
