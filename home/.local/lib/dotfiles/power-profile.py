"""Query, set, and cycle power-profiles-daemon profiles using live state.

Reads the live active profile and available profiles from `powerprofilesctl`
before acting, verifies the resulting active profile after every `set`, and
when cycling skips profiles rejected or immediately reverted by firmware/PPD
(for example, laptops that block `performance` while running on battery).
"""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
import time
from collections.abc import Callable

PREFERRED_ORDER = ("power-saver", "balanced", "performance")
_PROFILE_RE = re.compile(r"^[* ]*([a-z0-9-]+):$")
_FIELD_RE = re.compile(r"^\s*(Degraded|Inhibited):\s*(.+?)\s*$")


def parse_list(output: str) -> tuple[list[str], str, dict[str, str]]:
    """Parse `powerprofilesctl list` -> (ordered_profiles, active_from_list, degraded_reasons)."""
    found: list[str] = []
    active = ""
    reasons: dict[str, str] = {}
    current: str | None = None
    for raw in output.splitlines():
        m = _PROFILE_RE.match(raw)
        if m:
            name = m.group(1)
            current = name
            if name not in found:
                found.append(name)
            if raw.lstrip().startswith("*"):
                active = name
            continue
        if current is not None:
            fm = _FIELD_RE.match(raw)
            if fm:
                val = fm.group(2).strip()
                if val and val.lower() != "no":
                    reasons[current] = val
    ordered = [p for p in PREFERRED_ORDER if p in found] + [p for p in found if p not in PREFERRED_ORDER]
    return ordered, active, reasons


def _default_run(args: list[str]) -> tuple[int, str, str]:
    proc = subprocess.run(args, capture_output=True, text=True, check=False)
    return proc.returncode, proc.stdout, proc.stderr


def read_state(run: Callable[[list[str]], tuple[int, str, str]] = _default_run) -> dict[str, object]:
    rc_list, out_list, _ = run(["powerprofilesctl", "list"])
    profiles, active_list, reasons = parse_list(out_list) if rc_list == 0 else ([], "", {})
    rc_get, out_get, _ = run(["powerprofilesctl", "get"])
    active = out_get.strip() if rc_get == 0 and out_get.strip() else active_list
    return {"active": active, "profiles": profiles, "degraded": reasons}


def set_profile(
    target: str,
    run: Callable[[list[str]], tuple[int, str, str]] = _default_run,
    sleep: Callable[[float], None] = time.sleep,
) -> tuple[int, dict[str, object]]:
    rc, out, err = run(["powerprofilesctl", "set", target])
    if rc == 0:
        sleep(0.04)
    state = read_state(run)
    actual = str(state["active"])
    if rc != 0:
        msg = (err or out).strip() or f"Could not switch power profile to {target}"
        state["error"] = msg
        return 1, state
    if actual and actual != target:
        state["error"] = f"{target} is currently unavailable (active: {actual})"
        return 1, state
    return 0, state


def cycle_profile(
    run: Callable[[list[str]], tuple[int, str, str]] = _default_run,
    sleep: Callable[[float], None] = time.sleep,
) -> tuple[int, dict[str, object]]:
    state = read_state(run)
    profiles = list(state["profiles"]) if isinstance(state["profiles"], list) else []
    active = str(state["active"])
    if len(profiles) < 2:
        return 0, state

    start = profiles.index(active) if active in profiles else -1
    candidates = [profiles[(start + offset) % len(profiles)] for offset in range(1, len(profiles))]
    last_err = ""
    for cand in candidates:
        if cand == active:
            continue
        rc, out, err = run(["powerprofilesctl", "set", cand])
        if rc != 0:
            last_err = (err or out).strip() or last_err
            continue
        sleep(0.04)
        after = read_state(run)
        actual = str(after["active"])
        if actual == cand or (actual and actual != active):
            return 0, after
        last_err = f"{cand} was rejected by the system"

    final = read_state(run)
    final["error"] = last_err or "Could not switch power profile"
    return 1, final


def main(argv: list[str]) -> int:
    cmd = argv[1] if len(argv) > 1 else "get"
    if cmd in ("-h", "--help"):
        print("usage: power-profile.py [get | set <profile> | cycle]")
        return 0
    if not shutil.which("powerprofilesctl"):
        print(json.dumps({"active": "", "profiles": [], "degraded": {}}))
        return 0
    if cmd == "get":
        print(json.dumps(read_state()))
        return 0
    if cmd == "set" and len(argv) == 3:
        rc, data = set_profile(argv[2])
        print(json.dumps(data))
        return rc
    if cmd == "cycle":
        rc, data = cycle_profile()
        print(json.dumps(data))
        return rc
    print("usage: power-profile.py [get | set <profile> | cycle]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
