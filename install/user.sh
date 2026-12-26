#!/usr/bin/env bash
# The user's part, after install/system.sh: flatpaks, the packages built here, .files,
# home/ linked into ~, the theme, the speech model and the session's units.
#
#   install/user.sh [--no-dotfiles]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

source home/.local/lib/dotfiles/common.sh
PKGBUILDS_DIR=$PWD/home/.local/share/pkgbuilds
source home/.local/lib/dotfiles/pkgbuilds.sh

DOTFILES=1
case "${1:-}" in
"") ;;
--no-dotfiles) DOTFILES=0 ;;
*)
    _log_error "Unknown argument: $1"
    exit 2
    ;;
esac

if [ "$(id -u)" -eq 0 ]; then
    _log_error "install/user.sh runs as the user who logs in, not as root."
    exit 1
fi

# What the chosen browser and specials need from one source (pacman or flatpak).
picked() { home/.local/libexec/hal/apply-apps --packages | awk -v source="$1" '$1 == source { print $2 }'; }
enable_user_unit() {
    if [[ "$1" == *.timer || "$1" == *.path ]]; then
        systemctl --user enable --now "$1" 2>/dev/null || _log_warn "Failed to enable $1."
    else
        systemctl --user enable "$1" 2>/dev/null || _log_warn "Failed to enable $1."
    fi
}

if command -v flatpak &>/dev/null; then
    _log_info "Configuring Flatpak and installing applications..."
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    { pkglist flatpak.txt; picked flatpak; } | xargs -r -d '\n' flatpak install --user -y --or-update flathub
    _log_ok "Flatpaks installed."
fi

# home/.local/share/pkgbuilds: from their makers' releases, the newest one when it can be found.
# What the catalog offers (a browser) only when it was picked.
_log_info "Building packages from their makers' releases..."
mapfile -t offered < <(home/.local/libexec/hal/apply-apps --offered | awk '$1 == "pkgbuild" { print $2 }')
mapfile -t chosen < <(picked pkgbuild)
while IFS= read -r name; do
    pacman -Q "$name" &>/dev/null && continue
    if [[ " ${offered[*]} " == *" $name "* && " ${chosen[*]} " != *" $name "* ]]; then
        continue
    fi
    pkgbuild_install "$name" "$(pkgbuild_latest "$name" 2>/dev/null || true)" || _log_warn "Could not build $name."
done < <(pkgbuild_names)

# Google's installer, when a special runs the Antigravity CLI: agy in ~/.local/bin.
if grep -qx 'term = "agy"' "${XDG_CONFIG_HOME:-$HOME/.config}/apps/apps.toml" 2>/dev/null && ! command -v agy &>/dev/null; then
    _log_info "Installing the Antigravity CLI..."
    curl -fsSL https://antigravity.google/cli/install.sh | bash || _log_warn "Could not install the Antigravity CLI."
fi

# The terminal side (zsh as the login shell, Ghostty, nvim and their packages) is
# .files'. The session starts without it (/etc/profile.d), so a failure only warns.
if [ "$DOTFILES" -eq 1 ]; then
    if [ ! -d ~/.files ]; then
        _log_info "Cloning .files (the terminal configs)..."
        GIT_TERMINAL_PROMPT=0 git clone https://github.com/loureq177/.files.git ~/.files || _log_warn "Could not clone .files."
    fi
    if [ -f ~/.files/install.sh ]; then
        _log_info "Installing .files..."
        bash ~/.files/install.sh || _log_warn ".files did not install: the terminal keeps its defaults."
    fi
fi

_log_info "Linking home/ into ~..."
mkdir -p ~/.config ~/.local/share ~/.local/state ~/.local/bin ~/.local/libexec/hal ~/.cache
# The night light's slider writes its temperature here: a file of this machine, not a link
# into the repo (an older install's link keeps its value).
sunset="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprsunset.conf"
if [ -L "$sunset" ] || [ ! -e "$sunset" ]; then
    mkdir -p "$(dirname "$sunset")"
    if [ -e "$sunset" ]; then
        cp --remove-destination "$(readlink -f "$sunset")" "$sunset"
    else
        cp -f home/.config/hypr/hyprsunset.conf.example "$sunset"
    fi
fi
# Theme state (ui.toml and everything apply-ui renders) stays machine-local so switching
# themes never dirties the repo; migrate any legacy stow symlinks in place.
cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
# Default app associations (Settings › Default apps, xdg-mime) stay machine-local too.
mimeapps="$cfg_dir/mimeapps.list"
if [ -L "$mimeapps" ] || [ ! -e "$mimeapps" ]; then
    mkdir -p "$(dirname "$mimeapps")"
    if [ -e "$mimeapps" ]; then
        cp --remove-destination "$(readlink -f "$mimeapps")" "$mimeapps"
    else
        cp -f home/.config/mimeapps.list "$mimeapps"
    fi
fi
ui_toml="$cfg_dir/ui/ui.toml"
if [ -L "$ui_toml" ] || [ ! -e "$ui_toml" ]; then
    mkdir -p "$(dirname "$ui_toml")"
    if [ -e "$ui_toml" ]; then
        cp --remove-destination "$(readlink -f "$ui_toml")" "$ui_toml"
    else
        cp -f home/.config/ui/ui.toml "$ui_toml"
    fi
fi
for rendered in \
    ui/ui.sh hypr/ui.lua hypr/hyprtoolkit.conf \
    nvim/after/plugin/ui.lua gtk-3.0/gtk.css gtk-4.0/gtk.css \
    qt6ct/qt6ct.conf qt6ct/colors/ui.conf ghostty/ui.conf quickshell/ui.json \
    git/delta-ui.conf; do
    [ -L "$cfg_dir/$rendered" ] && rm -f "$cfg_dir/$rendered"
