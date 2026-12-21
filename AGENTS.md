# `desktop` Agent Guide

## 3-Repo Boundary & Portability

- **`desktop`** (this repo): public, standalone Arch Linux shell (Hyprland + Quickshell). Must work safely on any Arch laptop or desktop with zero machine-, locale-, or hardware-specific assumptions.
- **`.files`**: private cross-machine terminal/dev environment (`zsh`, `nvim`, `yazi`, agent config; Linux + macOS), optional via `--no-dotfiles`.
- **`FreshArchLinux`**: private Legion S7 hardware/boot provisioner (UKI, `kexec`, `legion-backlight`, `lofree`, `bedtime`, `hypr/local.lua`, personal audio/OCR quirks).

Gate any hardware-specific behavior in `desktop` on runtime detection so it degrades cleanly to a no-op elsewhere. Keep `home/.config/ui/` (`apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`apply-apps`) as single sources of truth rather than hand-editing rendered outputs.

## Shell UX Invariants

1. **100% keyboard reachability**: every interactive control (buttons, toggles, chips, sliders, subview sections, edit modes) must be operable without a pointer. Check single-letter hotkeys against the view's navigation keys (`H/J/K/L`, `O`, sliders, header chips) so none are shadowed, and keep shortcut letters aligned with the visible label.
2. **Direct manipulation over forms**: edit layout, order, and values inline where they live (live grid editing, scrubbing) rather than adding separate modal lists or form subviews.
3. **Visual restraint**: keep surfaces calm and uncluttered—omit decorative borders, ASCII chrome, modal wrappers, redundant telemetry, and instructional hints ("press any key…").
4. **Compose from primitives**: reuse `home/.config/quickshell/widgets/` and `Theme.*` tokens (`Theme.easeOutQuint`) before introducing new controls or curves.
5. **Confirm ambiguous UX**: when an interaction model, shortcut trade-off, or visual design is underspecified, ask a brief question before coding instead of inventing generic UI.

## Runtime Gotchas (Not Caught by `./tests/run`)

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so user typing cannot break bindings; use `CommandRunner` (single-flight/queue/replace) rather than mutating a running `Process`.
- **Hyprland Lua**: guard nullable returns (`get_active_workspace`, `ws.monitor`, `get_active_window`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Verification

Run `./tests/run` (also enforced by `.githooks/pre-commit`; commit format enforced by `.githooks/commit-msg`). Do not push commits unless explicitly asked. For UI or behavioral changes on a live Hyprland session, also verify live:

- Reload/inspect compositor state (`hyprctl reload`, empty `hyprctl configerrors`).
- Exercise modified panels via `qs ipc` or binds, confirm zero QML/JS errors or binding loops in `journalctl --user -u quickshell.service -n 50 --no-pager`, and inspect a `grim` screenshot for visual changes.
- Exercise changed CLI/services end-to-end and leave the session clean (close test panels, restore temporary state).
