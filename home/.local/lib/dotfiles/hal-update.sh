# shellcheck shell=bash
# Self-update helper for `hal update` (sourced by libexec/hal/sysupdate).
# Tracks origin/main via fast-forward merge, applies only changed targets, and reloads live components.

hal_find_repo() {
    local resolved candidate fallback
    if [[ -n "${HAL_REPO:-}" ]]; then
        [[ -e "$HAL_REPO/.git" && -f "$HAL_REPO/home/.local/bin/hal" ]] || return 1
        printf '%s\n' "$HAL_REPO"
        return 0
    fi
    if [[ -e "$HOME/.local/bin/hal" ]]; then
        resolved=$(readlink -f "$HOME/.local/bin/hal" 2>/dev/null || true)
        if [[ "$resolved" == */home/.local/bin/hal ]]; then
            candidate=${resolved%/home/.local/bin/hal}
            if [[ -e "$candidate/.git" ]]; then
                printf '%s\n' "$candidate"
                return 0
            fi
        fi
    fi
    fallback="${XDG_DATA_HOME:-$HOME/.local/share}/hal"
    if [[ -e "$fallback/.git" && -f "$fallback/home/.local/bin/hal" ]]; then
        printf '%s\n' "$fallback"
        return 0
    fi
    return 1
}

_hal_version_in() {
    local file="$1/VERSION"
    [[ -r "$file" ]] || return 1
    tr -d '[:space:]' <"$file"
}

_hal_any_changed() {
    local pattern=$1 path
    for path in "${_HAL_CHANGED[@]}"; do
        [[ "$path" =~ $pattern ]] && return 0
    done
    return 1
}

_hal_preserve_local_file() {
    local src=$1 dest=$2
    [[ -L "$dest" || ! -e "$dest" ]] || return 0
    mkdir -p "$(dirname "$dest")"
    if [[ -e "$dest" ]]; then
        cp --remove-destination "$(readlink -f "$dest")" "$dest"
    elif [[ -f "$src" ]]; then
        cp -f "$src" "$dest"
    fi
}

