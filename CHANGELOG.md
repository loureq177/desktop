# Changelog

All notable changes to `hal` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### CLI & MCP
- `hal update` (`sysupdate`) now updates `hal` itself from `origin/main`, applies only changed stow/system/UI/app/unit targets, reloads live Hyprland and Quickshell configs, and supports `--self`.
- Root `VERSION` file is now the single source of truth read by `hal --version` and `hal mcp`.

### Install & Maintenance
- Added `cliff.toml`, automated GitHub Releases workflow (`.github/workflows/release.yml`), and `scripts/release` helper.
- Added `CONTRIBUTING.md`, `SECURITY.md`, GitHub issue templates, and README Updating/Uninstall guides.

## [0.3.0] - 2026-12-26

### CLI & MCP
- Modularized `hal` into a thin bash dispatcher (`home/.local/bin/hal`), Python CLI package (`home/.local/lib/hal/`), 25 standalone `libexec/hal/` tools, and a decoupled FastMCP stdio server (`hal mcp`).
- Added live zsh completions (`hal completions zsh`) and `hal health` diagnostics covering Hyprland, Lua callbacks, Quickshell IPC, runtime logs, monitor layout, and user systemd units.

### Shell & UI
- Complete Quickshell desktop shell: launcher (apps, `/commands`, clipboard, emoji, keys, settings), bar, actions drawer, unified sound & media drawer, notifications, OSD, weather, lock screen (`WlSessionLock` + PAM), and screensaver.
- Native Quickshell `IdleInhibitor` driven by active audio playback and microphone usage.
- Live theme and accent switcher (`hal apply-ui`) across Quickshell, Hyprland, Ghostty, Neovim, GTK, Qt6, and delta.

### Hyprland & Displays
- Dynamic per-monitor workspace rows, display arrangement/scale settings, and special workspaces configured via `apps.toml` (`hal apply-apps`).

### Media, Capture & System
- Local multilingual dictation with Parakeet v3 (`onnx-asr` + Silero VAD), screen recording with mic/camera overlay, region screenshots with editing, and OCR.
- `hal update` (`sysupdate`) covering Arch packages, Flatpak, firmware, Zsh/Neovim plugins, uv tools, tldr, running `podman-compose` stacks, and `~/.config/sysupdate.d/*.sh` hooks.
