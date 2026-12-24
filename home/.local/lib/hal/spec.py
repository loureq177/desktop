"""Command catalog, aliases, and shorthand definitions for hal CLI help & completions."""

from __future__ import annotations

from typing import Any

COMMANDS: list[dict[str, Any]] = [
    {
        "name": "state",
        "aliases": ["s"],
        "summary": "Show full live snapshot of shell & Hyprland",
        "usage": "hal state [OPTIONS]",
        "actions": [],
        "examples": [("hal", "Show desktop summary"), ("hal state --json", "Dump complete state JSON")],
    },
    {
        "name": "health",
        "aliases": ["h"],
        "summary": "Check Hyprland, Lua, Quickshell IPC, monitors & systemd",
        "usage": "hal health [OPTIONS]",
        "actions": [],
        "examples": [("hal health", "Run one-shot desktop diagnostic")],
    },
    {
        "name": "panel",
        "aliases": ["p"],
        "summary": "Open, close, toggle, or inspect Quickshell panels",
        "usage": "hal panel [ACTION] [NAME] [MODE]",
        "actions": [
            ("status", "Show active panel, mode, and lock state"),
            ("open <NAME> [MODE]", "Open launcher, actions, notifications, weather, look, power"),
            ("close [NAME]", "Close active or named panel"),
            ("toggle <NAME> [MODE]", "Toggle a panel"),
            ("back", "Step back inside a drawer subview"),
        ],
        "examples": [
            ("hal panel open actions sound", "Open the Sound & Media drawer"),
            ("hal p toggle launcher settings", "Toggle the Settings panel"),
        ],
    },
    {
        "name": "mode",
        "aliases": [],
        "summary": "Control desktop modes (focus, nightlight, awake, battery-care, timer, record, dictation, debug)",
        "usage": "hal mode <DOMAIN> [ACTION] [VALUE]",
        "actions": [
            ("status", "Show all active modes"),
            ("focus|dnd <on|off|toggle|dim|wallpaper> [VAL]", "Focus / DND mode (optional duration in mins)"),
            ("nightlight <on|off|toggle|kelvin|schedule> [VAL]", "Warm light & schedule (HH:MM,HH:MM)"),
            ("awake <status|on|off|toggle>", "Prevent idle/suspend (caffeine)"),
            ("battery-care <status|on|off|toggle>", "Charge threshold conservation mode"),
            ("timer <status|set <DUR>|stop>", "Countdown timer (e.g. 25m, 90s)"),
            ("record <status|start|stop|audio|mic|cam> [on|off]", "Screen recording controls"),
            ("dictation <status|toggle|stop|cancel>", "Voice dictation"),
            ("debug <status|on|off|toggle|clear>", "Shell/system error tracking"),
        ],
        "examples": [("hal focus on 45", "Enable Focus mode for 45 minutes"), ("hal timer 25m", "Start a 25m timer")],
    },
    {
        "name": "audio",
        "aliases": ["a"],
        "summary": "Master/mic volume, per-app streams, output & input devices",
        "usage": "hal audio [ACTION|PCT|±DELTA] [ARGS...]",
        "actions": [
            ("status", "Show output, mic, active players, streams & devices"),
            ("<PCT>|+N|-N | vol <PCT|±N>", "Set or step master volume"),
            ("mute [on|off|toggle]", "Mute or unmute output"),
            ("mic <PCT> | mic-mute [on|off|toggle]", "Control microphone volume or mute"),
            ("call-mute [on|off|toggle]", "Mute mic for an active call"),
            ("stream <APP> <PCT|±N|mute|focus>", "Adjust, mute, or focus an app stream"),
            ("sink <ID|NAME> | source <ID|NAME>", "Switch default output or input device"),
        ],
        "examples": [
            ("hal audio +5", "Raise master volume by 5%"),
            ("hal a stream spotify 60", "Set Spotify volume to 60%"),
        ],
    },
    {
        "name": "media",
        "aliases": [],
        "summary": "Control MPRIS media playback (play, pause, next, prev, seek)",
        "usage": "hal media [ACTION] [SECONDS]",
        "actions": [
            ("status", "Show active MPRIS players & track progress"),
            ("play | pause | toggle", "Play, pause, or toggle playback"),
            ("next | prev", "Skip to next or previous track"),
            ("seek <SEC|±SEC>", "Seek to position or jump ±seconds"),
        ],
        "examples": [("hal media toggle", "Play/pause active track"), ("hal media seek +15", "Jump forward 15s")],
    },
    {
        "name": "brightness",
        "aliases": ["bri", "b"],
        "summary": "Get or set display backlight level",
        "usage": "hal brightness [PCT|±DELTA|status]",
        "actions": [
            ("status", "Show current backlight percent"),
            ("<PCT> | set <PCT>", "Set brightness (0..100)"),
            ("+N|-N | step <±N>", "Adjust brightness relatively"),
        ],
        "examples": [("hal bri 65", "Set brightness to 65%"), ("hal b -10", "Dim display by 10%")],
    },
    {
        "name": "window",
        "aliases": ["w"],
        "summary": "List, focus, move, float, pin, swap, resize, or close windows",
        "usage": "hal window [ACTION] [ARGS...]",
        "actions": [
            ("list | active", "List mapped windows or inspect focused window"),
            ("focus <SEL> | close [SEL]", "Focus or close a window (0x, class, or title)"),
            ("float [on|off|toggle] [SEL]", "Set or toggle floating state"),
            ("pin [SEL] | center [SEL] | fullscreen [SEL]", "Toggle pin, center, or fullscreen"),
            ("swap <left|right|up|down>", "Swap focused window in a direction"),
            ("move <WS> [SEL] | resize <W> <H> [SEL]", "Move to workspace or resize window"),
        ],
        "examples": [("hal w list", "List all open windows"), ("hal w focus spotify", "Focus Spotify window")],
    },
    {
        "name": "workspace",
        "aliases": ["ws"],
        "summary": "Switch workspaces, step left/right, and manage specials",
        "usage": "hal workspace [ACTION] [ARGS...]",
        "actions": [
            ("list", "List active workspaces"),
            ("focus <ID|DIR>", "Focus workspace id or direction"),
            ("step <left|right> [MONITOR]", "Step workspace on current or named monitor"),
            ("special [list|show|toggle|close] [NAME]", "Manage special scratchpad workspaces"),
        ],
        "examples": [("hal ws focus 2", "Switch to workspace 2"), ("hal ws special toggle music", "Toggle music special")],
    },
    {
        "name": "monitor",
        "aliases": ["m"],
        "summary": "Inspect monitors, check layout validity, toggle DPMS, reload",
        "usage": "hal monitor [ACTION] [ARGS...]",
        "actions": [
            ("list | layout", "List connected monitors and overlap/gap status"),
            ("dpms <on|off> [MONITOR]", "Turn monitor(s) on or off"),
            ("reload", "Reload Hyprland configuration"),
        ],
        "examples": [("hal m", "Show monitor geometry and layout check")],
    },
    {
        "name": "notif",
        "aliases": ["n"],
        "summary": "Read, dismiss, activate, invoke, or clear notifications",
        "usage": "hal notif [ACTION] [ARGS...]",
        "actions": [
            ("list", "Show notification history"),
            ("dismiss <ID> | dismiss-app <APP>", "Dismiss one notification or an entire app"),
            ("activate <ID> | invoke <ID> <ACT>", "Focus source app or trigger notification action"),
            ("clear", "Clear all notifications"),
        ],
        "examples": [("hal n", "List recent notifications"), ("hal n clear", "Clear notification history")],
    },
    {
        "name": "look",
        "aliases": ["l"],
        "summary": "Switch themes, accents, wallpapers, and ui.toml tokens",
        "usage": "hal look [ACTION] [VALUE]",
        "actions": [
            ("status | dump", "Show active theme/wallpaper or dump ui.toml choices"),
            ("themes | theme <NAME>", "List or switch color theme"),
            ("accent [NAME|HEX|reset]", "Show, set, or reset accent color"),
            ("wallpapers | wallpaper <NAME|PATH>", "List or apply wallpaper"),
            ("set <KEY=VAL> | reset <KEY>", "Set or reset any ui.toml override"),
        ],
        "examples": [("hal look themes", "List available themes"), ("hal l theme catppuccin", "Apply theme")],
    },
    {
        "name": "net",
        "aliases": [],
        "summary": "Manage Wi-Fi, Bluetooth, DNS, Tailscale, and VPN",
        "usage": "hal net [DOMAIN] [ACTION] [TARGET]",
        "actions": [
            ("status", "Show Wi-Fi, wired, and Bluetooth summary"),
            ("wifi [list|on|off|toggle]", "List visible networks or toggle Wi-Fi"),
            ("bt [list|on|off|toggle|connect <DEV>|disconnect <DEV>]", "Manage Bluetooth devices"),
            ("dns [status|<PRESET>] | tailscale [toggle] | vpn <ID>", "Manage DNS, Tailscale, or VPN"),
        ],
        "examples": [("hal net wifi list", "Scan/list Wi-Fi networks"), ("hal net bt list", "List Bluetooth devices")],
    },
    {
        "name": "capture",
        "aliases": ["c"],
        "summary": "Non-blocking screenshot (screen, window, region) & OCR",
        "usage": "hal capture [screen|window|region|ocr] [OPTIONS]",
        "actions": [
            ("screen", "Capture full desktop or --monitor <M>"),
            ("window [SEL]", "Capture active or matched window geometry"),
            ("region --geom 'X,Y WxH'", "Capture exact pixel rectangle"),
            ("ocr [--window [SEL]|--geom G|--monitor M]", "Extract screen text via tesseract"),
        ],
        "options": [
            ("--monitor <NAME>", "Limit capture to one monitor"),
            ("--geom <'X,Y WxH'>", "Capture an exact geometry rectangle"),
            ("--window [SEL]", "Use window geometry for OCR"),
            ("--output <PATH>", "Save PNG to a specific path"),
            ("--lang <LANG>", "Tesseract language(s), e.g. pol+eng"),
            ("--clipboard", "Copy PNG or OCR text to Wayland clipboard"),
        ],
        "examples": [
            ("hal c window", "Screenshot the currently focused window"),
            ("hal c ocr --lang pol+eng --clipboard", "OCR screen and copy text"),
        ],
    },
    {
        "name": "clipboard",
        "aliases": ["cb"],
        "summary": "Inspect, decode, copy, or wipe clipboard history",
        "usage": "hal clipboard [list [N]|get [ID]|copy <TEXT>|wipe]",
        "actions": [
            ("list [N]", "List recent clipboard entries (default 20)"),
            ("get [ID]", "Print current clipboard or decode history entry"),
            ("copy <TEXT>", "Copy text to Wayland clipboard"),
            ("wipe", "Clear cliphist database"),
        ],
        "examples": [("hal cb list 10", "Show last 10 clipboard entries")],
    },
    {
        "name": "keys",
        "aliases": ["k"],
        "summary": "Search Hyprland and shell keyboard shortcuts",
        "usage": "hal keys [FILTER]",
        "actions": [],
        "examples": [("hal keys", "List all keybinds"), ("hal k sound", "Filter shortcuts matching 'sound'")],
    },
    {
        "name": "cmd",
        "aliases": [],
        "summary": "List or execute Quickshell launcher commands",
        "usage": "hal cmd [list|run <ID>]",
        "actions": [
            ("list", "List all launcher '/' commands"),
            ("run <ID>", "Execute a launcher command by ID"),
        ],
        "examples": [("hal cmd list", "Show launcher command IDs"), ("hal cmd run picker", "Launch color picker")],
    },
    {
        "name": "app",
        "aliases": [],
        "summary": "List/launch desktop applications and default app roles",
        "usage": "hal app [list [FILTER]|launch <APP>|defaults|default <ROLE> <DESKTOP>]",
        "actions": [
            ("list [FILTER]", "List installed desktop applications"),
            ("launch <ID|NAME>", "Launch a desktop application via Hyprland"),
            ("defaults", "Show default app assignments (browser, files, pdf, etc.)"),
            ("default <ROLE> <DESKTOP>", "Set default .desktop handler for a role"),
        ],
        "examples": [("hal app list browser", "Find browser apps"), ("hal app launch ghostty", "Launch Ghostty")],
    },
    {
        "name": "debug",
        "aliases": [],
        "summary": "Track, inspect, scan, or clear runtime shell/system errors",
        "usage": "hal debug [status|on|off|toggle|log|scan|clear]",
        "actions": [
            ("status", "Show debug watcher state and recorded error counts"),
            ("on | off | toggle", "Enable or disable shell-debug watcher"),
            ("log | scan | clear", "View recorded errors, run one-shot scan, or clear"),
        ],
        "examples": [("hal debug scan", "Scan recent Quickshell/Hyprland/systemd errors")],
    },
    {
        "name": "prefs",
        "aliases": ["cfg"],
        "summary": "Read, modify, or reset Quickshell preferences",
        "usage": "hal prefs [list|get <K>|set <K> <V>|reset <K>|hidden-apps|hide-app|unhide-app]",
        "actions": [
            ("list", "List all shell preferences"),
            ("get <KEY> | set <KEY> <VAL> | reset <KEY>", "Inspect or modify a preference"),
            ("hidden-apps | hide-app <ID> | unhide-app <ID>", "Manage hidden launcher apps"),
        ],
        "examples": [("hal prefs list", "Show all shell preferences")],
    },
    {
        "name": "weather",
        "aliases": [],
        "summary": "Show or refresh local weather forecast",
        "usage": "hal weather [status|refresh]",
        "actions": [("status", "Show current conditions and forecast"), ("refresh", "Force weather refresh")],
        "examples": [("hal weather", "Show current weather")],
    },
    {
        "name": "cloud",
        "aliases": [],
        "summary": "List, mount, or remove rclone cloud drives",
        "usage": "hal cloud [list|add [NAME] [TYPE]|remove <NAME>]",
        "actions": [
            ("list", "List mounted cloud drives"),
            ("add [NAME] [TYPE]", "Connect and mount a cloud remote"),
            ("remove <NAME>", "Unmount and remove a cloud drive"),
        ],
        "examples": [("hal cloud", "List active cloud drive mounts")],
    },
    {
        "name": "sys",
        "aliases": [],
        "summary": "System info, pending updates, battery details & reloads",
        "usage": "hal sys [info|battery|updates|reload [hyprland|quickshell|all]]",
        "actions": [
            ("info | battery", "Show battery, RAM, network, and display summary"),
            ("updates", "Check pending Arch/AUR/Flatpak updates"),
            ("reload [hyprland|quickshell|all]", "Reload Hyprland, restart Quickshell, or both"),
        ],
        "examples": [("hal sys updates", "Check available updates"), ("hal sys reload quickshell", "Restart Quickshell")],
    },
    {
        "name": "reload",
        "aliases": ["r"],
        "summary": "Reload HAL (Quickshell), Hyprland, or both",
        "usage": "hal reload [quickshell|hyprland|all]",
        "actions": [
            ("quickshell | hal | shell", "Restart Quickshell and wait for HAL IPC (default)"),
            ("hyprland | hypr", "Reload Hyprland configuration"),
            ("all", "Reload Hyprland and restart Quickshell"),
        ],
        "examples": [
            ("hal reload", "Restart Quickshell and wait for HAL IPC"),
            ("hal reload hyprland", "Reload Hyprland config"),
            ("hal reload all", "Reload both Hyprland and Quickshell"),
        ],
    },
    {
        "name": "power",
        "aliases": [],
        "summary": "Lock, screensaver, suspend, logout, reboot, or poweroff",
        "usage": "hal power <ACTION> [--confirm]",
        "actions": [
            ("lock | screensaver", "Lock screen or start animated screensaver"),
            ("suspend | logout | reboot | poweroff", "Destructive actions (require --confirm)"),
        ],
        "options": [("--confirm", "Confirm destructive power action")],
        "examples": [("hal power lock", "Lock session"), ("hal power suspend --confirm", "Suspend machine")],
    },
    {
        "name": "events",
        "aliases": [],
        "summary": "Stream live Hyprland socket2 events as NDJSON",
        "usage": "hal events [--count N]",
        "actions": [],
        "options": [("--count <N>", "Stop after emitting N events")],
        "examples": [("hal events --count 5", "Stream the next 5 Hyprland events")],
    },
    {
        "name": "eval",
        "aliases": [],
        "summary": "Evaluate a Lua expression inside running Hyprland",
        "usage": "hal eval <LUA>",
        "actions": [],
        "examples": [('hal eval "return #hl.monitors()"', "Count connected monitors")],
    },
    {
        "name": "completions",
        "aliases": [],
        "summary": "Print shell completion script (zsh)",
        "usage": "hal completions [zsh]",
        "actions": [("zsh", "Output _hal completion script for zsh")],
        "examples": [("hal completions zsh > ~/.local/share/zsh/completions/_hal", "Install zsh completions")],
    },
    {
        "name": "mcp",
        "aliases": [],
        "summary": "Run stdio MCP server for AI agents (10 tools + live resources)",
        "usage": "hal mcp",
        "actions": [],
        "examples": [("hal mcp", "Start JSON-RPC 2.0 MCP server on stdio")],
    },
]

COMMAND_BY_NAME: dict[str, dict[str, Any]] = {c["name"]: c for c in COMMANDS}
ALIAS_MAP: dict[str, str] = {}
for _c in COMMANDS:
    ALIAS_MAP[_c["name"]] = _c["name"]
    for _a in _c["aliases"]:
        ALIAS_MAP[_a] = _c["name"]
ALIAS_MAP["notifications"] = "notif"
ALIAS_MAP["bluetooth"] = "net"

MODE_SHORTHANDS = {"focus", "dnd", "nightlight", "awake", "battery-care", "timer", "record", "dictation"}


def _resolve_command(raw: str) -> str:
    low = raw.lower()
    if low in MODE_SHORTHANDS or low in {"lock", "help", "_complete"}:
        return low
    return ALIAS_MAP.get(low, low)


def _command_entries() -> list[tuple[str, str]]:
    """Every name the CLI accepts for completion, in display order."""
    entries = [(c["name"], c["summary"]) for c in COMMANDS]
    entries.append(("help", "Show help for a specific command"))
    for m in sorted(MODE_SHORTHANDS):
        entries.append((m, f"Shorthand for mode {m}"))
    entries.append(("lock", "Shorthand for power lock"))
    return entries

