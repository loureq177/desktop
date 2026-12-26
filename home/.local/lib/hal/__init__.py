"""Core package for the hal CLI and MCP server."""

from __future__ import annotations

VERSION = "0.3.0"
DESTRUCTIVE_POWER = {"suspend", "logout", "reboot", "poweroff"}


class HalError(Exception):
    def __init__(self, message: str, code: int = 1, tip: str = "") -> None:
        super().__init__(message)
        self.code = code
        self.tip = tip
