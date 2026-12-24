"""Locked JSONL/summary event store and notification batcher for shell-debug."""

from __future__ import annotations

from collections import OrderedDict
import contextlib
import fcntl
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import threading
import time
from typing import Any

from shell_debug_parsers import is_reload_error_event, make_fingerprint, now_iso

MAX_LOG_LINES = 500
TRIM_THRESHOLD = 600
DEFAULT_COOLDOWN_SEC = 60.0
DEFAULT_BATCH_MS = 500
MAX_BATCH_WAIT_SEC = 1.5


class EventStore:
    def __init__(self, directory: Path, cooldown_sec: float = DEFAULT_COOLDOWN_SEC) -> None:
        self.dir = directory
        self.log_path = directory / "errors.jsonl"
        self.summary_path = directory / "summary.json"
        self.cooldown_sec = cooldown_sec
        self._by_fp: OrderedDict[str, dict[str, Any]] = OrderedDict()
        self._last_notified: dict[str, float] = {}
        self._total = 0
        self._errors = 0
        self._warnings = 0
        self._last_log_size = 0
        self._load_existing()

    @contextlib.contextmanager
    def _locked(self):
        self.dir.mkdir(parents=True, exist_ok=True)
        with (self.dir / ".lock").open("a+", encoding="utf-8") as lf:
            fcntl.flock(lf.fileno(), fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(lf.fileno(), fcntl.LOCK_UN)

    def _atomic_write(self, path: Path, content: str) -> None:
        tmp = path.with_suffix(f"{path.suffix}.tmp.{os.getpid()}")
        tmp.write_text(content, encoding="utf-8")
        os.replace(tmp, path)

    def _current_log_size(self) -> int:
        try:
            return self.log_path.stat().st_size
        except OSError:
            return 0

    def _sync_if_cleared(self) -> None:
        size = self._current_log_size()
        if size < self._last_log_size:
            self._by_fp.clear()
            self._last_notified.clear()
            self._total = 0
            self._errors = 0
            self._warnings = 0
            self._last_log_size = 0
            if size > 0:
                self._load_existing()

    def _load_existing(self) -> None:
        if not self.log_path.is_file():
            self._last_log_size = 0
            return
        try:
            for line in self.log_path.read_text(encoding="utf-8").splitlines():
                if not line.strip():
                    continue
                self._ingest_memory(json.loads(line))
            self._last_log_size = self._current_log_size()
        except (OSError, json.JSONDecodeError):
            pass

    def _ingest_memory(self, ev: dict[str, Any]) -> int:
        fp = str(ev.get("fingerprint") or "")
        if not fp:
            fp = make_fingerprint(
                str(ev.get("source", "")),
                str(ev.get("location", "")),
                str(ev.get("message", "")),
            )
            ev["fingerprint"] = fp
        self._total += 1
        if ev.get("severity") == "error":
            self._errors += 1
        else:
            self._warnings += 1
        existing = self._by_fp.get(fp)
        if existing:
            existing["count"] += 1
            existing["last_seen"] = ev.get("ts", now_iso())
            existing["message"] = ev.get("message", existing["message"])
            self._by_fp.move_to_end(fp, last=False)
            return int(existing["count"])
        row = {
            "fingerprint": fp,
            "source": ev.get("source", "unknown"),
            "severity": ev.get("severity", "warn"),
            "location": ev.get("location", ""),
            "message": ev.get("message", ""),
            "count": 1,
            "first_seen": ev.get("ts", now_iso()),
            "last_seen": ev.get("ts", now_iso()),
        }
        self._by_fp[fp] = row
        self._by_fp.move_to_end(fp, last=False)
        return 1

    def snapshot(self) -> dict[str, Any]:
        return {
            "updated": now_iso(),
            "total": self._total,
            "errors": self._errors,
            "warnings": self._warnings,
            "unique": len(self._by_fp),
            "log": str(self.log_path),
            "recent": list(self._by_fp.values())[:25],
        }

    def write_summary(self) -> dict[str, Any]:
        summary = self.snapshot()
        with self._locked():
            self._atomic_write(self.summary_path, json.dumps(summary, indent=2) + "\n")
        return summary

    def record(self, ev: dict[str, Any], now_mono: float | None = None) -> tuple[bool, int]:
        with self._locked():
            self._sync_if_cleared()
            count = self._ingest_memory(ev)
            with self.log_path.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(ev, ensure_ascii=False) + "\n")
            self._trim_log_if_needed()
            self._last_log_size = self._current_log_size()
            self._atomic_write(self.summary_path, json.dumps(self.snapshot(), indent=2) + "\n")
        t = time.monotonic() if now_mono is None else now_mono
        fp = ev["fingerprint"]
        last = self._last_notified.get(fp)
        should_notify = last is None or (t - last) >= self.cooldown_sec
        if should_notify:
            self._last_notified[fp] = t
        return should_notify, count

    def _trim_log_if_needed(self) -> None:
        try:
            lines = self.log_path.read_text(encoding="utf-8").splitlines()
        except OSError:
            return
        if len(lines) <= TRIM_THRESHOLD:
            return
        self._atomic_write(self.log_path, "\n".join(lines[-MAX_LOG_LINES:]) + "\n")

    def resolve_reload_errors(self) -> int:
        with self._locked():
            self._sync_if_cleared()
            if not self.log_path.is_file():
                return 0
            try:
                raw_lines = self.log_path.read_text(encoding="utf-8").splitlines()
            except OSError:
                return 0
            kept_events: list[dict[str, Any]] = []
            removed = 0
            for line in raw_lines:
                if not line.strip():
                    continue
                try:
                    ev = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if is_reload_error_event(ev):
                    removed += 1
                else:
                    kept_events.append(ev)
            if removed == 0:
                return 0
            self._by_fp.clear()
            self._total = 0
            self._errors = 0
            self._warnings = 0
            for ev in kept_events:
                self._ingest_memory(ev)
            self._last_notified = {fp: ts for fp, ts in self._last_notified.items() if fp in self._by_fp}
            content = "\n".join(json.dumps(ev, ensure_ascii=False) for ev in kept_events)
            self._atomic_write(self.log_path, (content + "\n") if content else "")
            self._last_log_size = self._current_log_size()
            self._atomic_write(self.summary_path, json.dumps(self.snapshot(), indent=2) + "\n")
            return removed

    def clear(self) -> None:
        with self._locked():
            self._by_fp.clear()
            self._last_notified.clear()
            self._total = 0
            self._errors = 0
            self._warnings = 0
            self._atomic_write(self.log_path, "")
            self._last_log_size = 0
            self._atomic_write(self.summary_path, json.dumps(self.snapshot(), indent=2) + "\n")


