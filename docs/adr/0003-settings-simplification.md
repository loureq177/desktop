# ADR 0003: Settings Simplification & Backend Split

- **Status**: Proposed (awaiting product pick)
- **Tickets**: `HAL-61`, `HAL-77`

## Context

`home/.config/quickshell/Settings.qml` is a 1,060-line singleton aggregating 8 unrelated backends (`apply-ui`, `hyprctl` + `settings.lua`, `displays.lua`, `hypridle`, `default-apps`, `powerprofilesctl`, `bedtime`, XKB layouts). Every brightness tick or pref change rebuilds the entire `Settings.entries` array, and users face a deep multi-section hierarchy mixing everyday toggles with raw Hyprland config keys.

## Proposed Architecture

1. **UX simplification**:
   - Flatten top-level Settings into **5 calm sections**: *Appearance* (theme, wallpaper, accent, bar), *Displays*, *Input & Sleep* (keyboard, touchpad, idle/power), *Apps* (default apps, quick apps), and *Advanced* (searchable raw Hyprland options, hidden from main launcher noise).
   - Remove `bedtime` (`FreshArchLinux`-only) from public `hal` Settings unless discovered via a generic plugin/hook file.
2. **Code split (ratchet `Settings.qml` from 1,060 → ≤450 LOC)**:
   - Split per-backend state/writers into small QML/JS adapters under `home/.config/quickshell/settings/` (`UiSettings`, `HyprSettings`, `DisplaySettings`, `IdleSettings`, `AppsSettings`).
   - Partition `Settings.entries` per section so brightness or pref ticks never re-evaluate unrelated sections.

## Next Step

Confirm the 5-section layout (or tweak section names) to unlock implementation as a Tier-2 PR.
