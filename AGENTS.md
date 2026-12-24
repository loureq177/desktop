# `hal` Agent Guide

Read [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) before modifying cross-cutting code, IPC contracts, or adding modules.

## 3-Repo Boundary & Portability

- **`hal`** (this repo): public, standalone Arch Linux shell (Hyprland + Quickshell) with zero machine-, locale-, or hardware-specific assumptions.
- **`.files`**: private cross-machine terminal/dev environment (`zsh`, `nvim`, `yazi`, agent config; Linux + macOS), optional via `--no-dotfiles`.
- **`FreshArchLinux`**: private Legion S7 hardware/boot provisioner (`kexec`, UKI, `legion-backlight`, `lofree`, `bedtime`, `hypr/local.lua`).

Gate hardware-specific behavior on runtime detection so it degrades cleanly to a no-op elsewhere. Keep `home/.config/ui/` (`apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`apply-apps`) as single sources of truth rather than hand-editing rendered outputs.

## Repo Workflow & Control Gate

`~/Projects/hal/home` is stowed live into `~`. Never commit directly to `main`; work in a dedicated worktree/branch (`fix/...`, `feat/...`, `refactor/...`, one Kaneo ticket per branch) and open PRs via `.github/pull_request_template.md`.

- **CI gates**: `.github/workflows/pr-size.yml` enforces ≤400 changed LOC and ≤12 files (override with `large-pr` label only for intentional monolith splits). Check `gh run list -L 5` before pushing so a broken `main` is fixed first, and never claim CI is green from local tests alone.
- **3-Tier Control Gate** (overrides immediate implementation for Tier 2–3):
  - **Tier 1 (≤250 LOC, 0 new subsystems/deps)**: implement directly in a worktree with live verification proof.
  - **Tier 2 (>250 LOC or multi-file)**: post a 10-line design spec (files touched, module boundaries, LOC budget, trade-offs) and get a quick "go" first.
  - **Tier 3 (new subsystem, external dependency, or UX paradigm)**: get a 1-page ADR in `docs/adr/` approved before coding.
- **IPC & architecture**: every `qs_hal(...)` call in `hal` must match a handler in `HalIpc.qml` (`qml_check.py seam`); extend `HalIpc.qml` or systemd units rather than adding `/run/user` file-polling RPCs. Update `docs/ARCHITECTURE.md` in the same PR whenever module boundaries or IPC seams change.

## Shell UX Invariants

1. **100% keyboard reachability**: every interactive control must work without a pointer; verify single-letter hotkeys against navigation keys (`H/J/K/L`, `O`, sliders, header chips) and align letters with visible labels.
2. **Direct manipulation over forms**: edit layout, order, and values inline where they live rather than adding modal lists or form subviews.
3. **Visual restraint**: keep surfaces calm—omit decorative borders, ASCII chrome, modal wrappers, redundant telemetry, and instructional hints.
4. **Compose from primitives**: reuse `home/.config/quickshell/widgets/` and `Theme.*` tokens (`Theme.easeOutQuint`) before introducing new controls or curves.

## Runtime Gotchas (Not Caught by `./tests/run`)

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so user typing cannot break bindings; use `CommandRunner` rather than mutating a running `Process`.
- **Hyprland Lua**: guard nullable/expired userdata (`ws`, `ws.id`, `ws.monitor`, `win`, `win.workspace`, `type(win.at) == "table"`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Verification

Run `./tests/run` (`.githooks/pre-commit`; commit format `"area: what it does now"` via `.githooks/commit-msg`). For UI or behavioral changes on a live Hyprland session, also verify live and include proof in the PR:

- `hyprctl reload` with empty `hyprctl configerrors`.
- Exercise modified panels via `qs ipc` or binds; confirm zero QML/JS errors or binding loops in `journalctl --user -u quickshell.service -n 50 --no-pager` and `hal health`; inspect a `grim` screenshot for visual changes.
- Exercise changed CLI/services end-to-end and restore temporary state.
