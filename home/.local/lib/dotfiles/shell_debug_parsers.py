"""Log parsers, noise filters, and multi-line Quickshell reload assembler for shell-debug."""

from __future__ import annotations

from datetime import datetime
import hashlib
import re
import time
from typing import Any

UNIT_NAME = "shell-debug.service"
CAUSED_BY_FLUSH_SEC = 0.15
RELOAD_TEARDOWN_GRACE_SEC = 2.0

QS_NOISE_PATTERNS = (
    re.compile(r"org\.chromium\.Chromium\.scoped_dir"),
    re.compile(r"StatusNotifierItem"),
    re.compile(r"org\.freedesktop\.DBus\.Error\.Failed"),
    re.compile(r"Failed to start discovery on adapter"),
    re.compile(r"Got removal for workspace id .* which was not previously tracked"),
    re.compile(r"qt\.qpa\.wayland:.*wl-shell"),
    re.compile(r"qt\.qpa\.services: Failed to register with host portal"),
)

QS_ERROR_PATTERNS = (
    re.compile(r"\bERROR:"),
    re.compile(r"\bCRITICAL\b"),
    re.compile(r"\b(TypeError|ReferenceError|SyntaxError|RangeError):"),
    re.compile(r"Cannot read propert(?:y|ies)"),
    re.compile(r"Cannot call method"),
    re.compile(r"Cannot assign to non-existent property"),
    re.compile(r"is not a type\b"),
    re.compile(r"Failed to load configuration"),
    re.compile(r"Session lock object was destroyed"),
    re.compile(r"Type \w+ unavailable"),
)

QS_WARN_PATTERNS = (
    re.compile(r"\bWARN scene:"),
    re.compile(r"Unable to assign \[undefined\]"),
    re.compile(r"Binding loop detected"),
    re.compile(r"QQmlVMEMetaObject: Internal error"),
    re.compile(r"ShaderEffect:"),
    re.compile(r"Adding an object with a undefined member"),
    re.compile(r"DelegateModel::cancel: index out range"),
)

QS_LOC_RE = re.compile(r"@([^\s\[]+)\[(\d+):(?:-?\d+)\]")
QS_ANY_FILE_RE = re.compile(r"@([^\s\[]+)\[(?:-?\d+):(?:-?\d+)\]")
QS_CAUSED_BY_RE = re.compile(r"^\s*ERROR:\s+caused by\s+(.*)$")
QS_CONFIG_LOADED_RE = re.compile(r"\bINFO:\s+Configuration Loaded\b")
HYPR_LUA_LOC_RE = re.compile(r"([A-Za-z0-9_./-]+\.lua:\d+)")

HYPR_NOISE_PATTERNS = (
    re.compile(r"drm: Cannot commit when a page-flip is awaiting"),
    re.compile(r"GL_[A-Z0-9_]+"),
    re.compile(r"wl_drm"),
)

HYPR_ERROR_PATTERNS = (
    re.compile(r"attempt to (?:index|call|perform|concatenate|compare)"),
    re.compile(r"\bnil value\b"),
    re.compile(r"stack traceback:"),
    re.compile(r"\blua\b.*\berror\b", re.I),
    re.compile(r"\[ERR\]"),
    re.compile(r"\[CRITICAL\]"),
)

SYSTEMD_SKIP_UNITS = {
    "quickshell.service",
    UNIT_NAME,
    "dbus-broker.service",
    "gnome-keyring-daemon.service",
}

HEX_ADDR_RE = re.compile(r"0x[0-9a-fA-F]{4,}")
PID_RE = re.compile(r"\bpid[= ]\d+", re.I)
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


def now_iso() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def make_fingerprint(source: str, location: str, message: str) -> str:
    norm = HEX_ADDR_RE.sub("0xADDR", message)
    norm = PID_RE.sub("pid=N", norm)
    norm = re.sub(r"\s+", " ", norm).strip()
    key = f"{source}|{location}|{norm}"
    return hashlib.sha1(key.encode("utf-8")).hexdigest()[:12]


def clean_quickshell_message(line: str) -> str:
    msg = re.sub(r"^\s*(?:WARN|ERROR|CRITICAL)(?:\s+scene)?:\s*", "", line).strip()
    return re.sub(r"^@[^\s\[]+\[\d+:-?\d+\]:\s*", "", msg).strip()


def parse_quickshell_line(line: str) -> dict[str, Any] | None:
    stripped = strip_ansi(line).strip()
    if not stripped or any(p.search(stripped) for p in QS_NOISE_PATTERNS):
        return None
    if any(p.search(stripped) for p in QS_ERROR_PATTERNS):
        severity = "error"
    elif any(p.search(stripped) for p in QS_WARN_PATTERNS):
        severity = "warn"
    else:
        return None
    m = QS_LOC_RE.search(stripped)
    location = f"{m.group(1)}:{m.group(2)}" if m else "quickshell"
    message = clean_quickshell_message(stripped)
    return {
        "ts": now_iso(),
        "source": "quickshell",
        "severity": severity,
        "location": location,
        "message": message,
        "fingerprint": make_fingerprint("quickshell", location, message),
        "raw": stripped,
    }


def is_quickshell_reload_ok(line: str) -> bool:
    return bool(QS_CONFIG_LOADED_RE.search(strip_ansi(line)))


def is_reload_error_event(ev: dict[str, Any]) -> bool:
    if ev.get("reload_error"):
        return True
    if ev.get("source") != "quickshell":
        return False
    return str(ev.get("message") or "").startswith(("Failed to load configuration", "caused by "))


