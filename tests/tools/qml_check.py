#!/usr/bin/env python3
"""Unified static checker for Quickshell QML/JS, IPC calls, catalog/apps, and repo dead code.

Usage: qml_check.py <lint|refs|ipc|dead|apps> REPO
"""

import importlib.machinery
import importlib.util
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

sys.dont_write_bytecode = True

# Known upstream Quickshell / Qt6 .qmltypes gaps where qmllint lacks metadata.
UPSTREAM_IGNORE = (
    'Member "values" not found on type "UntypedObjectModel"',
    'on type "QuickshellScreenInfo"',
    'on type "PopupAnchor"',
    'with type PopupAnchor',
    'Could not find property "item".',
    'Could not find property "edges".',
    'Could not find property "gravity".',
    'Could not find property "top".',
    'Component is missing required property modelData from GlobalShortcut',
    'not found on type "QQuickItem"',
    'with type QQuickItem',
    'Member "devicePixelRatio" not found on type "QObject"',
    'Type "BluetoothAdapter" of property "defaultAdapter" not found',
    'Property "adapter" has incomplete type "FileViewAdapter"',
    'Type rect is used but it is not resolved',
    'non-nullable type QuickshellScreenInfo',
    'Member "positionViewAtIndex" not found on type "QQuickFlickable"',
)

ENFORCED_TAGS = {
    "syntax",
    "Quick.layout-positioning",
    "id-shadows-member",
    "unused-imports",
    "confusing-expression-statement",
    "duplicate-property-binding",
    "read-only-property",
    "var-used-before-declaration",
    "incompatible-type",
    "unresolved-type",
    "missing-property",
    "redundant-optional-chaining",
    "required",
}

SINGLETON_RE = re.compile(r"^\s*pragma\s+Singleton\b", re.M)
MEMBER_RE = re.compile(
    r"^(?:\t|    )(?:default\s+|required\s+|readonly\s+)*"
    r"(?:property\s+(?:[\w.]+(?:<[^>]*>)?)\s+(\w+)|function\s+(\w+)|signal\s+(\w+))"
)
ANY_MEMBER_RE = re.compile(
    r"^\s*(?:default\s+|required\s+|readonly\s+)*"
    r"(?:property\s+(?:[\w.]+(?:<[^>]*>)?)\s+(\w+)|function\s+(\w+)|signal\s+(\w+))",
    re.M,
)
LINE_ICON_RE = re.compile(r'^\s*"([a-z0-9-]+)":\s*\'')
BUILTIN = {"objectName", "destroy", "toString", "connect", "disconnect"}
SHELL_OPERATOR = set("();<>|&")
QUOTED_HOSTS = {".lua", ".qml", ".js"}
STANDALONE_BINS = {"prime-run"}


def strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"(?m)(^|\s)//.*$", r"\1", text)


def read_text(path: Path) -> str | None:
    try:
        return path.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        return None


def repo_files(repo: Path) -> list[Path]:
    ls = subprocess.run(
        ["git", "-C", str(repo), "ls-files", "-co", "--exclude-standard"],
        capture_output=True,
        text=True,
        check=True,
    )
    return [repo / line for line in ls.stdout.splitlines() if (repo / line).is_file()]


def load_qs(qs: Path) -> tuple[dict[Path, str], dict[Path, str]]:
    qml = {p: strip_comments(p.read_text(encoding="utf-8")) for p in sorted(qs.rglob("*.qml"))}
    js = {p: strip_comments(p.read_text(encoding="utf-8")) for p in sorted(qs.rglob("*.js"))}
    return qml, js


def line_icons(qs: Path) -> list[tuple[int, str]]:
    icons: list[tuple[int, str]] = []
    for lineno, line in enumerate((qs / "widgets/LineIcons.js").read_text(encoding="utf-8").splitlines(), 1):
        m = LINE_ICON_RE.match(line)
        if m:
            icons.append((lineno, m.group(1)))
    return icons


