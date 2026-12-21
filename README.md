# desktop

I created this desktop because I wanted full control over user space, a perfect
UI and UX, and sane defaults.

I focused on:

- Very fast and easy navigation with keyboard only and mouse as well.
- Polished, consistent look and feel.
- Ease of use and full customizability
- Compatibility with both laptops and PC's
- Low resource usage

https://github.com/user-attachments/assets/d2909d79-4228-4f4d-b8bc-892f29cc3b61

## Features

This desktop is minimalistic (~33k LOC, ~23k of them the shell), but it doesn't
compromise on functionality.

### Sane defaults

- **Hyprland:** Tiling windows, your apps on special workspaces under
  `SUPER + SHIFT + key` (quickly respond to a message, save a task, check the
  calendar, change music...): configured in `~/.config/apps/apps.toml` and
  rendered with `apply-apps` (browser too)
- **Quickshell**:
    - Launcher (apps, `/commands`, clipboard, emoji, keys): the
      most used first; typing also finds every command, settings and files in
      your home folder, by name with fd; `Delete` twice hides an app
    - Power menu under `SUPER + Escape`: lock, suspend, log out, reboot, power off
    - Actions, notifications, OSD
    - Weather module, for where the network is or a town set in Settings
    - Memory on the bar above 70%
    - Tray: the apps running in the background (Discord, Steam)
- **Lock screen**: instant Quickshell `WlSessionLock` + PAM lock screen with GPU-blurred wallpaper
- **Theme switcher** in Settings (`SUPER + S` › Appearance › Theme, or search "Theme" in the
  launcher): instant live switching across `~/.config/ui/themes/*.toml` (GitHub,
  Catppuccin, Tokyo Night, Gruvbox, Kanagawa, Nord, Everforest, Matte Black)
  with matching wallpapers via `apply-ui`: the shell, Hyprland, the lock
  screen, Ghostty, Neovim, GTK and Qt programs (qt6ct)
- Screenshots with edits, screen recording with mic and camera!!, OCR
- **Dictation** with Parakeet under `SUPER + D`, Polish and English mixed
- Battery care, awake-mode, night-light, Focus: notifications held for a time
  you pick (counted down on the bar), the wallpaper off and other windows dimmed
  (both can be toggled in Actions › Focus); notifications also held while the screen
  is shared
- **Settings** under `SUPER + S`: displays, the look (wallpaper, theme, accent,
  gaps, fonts), the bar, keyboard, mouse and touchpad, sleep; every other
  Hyprland option in Advanced; searchable, changed on the spot, each change
  undone in one place
- **LocalSend** for files to and from the phone: started from the launcher, in
  the tray while it runs
- **Cloud drive** (`cloud-drive add`, or `/Cloud drive` in the launcher): mounts
  Google Drive, OneDrive, Dropbox, Nextcloud/WebDAV, Proton Drive, or any
  `rclone` remote as `~/Folder` via `cloud-drive@.service`, with a guided
  personal OAuth walkthrough for Google Drive
- **Keys** under `SUPER + /`: searchable cheatsheet of every bind and shell key
- `sysupdate` and `sysclean` scripts for system maintenance
- A notification when the system runs out of RAM and kills an app
- Wallpaper switcher with live preview (a picker in Settings)

### Laptop features

- Prioritizes low battery usage
- Battery care
- Keep awake (close the lid and your agent doesn't stop)
- Gestures for special workspace open/close and workspace switching

## Requirements

For now this desktop only works on Arch Linux. Install script takes care of
dependencies and symlinks.

## Install

```sh
git clone https://github.com/loureq177/desktop.git ~/Projects/desktop && ~/Projects/desktop/install.sh
```

It first shows what it will do; Enter starts it, Ctrl+C stops it. Then the sudo
password, once. The browser and special-workspace apps start from the standard
set in `~/.config/apps/apps.toml` (customize it anytime and run `apply-apps`;
`install.sh --defaults` skips the confirmation prompt).

The installer changes the system: packages (official, flatpak, and a few built
from their makers' own releases in `home/.local/share/pkgbuilds`, never from the
AUR), `/etc` (the session on tty1, zram, sysctl hardening, the lock screen's
PAM), autologin on tty1. It also clones and installs
[`.files`](https://github.com/loureq177/.files) (zsh as the login shell,
Ghostty, nvim and the terminal tools); `--no-dotfiles` leaves it out and the
desktop still starts.

`install.sh` asks, then runs two parts: `install/system.sh` as root (packages,
`/etc`, autologin; it also runs in a chroot, leaving what needs the running
system for its next boot) and `install/user.sh` as you (flatpaks, the packages
built here, `.files`, the links into `~`, the theme and the session's units).

## Keys

| Keys             | Action        |
| ---------------- | ------------- |
| `SUPER + /`      | All keys      |
| `SUPER + Space`  | Launcher      |
| `SUPER + A`      | Actions       |
| `SUPER + N`      | Notifications |
| `SUPER + S`      | Settings      |
| `SUPER + Escape` | Power menu    |
