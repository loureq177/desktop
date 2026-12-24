#!/usr/bin/env python3
"""Unified static checker for Quickshell QML/JS, Hyprland↔Quickshell seam, and dead code.

Usage: qml_check.py <lint|refs|seam|dead> REPO
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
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
STANDALONE_BINS = {"prime-run", "hal"}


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


# --- lint --------------------------------------------------------------------


def find_qmllint() -> str | None:
    for c in ("/usr/lib/qt6/bin/qmllint", shutil.which("qmllint6"), shutil.which("qmllint")):
        if c and os.access(c, os.X_OK):
            return c
    return None


def _lint_qml_line(path: Path, rel: str, lineno: int, line: str) -> list[str]:
    problems: list[str] = []
    if path.name != "Theme.qml":
        if re.search(r'"#[0-9a-fA-F]{3,8}"', line):
            problems.append(f"{rel}:{lineno}: hardcoded hex color outside Theme.qml")
        if re.search(r"bezierCurve\s*:\s*\[", line):
            problems.append(f"{rel}:{lineno}: hardcoded bezierCurve outside Theme.qml (use Theme.easeOutQuint)")
    if "XDG_CONFIG_HOME" not in line and re.search(r'Quickshell\.env\("HOME"\)\s*\+\s*"/\.config\b', line):
        problems.append(f'{rel}:{lineno}: hardcoded HOME + "/.config" ignores XDG_CONFIG_HOME')
    if path.name != "Commands.qml" and re.search(r'Quickshell\.env\("HOME"\)\s*\+\s*"/\.local/bin\b', line):
        problems.append(f'{rel}:{lineno}: hardcoded HOME + "/.local/bin" (use Commands.bin)')
    if re.search(r"\.lastIpcObject\.", line):
        problems.append(f"{rel}:{lineno}: unguarded .lastIpcObject. access (guard with ?. for hotplug/startup safety)")
    if re.search(r"\bAudio\.(?:sink|source)\.(?:audio|ready)\b", line) and not re.search(r"Audio\.(?:sink|source)\?\.", line):
        problems.append(f"{rel}:{lineno}: unguarded Audio.sink/source member access (use ?. because default PipeWire node is nullable)")
    m_typed = re.match(r"^\s*(?:readonly\s+)?property\s+(?:int|real|double|bool|string)\s+\w+\s*:\s*(.+)$", line)
    if m_typed:
        expr = m_typed.group(1).strip()
        if (
            "?." in expr
            and "??" not in expr
            and "||" not in expr
            and not re.search(r"\s\?\s", expr)
            and not re.search(r"===|!==|<=|>=|[<>]|!!|\b(?:Math|Number|String|Boolean|isFinite)\b|\.", expr.split("?.", 1)[0])
            and not re.search(r"===|!==|<=|>=|\?", expr.split("?.", 1)[1])
        ):
            problems.append(f"{rel}:{lineno}: typed property bound to optional chain without ?? fallback (may assign undefined)")
    return problems


def _lint_static_hygiene(qs: Path, qml: dict[Path, str], js: dict[Path, str]) -> list[str]:
    problems: list[str] = []
    for path, txt in {**qml, **js}.items():
        rel = path.relative_to(qs).as_posix()
        for lineno, line in enumerate(txt.splitlines(), 1):
            if re.search(r"\bconsole\.(log|debug|info)\b", line):
                problems.append(f"{rel}:{lineno}: debug logging left in QML/JS")
            if re.search(r"\bfunction\s+(eval|arguments)\s*\(", line):
                problems.append(f"{rel}:{lineno}: illegal QML method name (reserved in strict JS/QML)")
            if re.search(r"\.(matchAll|replaceAll|findLast|findLastIndex|toSorted|toReversed)\(|Object\.(fromEntries|hasOwn)|structuredClone\(", line):
                problems.append(f"{rel}:{lineno}: ES2020+ JS API unsupported by Qt V4 engine")
            if path.suffix == ".qml":
                problems.extend(_lint_qml_line(path, rel, lineno, line))
    return problems


def _run_qmllint(qs: Path, qmllint: str) -> list[str]:
    problems: list[str] = []
    tmp = Path(tempfile.mkdtemp(prefix="qmllint-"))
    try:
        dst = tmp / "quickshell"
        shutil.copytree(qs, dst)
        dirs = [dst] + sorted(p for p in dst.rglob("*") if p.is_dir() and p.name not in ("icons", "shaders"))
        for d in dirs:
            entries = [
                f"{'singleton ' if SINGLETON_RE.search(f.read_text(encoding='utf-8')) else ''}{f.stem} 1.0 {f.name}"
                for f in sorted(d.glob("*.qml"))
            ]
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


def check_lint(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    qml, js = load_qs(qs)
    problems = _lint_static_hygiene(qs, qml, js)
    qmllint = find_qmllint()
    if qmllint:
        problems.extend(_run_qmllint(qs, qmllint))
    return problems


# --- refs --------------------------------------------------------------------


def _collect_owners(qml: dict[Path, str], js: dict[Path, str]) -> dict[str, tuple[Path, set[str]]]:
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
    return owners


def _check_member_refs(qs: Path, sources: dict[Path, str], owners: dict[str, tuple[Path, set[str]]]) -> list[str]:
    problems, checked = [], 0
    for path, text in sources.items():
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
    return problems


def _check_icon_refs(qs: Path, qml: dict[Path, str]) -> list[str]:
    known = {name for _, name in line_icons(qs)}
    problems, icon_checked = [], 0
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


def check_refs(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    qml, js = load_qs(qs)
    owners = _collect_owners(qml, js)
    return _check_member_refs(qs, {**qml, **js}, owners) + _check_icon_refs(qs, qml)


# --- seam (Hyprland <-> Quickshell control plane) ----------------------------


def _brace_block(text: str, open_pos: int) -> str:
    depth, i = 1, open_pos
    while depth and i < len(text):
        depth += {"{": 1, "}": -1}.get(text[i], 0)
        i += 1
    return text[open_pos:i]


def _qml_global_shortcuts(qml: dict[Path, str]) -> set[str]:
    names: set[str] = set()
    for text in qml.values():
        for m in re.finditer(r"\bVariants\s*\{", text):
            block = _brace_block(text, m.end())
            if "GlobalShortcut" not in block:
                continue
            mm = re.search(r"\bmodel:\s*\[([^\]]*)\]", block, re.S)
            if not mm:
                continue
            body = mm.group(1)
            obj_names = re.findall(r'\bname:\s*"([^"]+)"', body)
            names.update(obj_names if obj_names else re.findall(r'"([^"]+)"', body))
        for m in re.finditer(r"\bGlobalShortcut\s*\{", text):
            block = _brace_block(text, m.end())
            nm = re.search(r'\bname:\s*"([^"]+)"', block)
            if nm:
                names.add(nm.group(1))
    return names


def _seam_global_shortcuts(repo: Path, qml: dict[Path, str]) -> tuple[list[str], int]:
    qml_shortcuts = _qml_global_shortcuts(qml)
    binds_txt = (repo / "home/.config/hypr/hyprland/binds.lua").read_text(encoding="utf-8")
    lua_shortcuts = set(re.findall(r'\bpanel\("([^"]+)"\)', binds_txt))
    lua_shortcuts.update(re.findall(r'hl\.dsp\.global\("shell:([^"]+)"\)', binds_txt))
    problems = [f"binds.lua: GlobalShortcut 'shell:{name}' has no handler in quickshell" for name in sorted(lua_shortcuts - qml_shortcuts)]
    problems.extend(f"quickshell: GlobalShortcut 'shell:{name}' is never bound in binds.lua" for name in sorted(qml_shortcuts - lua_shortcuts))
    return problems, len(lua_shortcuts)


def _seam_bind_descriptions(repo: Path, qs: Path, qml: dict[Path, str]) -> list[str]:
    if not shutil.which("lua"):
        return []
    problems: list[str] = []
    tmp = tempfile.mkdtemp(prefix="seam-hypr-")
    try:
        env = {**os.environ, "HOME": tmp, "XDG_CONFIG_HOME": str(Path(tmp) / ".config")}
        (Path(tmp) / ".config/hypr").mkdir(parents=True, exist_ok=True)
        res = subprocess.run(
            ["lua", str(repo / "tests/tools/hypr_check.lua"), str(repo), "--dump-binds"],
            capture_output=True,
            text=True,
            env=env,
        )
        if res.returncode != 0:
            return [f"hypr_check.lua --dump-binds failed: {res.stderr.strip()}"]
        known_binds = {line.strip() for line in res.stdout.splitlines() if line.strip()}
        for path, text in qml.items():
            rel = path.relative_to(qs).as_posix()
            refs = [m.group(1) for m in re.finditer(r'\b(?:bind:\s*|chordFor\(|desc\s*===\s*)"([^"]+: [^"]+)"', text)]
            if path.name == "KeysPane.qml":
                am = re.search(r"actionIcons:\s*\(\{([^}]*)\}\)", text, re.S)
                if am:
                    refs.extend(re.findall(r'"([^"]+: [^"]+)":', am.group(1)))
            for desc in refs:
                if desc not in known_binds:
                    problems.append(f'{rel}: bind description "{desc}" is not registered by hyprland/binds.lua')
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return problems


def _hypr_module_exports(repo: Path) -> dict[str, set[str]]:
    hypr_mods: dict[str, set[str]] = {}
    for lp in (repo / "home/.config/hypr/hyprland").glob("*.lua"):
        txt = lp.read_text(encoding="utf-8")
        exports = {a or b for a, b in re.findall(r"(?:function\s+M\.(\w+)|\bM\.(\w+)\s*=)", txt)}
        ret = re.search(r"return\s*\{([^}]*)\}\s*$", txt)
        if ret:
            exports.update(re.findall(r"\b(\w+)\s*=", ret.group(1)))
        hypr_mods[lp.stem] = exports
    return hypr_mods


def _check_lua_ref(rel: str, mod: str, fn: str, hypr_mods: dict[str, set[str]]) -> str | None:
    if mod not in hypr_mods:
        return f"{rel}: require('hyprland.{mod}') does not exist"
    if fn not in hypr_mods[mod]:
        return f"{rel}: hyprland.{mod}.{fn} is not exported"
    return None


def _seam_lua_evals(repo: Path) -> tuple[list[str], int]:
    hypr_mods = _hypr_module_exports(repo)
    problems: list[str] = []
    for path in repo_files(repo):
        rel = path.relative_to(repo).as_posix()
        if rel.startswith("tests/") or (txt := read_text(path)) is None:
            continue
        for mod, fn in re.findall(r'require\(\\?["\']hyprland\.(\w+)\\?["\']\)\.(\w+)', txt):
            if err := _check_lua_ref(rel, mod, fn, hypr_mods):
                problems.append(err)
        for m in re.finditer(r'local\s+(\w+)\s*=\s*require\(\\?["\']hyprland\.(\w+)\\?["\']\)([^\n]*)', txt):
            alias, mod, tail = m.group(1), m.group(2), m.group(3)
            if mod not in hypr_mods:
                problems.append(f"{rel}: require('hyprland.{mod}') does not exist")
                continue
            for fn in re.findall(rf"\b{re.escape(alias)}\.(\w+)\(", tail):
                if err := _check_lua_ref(rel, mod, fn, hypr_mods):
                    problems.append(err)
    return problems, len(hypr_mods)


def _seam_hal_ipc(repo: Path, qs: Path, qml: dict[Path, str]) -> tuple[list[str], int]:
    hal_ipc_txt = qml.get(qs / "HalIpc.qml", "")
    ipc_handlers: set[str] = set()
    for m in re.finditer(r"\bIpcHandler\s*\{", hal_ipc_txt):
        block = _brace_block(hal_ipc_txt, m.end())
        if re.search(r'\btarget:\s*"hal"', block):
            ipc_handlers.update(re.findall(r"^\s*function\s+(\w+)\s*\(", block, re.M))
    hal_sources = [repo / "home/.local/bin/hal"]
    hal_pkg = repo / "home/.local/lib/hal"
    if hal_pkg.is_dir():
        hal_sources.extend(sorted(hal_pkg.rglob("*.py")))
    hal_calls = {
        fn
        for src in hal_sources
        if src.is_file()
        for fn in re.findall(r'\bqs_hal\(\s*"([^"]+)"', read_text(src) or "")
    }
    problems = [f"hal: qs_hal('{fn}') has no matching handler in HalIpc.qml" for fn in sorted(hal_calls - ipc_handlers)]
    problems.extend(f"HalIpc.qml: IpcHandler function '{fn}' is never called via qs_hal()" for fn in sorted(ipc_handlers - hal_calls))
    return problems, len(ipc_handlers)


def check_seam(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    qml, _ = load_qs(qs)
    p_shortcuts, n_shortcuts = _seam_global_shortcuts(repo, qml)
    p_binds = _seam_bind_descriptions(repo, qs, qml)
    p_lua, n_mods = _seam_lua_evals(repo)
    p_ipc, n_ipc = _seam_hal_ipc(repo, qs, qml)
    print(f"checked {n_shortcuts} GlobalShortcuts, {n_mods} Hyprland Lua modules, and {n_ipc} HalIpc handlers")
    return p_shortcuts + p_binds + p_lua + p_ipc


# --- dead --------------------------------------------------------------------


def _dead_singleton_members(repo: Path, qml: dict[Path, str], qs_all: dict[Path, str]) -> list[str]:
    problems: list[str] = []
    for path, txt in qml.items():
        if not SINGLETON_RE.search(txt):
            continue
        sname, rel = path.stem, path.relative_to(repo).as_posix()
        other_qs = "\n".join(ot for op, ot in qs_all.items() if op != path)
        in_conn, depth = False, 0
        lines = txt.splitlines()
        for lineno, line in enumerate(lines, 1):
            if re.search(r"\bConnections\s*\{", line):
                in_conn, depth = True, line.count("{") - line.count("}")
                continue
            if in_conn:
                depth += line.count("{") - line.count("}")
                in_conn = depth > 0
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
    return problems


def _dead_icons_and_scripts(repo: Path, qs: Path, qs_all: dict[Path, str], non_test: dict[Path, str]) -> list[str]:
    problems: list[str] = []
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

    for bf in sorted((repo / "home/.local/bin").iterdir()):
        if not bf.is_file() or bf.name in STANDALONE_BINS:
            continue
        pat = re.compile(rf"(?<![\w-]){re.escape(bf.name)}(?![\w-])")
        if not any(pat.search(t) for op, t in non_test.items() if op != bf):
            problems.append(f"{bf.relative_to(repo)}: unreferenced script")
    return problems


def _dead_shell_libs_and_ui(repo: Path, non_test: dict[Path, str]) -> list[str]:
    problems: list[str] = []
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

    ui_sh_tpl = repo / "home/.config/ui/templates/ui.sh"
    if ui_sh_tpl.is_file():
        other = "\n".join(ot for op, ot in non_test.items() if op not in (ui_sh_tpl, repo / "home/.config/ui/ui.sh"))
        for lineno, line in enumerate(ui_sh_tpl.read_text(encoding="utf-8").splitlines(), 1):
            m = re.match(r"^(UI_[A-Z0-9_]+)=", line)
            if m and m.group(1) not in other:
                problems.append(f"{ui_sh_tpl.relative_to(repo)}:{lineno}: unused template variable '{m.group(1)}'")
    return problems


def check_dead(repo: Path) -> list[str]:
    qs = repo / "home/.config/quickshell"
    non_test = {
        p: txt
        for p in repo_files(repo)
        if not p.relative_to(repo).as_posix().startswith("tests/") and (txt := read_text(p)) is not None
    }
    qml, js = load_qs(qs)
    qs_all = {**qml, **js}
    problems = [
        f"{p.relative_to(repo)}: unused QML component '{p.stem}'"
        for p in qml
        if p.stem != "shell" and not any(re.search(rf"\b{re.escape(p.stem)}\b", t) for op, t in qs_all.items() if op != p)
    ]
    problems.extend(
        f"{p.relative_to(repo)}: unused JS module '{p.name}'"
        for p in js
        if not any(p.name in t for op, t in qs_all.items() if op != p)
    )
    problems.extend(_dead_singleton_members(repo, qml, qs_all))
    problems.extend(_dead_icons_and_scripts(repo, qs, qs_all, non_test))
    problems.extend(_dead_shell_libs_and_ui(repo, non_test))
    return problems


CHECKS = {
    "lint": check_lint,
    "refs": check_refs,
    "seam": check_seam,
    "dead": check_dead,
}


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in CHECKS:
        sys.exit("usage: qml_check.py <lint|refs|seam|dead> REPO")
    problems = CHECKS[sys.argv[1]](Path(sys.argv[2]).resolve())
    if problems:
        sys.exit("\n".join(sorted(set(problems))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