class NotificationBatcher:
    """Coalesces bursts of errors/warnings within a short debounce window into a single toast."""

    def __init__(self, batch_sec: float = DEFAULT_BATCH_MS / 1000.0, max_wait_sec: float = MAX_BATCH_WAIT_SEC) -> None:
        self.batch_sec = max(0.0, batch_sec)
        self.max_wait_sec = max(self.batch_sec, max_wait_sec)
        self._items: OrderedDict[str, tuple[dict[str, Any], int]] = OrderedDict()
        self._first_at: float = 0.0
        self._last_at: float = 0.0

    @property
    def has_pending(self) -> bool:
        return bool(self._items)

    def add(self, ev: dict[str, Any], count: int, now_mono: float | None = None) -> None:
        t = time.monotonic() if now_mono is None else now_mono
        if not self._items:
            self._first_at = t
        self._last_at = t
        fp = str(ev.get("fingerprint") or "")
        self._items[fp] = (ev, count)

    def drop_reload_errors(self) -> None:
        for fp in [k for k, (ev, _) in self._items.items() if is_reload_error_event(ev)]:
            del self._items[fp]
        if not self._items:
            self._first_at = 0.0
            self._last_at = 0.0

    def pop_ready(self, now_mono: float | None = None, force: bool = False) -> list[tuple[dict[str, Any], int]]:
        if not self._items:
            return []
        t = time.monotonic() if now_mono is None else now_mono
        quiet_done = (t - self._last_at) >= self.batch_sec
        capped = (t - self._first_at) >= self.max_wait_sec
        if not force and not quiet_done and not capped:
            return []
        out = list(self._items.values())
        self._items.clear()
        self._first_at = 0.0
        self._last_at = 0.0
        return out


