# `hal` Architecture

A 1-page map of `hal`'s subsystems, IPC seams, and source-of-truth files. Update this file whenever module boundaries or contracts change.

## 3-Repo Boundary

| Repo | Visibility | Owns |
| --- | --- | --- |
| `hal` | Public | Standalone Arch shell: Hyprland Lua config, Quickshell UI, `hal` CLI/MCP, user scripts/units, portable installer & `/etc` |
| `.files` | Private | Cross-machine dev env (`zsh`, `nvim`, `yazi`, Ghostty base config, Git config, agent configs) |
| `FreshArchLinux` | Private | Machine-specific Legion S7 boot/hardware provisioner (`kexec`, UKI, `bedtime`, `legion-backlight`, `hypr/local.lua`) |

## Subsystems

### 1. Compositor (`home/.config/hypr/`)
- `hyprland.lua`: entry point; loads `ui.lua`, `apps.lua`, `settings.lua`, `displays.lua`, and optional machine-local `local.lua`.
- `hyprland/look.lua`: animations, gaps, borders, window/layer rules, lone-window (`fill_single`) rules.
- `hyprland/binds.lua`: keyboard/mouse binds; routes shell actions through `hl.dsp.global("shell:<name>")` and Lua helpers.
- `hyprland/workspaces.lua` (+ `hyprland/layout.lua`): dynamic per-monitor workspace rows, display topology & geometry validation, lid/dock wake, focus/throw, drag-edge carry.
- `hyprland/specials.lua`: special workspace show/hide/toggle and window-routing rules.
- `hyprland/util.lua` (+ `hyprland/focus.lua`): shared helpers (`set_bar_position`, `focus_dim`, cursor/monitor queries) and window focus/tab-cycling orchestration.

### 2. Shell UI (`home/.config/quickshell/`)
- `shell.qml`: root loader assembling views and singletons.
- **State singletons & models**: `Theme.qml`, `Prefs.qml`, `Panels.qml`, `Hypr.qml`, `Audio.qml` (+ `AudioModel.js`), `Battery.qml`, `Brightness.qml`, `Modes.qml` (+ `NightLightModel.js`), `Notifications.qml` (+ `NotificationModel.js`), `Settings.qml` (+ `SettingsModel.js`, `SettingsSchema.js`), `Commands.qml`, `Keybinds.qml`, `System.qml`, `Weather.qml` (+ `WeatherModel.js`).
- **IPC seam**: `HalIpc.qml` (+ `HalIpcModel.js`, `IpcHandler { target: "hal" }`) is the single JSON RPC surface between external callers (`hal`) and Quickshell state/actions.
- **Primitives**: `widgets/` (`CommandRunner`, `Drawer`, `GradientRing`, `SectionDivider`, `SelectList`, `LineIcon`, `StyledText`, etc.) and `views/bar/` (`BarLit`, `BarPill`, `BarTip`, `BarLeaving`, `BatteryIcon`, `BarMonoIcon`) — views must compose from these rather than hand-rolling controls or raw `Process` mutations.
- **Views**: `views/` (`Bar`, `ActionsDrawer`, `LockScreen`, `Screensaver`, `LookView`, `NotificationCenter`, `NotificationToasts`, `Osd`, `PowerView`, `RecordOverlay`, `SpecialOverlay`, `WeatherView`, `launcher/*`, `actionmenu/*`).

### 3. CLI, MCP & User Scripts (`home/.local/bin/`, `home/.local/lib/`)
- `home/.local/bin/hal` + `home/.local/lib/hal/` (`ipc`, `ops_shell`, `ops_wm`, `ops_sys`, `mcp`, `spec`, `help_fmt`, `fmt`, `completions`, `cli`): unified JSON-first CLI, MCP stdio server (`hal mcp`), live inspection (`state`, `health`, `events`), and shell/compositor control.
- `home/.local/bin/shell-debug` + `home/.local/lib/dotfiles/shell_debug_{parsers,store}.py`: locked JSONL/summary runtime error tracker.
- `home/.local/bin/apply-ui` & `home/.local/bin/apply-apps`: single-source-of-truth config renderers.
- Feature scripts: `screenshot`, `record-screen` (+ `record-audio.sh`, `record-portal.py`, `webcam-overlay.py`), `dictation` (+ `dictation-model.py`), `ocr`, `clipboard`, `timer`, `wallpaper`, `network`, `wifi`, `cloud-drive`, `default-apps`, `sysupdate`, `sysclean`.

### 4. Architecture Decision Records (`docs/adr/`)
- [0001-cli-mcp-package.md](./adr/0001-cli-mcp-package.md) — `hal` CLI/MCP stdlib package & security boundary.
- [0002-special-workspaces.md](./adr/0002-special-workspaces.md) — Special workspaces product options (`HAL-111`).
- [0003-settings-simplification.md](./adr/0003-settings-simplification.md) — Settings layout & backend split (`HAL-61`/`HAL-77`).

### 5. Single Sources of Truth
| Source | Renderer | Rendered outputs |
| --- | --- | --- |
| `home/.config/ui/ui.toml` + `themes/*.toml` | `apply-ui` | `quickshell/ui.json`, `hypr/ui.lua`, `ui/ui.sh`, `gtk-{3,4}.0/gtk.css`, `qt6ct/*`, `ghostty/ui.conf`, `git/delta-ui.conf`, `nvim/after/plugin/ui.lua`, `hypr/hyprtoolkit.conf` |
| `home/.config/apps/catalog.toml` + `~/.config/apps/apps.toml` | `apply-apps` | `~/.config/apps/apps.lua`, `~/.config/apps/apps.json`, `~/.config/hyprland-mimeapps.list` |
| `~/.config/quickshell/prefs.json` | `Prefs.qml` | Bar/UI preferences |

### 6. Verification (`tests/`)
- `tests/run`: parallel Bats runner (`static.bats`, `consistency.bats`, `unit.bats`, `hooks.bats`) with isolated temporary `HOME`.
- `tests/tools/qml_check.py`: `qmllint` + hygiene (`lint`), singleton/icon refs (`refs`), Hyprland↔Quickshell↔`hal` contracts (`seam`), and dead code (`dead`).
- `tests/tools/apps_check.py`: catalog schema & `apply-apps` render consistency; `tests/tools/hypr_check.lua` (+ `hypr_mock.lua`): Hyprland Lua verification.
