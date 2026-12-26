"""Core package for the hal CLI and MCP server."""

from __future__ import annotations

from pathlib import Path

_FALLBACK_VERSION = "0.3.0"


def _read_version() -> str:
    resolved = Path(__file__).resolve()
    # home/.local/lib/hal/__init__.py -> repo root is 4 parents up.
    if len(resolved.parents) > 4:
        version_file = resolved.parents[4] / "VERSION"
        if version_file.is_file():
            text = version_file.read_text(encoding="utf-8").strip()
            if text:
                return text
    return _FALLBACK_VERSION


VERSION = _read_version()
DESTRUCTIVE_POWER = {"suspend", "logout", "reboot", "poweroff"}


class HalError(Exception):
    def __init__(self, message: str, code: int = 1, tip: str = "") -> None:
        super().__init__(message)
        self.code = code
        self.tip = tip
