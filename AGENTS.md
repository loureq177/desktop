# `hal` Agent Guide

Update [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) when changing module boundaries, IPC seams (`HalIpc.qml` / `qs_hal`), or subsystems (also holds the 3-repo map).

## Repo & Sources of Truth

- Live shell is stowed from `~/.local/share/hal/home`; develop in `~/Projects/hal` (never edit `~/.local/share/hal` directly).
- Keep `hal` hardware-portable: gate machine-specific behavior on runtime detection so it no-ops elsewhere.
- Edit `home/.config/ui/` (`hal apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`hal apply-apps`), never rendered outputs.

## Shell UX

- **Keyboard-first**: every control works without a pointer; align single-letter hotkeys with visible labels and check against `H/J/K/L`, `O`, sliders, and header chips.
- **Direct manipulation**: edit inline rather than via modal forms.
- **Visual restraint**: compose from `home/.config/quickshell/widgets/` and `Theme.*`.

## Runtime Gotchas

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so typing preserves bindings; use `CommandRunner` instead of mutating a running `Process`.
- **Hyprland Lua**: guard nullable/expired userdata (`ws`, `ws.id`, `ws.monitor`, `win`, `win.workspace`, `type(win.at) == "table"`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Verify

- Run `./tests/run` before pushing, then verify live by using the new code and trying to break it.
- For QML/visual changes, capture PR before/after screenshots and recordings inside `./tests/sandbox -- ...` (isolated headless Hyprland + Quickshell with synthetic clipboard, weather, apps, and network fixtures) and inspect the pixels. Never upload live desktop captures (`grim`, `hal_capture`, `wf-recorder`) from the real session to public PRs, issues, or gists.
- In PR live-test instructions for contributors: always start with `gh pr checkout <PR>`. Standalone CLI changes can run `./home/.local/bin/hal <cmd>` or `./home/.local/libexec/hal/<cmd>` directly; anything invoked by Quickshell, Hyprland, or systemd must temporarily swap stow from the contributor's live install (`LIVE=$(realpath "$(dirname "$(readlink -f ~/.local/bin/hal)")/../../..")`, `[ "$LIVE" != "$PWD" ] && stow -D -t ~ -d "$LIVE" home && stow -R -t ~ home`, `hal reload all`).
