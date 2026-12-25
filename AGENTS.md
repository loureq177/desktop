# `hal` Agent Guide

Read and update [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) when changing module boundaries, IPC seams (`HalIpc.qml` / `qs_hal`), or subsystems.

## Repo Boundaries & Sources of Truth

- `~/Projects/hal/home` is stowed live into `~`.
- **`hal`** (public): standalone Arch shell (Hyprland + Quickshell). Gate hardware-specific behavior on runtime detection so it degrades to a no-op elsewhere.
- **`.files`** (private): cross-machine dev env (`zsh`, `nvim`, `yazi`, agent config).
- **`FreshArchLinux`** (private): Legion S7 hardware/boot provisioner (`hypr/local.lua`, `kexec`, `bedtime`, `legion-backlight`).
- Edit `home/.config/ui/` (`apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`apply-apps`) rather than rendered outputs.

## Shell UX

- **Keyboard reachability**: every control works without a pointer; verify single-letter hotkeys against `H/J/K/L`, `O`, sliders, and header chips, aligning letters with visible labels.
- **Direct manipulation**: edit layout, order, and values inline rather than through modal forms.
- **Visual restraint**: keep surfaces calm and compose from `home/.config/quickshell/widgets/` and `Theme.*` tokens.

## Runtime Gotchas

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so typing preserves bindings; use `CommandRunner` instead of mutating a running `Process`.
- **Hyprland Lua**: guard nullable/expired userdata (`ws`, `ws.id`, `ws.monitor`, `win`, `win.workspace`, `type(win.at) == "table"`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Tests

Run `./tests/run` before pushing.
