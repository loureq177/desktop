"""Dynamic completion topics and zsh completion script generator for hal."""

from __future__ import annotations

import json
from pathlib import Path

from hal.ipc import _bin, _run, hypr_json, qs_hal
from hal.spec import ALIAS_MAP, _command_entries


def _complete_topic(topic: str) -> list[str]:
    """Emit fast 'value:description' lines for zsh _describe; never raise."""
    def esc(val: str) -> str:
        return val.replace(":", r"\:").replace("\n", " ")

    try:
        if topic == "commands":
            return [f"{esc(name)}:{esc(desc)}" for name, desc in _command_entries()]
        if topic == "panels":
            return [
                "launcher:App launcher, clipboard, emoji, keys & settings",
                "actions:Quick settings drawer (sound, network, bt, focus, record)",
                "notifications:Notification center",
                "weather:Weather forecast popup",
                "look:Theme, wallpaper & accent switcher",
                "power:Power & session menu",
            ]
        if topic == "modes":
            return [
                "status:Show all modes",
                "focus:Focus / Do Not Disturb mode",
                "dnd:Alias for focus",
                "nightlight:Warm color temperature",
                "awake:Keep machine awake (caffeine)",
                "battery-care:Battery charge conservation threshold",
                "timer:Countdown timer",
                "record:Screen recording controls",
                "dictation:Voice dictation",
                "debug:Shell & system error watcher",
            ]
        if topic == "windows":
            out = []
            for c in hypr_json("clients", timeout=1.5) or []:
                if c.get("mapped"):
                    cls = str(c.get("class") or c.get("address"))
                    title = str(c.get("title") or "")[:50]
                    out.append(f"{esc(cls)}:{esc(title)}")
            return out
        if topic == "monitors":
            return [
                f"{esc(str(m.get('name')))}:{m.get('width')}x{m.get('height')}@{m.get('x')},{m.get('y')}"
                for m in (hypr_json("monitors", timeout=1.5) or [])
                if m.get("name")
            ]
        if topic == "workspaces":
            return [
                f"{esc(str(w.get('name')))}:monitor {w.get('monitor')} ({w.get('windows', 0)} windows)"
                for w in (hypr_json("workspaces", timeout=1.5) or [])
                if w.get("name")
            ]
        if topic == "specials":
            st = qs_hal("special", "list", "", "", timeout=1.5)
            return [f"{esc(str(sp))}:special workspace" for sp in (st.get("open") or [])]
        if topic in {"streams", "sinks", "sources"}:
            au = qs_hal("audio", "status", "", "", timeout=1.5)
            if topic == "streams":
                return [f"{esc(str(x.get('title')))}:{x.get('volume', 0)}%" for x in (au.get("streams") or [])]
            return [f"{x.get('id')}:{esc(str(x.get('label')))}" for x in (au.get(topic) or [])]
        if topic == "themes":
            p = _run([_bin("apply-ui"), "--dump"], timeout=2.0)
            data = json.loads(p.stdout.decode(errors="replace"))
            out = []
            for t in (data.get("choices") or {}).get("theme.name", []):
                if isinstance(t, dict):
                    out.append(f"{esc(str(t.get('value', '')))}:{esc(str(t.get('label', '')))}")
                else:
                    out.append(f"{esc(str(t))}:theme")
            return out
        if topic == "accents":
            p = _run([_bin("apply-ui"), "--dump"], timeout=2.0)
            data = json.loads(p.stdout.decode(errors="replace"))
            out = ["reset:Reset accent to theme default"]
            for a in (data.get("choices") or {}).get("accents", []):
                if isinstance(a, list) and len(a) >= 2:
                    out.append(f"{esc(str(a[0]))}:{esc(str(a[1]))}")
                else:
                    out.append(f"{esc(str(a))}:accent color")
            return out
        if topic == "wallpapers":
            p = _run([_bin("wallpaper"), "list"], timeout=2.0)
            return [f"{esc(Path(ln.strip()).name)}:{esc(ln.strip())}" for ln in p.stdout.decode(errors="replace").splitlines() if ln.strip()]
        if topic == "prefs":
            pr = qs_hal("prefs", "list", "", "", timeout=1.5)
            return [f"{esc(k)}:{esc(str(v))}" for k, v in pr.items()]
        if topic == "notifs":
            nf = qs_hal("notifications", "list", "", "", timeout=1.5)
            return [f"{n.get('id')}:{esc(str(n.get('app')) + ' — ' + str(n.get('summary')))}" for n in (nf.get("items") or [])]
        if topic == "bt":
            bt = qs_hal("net", "bt", "list", "", timeout=1.5)
            return [f"{esc(str(d.get('name') or d.get('address')))}:{esc(str(d.get('address')))}" for d in (bt.get("devices") or [])]
        if topic == "launcher-cmds":
            cs = qs_hal("commands", "list", "", "", timeout=1.5)
            return [f"{esc(str(c.get('id')))}:{esc(str(c.get('name')))}" for c in (cs.get("items") or [])]
        if topic == "apps":
            ap = qs_hal("apps", "list", "", "", timeout=1.5)
            return [f"{esc(str(a.get('id')))}:{esc(str(a.get('name')))}" for a in (ap.get("items") or [])]
    except Exception:
        return []
    return []


