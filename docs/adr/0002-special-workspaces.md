# ADR 0002: Special Workspaces Product Direction

- **Status**: Proposed (awaiting product pick)
- **Tickets**: `HAL-111`, `HAL-30`, `HAL-110`, `HAL-120`

## Context

Special workspaces currently span `catalog.toml`, `apps.toml`, `apply-apps`, `specials.lua`, `SpecialOverlay.qml`, custom web-app icons, and browser profile launchers (`webapp`). Users have no GUI to add/remove/rebind specials, web-app notification permissions are opaque across browser switches (e.g., Helium → Ardia), and work workspaces like T3 Code (`HAL-110`) behave poorly as transient overlays.

## Options

### Option A — Simplify & Make First-Class (Recommended)
- Keep special workspaces strictly for **quick-peek utilities** (mail, calendar, chat, music, `btop`, files); remove full work sessions (like IDE/T3 Code) from specials.
- Add a clean **Settings › Quick Apps** list (add/remove/rebind specials, edit URL/command, regenerate via `apply-apps`) so users never edit TOML by hand.
- Replace custom browser-profile hacks with standard desktop/PWA launches (`--app` / installed desktop entries) so notification permissions live in the browser's normal site settings.

### Option B — Minimal Scratchpads
- Drop `catalog.toml` + `webapp` web-app management completely.
- Provide 2–3 generic scratchpad bindings (`SUPER + SHIFT + S/T/N`) where any user can park any window, letting users manage web apps via normal browser pinned tabs.

## Next Step

Reply with **Option A** or **Option B** to unlock implementation as a Tier-2 PR.