def format_agent_snippet(ev: dict[str, Any], log_path: Path) -> str:
    return f"[{ev['source']}:{ev['severity']}] {ev['location']}\n{ev['message']}\nLog: {log_path}"


def format_batch_notification(items: list[tuple[dict[str, Any], int]], log_path: Path) -> tuple[str, str, str, str]:
    if len(items) == 1:
        ev, count = items[0]
        urgency = "critical" if ev.get("severity") == "error" else "normal"
        suffix = f" (×{count})" if count > 1 else ""
        title = f"Debug · {ev['source']}: {ev['location']}{suffix}"
        body = str(ev.get("message", ""))[:260]
        return urgency, title, body, format_agent_snippet(ev, log_path)
    errors = sum(1 for ev, _ in items if ev.get("severity") == "error")
    warnings = len(items) - errors
    urgency = "critical" if errors > 0 else "normal"
    parts: list[str] = []
    if errors:
        parts.append(f"{errors} error" + ("s" if errors != 1 else ""))
    if warnings:
        parts.append(f"{warnings} warning" + ("s" if warnings != 1 else ""))
    sources = sorted({str(ev.get("source", "")) for ev, _ in items if ev.get("source")})
    src_label = f" ({sources[0]})" if len(sources) == 1 else ""
    title = f"Debug · {', '.join(parts)}{src_label}"
    lines: list[str] = []
    for ev, count in items[:4]:
        cnt = f" ×{count}" if count > 1 else ""
        msg = str(ev.get("message", "")).splitlines()[0][:90]
        lines.append(f"• {ev['location']}{cnt} — {msg}")
    if len(items) > 4:
        lines.append(f"… +{len(items) - 4} more")
    body = "\n".join(lines)[:380]
    snippet = "\n\n".join(format_agent_snippet(ev, log_path) for ev, _ in items)
    return urgency, title, body, snippet


def _dispatch_notification(urgency: str, title: str, body: str, snippet: str) -> None:
    if not shutil.which("notify-send"):
        return
    self_bin = shlex.quote(str(Path.home() / ".local/bin/shell-debug"))

    def _dispatch() -> None:
        try:
            res = subprocess.run(
                [
                    "notify-send",
                    "-a",
                    "Debug Mode",
                    "-u",
                    urgency,
                    "-A",
                    "copy=Copy for agent",
                    "-A",
                    "open=Open log",
                    title,
                    body,
                ],
                capture_output=True,
                text=True,
                timeout=30,
            )
            action = res.stdout.strip()
            if action == "copy" and shutil.which("wl-copy"):
                subprocess.run(["wl-copy"], input=snippet, text=True, check=False)
            elif action == "open" and shutil.which("ghostty"):
                subprocess.Popen(
                    ["ghostty", "+new-window", "-e", "sh", "-c", f'{self_bin} log; exec "$SHELL"'],
                    start_new_session=True,
                )
        except (OSError, subprocess.SubprocessError):
            pass

    threading.Thread(target=_dispatch, daemon=True).start()


def send_notification(ev: dict[str, Any], count: int, log_path: Path) -> None:
    urgency, title, body, snippet = format_batch_notification([(ev, count)], log_path)
    _dispatch_notification(urgency, title, body, snippet)


def send_batch_notification(items: list[tuple[dict[str, Any], int]], log_path: Path) -> None:
    if not items:
        return
    urgency, title, body, snippet = format_batch_notification(items, log_path)
    _dispatch_notification(urgency, title, body, snippet)