def ipc_handlers(qml: dict[Path, str]) -> list[tuple[Path, str, str, int, int]]:
    """Return (path, target, fn, arity, lineno) for every IpcHandler function."""
    found: list[tuple[Path, str, str, int, int]] = []
    for path, text in qml.items():
        for start in re.finditer(r"\bIpcHandler\s*\{", text):
            depth, i = 1, start.end()
            while depth and i < len(text):
                depth += {"{": 1, "}": -1}.get(text[i], 0)
                i += 1
            block = text[start.end() : i]
            tm = re.search(r'\btarget:\s*"([^"]+)"', block)
            if not tm:
                continue
            target = tm.group(1)
            for fm in re.finditer(r"\bfunction\s+(\w+)\s*\(([^)]*)\)", block):
                arity = len([p for p in fm.group(2).split(",") if p.strip()])
                lineno = text[: start.end() + fm.start()].count("\n") + 1
                found.append((path, target, fm.group(1), arity, lineno))
    return found


# --- lint --------------------------------------------------------------------


def find_qmllint() -> str | None:
    for c in ("/usr/lib/qt6/bin/qmllint", shutil.which("qmllint6"), shutil.which("qmllint")):
        if c and os.access(c, os.X_OK):
            return c
    return None


def check_lint(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    qml, js = load_qs(qs)
    problems: list[str] = []
    for p, txt in {**qml, **js}.items():
        rel = p.relative_to(qs).as_posix()
        for lineno, line in enumerate(txt.splitlines(), 1):
            if re.search(r"\bconsole\.(log|debug|info)\b", line):
                problems.append(f"{rel}:{lineno}: debug logging left in QML/JS")
            if re.search(r"\bfunction\s+(eval|arguments)\s*\(", line):
                problems.append(f"{rel}:{lineno}: illegal QML method name (reserved in strict JS/QML)")
            if re.search(r"\.(matchAll|replaceAll|findLast|findLastIndex|toSorted|toReversed)\(|Object\.(fromEntries|hasOwn)|structuredClone\(", line):
                problems.append(f"{rel}:{lineno}: ES2020+ JS API unsupported by Qt V4 engine")
            if p.suffix != ".qml":
                continue
            if p.name != "Theme.qml":
                if re.search(r'"#[0-9a-fA-F]{3,8}"', line):
                    problems.append(f"{rel}:{lineno}: hardcoded hex color outside Theme.qml")
                if re.search(r"bezierCurve\s*:\s*\[", line):
                    problems.append(f"{rel}:{lineno}: hardcoded bezierCurve outside Theme.qml (use Theme.easeOutQuint)")
            if "XDG_CONFIG_HOME" not in line and re.search(r'Quickshell\.env\("HOME"\)\s*\+\s*"/\.config\b', line):
                problems.append(f'{rel}:{lineno}: hardcoded HOME + "/.config" ignores XDG_CONFIG_HOME')
            if p.name != "Commands.qml" and re.search(r'Quickshell\.env\("HOME"\)\s*\+\s*"/\.local/bin\b', line):
                problems.append(f'{rel}:{lineno}: hardcoded HOME + "/.local/bin" (use Commands.bin)')

    qmllint = find_qmllint()
    if not qmllint:
        return problems

    tmp = Path(tempfile.mkdtemp(prefix="qmllint-"))
    try:
        dst = tmp / "quickshell"
        shutil.copytree(qs, dst)
        dirs = [dst] + sorted(p for p in dst.rglob("*") if p.is_dir() and p.name not in ("icons", "shaders"))
        for d in dirs:
            entries = []
            for f in sorted(d.glob("*.qml")):
                prefix = "singleton " if SINGLETON_RE.search(f.read_text(encoding="utf-8")) else ""
                entries.append(f"{prefix}{f.stem} 1.0 {f.name}")
            entries.extend(f"{f.stem} 1.0 {f.name}" for f in sorted(d.glob("*.js")))
            if entries:
                (d / "qmldir").write_text("\n".join(entries) + "\n", encoding="utf-8")

        cmd = [qmllint, "-I", str(dst)]
        if Path("/usr/lib/qt6/qml").is_dir():
            cmd.extend(["-I", "/usr/lib/qt6/qml"])
        cmd.extend(sorted(str(p) for p in dst.rglob("*.qml")))

        res = subprocess.run(cmd, capture_output=True, text=True)
        prefix = str(dst) + "/"
        line_re = re.compile(r"^(?:Error|Warning|Info):\s+([^:]+):(\d+):(\d+):\s+(.*?)\s+\[([^\]]+)\]$")
        for raw in (res.stdout + "\n" + res.stderr).splitlines():
            m = line_re.match(raw)
            if not m:
                continue
            fpath, lineno, _col, msg, tag = m.groups()
            is_unmatched_handler = tag == "unqualified" and "no matching signal found for handler" in msg
            if (tag not in ENFORCED_TAGS and not is_unmatched_handler) or msg.startswith("Note:"):
                continue
            if any(ign in msg for ign in UPSTREAM_IGNORE):
                continue
            problems.append(f"{fpath.removeprefix(prefix)}:{lineno}: [{tag}] {msg}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return problems


# --- refs --------------------------------------------------------------------


def check_refs(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    qml, js = load_qs(qs)
    owners: dict[str, tuple[Path, set[str]]] = {}
    for path, text in qml.items():
        if SINGLETON_RE.search(text):
            names: set[str] = set()
            for groups in ANY_MEMBER_RE.findall(text):
                name = next(g for g in groups if g)
                names.update({name, f"{name}Changed", f"on{name[0].upper()}{name[1:]}Changed"})
            owners[path.stem] = (path, names)
    for path, text in qml.items():
        for file_name, alias in re.findall(r'^\s*import\s+"([^"]+\.js)"\s+as\s+(\w+)', text, re.M):
            module = (path.parent / file_name).resolve()
            if module in js:
                owners[alias] = (module, set(re.findall(r"^(?:function|var)\s+(\w+)", js[module], re.M)))

    problems, checked = [], 0
    for path, text in {**qml, **js}.items():
        for lineno, line in enumerate(text.splitlines(), 1):
            if re.match(r"\s*import\b", line):
                continue
            for owner, member in re.findall(r"(?<![\w.\"'])([A-Z]\w*)\.([A-Za-z_]\w*)", line):
                if owner not in owners or owners[owner][0] == path:
                    continue
                checked += 1
                if member not in owners[owner][1] and member not in BUILTIN:
                    problems.append(
                        f"{path.relative_to(qs)}:{lineno}: {owner}.{member} is not defined in "
                        f"{owners[owner][0].relative_to(qs)}"
                    )
    print(f"checked {checked} member uses of {', '.join(sorted(owners))}")
    if checked == 0:
        problems.append("found nothing to check: the scan is broken")

    known = {name for _, name in line_icons(qs)}
    icon_checked = 0
    for path, text in qml.items():
        named = re.findall(r"\b(?:icon|lineIcon|offIcon)\s*:\s*([^\n,]+)", text)
        named += re.findall(r"\bLineIcon\s*\{[^{}]*?\bname\s*:\s*([^\n,]+)", text)
        for expression in named:
            for name in re.findall(r'(?<![=!]=\s)"([a-z][a-z0-9-]*)"', expression):
                icon_checked += 1
                if name not in known:
                    problems.append(f'{path.relative_to(qs)}: no line icon "{name}" in widgets/LineIcons.js')
    print(f"checked {icon_checked} icon names")
    if icon_checked == 0:
        problems.append("found no icon names: the scan is broken")
    return problems


# --- ipc ---------------------------------------------------------------------


def _ipc_words(rest: str) -> list[str]:
    lexer = shlex.shlex(rest, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    out: list[str] = []
    try:
        for token in lexer:
            if token and set(token) <= SHELL_OPERATOR:
                if token.startswith(">") and out and out[-1].isdigit():
                    out.pop()
                break
            out.append(token)
    except ValueError:
        pass
    return out


def check_ipc(repo: Path) -> list[str]:
    qml, _ = load_qs(repo / "home/.config/quickshell")
    known: dict[str, dict[str, int]] = {}
    for _, target, fn, arity, _ in ipc_handlers(qml):
        known.setdefault(target, {})[fn] = arity

    problems, checked = [], 0
    for path in repo_files(repo):
        rel = path.relative_to(repo).as_posix()
        if rel.startswith("tests/"):
            continue
        txt = read_text(path)
        if txt is None:
            continue
        for lineno, line in enumerate(txt.splitlines(), 1):
            for match in re.finditer(r"\bqs\s+ipc\s+call\s+(.*)", line):
                rest = match.group(1)
                if path.suffix in QUOTED_HOSTS:
                    rest = rest.split('"', 1)[0]
                tokens = _ipc_words(rest)
                if len(tokens) < 2 or "$" in tokens[0]:
                    continue
                target, fn, args = tokens[0], tokens[1], tokens[2:]
                checked += 1
                where = f"{rel}:{lineno}"
                if target not in known:
                    problems.append(f"{where}: no IPC target '{target}' (have: {', '.join(sorted(known))})")
                elif "$" in fn:
                    continue
                elif fn not in known[target]:
                    problems.append(f"{where}: target '{target}' has no function '{fn}' (have: {', '.join(sorted(known[target]))})")
                elif len(args) != known[target][fn]:
                    problems.append(f"{where}: {target}.{fn} takes {known[target][fn]} argument(s), called with {len(args)}: {args}")
    print(f"checked {checked} ipc calls against {sum(len(f) for f in known.values())} handler functions")
    return problems


# --- dead --------------------------------------------------------------------


def check_dead(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    non_test = {
        p: txt
        for p in repo_files(repo)
        if not p.relative_to(repo).as_posix().startswith("tests/") and (txt := read_text(p)) is not None
    }
    qml, js = load_qs(qs)
    qs_all = {**qml, **js}
    problems: list[str] = []

    # 1. Unused QML components and JS modules
    for p in qml:
        if p.stem != "shell" and not any(re.search(rf"\b{re.escape(p.stem)}\b", t) for op, t in qs_all.items() if op != p):
            problems.append(f"{p.relative_to(repo)}: unused QML component '{p.stem}'")
    for p in js:
        if not any(p.name in t for op, t in qs_all.items() if op != p):
            problems.append(f"{p.relative_to(repo)}: unused JS module '{p.name}'")

    # 2. Unused top-level singleton properties, functions, and signals
    for p, txt in qml.items():
        if not SINGLETON_RE.search(txt):
            continue
        sname, rel = p.stem, p.relative_to(repo).as_posix()
        other_qs = "\n".join(ot for op, ot in qs_all.items() if op != p)
        in_conn, depth = False, 0
        lines = txt.splitlines()
        for lineno, line in enumerate(lines, 1):
            if re.search(r"\bConnections\s*\{", line):
                in_conn, depth = True, line.count("{") - line.count("}")
                continue
            if in_conn:
                depth += line.count("{") - line.count("}")
                if depth <= 0:
                    in_conn = False
                continue
            m = MEMBER_RE.match(line)
            if not m:
                continue
            member = next(g for g in m.groups() if g)
            if member.startswith(("_", "on")):
                continue
            cap = member[0].upper() + member[1:]
            ext_pat = rf"\b{re.escape(sname)}\.{re.escape(member)}\b|\bon{cap}(?:Changed)?\b|\b{re.escape(member)}Changed\b"
            if re.search(ext_pat, other_qs):
                continue
            other_lines = "\n".join(ln for idx, ln in enumerate(lines, 1) if idx != lineno)
            if not re.search(rf"\b{re.escape(member)}\b", other_lines):
                problems.append(f"{rel}:{lineno}: unused singleton member '{sname}.{member}'")

    # 3. Unused LineIcons.js entries (scoped to Quickshell + catalog.toml) and icons/ files
    icons_js = qs / "widgets/LineIcons.js"
    catalog_txt = read_text(repo / "home/.config/apps/catalog.toml") or ""
    icon_corpus = "\n".join(t for p, t in qs_all.items() if p != icons_js) + "\n" + catalog_txt
    for lineno, name in line_icons(qs):
        if f'"{name}"' not in icon_corpus and f"'{name}'" not in icon_corpus:
            problems.append(f"{icons_js.relative_to(repo)}:{lineno}: unused line icon '{name}'")
    if (qs / "icons").is_dir():
        for ic in sorted((qs / "icons").iterdir()):
            if ic.is_file() and ic.name not in icon_corpus:
                problems.append(f"{ic.relative_to(repo)}: unused icon file")

    # 4. Unused IpcHandler target.function
    for path, target, fn, _, lineno in ipc_handlers(qml):
        pat = re.compile(rf"\bqs\s+ipc\s+call\s+{re.escape(target)}\s+({re.escape(fn)}|\$)")
        if not any(pat.search(ot) for ot in non_test.values()):
            problems.append(f"{path.relative_to(repo)}:{lineno}: unused IPC handler '{target}.{fn}'")

    # 5. Unreferenced ~/.local/bin scripts
    for bf in sorted((repo / "home/.local/bin").iterdir()):
        if not bf.is_file() or bf.name in STANDALONE_BINS:
            continue
        pat = re.compile(rf"(?<![\w-]){re.escape(bf.name)}(?![\w-])")
        if not any(pat.search(t) for op, t in non_test.items() if op != bf):
            problems.append(f"{bf.relative_to(repo)}: unreferenced script")

    # 6. Unused shell library functions and color variables
    for lf in sorted((repo / "home/.local/lib/dotfiles").glob("*.sh")):
        txt = lf.read_text(encoding="utf-8")
        rel = lf.relative_to(repo).as_posix()
        other = "\n".join(ot for op, ot in non_test.items() if op != lf)
        seen_vars: set[str] = set()
        for lineno, line in enumerate(txt.splitlines(), 1):
            m_fn = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{", line)
            if m_fn:
                fn = m_fn.group(1)
                if not re.search(rf"\b{re.escape(fn)}\b", other) and len(re.findall(rf"\b{re.escape(fn)}\b", txt)) <= 1:
                    problems.append(f"{rel}:{lineno}: unused library function '{fn}'")
            m_var = re.match(r"^\s*(_C_[A-Z0-9_]+)=", line)
            if m_var and m_var.group(1) not in seen_vars:
                var = m_var.group(1)
                seen_vars.add(var)
                if not re.search(rf"\$\{{?{re.escape(var)}\b", other) and not re.search(rf"\$\{{?{re.escape(var)}\b", txt):
                    problems.append(f"{rel}:{lineno}: unused library variable '{var}'")

    # 7. Unused rendered UI shell variables
    ui_sh_tpl = repo / "home/.config/ui/templates/ui.sh"
    if ui_sh_tpl.is_file():
        other = "\n".join(ot for op, ot in non_test.items() if op not in (ui_sh_tpl, repo / "home/.config/ui/ui.sh"))
        for lineno, line in enumerate(ui_sh_tpl.read_text(encoding="utf-8").splitlines(), 1):
            m = re.match(r"^(UI_[A-Z0-9_]+)=", line)
            if m and m.group(1) not in other:
                problems.append(f"{ui_sh_tpl.relative_to(repo)}:{lineno}: unused template variable '{m.group(1)}'")
    return problems


# --- apps --------------------------------------------------------------------


def check_apps(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    problems: list[str] = []
    with open(repo / "home/.config/apps/catalog.toml", "rb") as f:
        catalog = tomllib.load(f)

    known_icons = {name for _, name in line_icons(qs)}
    reserved = set(catalog["reserved"])

    for b in catalog["browsers"]:
        if b.get("engine") not in ("firefox", "chromium"):
            problems.append(f"browser {b['id']}: engine is firefox or chromium")
        if not any(b.get(s) for s in ("pacman", "flatpak", "pkgbuild")):
            problems.append(f"browser {b['id']}: no package")

    for item in catalog["browsers"] + [a for c in catalog["category"] for a in c["apps"]]:
        for name in item.get("pkgbuild", []):
            if not (repo / "home/.local/share/pkgbuilds" / name / "PKGBUILD").is_file():
                problems.append(f"{item.get('id', item.get('name'))}: no PKGBUILD for {name}")

    ids: set[str] = set()
    keys: dict[str, str] = {}
    for c in catalog["category"]:
        where = f"category {c['id']}"
        if c["id"] in ids:
            problems.append(f"{where}: twice")
        ids.add(c["id"])
        key = c.get("key", "")
        if not re.fullmatch(r"[A-Z]", key) or key in reserved:
            problems.append(f"{where}: key {key!r} is not a free letter")
        elif key in keys:
            problems.append(f"{where}: key {key} is {keys[key]}'s too")
        keys[key] = c["id"]
        for icon in [c.get("icon", "")] + [a.get("icon", "") for a in c["apps"]]:
            if icon and icon not in known_icons:
                problems.append(f"{where}: {icon} is not in LineIcons.js")
        for a in c["apps"]:
            if len([k for k in ("url", "term", "exec") if k in a]) != 1:
                problems.append(f"{where}: {a['name']} needs one of url, term, exec")
            if "exec" in a and "class" not in a:
                problems.append(f"{where}: {a['name']} runs a program but names no window class")
            if a.get("app_icon", "").startswith("icons/") and not (qs / a["app_icon"]).is_file():
                problems.append(f"{where}: {a['app_icon']} is not in the repo")

    tmp = tempfile.mkdtemp(prefix="apps-check-")
    old_xdg = os.environ.get("XDG_CONFIG_HOME")
    os.environ["XDG_CONFIG_HOME"] = tmp
    try:
        loader = importlib.machinery.SourceFileLoader("apply_apps", str(repo / "home/.local/bin/apply-apps"))
        spec = importlib.util.spec_from_loader("apply_apps", loader)
        assert spec is not None
        apps = importlib.util.module_from_spec(spec)
        loader.exec_module(apps)
        specials = []
        for c in catalog["category"]:
            for i, a in enumerate(c["apps"]):
                s = apps.special(c, a, c["key"])
                s["name"] = f"{c['id']}-{i}"
                specials.append(s)
        for b in catalog["browsers"]:
            apps.render(catalog, {"browser": b["id"], "special": specials})
            lua = Path(tmp) / "apps/apps.lua"
            if shutil.which("luac"):
                run = subprocess.run(["luac", "-p", str(lua)], capture_output=True, text=True)
                if run.returncode:
                    problems.append(f"apps.lua for {b['id']}: {run.stderr.strip()}")
            shell = json.loads((Path(tmp) / "apps/apps.json").read_text())
            if len(shell["specials"]) != len(specials):
                problems.append(f"apps.json for {b['id']}: specials missing")
    finally:
        if old_xdg is None:
            os.environ.pop("XDG_CONFIG_HOME", None)
        else:
            os.environ["XDG_CONFIG_HOME"] = old_xdg
        shutil.rmtree(tmp, ignore_errors=True)
    return problems


CHECKS = {"lint": check_lint, "refs": check_refs, "ipc": check_ipc, "dead": check_dead, "apps": check_apps}


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in CHECKS:
        sys.exit("usage: qml_check.py <lint|refs|ipc|dead|apps> REPO")
    problems = CHECKS[sys.argv[1]](Path(sys.argv[2]).resolve())
    if problems:
        sys.exit("\n".join(sorted(set(problems))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
