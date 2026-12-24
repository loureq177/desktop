# `hal` Agent Guide

Read [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md) before modifying cross-cutting code, IPC contracts, or adding modules.

## 3-Repo Boundary & Portability

- **`hal`** (this repo): public, standalone Arch Linux shell (Hyprland + Quickshell). Must work safely on any Arch laptop or desktop with zero machine-, locale-, or hardware-specific assumptions.
- **`.files`**: private cross-machine terminal/dev environment (`zsh`, `nvim`, `yazi`, agent config; Linux + macOS), optional via `--no-dotfiles`.
- **`FreshArchLinux`**: private Legion S7 hardware/boot provisioner (UKI, `kexec`, `legion-backlight`, `lofree`, `bedtime`, `hypr/local.lua`, personal audio/OCR quirks).

Gate any hardware-specific behavior in `hal` on runtime detection so it degrades cleanly to a no-op elsewhere. Keep `home/.config/ui/` (`apply-ui --no-reload`) and `home/.config/apps/catalog.toml` (`apply-apps`) as single sources of truth rather than hand-editing rendered outputs.

## PR Workflow & Control Gate

`~/Projects/hal/home` is stowed live into `~`. Never commit directly to `main`.

1. **Worktree + PR**: Every task runs on a dedicated branch/worktree (`fix/...`, `feat/...`, `refactor/...`, one Kaneo ticket per branch) and lands via a GitHub PR (`gh pr create`) using `.github/pull_request_template.md`. Never push or merge to `main` without explicit approval.
   - **PR size budget (enforced by CI `pr-size`)**: keep every PR single-concern, **≤500 changed LOC (add+del) and ≤15 files**. Separate mechanical refactors (file splits, moves, renames) into their own zero-behavior-change PR (labeled `large-pr` if a monolith split exceeds the ceiling) instead of mixing them with bug fixes or features.
   - **Land sequentially, never collapse**: check `gh run list -L 5` before pushing so a broken `main` is fixed first. When work spans multiple phases, finish and land PR #1 (green CI + human review) before opening PR #2 against updated `main`—never collapse multiple phases or unrelated fixes into a single mega-PR.
   - **Honest CI status & clean tests**: never claim a PR is green from local tests alone (wait for CI checks or state CI is pending). Keep tests generic and isolated (no scraped personal titles, PIDs, MACs, cities, or hardware serials; no regex-`eval` tests).
2. **3-Tier Control Gate**:
   - **Tier 1 (Small fix / bug, ≤250 LOC, 0 new subsystems/deps)**: Implement directly in a worktree and open a concise PR with live verification proof.
   - **Tier 2 (Feature / refactor, >250 LOC or multi-file)**: Post a 10-line design spec (files touched, module boundaries, LOC budget, trade-offs) and get a quick "go" before coding.
   - **Tier 3 (New subsystem, external dependency, or UX paradigm)**: Write a 1-page ADR in `docs/adr/` first; no code before the ADR is approved.
3. **Engineering Guardrails**:
   - **Module discipline**: keep modules cohesive and small (split along real boundaries rather than growing monoliths).
   - **IPC contract**: every `qs_hal(...)` call in `hal` must match a handler in `HalIpc.qml` (`qml_check.py seam`). Do not add new ad-hoc `/run/user` file-polling RPCs—extend `HalIpc.qml` or systemd units instead.
   - **Architecture doc**: update `docs/ARCHITECTURE.md` in the same PR whenever module boundaries or IPC seams change.
   - **No AI attribution**: never add `Co-Authored-By`, session links, or agent attribution to commits, PRs, or code.

## Shell UX Invariants

1. **100% keyboard reachability**: every interactive control (buttons, toggles, chips, sliders, subview sections, edit modes) must be operable without a pointer. Check single-letter hotkeys against the view's navigation keys (`H/J/K/L`, `O`, sliders, header chips) so none are shadowed, and keep shortcut letters aligned with the visible label.
2. **Direct manipulation over forms**: edit layout, order, and values inline where they live (live grid editing, scrubbing) rather than adding separate modal lists or form subviews.
3. **Visual restraint**: keep surfaces calm and uncluttered—omit decorative borders, ASCII chrome, modal wrappers, redundant telemetry, and instructional hints ("press any key…").
4. **Compose from primitives**: reuse `home/.config/quickshell/widgets/` and `Theme.*` tokens (`Theme.easeOutQuint`) before introducing new controls or curves.
5. **Confirm ambiguous UX**: when an interaction model, shortcut trade-off, or visual design is underspecified, ask a brief question before coding instead of inventing generic UI.

## Runtime Gotchas (Not Caught by `./tests/run`)

- **QML**: sync editable `TextInput`/`TextEdit` text imperatively so user typing cannot break bindings; use `CommandRunner` (single-flight/queue/replace) rather than mutating a running `Process`.
- **Hyprland Lua**: guard nullable/expired userdata (`ws`, `ws.id`, `ws.monitor`, `win`, `win.workspace`, `type(win.at) == "table"`, `get_cursor_pos`, `get_monitor_*`), close `io.open`/`io.popen` handles, and bound recursive `hl.dispatch`.

## Verification

Run `./tests/run` (enforced by `.githooks/pre-commit`; commit format `"area: what it does now"` enforced by `.githooks/commit-msg`). For UI or behavioral changes on a live Hyprland session, also verify live and paste proof in the PR:

- Reload/inspect compositor state (`hyprctl reload`, empty `hyprctl configerrors`).
- Exercise modified panels via `qs ipc` or binds, confirm zero QML/JS errors or binding loops in `journalctl --user -u quickshell.service -n 50 --no-pager` and `hal health`, and inspect a `grim` screenshot for visual changes.
- Exercise changed CLI/services end-to-end and leave the session clean (close test panels, restore temporary state).