done
# Remove stale ~/.local/bin symlinks for scripts moved into ~/.local/libexec/hal.
for moved in home/.local/libexec/hal/*; do
    name="$(basename "$moved")"
    [ -L "$HOME/.local/bin/$name" ] && [ ! -e "$HOME/.local/bin/$name" ] && rm -f "$HOME/.local/bin/$name"
done
if ! err="$(stow --simulate --restow --target ~ home 2>&1)"; then
    _log_error "stow pre-flight failed (existing files in the way):"
    printf '%s\n' "$err" >&2
    _log_error "Move them aside or back them up, then re-run."
    exit 1
fi
stow --verbose --restow --target ~ home

# With --no-dotfiles, ensure Ghostty still loads hal's arch.conf and theme (ui.conf).
if [ ! -e "$cfg_dir/ghostty/config" ]; then
    mkdir -p "$cfg_dir/ghostty"
    printf 'config-file = arch.conf\n' >"$cfg_dir/ghostty/config"
fi

_log_info "Rendering the browser and the apps..."
"$HOME/.local/libexec/hal/apply-apps" --no-reload || _log_warn "Failed to render ~/.config/apps/apps.toml."

_log_info "Applying UI styles..."
"$HOME/.local/libexec/hal/apply-ui" --no-reload || _log_warn "Failed to apply UI styles."

# HAL MCP server: pinned FastMCP on uv's managed Python so Arch rolling updates never break it.
mcp_venv="${XDG_DATA_HOME:-$HOME/.local/share}/hal/mcp-venv"
_log_info "Installing HAL MCP runtime (FastMCP)..."
if uv venv --allow-existing --managed-python --python 3.14 "$mcp_venv" &&
    uv pip install --python "$mcp_venv/bin/python" 'fastmcp==3.4.17'; then
    _log_ok "HAL MCP runtime ready."
else
    _log_warn "Could not install FastMCP - 'hal mcp' stays unavailable until installed."
fi

# Dictation: Parakeet through onnx-asr on uv's own Python, so a system Python update leaves it
# alone; it and the model are pinned, an update changes nothing until this file does.
speech_dir="${XDG_DATA_HOME:-$HOME/.local/share}/parakeet/parakeet-tdt-0.6b-v3-onnx"
speech_rev=8f23f0c03c8761650bdb5b40aaf3e40d2c15f1ce
_log_info "Installing dictation (onnx-asr and the speech model)..."
uv tool install --managed-python --python 3.14 'onnx-asr[cpu]==0.12.0' --with 'onnxruntime==1.31.1' ||
    _log_warn "Could not install onnx-asr - dictation stays off."
mkdir -p "$speech_dir"
for f in config.json vocab.txt nemo128.onnx decoder_joint-model.int8.onnx encoder-model.int8.onnx; do
    [ -s "$speech_dir/$f" ] && continue
    if curl -fL --retry 2 -o "$speech_dir/$f.part" "https://huggingface.co/istupakov/parakeet-tdt-0.6b-v3-onnx/resolve/$speech_rev/$f"; then
        mv "$speech_dir/$f.part" "$speech_dir/$f"
    else
        rm -f "$speech_dir/$f.part"
        _log_warn "Could not download $f - dictation stays off until it is there."
        break
    fi
done
# Silero VAD trims silence before Parakeet decodes, cutting hallucinations and splitting long pauses.
vad_dir="${XDG_DATA_HOME:-$HOME/.local/share}/parakeet/silero-vad"
vad_rev=3f6fc3744b9720716e2db68232fedb082c5d03dc
mkdir -p "$vad_dir"
if [ ! -s "$vad_dir/silero_vad.onnx" ]; then
    if curl -fL --retry 2 -o "$vad_dir/silero_vad.onnx.part" "https://huggingface.co/istupakov/silero-vad-onnx/resolve/$vad_rev/silero_vad.onnx"; then
        mv "$vad_dir/silero_vad.onnx.part" "$vad_dir/silero_vad.onnx"
    else
        rm -f "$vad_dir/silero_vad.onnx.part"
        _log_warn "Could not download silero_vad.onnx - dictation will run without VAD."
    fi
fi
# The whisper.cpp model this replaced.
rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/parakeet/ggml-parakeet-tdt-0.6b-v3-q8_0.bin"

systemctl --user daemon-reload 2>/dev/null || true
# Every unit of this repo that can be enabled, and only those: other
# units in ~/.config/systemd/user are somebody else's business.
while IFS= read -r unit; do
    base="$(basename "$unit")"
    [[ "$base" == *@.* || "$base" == "shell-debug.service" ]] && continue
    enable_user_unit "$base"
done < <(grep -l '^\[Install\]' home/.config/systemd/user/*.{timer,service,socket,path} 2>/dev/null | sort)
# Shipped by their packages, configured here; the session starts them.
systemctl --user enable hypridle.service 2>/dev/null || _log_warn "Failed to enable hypridle.service."
systemctl --user enable hyprpolkitagent.service 2>/dev/null || _log_warn "Failed to enable hyprpolkitagent.service."
systemctl --user enable app-com.mitchellh.ghostty.service 2>/dev/null || _log_warn "Failed to enable Ghostty's service."
# Balanced stays balanced on battery: quicker starts, for some 0.6 W.
powerprofilesctl configure-battery-aware --disable 2>/dev/null || true
systemctl --user enable hyprsunset.service 2>/dev/null || _log_warn "Failed to enable hyprsunset.service."
systemctl --user enable wayland-pipewire-idle-inhibit.service 2>/dev/null ||
    _log_warn "Failed to enable wayland-pipewire-idle-inhibit.service."
