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
- `hyprland/workspaces.lua`: dynamic per-monitor workspace rows, display topology, lid/dock wake, focus/throw, drag-edge carry.
- `hyprland/specials.lua`: special workspace show/hide/toggle and window-routing rules.
- `hyprland/util.lua`: shared helpers (`set_bar_position`, `focus_dim`, cursor/monitor queries).

### 2. Shell UI (`home/.config/quickshell/`)
- `shell.qml`: root loader assembling views and singletons.
- **State singletons**: `Theme.qml`, `Prefs.qml`, `Panels.qml`, `Hypr.qml`, `Audio.qml`, `Battery.qml`, `Brightness.qml`, `Modes.qml`, `Notifications.qml`, `Settings.qml`, `Commands.qml`, `Keybinds.qml`, `System.qml`, `Weather.qml`.
- **IPC seam**: `HalIpc.qml` (`IpcHandler { target: "hal" }`) is the single JSON RPC surface between external callers (`hal`) and Quickshell state/actions.
- **Primitives**: `widgets/` (`CommandRunner`, `Drawer`, `SectionDivider`, `SelectList`, `LineIcon`, `StyledText`, etc.) — views must compose from these rather than hand-rolling controls or raw `Process` mutations.
- **Views**: `views/` (`Bar`, `ActionsDrawer`, `LockScreen`, `Screensaver`, `LookView`, `NotificationCenter`, `NotificationToasts`, `Osd`, `PowerView`, `RecordOverlay`, `SpecialOverlay`, `WeatherView`, `launcher/*`, `actionmenu/*`).

### 3. CLI, MCP & User Scripts (`home/.local/bin/`, `home/.local/lib/`, `home/.local/libexec/hal/`)
- `home/.local/bin/`: only `hal` (thin bash dispatcher) and `prime-run` (GPU launch wrapper) sit on `PATH`.
- `home/.local/lib/hal/`: modular Python CLI package (`ipc`, `health`, `hypr`, `shell`, `system`, `fmt`, `help`, `cli`) plus decoupled, self-steering FastMCP stdio server (`mcp_server`, run via pinned `uv` venv at `~/.local/share/hal/mcp-venv`).
- `home/.local/libexec/hal/`: 25 standalone tools and session helpers dispatched by `hal <cmd>` or invoked directly by Quickshell (`Commands.libexec`), Hyprland, and systemd (`apply-ui`, `apply-apps`, `screenshot`, `record-screen`, `dictation`, `ocr`, `clipboard`, `timer`, `wallpaper`, `network`, `wifi`, `cloud-drive`, `default-apps`, `shell-debug`, `sysupdate`, `sysclean`, `webapp`, `lock-screen`, `screensaver`, `awake-toggle`, `battery-care`, `check-updates`, `appimage-sync`, `bt-agent`, `oom-notify`).
- `home/.local/lib/dotfiles/`: shared shell/Python helpers (`common.sh`, `tasks.sh`, `capture.sh`, `pkgbuilds.sh`, `audio-devices.py`, `dictation-model.py`, `record-portal.py`, `webcam-overlay.py`).

### 4. Single Sources of Truth
| Source | Renderer | Rendered outputs |
| --- | --- | --- |
| `home/.config/ui/ui.toml` + `themes/*.toml` | `apply-ui` | `quickshell/ui.json`, `hypr/ui.lua`, `ui/ui.sh`, `gtk-{3,4}.0/gtk.css`, `qt6ct/*`, `ghostty/ui.conf`, `git/delta-ui.conf`, `nvim/after/plugin/ui.lua`, `hypr/hyprtoolkit.conf` |
| `home/.config/apps/catalog.toml` + `~/.config/apps/apps.toml` | `apply-apps` | `~/.config/apps/apps.lua`, `~/.config/apps/apps.json`, `~/.config/hyprland-mimeapps.list` |
| `~/.config/quickshell/prefs.json` | `Prefs.qml` | Bar/UI preferences |

### 5. Verification (`tests/`)
- `tests/run`: parallel Bats runner (`static.bats`, `consistency.bats`, `unit.bats`, `hooks.bats`) with isolated temporary `HOME`.
- `tests/sandbox`: isolated headless Hyprland + Quickshell runner (`unshare` PID/net namespaces, private D-Bus, synthetic clipboard/weather/apps/radio fixtures) for sanitized PR screenshots and recordings.
- `tests/tools/qml_check.py`: `qmllint` + hygiene (`lint`), singleton/icon refs (`refs`), Hyprland↔Quickshell↔`hal` contracts (`seam`), dead code (`dead`), and catalog (`apps`).
