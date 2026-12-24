#!/usr/bin/env python3
"""Static and render consistency checker for home/.config/apps/catalog.toml.

Usage: apps_check.py REPO
"""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

sys.dont_write_bytecode = True

from qml_check import line_icons  # noqa: E402


def _check_browsers(repo: Path, catalog: dict) -> list[str]:
    problems: list[str] = []
    for browser in catalog["browsers"]:
        if browser.get("engine") not in ("firefox", "chromium"):
            problems.append(f"browser {browser['id']}: engine is firefox or chromium")
        if not any(browser.get(src) for src in ("pacman", "flatpak", "pkgbuild")):
            problems.append(f"browser {browser['id']}: no package")
    items = catalog["browsers"] + [app for cat in catalog["category"] for app in cat["apps"]]
    for item in items:
        for name in item.get("pkgbuild", []):
            if not (repo / "home/.local/share/pkgbuilds" / name / "PKGBUILD").is_file():
                problems.append(f"{item.get('id', item.get('name'))}: no PKGBUILD for {name}")
    return problems


def _check_category(cat: dict, qs: Path, known_icons: set[str], reserved: set[str], ids: set[str], keys: dict[str, str]) -> list[str]:
    problems: list[str] = []
    where = f"category {cat['id']}"
    if cat["id"] in ids:
        problems.append(f"{where}: twice")
    ids.add(cat["id"])

    key = cat.get("key", "")
    if not re.fullmatch(r"[A-Z]", key) or key in reserved:
        problems.append(f"{where}: key {key!r} is not a free letter")
    elif key in keys:
        problems.append(f"{where}: key {key} is {keys[key]}'s too")
    keys[key] = cat["id"]

    for icon in [cat.get("icon", "")] + [app.get("icon", "") for app in cat["apps"]]:
        if icon and icon not in known_icons:
            problems.append(f"{where}: {icon} is not in LineIcons.js")
    for app in cat["apps"]:
        if len([k for k in ("url", "term", "exec") if k in app]) != 1:
            problems.append(f"{where}: {app['name']} needs one of url, term, exec")
        if "exec" in app and "class" not in app:
            problems.append(f"{where}: {app['name']} runs a program but names no window class")
        if app.get("app_icon", "").startswith("icons/") and not (qs / app["app_icon"]).is_file():
            problems.append(f"{where}: {app['app_icon']} is not in the repo")
    return problems


def _check_render(repo: Path, catalog: dict) -> list[str]:
    problems: list[str] = []
    tmp = tempfile.mkdtemp(prefix="apps-check-")
    old_xdg = os.environ.get("XDG_CONFIG_HOME")
    os.environ["XDG_CONFIG_HOME"] = tmp
    try:
        loader = importlib.machinery.SourceFileLoader("apply_apps", str(repo / "home/.local/bin/apply-apps"))
        spec = importlib.util.spec_from_loader("apply_apps", loader)
        assert spec is not None
        apps = importlib.util.module_from_spec(spec)
        loader.exec_module(apps)

        specials = [
            {**apps.special(cat, app, cat["key"]), "name": f"{cat['id']}-{idx}"}
            for cat in catalog["category"]
            for idx, app in enumerate(cat["apps"])
        ]
        for browser in catalog["browsers"]:
            apps.render(catalog, {"browser": browser["id"], "special": specials})
            lua = Path(tmp) / "apps/apps.lua"
            if shutil.which("luac"):
                run = subprocess.run(["luac", "-p", str(lua)], capture_output=True, text=True)
                if run.returncode:
                    problems.append(f"apps.lua for {browser['id']}: {run.stderr.strip()}")
            shell = json.loads((Path(tmp) / "apps/apps.json").read_text())
            if len(shell["specials"]) != len(specials):
                problems.append(f"apps.json for {browser['id']}: specials missing")
    finally:
        if old_xdg is None:
            os.environ.pop("XDG_CONFIG_HOME", None)
        else:
            os.environ["XDG_CONFIG_HOME"] = old_xdg
        shutil.rmtree(tmp, ignore_errors=True)
    return problems


def check_apps(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    with open(repo / "home/.config/apps/catalog.toml", "rb") as f:
        catalog = tomllib.load(f)

    known_icons = {name for _, name in line_icons(qs)}
    reserved = set(catalog["reserved"])
    ids: set[str] = set()
    keys: dict[str, str] = {}

    problems = _check_browsers(repo, catalog)
    for cat in catalog["category"]:
        problems.extend(_check_category(cat, qs, known_icons, reserved, ids, keys))
    problems.extend(_check_render(repo, catalog))
    return problems


def main() -> int:
    if len(sys.argv) != 2:
        sys.exit("usage: apps_check.py REPO")
    problems = check_apps(Path(sys.argv[1]).resolve())
    if problems:
        sys.exit("\n".join(sorted(set(problems))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
