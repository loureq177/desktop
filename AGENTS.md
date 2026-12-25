# `hal` Agent Guide

Update [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) when changing module boundaries, IPC seams (`HalIpc.qml` / `qs_hal`), or subsystems (also holds the 3-repo map).

## Repo & Sources of Truth

- Live shell is stowed from `~/.local/share/hal/home`; develop in `~/Projects/hal` (never edit `~/.local/share/hal` directly).
- Keep `hal` hardware-portable: gate machine-specific behavior on runtime detection so it no-ops elsewhere.
- Edit `home/.config/ui/` (`apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`apply-apps`), never rendered outputs.

## Shell UX

- **Keyboard-first**: every control works without a pointer; align single-letter hotkeys with visible labels and check against `H/J/K/L`, `O`, sliders, and header chips.
- **Direct manipulation**: edit inline rather than via modal forms.
- **Visual restraint**: compose from `home/.config/quickshell/widgets/` and `Theme.*`.

## Runtime Gotchas

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so typing preserves bindings; use `CommandRunner` instead of mutating a running `Process`.
- **Hyprland Lua**: guard nullable/expired userdata (`ws`, `ws.id`, `ws.monitor`, `win`, `win.workspace`, `type(win.at) == "table"`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Verify

- Run `./tests/run` before pushing.
- For QML/visual changes, run live (`qs -p <repo>/home/.config/quickshell/shell.qml` with `quickshell.service` stopped), capture with `grim`, inspect the pixels, and restart `quickshell.service`.