class QuickshellLogAssembler:
    """Coalesces Quickshell multi-line `ERROR: Failed to load configuration` + `caused by` chains."""

    def __init__(
        self,
        flush_sec: float = CAUSED_BY_FLUSH_SEC,
        teardown_grace_sec: float = RELOAD_TEARDOWN_GRACE_SEC,
    ) -> None:
        self.flush_sec = flush_sec
        self.teardown_grace_sec = teardown_grace_sec
        self._pending: dict[str, Any] | None = None
        self._pending_causes: list[str] = []
        self._pending_raw: list[str] = []
        self._pending_at: float = 0.0
        self._last_reload_ok_at: float | None = None

    @property
    def has_pending(self) -> bool:
        return self._pending is not None

    def _finalize(self) -> dict[str, Any] | None:
        if self._pending is None:
            return None
        ev = self._pending
        causes = self._pending_causes
        raw_lines = self._pending_raw
        self._pending = None
        self._pending_causes = []
        self._pending_raw = []
        self._pending_at = 0.0
        if not causes:
            return ev
        location = ev["location"]
        for cause in causes:
            m_loc = QS_LOC_RE.search(cause)
            if m_loc:
                location = f"{m_loc.group(1)}:{m_loc.group(2)}"
            else:
                m_file = QS_ANY_FILE_RE.search(cause)
                if m_file:
                    location = m_file.group(1)
        root_cause = re.sub(r"^@[^\s\[]+\[(?:-?\d+):(?:-?\d+)\]:\s*", "", causes[-1]).strip()
        base_msg = ev["message"]
        message = f"{base_msg}: {root_cause}" if root_cause else base_msg
        return {
            "ts": ev["ts"],
            "source": "quickshell",
            "severity": "error",
            "location": location,
            "message": message,
            "fingerprint": make_fingerprint("quickshell", location, message),
            "raw": "\n".join(raw_lines),
            "reload_error": True,
        }

    def feed(self, line: str, now_mono: float | None = None) -> tuple[list[dict[str, Any]], bool]:
        t = time.monotonic() if now_mono is None else now_mono
        stripped = strip_ansi(line).strip()
        if not stripped:
            return [], False
        emitted: list[dict[str, Any]] = []
        if self._pending is not None:
            m_cause = QS_CAUSED_BY_RE.match(stripped)
            if m_cause:
                self._pending_causes.append(m_cause.group(1).strip())
                self._pending_raw.append(stripped)
                self._pending_at = t
                return [], False
            fin = self._finalize()
            if fin:
                emitted.append(fin)
        if is_quickshell_reload_ok(stripped):
            self._last_reload_ok_at = t
            return emitted, True
        ev = parse_quickshell_line(stripped)
        if not ev:
            return emitted, False
        if (
            ev["severity"] == "warn"
            and "Unable to assign [undefined]" in ev["message"]
            and self._last_reload_ok_at is not None
            and (t - self._last_reload_ok_at) <= self.teardown_grace_sec
        ):
            return emitted, False
        if ev["message"].startswith("Failed to load configuration"):
            ev["reload_error"] = True
            self._pending = ev
            self._pending_causes = []
            self._pending_raw = [stripped]
            self._pending_at = t
            return emitted, False
        emitted.append(ev)
        return emitted, False

    def flush(self, now_mono: float | None = None, force: bool = False) -> list[dict[str, Any]]:
        if self._pending is None:
            return []
        t = time.monotonic() if now_mono is None else now_mono
        if not force and (t - self._pending_at) < self.flush_sec:
            return []
        fin = self._finalize()
        return [fin] if fin else []


def parse_hyprland_line(line: str) -> dict[str, Any] | None:
    stripped = strip_ansi(line).strip()
    if not stripped or any(p.search(stripped) for p in HYPR_NOISE_PATTERNS):
        return None
    if not any(p.search(stripped) for p in HYPR_ERROR_PATTERNS):
        return None
    m = HYPR_LUA_LOC_RE.search(stripped)
    location = m.group(1) if m else "hyprland"
    msg = re.sub(r"^\[(?:ERR|CRITICAL|WARN)\]\s*", "", stripped).strip()
    return {
        "ts": now_iso(),
        "source": "hyprland",
        "severity": "error",
        "location": location,
        "message": msg,
        "fingerprint": make_fingerprint("hyprland", location, msg),
        "raw": stripped,
    }


def parse_systemd_journal_entry(entry: dict[str, Any]) -> dict[str, Any] | None:
    unit = str(
        entry.get("_SYSTEMD_USER_UNIT")
        or entry.get("USER_UNIT")
        or entry.get("SYSLOG_IDENTIFIER")
        or ""
    ).strip()
    if not unit or unit in SYSTEMD_SKIP_UNITS:
        return None
    msg = str(entry.get("MESSAGE") or "").strip()
    if not msg:
        return None
    low_unit = unit.lower()
    if any(tok in low_unit for tok in ("docker", "postgres", "podman", "containerd")):
        return None
    if low_unit.endswith(".scope") and ("pam_unix(" in msg or "a password is required" in msg):
        return None
    if unit == "systemd-coredump":
        if "CConfigManager11cleanTimersEv" in msg:
            return None
        m = re.search(r"Process \d+ \(([^)]+)\).*dumped core", msg)
        msg = f"Process ({m.group(1)}) dumped core" if m else msg.splitlines()[0].strip()
    prio = str(entry.get("PRIORITY") or "3")
    severity = "error" if prio in ("0", "1", "2", "3") else "warn"
    return {
        "ts": now_iso(),
        "source": "systemd",
        "severity": severity,
        "location": unit,
        "message": msg,
        "fingerprint": make_fingerprint("systemd", unit, msg),
        "raw": f"{unit}: {msg}",
    }
