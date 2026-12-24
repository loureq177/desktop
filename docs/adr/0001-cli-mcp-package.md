# ADR 0001: `hal` CLI & MCP Package Architecture

- **Status**: Accepted (implemented in `phase-2-cli-ipc-spine`)
- **Tickets**: `HAL-70`, `HAL-93`, `HAL-127`

## Context

`home/.local/bin/hal` grew into a 2,914-line single-file monolith mixing low-level IPC, 26 domain operations, a hand-rolled MCP server, ANSI pretty-printers, help rendering, and zsh completion generation. It also exposed arbitrary `hyprctl eval` over MCP (`hal_system(subsystem="eval")`).

## Decision

1. **Zero-dependency stdlib Python package** under `home/.local/lib/hal/`:
   - `ipc.py`: `HalError`, `qs_hal`, `hypr_json`, `hypr_dispatch`, `hypr_eval`, monitor validation.
   - `ops_shell.py`, `ops_wm.py`, `ops_sys.py`: domain operations grouped by seam.
   - `mcp.py`: JSON-RPC 2.0 stdio MCP server. Arbitrary `hyprctl eval` is removed from MCP; agents use typed tools (`hal_window`, `hal_workspace`, `hal_panel`, `hal_mode`, `hal_audio`, `hal_notifications`, `hal_capture`, `hal_system`).
   - `spec.py`, `help_fmt.py`, `fmt.py`, `completions.py`, `cli.py`: command metadata, help, terminal formatting, zsh completions, and argument dispatch.
   - `home/.local/bin/hal`: thin executable wrapper (<120 LOC).
2. **Contract enforcement**: `tests/tools/qml_check.py seam` verifies every `qs_hal("fn", ...)` call in `home/.local/lib/hal/` matches a handler in `HalIpc.qml`, and `tests/tools/size_budget.json` caps every module at ≤500 LOC.
3. **Standalone scripts vs `hal` subcommands (`HAL-93`)**: User-facing CLI verbs live under `hal <cmd>`. Long-running daemons (`bt-agent`, `oom-notify`, `shell-debug`), Hyprland keybind scripts (`screenshot`, `record-screen`, `dictation`, `ocr`, `clipboard`), and config renderers (`apply-ui`, `apply-apps`) remain in `~/.local/bin` or `~/.local/lib/dotfiles` and are invoked by `hal` rather than reimplemented.
