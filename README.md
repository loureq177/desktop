# hal

I created **hal** because I wanted full control over user space, a perfect
UI and UX, and sane defaults.

I focused on:

- Very fast and easy navigation with keyboard only and mouse as well.
- Polished, consistent look and feel.
- Ease of use and full customizability
- Compatibility with both laptops and PC's
- Low resource usage

https://github.com/user-attachments/assets/d2909d79-4228-4f4d-b8bc-892f29cc3b61

## Features

This desktop is minimalistic (~38k LOC, ~24k of them the shell), but it doesn't
compromise on functionality.

### Sane defaults

- **Hyprland:** Tiling windows on dynamic workspace rows per monitor (`SUPER + 1..9`,
  `SUPER + H/L` to step across workspaces), plus your apps on special workspaces under
  `SUPER + SHIFT + key` (quickly respond to a message, save a task, check the
  calendar, change music…): configured in `~/.config/apps/apps.toml` (from the catalog
  in `home/.config/apps/catalog.toml`) and rendered with `hal apply-apps` (browser too)
- **Quickshell**:
    - Launcher (apps, `/commands`, clipboard, emoji, keys, settings): the
      most used first; typing also finds every command, settings and files in
      your home folder, by name with `fd`; `Delete` twice hides an app
    - Lock screen under `SUPER + Escape` and power menu under `SUPER + SHIFT + Escape`
      (lock, suspend, log out, reboot, power off)
    - Actions, unified Sound & Media drawer (`SUPER + S`), notifications, OSD
    - Weather module (`SUPER + W`), for where the network is or a town set in Settings
    - Memory on the bar above 70%
    - Tray: the apps running in the background (Discord, Steam)
- **Lock screen & screensaver**: instant Quickshell `WlSessionLock` + PAM lock screen
  with GPU-blurred wallpaper, inline media controls, and seamless handoff from the
  built-in screensaver
- **Unified CLI & MCP server (`hal`)**: JSON-first control and live inspection of
  windows, workspaces, panels, modes, audio, notifications, themes, displays, and
  shell health (`hal --help`, `hal health`, `hal state`, `hal mcp` for AI agents),
  with live zsh completions
- **Theme switcher** in Settings (search "Theme" or `/Settings` in the
  launcher): instant live switching across `~/.config/ui/themes/*.toml` (GitHub,
  Catppuccin, Tokyo Night, Gruvbox, Kanagawa, Nord, Everforest, Matte Black)
  with matching wallpapers via `hal apply-ui`: the shell, Hyprland, the lock
  screen, Ghostty, Neovim, GTK and Qt programs (qt6ct)
- Screenshots with edits, screen recording with mic and camera (hardware NVENC/VA-API
  when available), OCR (`OCR_LANG=eng` by default; install extra `tesseract-data-*`
  packages for other languages)
- **Dictation** with Parakeet v3 under `SUPER + D` (multilingual across 25 European
  languages, including English and Polish), with live waveform on the bar and
  automatic media pause
- Battery care, power profiles, awake-mode, night-light, Focus: notifications held for
  a time you pick (counted down on the bar), the wallpaper off and other windows dimmed
  (both can be toggled in Actions › Focus); notifications also held while the screen
  is shared
- **Settings** (via `/Settings` in the launcher): displays (saved per monitor set),
  the look (wallpaper, theme, accent, gaps, fonts), the bar, keyboard, mouse and
  touchpad, sleep, default apps; every other Hyprland option in Advanced; searchable,
  changed on the spot, each change undone in one place
- **LocalSend** for files to and from the phone: started from the launcher, in
  the tray while it runs
- **Cloud drive** (`hal cloud add`, or `/Cloud drive` in the launcher): mounts
  Google Drive, OneDrive, Dropbox, Nextcloud/WebDAV, Proton Drive, or any
  `rclone` remote as `~/Folder` via `cloud-drive@.service`, with a guided
  personal OAuth walkthrough for Google Drive
- **Keys** under `SUPER + /`: searchable cheatsheet of every bind and shell key
- `hal update`, `hal clean`, and `hal debug` for maintenance and diagnostics
- A notification when the system runs out of RAM and kills an app
- Wallpaper switcher with live preview (a picker in Settings)

