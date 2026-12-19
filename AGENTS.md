# Repository Engineering Guide (`desktop`)

This repository defines a minimalistic Arch Linux desktop (~23k LOC: Hyprland Lua, Quickshell QML/JS, UI theme templates, systemd user units, and helper scripts). Every change—human or AI—must preserve simplicity, consistency, and zero regressions.

## Verification

Every change must be verified with **both** automated code checks and **live verification** before it is considered complete.

### 1. Code & Static Tests

Run the full test suite:

```sh
./tests/run
```

`./tests/run` (also enforced in `.githooks/pre-commit` and CI) runs zero-tolerance checks across the whole repo:
- Full Qt6 `qmllint` typecheck (with generated `qmldir` for singletons) and QML hygiene
- Dead-code detection (QML/JS components, singleton members, `LineIcons.js`, IPC handlers, bin scripts, shell libs, UI templates)
- Hyprland Lua execution (`hypr_check.lua`: no duplicate binds, no shadowed window rules) and `lua-language-server`
- Strict `ruff` (`F,B,E4,E7,E9,W,UP,SIM`) across all Python files and scripts
- `shellcheck`, locale-safe `EPOCHREALTIME`, systemd unit & drop-in verification, `stow`, and `apply-ui` / `apply-apps` sync
- JS, Python, and shell unit tests (`tests/unit.bats`)

### 2. Live Verification (Required for Behavioral & UI Changes)

Static tests cannot catch visual drift, QML binding loops, layout clipping, animation jank, or runtime integration bugs. Whenever running on a live Hyprland session:
- **Hyprland (`home/.config/hypr/`)**: Reload or evaluate live (`hyprctl reload`), verify `hyprctl configerrors` is empty, and inspect real compositor state (`hyprctl binds -j`, `hyprctl clients -j`, `hyprctl monitors -j`, `hyprctl activewindow -j`).
- **Quickshell (`home/.config/quickshell/` & `home/.config/ui/`)**: Exercise the modified panel/view/control live (e.g. `hyprctl eval 'hl.dispatch(hl.dsp.global("shell:<name>"))'` or `qs ipc call <target> <fn>`), check `journalctl --user -u quickshell.service -n 50 --no-pager` for zero QML/JS runtime errors or binding loops, and capture/inspect a screenshot (`grim`) for visual/layout changes.
- **CLI & Services (`home/.local/bin/`, `home/.config/systemd/user/`)**: Execute the changed command end-to-end (using isolated `XDG_*`/`TMPDIR` paths for mutating scripts when appropriate) and check `systemctl --user list-units --failed` is clean.
- **Leave the session clean**: Close any panels/windows opened during testing and restore temporary settings before finishing.

## Architecture Boundaries

- `home/.config/quickshell/` — Shell singletons, `views/`, `views/launcher/`, `views/actionmenu/`, and reusable `widgets/`.
- `home/.config/hypr/` — Modular Hyprland Lua config (`hyprland.lua` loads `hyprland/*.lua` in strict dependency order; `local.lua` is machine-local and gitignored).
- `home/.config/ui/` — Single source of truth for colors, fonts, spacing, and rounding (`ui.toml`, `themes/*.toml`, `templates/*`). Never hand-edit rendered outputs without updating their template and running `XDG_CONFIG_HOME="$PWD/home/.config" home/.local/bin/apply-ui --no-reload`.
- `home/.config/apps/catalog.toml` — Browser and special-workspace app catalog rendered by `home/.local/bin/apply-apps`.
- `home/.local/bin/` & `home/.local/lib/dotfiles/` — User scripts and shared Bash/Python libraries.
- `home/.config/systemd/user/` — Session services (`WantedBy=hyprland-session.target`, `PartOf=hyprland-session.target`) and timers.

## Hard Invariants

### Quickshell (QML / JS)
1. **Theme tokens only**: Never hardcode hex colors or `bezierCurve` arrays outside `Theme.qml` (use `Theme.*`, `Theme.easeOutQuint`).
2. **Reuse existing widgets first**: Check `widgets/` (`ListRow`, `IconButton`, `TextButton`, `WheelScroll`, `WheelSteps`, `HoverSelect`, `Confirm`, `Drawer`, `StandbyWindow`, `EmptyState`, `ErrorBanner`, `Toggle`, `LineIcon`) before adding new ones.
3. **Never put declarative bindings on editable inputs**: Sync `TextEdit.text` / `TextInput.text` imperatively on selection change so user edits don't break bindings.
4. **Single-flight / queue every `Process`**: Never mutate `proc.command` and set `proc.running = true` while already running without queuing or cancelling cleanly.
5. **Respect XDG & shared paths**: Use `Commands.bin` instead of `HOME + "/.local/bin"`, and check `XDG_CONFIG_HOME` before `HOME + "/.config"`.
6. **No `id` shadowing properties**, **no dead code**, **no unused imports**, and **no `console.log`/`debug`/`info`**.

### Hyprland Lua (`home/.config/hypr/`)
1. **Guard every nullable API return**: `hl.get_active_workspace()`, `ws.monitor`, `hl.get_cursor_pos()`, `hl.get_active_window()`, and `hl.get_monitor_*()` can return `nil`.
2. **Window rule order**: Catch-all rules (`match = { class = ".*" }`) must come **before** specific rules that set the same property.
3. **Close every OS handle** (`io.open` / `io.popen`) and **bound recursion** on `hl.dispatch`.

### Shell & Python
1. **Strict mode**: `set -euo pipefail` in bash (`set -eu` in POSIX sh), pass `shellcheck -S warning`, register `EXIT` traps for temp files/locks/children (`|| true`).
2. **Locale-safe timestamps**: Always use `${EPOCHREALTIME/[.,]/}` (never `${EPOCHREALTIME/./}`).
3. **Symlink-safe discovery**: Use `find -L` or `-xtype f` under stowed dirs.
4. **Absolute paths** in systemd units and `.service.d/*.conf` drop-ins (`/usr/bin/...` or `%h/.local/bin/...`).
5. **Python**: Pass strict `ruff`, gate ANSI codes on `sys.stdout.isatty()`, and add unit tests in `tests/tools/unit_py.py` (or `unit_js.mjs` / `hypr_check.lua`).

## Commit Convention (Enforced by `.githooks/commit-msg`)

- Format: `area: concise lowercase description` (max 72 chars, no trailing period), blank line before optional body, no AI attribution trailers.