_hal_restow() {
    local repo=$1 cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}" moved name err
    mkdir -p "$HOME/.config" "$HOME/.local/share" "$HOME/.local/state" \
        "$HOME/.local/bin" "$HOME/.local/libexec/hal" "$HOME/.cache"
    _hal_preserve_local_file "$repo/home/.config/hypr/hyprsunset.conf.example" "$cfg_dir/hypr/hyprsunset.conf"
    _hal_preserve_local_file "$repo/home/.config/mimeapps.list" "$cfg_dir/mimeapps.list"
    _hal_preserve_local_file "$repo/home/.config/ui/ui.toml" "$cfg_dir/ui/ui.toml"
    for moved in "$repo"/home/.local/libexec/hal/*; do
        [[ -e "$moved" ]] || continue
        name=$(basename "$moved")
        [[ -L "$HOME/.local/bin/$name" && ! -e "$HOME/.local/bin/$name" ]] && rm -f "$HOME/.local/bin/$name"
    done
    if ! err=$(cd "$repo" && stow --simulate --restow --target "$HOME" home 2>&1); then
        printf '%s\n' "$err"
        echo "stow conflict (move conflicting files aside)"
        return 1
    fi
    (cd "$repo" && stow --restow --target "$HOME" home) || return 1
}

_hal_sync_mcp() {
    local repo=$1 spec want have mcp_venv
    command -v uv >/dev/null 2>&1 || return 0
    spec=$(sed -n 's/^FASTMCP_SPEC="\([^"]*\)"/\1/p' "$repo/home/.local/bin/hal" | head -n 1)
    [[ -n "$spec" ]] || return 0
    mcp_venv="${XDG_DATA_HOME:-$HOME/.local/share}/hal/mcp-venv"
    want=${spec#*==}
    if [[ "$want" != "$spec" && -x "$mcp_venv/bin/python" ]]; then
        have=$("$mcp_venv/bin/python" -c 'import importlib.metadata as m; print(m.version("fastmcp"))' 2>/dev/null || true)
        [[ "$have" == "$want" ]] && return 0
    fi
    task_status "Syncing MCP runtime"
    uv venv --allow-existing --managed-python --python 3.14 "$mcp_venv" &&
        uv pip install --python "$mcp_venv/bin/python" "$spec"
}

_hal_sync_units() {
    local repo=$1 unit base
    command -v systemctl >/dev/null 2>&1 || return 0
    systemctl --user daemon-reload 2>/dev/null || true
    while IFS= read -r unit; do
        base=$(basename "$unit")
        [[ "$base" == *@.* || "$base" == "shell-debug.service" ]] && continue
        if [[ "$base" == *.timer || "$base" == *.path ]]; then
            systemctl --user enable --now "$base" 2>/dev/null || true
        else
            systemctl --user enable "$base" 2>/dev/null || true
        fi
    done < <(grep -l '^\[Install\]' "$repo"/home/.config/systemd/user/*.{timer,service,socket,path} 2>/dev/null | sort)
}

_hal_apply_changes() {
    local repo=$1 cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}" did_apps=0 did_ui=0
    if _hal_any_changed '^(home/|install/user\.sh|\.stowrc)'; then
        task_status "Linking home/"
        _hal_restow "$repo" || return 1
    fi
    if _hal_any_changed '^(packages(-laptop)?\.txt|etc/|install/system\.sh)'; then
        task_status "Syncing system config"
        if sudo -n true 2>/dev/null; then
            sudo -n env XDG_CONFIG_HOME="$cfg_dir" "$repo/install/system.sh" --user "$USER" --no-upgrade --no-autologin ||
                _HAL_WARNS+=("system config sync failed — run: sudo $repo/install/system.sh --user $USER --no-upgrade --no-autologin")
        else
            _HAL_WARNS+=("system files changed — run: sudo $repo/install/system.sh --user $USER --no-upgrade --no-autologin")
        fi
    fi
    if _hal_any_changed '^flatpak\.txt$' && command -v flatpak >/dev/null 2>&1; then
        task_status "Syncing Flatpaks"
        pkglist "$repo/flatpak.txt" | xargs -r -d '\n' flatpak install --user -y --or-update flathub ||
            _HAL_WARNS+=("Flatpak sync failed")
    fi
    if _hal_any_changed '^(home/\.config/apps/|home/\.local/libexec/hal/apply-apps)' && [[ -f "$cfg_dir/apps/apps.toml" ]]; then
        task_status "Rendering apps"
        if "$HOME/.local/libexec/hal/apply-apps" --no-reload; then
            did_apps=1
        else
            _HAL_WARNS+=("apply-apps failed")
        fi
    fi
    if _hal_any_changed '^(home/\.config/ui/|home/\.local/libexec/hal/apply-ui)'; then
        task_status "Rendering UI"
        if "$HOME/.local/libexec/hal/apply-ui" --no-reload; then
            did_ui=1
        else
            _HAL_WARNS+=("apply-ui failed")
        fi
    fi
    if _hal_any_changed '^(install/user\.sh|home/\.local/bin/hal)'; then
        _hal_sync_mcp "$repo" || _HAL_WARNS+=("MCP runtime sync failed")
    fi
    if _hal_any_changed '^home/\.config/systemd/user/'; then
        task_status "Syncing user units"
        _hal_sync_units "$repo"
    fi
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        if ((did_apps || did_ui)) || _hal_any_changed '^home/\.config/hypr/'; then
            task_status "Reloading Hyprland"
            command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
        fi
        if ((did_apps || did_ui)) || _hal_any_changed '^home/\.config/quickshell/'; then
            task_status "Reloading Quickshell"
            command -v systemctl >/dev/null 2>&1 && systemctl --user restart quickshell.service >/dev/null 2>&1 || true
        fi
    fi
}

_hal_log_commits() {
    local repo=$1 old_rev=$2 target_rev=$3 count=$4 sha subject shown=0
    local -a log_args=(log --no-merges --format='%h%x09%s' "$old_rev..$target_rev")
    local entries
    entries=$(git -C "$repo" "${log_args[@]}")
    [[ -n "$entries" ]] || entries=$(git -C "$repo" log --format='%h%x09%s' "$old_rev..$target_rev")
    while IFS=$'\t' read -r sha subject; do
        [[ -n "$sha" ]] || continue
        task_detail "$(printf '    %s  %s%s%s' "$sha" "$_C_DIM" "$subject" "$_C_NC")"
        shown=$((shown + 1))
        ((shown >= 10)) && break
    done <<<"$entries"
    if ((count > shown)); then
        task_detail "$(printf '    %s... and %d more%s' "$_C_DIM" $((count - shown)) "$_C_NC")"
    fi
}

hal_self_update() {
    local repo branch dirty old_rev target_rev old_ver new_ver count plural summary warn
    _HAL_CHANGED=()
    _HAL_WARNS=()

    repo=$(hal_find_repo) || {
        echo "⚠ checkout not found (skipped)"
        return 0
    }
    command -v git >/dev/null 2>&1 || {
        echo "⚠ git not installed (skipped)"
        return 0
    }
    git -C "$repo" remote get-url origin >/dev/null 2>&1 || {
        echo "⚠ no origin remote (skipped)"
        return 0
    }

    branch=$(git -C "$repo" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
    if [[ "$branch" != "main" ]]; then
        echo "⚠ on ${branch:-detached HEAD} (skipped)"
        return 0
    fi
    dirty=$(git -C "$repo" status --porcelain --untracked-files=no 2>/dev/null || true)
    if [[ -n "$dirty" ]]; then
        echo "⚠ dirty working tree (skipped)"
        return 0
    fi

    task_status "Checking origin/main"
    GIT_TERMINAL_PROMPT=0 git -C "$repo" fetch --quiet --tags origin main || return 1
    old_rev=$(git -C "$repo" rev-parse HEAD) || return 1
    target_rev=$(git -C "$repo" rev-parse origin/main) || return 1
    old_ver=$(_hal_version_in "$repo" || true)

    if [[ "$old_rev" == "$target_rev" ]]; then
        echo "Up to date${old_ver:+ (v$old_ver)}"
        return 0
    fi
    if ! git -C "$repo" merge-base --is-ancestor "$old_rev" "$target_rev"; then
        echo "⚠ local main diverged (skipped)"
        return 0
    fi

    task_status "Pulling changes"
    git -C "$repo" merge --ff-only --quiet "$target_rev" || return 1
    new_ver=$(_hal_version_in "$repo" || true)
    mapfile -t _HAL_CHANGED < <(git -C "$repo" diff --name-only "$old_rev" "$target_rev")
    count=$(git -C "$repo" rev-list --no-merges --count "$old_rev..$target_rev")
    ((count > 0)) || count=$(git -C "$repo" rev-list --count "$old_rev..$target_rev")
    _hal_log_commits "$repo" "$old_rev" "$target_rev" "$count"

    _hal_apply_changes "$repo" || return 1

    for warn in "${_HAL_WARNS[@]}"; do
        task_detail "$(printf '    %s⚠ %s%s' "$_C_YELLOW" "$warn" "$_C_NC")"
        [[ -n "${TASKS_DIR:-}" ]] && printf '%s\n' "$warn" >>"$TASKS_DIR/hal.attention"
    done

    plural="commits"
    ((count == 1)) && plural="commit"
    if [[ -n "$old_ver" && -n "$new_ver" && "$old_ver" != "$new_ver" ]]; then
        summary="v$old_ver → v$new_ver ($count $plural)"
    else
        summary="${old_rev:0:7} → ${target_rev:0:7} ($count $plural)"
    fi
    if ((${#_HAL_WARNS[@]} > 0)); then
        echo "⚠ $summary"
    else
        echo "$summary"
    fi
}