### Laptop features

- Prioritizes low battery usage (renders on the iGPU on hybrid laptops; `prime-run` offloads to the dGPU)
- Battery care and live power profile switching
- Keep awake (close the lid and your agent doesn't stop)
- Gestures for special workspace open/close and workspace switching

## Requirements

For now this desktop only works on Arch Linux. Install script takes care of
dependencies and symlinks.

## Install

```sh
git clone https://github.com/loureq177/hal.git ~/.local/share/hal && ~/.local/share/hal/install.sh
```

It first shows what it will do; Enter starts it, Ctrl+C stops it. Then the sudo
password, once. The browser and special-workspace apps start from the standard
set in `~/.config/apps/apps.toml` (customize it anytime and run `hal apply-apps`).
Useful flags:

- `--defaults` — reset `apps.toml` to the standard set and skip the confirmation prompt
- `--no-dotfiles` — leave out [`.files`](https://github.com/loureq177/.files) (zsh, Ghostty, nvim and terminal tools); the desktop still starts
- `--no-autologin` — leave `getty@tty1` alone (also skipped automatically if a display manager is already enabled)
- `--no-upgrade` — skip `pacman -Syu` before installing packages

The installer changes the system: packages (official, flatpak, and a few built
from their makers' own releases in `home/.local/share/pkgbuilds`, never from the
AUR), `/etc` (the session on tty1, zram, sysctl hardening, the lock screen's
PAM), and autologin on tty1 when no display manager is enabled. It also clones
and installs [`.files`](https://github.com/loureq177/.files) unless
`--no-dotfiles` is passed.

`install.sh` asks, then runs two parts: `install/system.sh` as root (packages,
`/etc`, autologin; it also runs in a chroot, leaving what needs the running
system for its next boot) and `install/user.sh` as you (flatpaks, the packages
built here, `.files`, the links into `~`, the theme and the session's units).

### Per-machine overrides (`local.lua`)

Copy `home/.config/hypr/local.lua.example` to `~/.config/hypr/local.lua` (ignored
by git and stow) to set machine-local keyboard `layout`/`variant`/`options`,
monitor positions, GPU env overrides, autostart commands, or hardware-specific
keybinds.

## Updating

```sh
hal update
```

`hal update` pulls the latest `hal` changes from `main`, re-links `home/`, syncs any changed packages, `/etc` files, themes, apps, or systemd user units, reloads Hyprland and Quickshell when needed, and then updates Arch packages, Flatpaks, firmware, plugins, `uv` tools, and running containers.

To update only `hal` without running a full system upgrade:

```sh
hal update --self
```

If your `hal` checkout has local uncommitted edits or is checked out on a feature branch, `hal update` warns and skips updating `hal` so it never overwrites local work.

## Uninstall

To remove `hal`'s symlinks and user units without touching your personal files:

```sh
HAL_DIR=$(realpath "$(dirname "$(readlink -f ~/.local/bin/hal)")/../../..")
stow -D -t ~ -d "$HAL_DIR" home
systemctl --user daemon-reload
```

If you also want to remove the system configs installed by `install/system.sh`, review and delete the files mirrored from `$HAL_DIR/etc/` under `/etc` (and `/etc/systemd/system/getty@tty1.service.d/autologin.conf` if enabled), then delete `$HAL_DIR`.

## Keys

| Keys                     | Action        |
| ------------------------ | ------------- |
| `SUPER + /`              | All keys      |
| `SUPER + Space`          | Launcher      |
| `SUPER + A`              | Actions       |
| `SUPER + S`              | Sound & Media |
| `SUPER + N`              | Notifications |
| `SUPER + W`              | Weather       |
| `SUPER + D`              | Dictation     |
| `SUPER + V`              | Clipboard     |
| `SUPER + E`              | Emoji         |
| `SUPER + Escape`         | Lock screen   |
| `SUPER + SHIFT + Escape` | Power menu    |

## Project

- [Changelog](CHANGELOG.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [License (GPL-3.0)](LICENSE)