_ZSH_COMPLETION_TEMPLATE = r"""#compdef hal
# Zsh completion for hal — Hyprland + Quickshell desktop CLI & MCP server.

_hal_dyn() {
  local topic="$1" label="$2"
  local -a items
  items=(${(f)"$(hal _complete "$topic" 2>/dev/null)"})
  (( ${#items} )) && _describe -t "$topic" "$label" items
}

_hal() {
  local -a global_opts commands
  global_opts=(
    '(-j --json)'{-j,--json}'[Output raw JSON instead of formatted text]'
    '--color[Coloring mode]:when:(auto always never)'
    '--list[List all available commands and aliases]'
    '(-V --version)'{-V,--version}'[Print version info and exit]'
    '(-h --help)'{-h,--help}'[Print help]'
  )
  commands=(
@@COMMANDS@@
  )

  # Strip leading global flags to find the active subcommand and relative position.
  local i=2 cmd="" sub="" arg1=""
  local -a pos
  while (( i < CURRENT )); do
    case "${words[i]}" in
      -j|--json|--list|-V|--version|-h|--help) ;;
      --color) (( i++ )) ;;
      --color=*) ;;
      -*) ;;
      *) pos+=("${words[i]}") ;;
    esac
    (( i++ ))
  done

  if (( ${#pos} == 0 )); then
    if [[ "${words[CURRENT]}" == -* ]]; then
      _arguments -s $global_opts
    else
      _describe -t commands 'hal command' commands
    fi
    return
  fi

  cmd="${pos[1]}"
  sub="${pos[2]:-}"
  arg1="${pos[3]:-}"

  # Resolve short aliases
  case "$cmd" in
@@ALIASES@@
  esac

  case "$cmd" in
    help)
      (( ${#pos} == 1 )) && _hal_dyn commands 'command'
      ;;
    panel)
      case ${#pos} in
        1) local -a a=('status:Show active panel' 'open:Open a panel' 'close:Close panel' 'toggle:Toggle a panel' 'back:Step back in drawer'); _describe 'action' a ;;
        2) _hal_dyn panels 'panel' ;;
        3)
          case "$arg1" in
            launcher) local -a m=(apps clipboard emoji keys settings); compadd -a m ;;
            actions) local -a m=(main sound network bluetooth nightlight focus record); compadd -a m ;;
            look) local -a m=(theme wallpaper accent); compadd -a m ;;
          esac
          ;;
      esac
      ;;
    mode)
      case ${#pos} in
        1) _hal_dyn modes 'domain' ;;
        2)
          case "$sub" in
            focus|dnd) compadd status on off toggle dim wallpaper ;;
            nightlight) compadd status on off toggle kelvin schedule ;;
            awake|battery-care) compadd status on off toggle ;;
            timer) compadd status set stop 5m 15m 25m 45m 1h ;;
            record) compadd status start stop audio mic cam ;;
            dictation) compadd status toggle stop cancel ;;
            debug) compadd status on off toggle log scan clear ;;
          esac
          ;;
        3) compadd on off ;;
      esac
      ;;
    focus|dnd)
      (( ${#pos} == 1 )) && compadd status on off toggle dim wallpaper
      (( ${#pos} == 2 )) && compadd 15 25 45 60 on off
      ;;
    nightlight)
      (( ${#pos} == 1 )) && compadd status on off toggle kelvin schedule
      (( ${#pos} == 2 && "$sub" == "kelvin" )) && compadd 2700 3200 3800 4000 4500 5000
      ;;
    awake|battery-care)
      (( ${#pos} == 1 )) && compadd status on off toggle
      ;;
    timer)
      (( ${#pos} == 1 )) && compadd status stop 5m 10m 15m 25m 45m 1h
      ;;
    record)
      if (( ${#pos} == 1 )); then
        compadd status start stop audio mic cam
      elif (( ${#pos} == 2 )) && [[ "$sub" == audio || "$sub" == mic || "$sub" == cam ]]; then
        compadd on off
      fi
      ;;
    dictation)
      (( ${#pos} == 1 )) && compadd status toggle stop cancel
      ;;
    lock)
      ;;
    audio)
      case ${#pos} in
        1)
          local -a a=('status:Show audio mixer & devices' 'vol:Set or step master volume' 'mute:Mute/unmute output' 'mic:Set mic volume' 'mic-mute:Mute/unmute mic' 'call-mute:Toggle call mute' 'stream:Control per-app stream' 'sink:Switch output device' 'source:Switch input device' 'media:Control MPRIS media')
          _describe 'action' a
          ;;
        2)
          case "$sub" in
            mute|mic-mute|call-mute) compadd on off toggle ;;
            vol) compadd +5 -5 +10 -10 25 50 75 100 ;;
            stream|stream-volume|stream-mute|stream-focus) _hal_dyn streams 'audio stream' ;;
            sink) _hal_dyn sinks 'output sink' ;;
            source) _hal_dyn sources 'input source' ;;
            media) compadd status play pause toggle next prev seek ;;
          esac
          ;;
        3)
          [[ "$sub" == "stream" ]] && compadd +5 -5 50 75 100 mute focus
          ;;
      esac
      ;;
    media)
      case ${#pos} in
        1) local -a a=('status:Show active players' 'play:Resume playback' 'pause:Pause playback' 'toggle:Play/pause' 'next:Next track' 'prev:Previous track' 'seek:Seek seconds'); _describe 'action' a ;;
        2) [[ "$sub" == "seek" ]] && compadd +10 -10 +30 -30 0 ;;
      esac
      ;;
    brightness)
      (( ${#pos} == 1 )) && compadd status set step +10 -10 20 40 60 80 100
      ;;
    window)
      case ${#pos} in
        1) local -a a=('list:List open windows' 'active:Inspect active window' 'focus:Focus window' 'close:Close window' 'float:Toggle/set floating' 'pin:Toggle pin' 'center:Center window' 'swap:Swap in direction' 'fullscreen:Toggle fullscreen' 'move:Move to workspace' 'resize:Resize window'); _describe 'action' a ;;
        2)
          case "$sub" in
            focus|close|pin|center|fullscreen) _hal_dyn windows 'window' ;;
            float) compadd on off toggle ;;
            swap) compadd left right up down ;;
            move) _hal_dyn workspaces 'workspace' ;;
          esac
          ;;
        3)
          [[ "$sub" == "move" || "$sub" == "float" ]] && _hal_dyn windows 'window'
          ;;
      esac
      ;;
    workspace)
      case ${#pos} in
        1) local -a a=('list:List workspaces' 'focus:Focus workspace' 'step:Step left or right' 'special:Manage special workspaces'); _describe 'action' a ;;
        2)
          case "$sub" in
            focus) _hal_dyn workspaces 'workspace' ;;
            step) compadd left right ;;
            special) compadd list show toggle close ;;
          esac
          ;;
        3)
          [[ "$sub" == "special" ]] && _hal_dyn specials 'special workspace'
          [[ "$sub" == "step" ]] && _hal_dyn monitors 'monitor'
          ;;
      esac
      ;;
    monitor)
      case ${#pos} in
        1) local -a a=('list:List monitors & layout' 'layout:Check layout validity' 'dpms:Toggle monitor power' 'reload:Reload Hyprland'); _describe 'action' a ;;
        2) [[ "$sub" == "dpms" ]] && compadd on off ;;
        3) [[ "$sub" == "dpms" ]] && _hal_dyn monitors 'monitor' ;;
      esac
      ;;
    notif)
      case ${#pos} in
        1) local -a a=('list:List notifications' 'dismiss:Dismiss by ID' 'dismiss-app:Dismiss all from app' 'activate:Focus notification app' 'invoke:Invoke action' 'clear:Clear all'); _describe 'action' a ;;
        2) [[ "$sub" == "dismiss" || "$sub" == "activate" || "$sub" == "invoke" ]] && _hal_dyn notifs 'notification' ;;
      esac
      ;;
    look)
      case ${#pos} in
        1) local -a a=('status:Show theme & wallpaper' 'dump:Dump ui.toml choices' 'themes:List themes' 'theme:Switch theme' 'accent:Show/set/reset accent' 'wallpapers:List wallpapers' 'wallpaper:Apply wallpaper' 'set:Set ui.toml key=val' 'reset:Reset ui.toml key'); _describe 'action' a ;;
        2)
          case "$sub" in
            theme) _hal_dyn themes 'theme' ;;
            accent) _hal_dyn accents 'accent' ;;
            wallpaper) _hal_dyn wallpapers 'wallpaper' ;;
          esac
          ;;
      esac
      ;;
    net)
      case ${#pos} in
        1) local -a a=('status:Network & Bluetooth summary' 'wifi:Wi-Fi controls' 'bt:Bluetooth controls' 'dns:DNS settings' 'tailscale:Toggle Tailscale' 'vpn:Toggle VPN'); _describe 'domain' a ;;
        2)
          case "$sub" in
            wifi) compadd status list on off toggle ;;
            bt|bluetooth) compadd status list on off toggle connect disconnect ;;
            dns) compadd status auto cloudflare quad9 mullvad google ;;
            tailscale) compadd toggle ;;
          esac
          ;;
        3)
          [[ ("$sub" == "bt" || "$sub" == "bluetooth") && ("$arg1" == "connect" || "$arg1" == "disconnect") ]] && _hal_dyn bt 'bluetooth device'
          ;;
      esac
      ;;
    capture)
      if [[ "${words[CURRENT]}" == -* ]]; then
        local -a opts=(
          '--monitor[Monitor name]:monitor:->mon'
          '--geom[Region geometry X,Y WxH]:geom:'
          '--window[Window selector]:window:->win'
          '--output[Output PNG path]:file:_files'
          '--lang[OCR language(s)]:lang:(eng pol pol+eng)'
          '--clipboard[Copy result to clipboard]'
          '(-j --json)'{-j,--json}'[Output raw JSON]'
          '(-h --help)'{-h,--help}'[Print help]'
        )
        _arguments -s $opts
        case "$state" in
          mon) _hal_dyn monitors 'monitor' ;;
          win) _hal_dyn windows 'window' ;;
        esac
      elif (( ${#pos} == 1 )); then
        local -a a=('screen:Capture screen or monitor' 'window:Capture active or named window' 'region:Capture --geom rectangle' 'ocr:Extract text with tesseract')
        _describe 'kind' a
      elif (( ${#pos} == 2 )) && [[ "$sub" == "window" ]]; then
        _hal_dyn windows 'window'
      fi
      ;;
    clipboard)
      (( ${#pos} == 1 )) && compadd list get copy wipe
      ;;
    cmd)
      case ${#pos} in
        1) compadd list run ;;
        2) [[ "$sub" == "run" ]] && _hal_dyn launcher-cmds 'launcher command' ;;
      esac
      ;;
    app)
      case ${#pos} in
        1) local -a a=('list:List desktop apps' 'launch:Launch app' 'defaults:Show default apps' 'default:Set default app for role'); _describe 'action' a ;;
        2) [[ "$sub" == "launch" ]] && _hal_dyn apps 'application' ;;
      esac
      ;;
    debug)
      (( ${#pos} == 1 )) && compadd status on off toggle log scan clear
      ;;
    prefs)
      case ${#pos} in
        1) compadd list get set reset hidden-apps hide-app unhide-app ;;
        2)
          case "$sub" in
            get|set|reset) _hal_dyn prefs 'preference key' ;;
            hide-app|unhide-app) _hal_dyn apps 'application' ;;
          esac
          ;;
      esac
      ;;
    weather)
      (( ${#pos} == 1 )) && compadd status refresh
      ;;
    cloud)
      (( ${#pos} == 1 )) && compadd list add remove
      ;;
    sys)
      case ${#pos} in
        1) compadd info battery updates reload ;;
        2) [[ "$sub" == "reload" ]] && compadd hyprland quickshell all ;;
      esac
      ;;
    reload)
      (( ${#pos} == 1 )) && compadd quickshell hyprland all
      ;;
    power)
      if [[ "${words[CURRENT]}" == -* ]]; then
        compadd -- --confirm -j --json -h --help
      elif (( ${#pos} == 1 )); then
        local -a a=('lock:Lock session' 'screensaver:Start screensaver' 'suspend:Suspend (needs --confirm)' 'logout:Log out (needs --confirm)' 'reboot:Reboot (needs --confirm)' 'poweroff:Power off (needs --confirm)')
        _describe 'action' a
      fi
      ;;
    completions)
      (( ${#pos} == 1 )) && compadd zsh
      ;;
  esac
}

_hal "$@"
"""


def _zsh_quote(text: str) -> str:
    return text.replace("'", "'\\''")


def _zsh_alias_cases() -> str:
    by_target: dict[str, list[str]] = {}
    for alias, target in ALIAS_MAP.items():
        if alias != target:
            by_target.setdefault(target, []).append(alias)
    return "\n".join(
        f"    {'|'.join(aliases)}) cmd={target} ;;"
        for target, aliases in by_target.items()
    )


ZSH_COMPLETION = (
    _ZSH_COMPLETION_TEMPLATE.replace(
        "@@COMMANDS@@",
        "\n".join(f"    '{_zsh_quote(name)}:{_zsh_quote(desc)}'" for name, desc in _command_entries()),
    ).replace("@@ALIASES@@", _zsh_alias_cases())
)

