#!/usr/bin/env bats
# The pieces of the repo agree with each other: callers and handlers, units and
# scripts, stow packages and ignore rules, package lists and the tools used.

load helpers

QS="home/.config/quickshell"
UNITS="home/.config/systemd/user"

# --- quickshell --------------------------------------------------------------

@test "hyprland and quickshell control seam agrees (GlobalShortcut, bind IDs, Lua eval)" {
    run python3 "$BATS_TEST_DIRNAME/tools/qml_check.py" seam "$REPO"
    assert_status 0
}

@test "members used on quickshell singletons and JS modules exist" {
    run python3 "$BATS_TEST_DIRNAME/tools/qml_check.py" refs "$REPO"
    assert_status 0
}

@test "qml files referenced by name exist" {
    # Loader/Component sources and shader paths given as strings.
    local bad=0 ref file dir
    while IFS=: read -r file ref; do
        dir="$(dirname "$REPO/$file")"
        [[ -e "$dir/$ref" || -e "$REPO/$QS/$ref" ]] || { echo "$file: missing $ref" >&2; bad=1; }
    done < <(cd "$REPO" && grep -oE '"[A-Za-z0-9_.][A-Za-z0-9_./-]*\.(qml|qsb|frag|json|js)"' -r "$QS" --include='*.qml' | tr -d '"' | sort -u)
    [[ "$bad" -eq 0 ]]
}

@test "catalog.toml has free keys and the shell's icons, and apply-apps renders all of it" {
    run python3 "$BATS_TEST_DIRNAME/tools/qml_check.py" apps "$REPO"
    assert_status 0
}

@test "no dead code across quickshell, scripts, libraries, and UI templates" {
    run python3 "$BATS_TEST_DIRNAME/tools/qml_check.py" dead "$REPO"
    assert_status 0
}

# --- script references -------------------------------------------------------

@test "every referenced ~/.local/bin and ~/.local/libexec/hal script exists and is executable" {
    local bad=0 file name
    while IFS=: read -r file name; do
        # firefox-apply and ghostty-effects are linked from .files; bedtime and mesa-egl are FreshArchLinux's.
        if [[ ! -x "$REPO/home/.local/bin/$name" && "$name" != firefox-apply && "$name" != ghostty-effects && "$name" != bedtime && "$name" != mesa-egl ]]; then
            echo "$file refers to .local/bin/$name, which does not exist" >&2
            bad=1
        fi
    done < <(
        cd "$REPO" && repo_files | grep -v '^tests/' | tr '\n' '\0' |
            xargs -0 grep -IoE '\.local/bin/[A-Za-z0-9_-]+' 2>/dev/null |
            sed -E 's|:\.local/bin/|:|' | sort -u
    )
    while IFS=: read -r file name; do
        if [[ ! -x "$REPO/home/.local/libexec/hal/$name" ]]; then
            echo "$file refers to .local/libexec/hal/$name, which does not exist" >&2
            bad=1
        fi
    done < <(
        cd "$REPO" && repo_files | grep -v '^tests/' | tr '\n' '\0' |
            xargs -0 grep -IoE '\.local/libexec/hal/[A-Za-z0-9_-]+' 2>/dev/null |
            sed -E 's|:\.local/libexec/hal/|:|' | sort -u
    )
    [[ "$bad" -eq 0 ]]
}

@test "hal bash dispatcher fast-path commands match help.LIBEXEC_PASSTHROUGH and libexec/hal" {
    run python3 -B - "$REPO" <<'EOF'
import re, sys
from pathlib import Path
repo = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(repo / "home/.local/lib"))
from hal.help import LIBEXEC_PASSTHROUGH

dispatcher = (repo / "home/.local/bin/hal").read_text(encoding="utf-8")
# Extract every case label before `mcp)`.
body = dispatcher.split('case "${1:-}" in', 1)[1].split("mcp)", 1)[0]
fast_cmds = set()
for m in re.finditer(r"^\s*([a-z0-9_| -]+)\)\s*$", body, re.M):
    for tok in m.group(1).split("|"):
        tok = tok.strip()
        if tok:
            fast_cmds.add(tok)

expected = set()
for cmd, (script, _desc, aliases) in LIBEXEC_PASSTHROUGH.items():
    expected.add(cmd)
    expected.update(aliases)
    target = repo / "home/.local/libexec/hal" / script
    assert target.is_file() and (target.stat().st_mode & 0o111), f"missing executable {target}"

assert fast_cmds == expected, f"dispatcher {sorted(fast_cmds)} != registry {sorted(expected)}"
EOF
    assert_status 0
}

@test "sourced shell libraries exist" {
    local bad=0 file name
    while IFS=: read -r file name; do
        [[ -f "$REPO/home/.local/lib/$name" ]] ||
            { echo "$file sources missing .local/lib/$name" >&2; bad=1; }
    done < <(cd "$REPO" && grep -IoE '\.local/lib/[A-Za-z0-9_./-]+' -r home install.sh install | sed -E 's|:\.local/lib/|:|' | sort -u)
    [[ "$bad" -eq 0 ]]
}

# --- systemd -----------------------------------------------------------------

@test "every timer has its service, and can be enabled" {
    local timer
    for timer in "$REPO/$UNITS"/*.timer; do
        [[ -f "${timer%.timer}.service" ]] || fail "no service for ${timer##*/}"
        grep -q '^\[Install\]' "$timer" || fail "${timer##*/} has no [Install] section"
    done
}

@test "units install.sh enables say what pulls them in" {
    local unit
    for unit in "$REPO/$UNITS"/*.{timer,service,socket}; do
        grep -q '^\[Install\]' "$unit" || continue
        grep -q '^WantedBy=' "$unit" || fail "${unit##*/} has [Install] but no WantedBy=, so 'enable' does nothing"
    done
}

@test "session services belong to the Hyprland session, not to the login" {
    local unit
    for unit in "$REPO/$UNITS"/*.service; do
        grep -q '^\[Install\]' "$unit" || continue
        grep -qx 'WantedBy=hyprland-session.target' "$unit" || fail "${unit##*/} is not wanted by hyprland-session.target"
        grep -qx 'PartOf=hyprland-session.target' "$unit" || fail "${unit##*/} does not stop with hyprland-session.target"
        grep -qE '^After=.*\bhyprland-session\.target\b' "$unit" || fail "${unit##*/} lacks After=hyprland-session.target and would block session startup (quickshell/lockscreen)"
    done
}

@test "install/user.sh enables external units that the package lists install" {
    local pkg
    for pkg in hypridle hyprpolkitagent hyprsunset; do
        grep -q "enable $pkg.service" "$REPO/install/user.sh" || fail "install/user.sh does not enable $pkg.service"
        grep -qx "$pkg" "$REPO/packages.txt" || fail "packages.txt does not install $pkg"
    done
}

@test "every /etc config has its package in the lists" {
    # config under etc/ -> the package that reads it
    local -A owner=(
        [etc/systemd/zram-generator.conf]=zram-generator
        [etc/pam.d/quickshell]=quickshell
        [etc/xdg/reflector/reflector.conf]=reflector
    )
    local file
    for file in "${!owner[@]}"; do
        [[ -f "$REPO/$file" ]] || fail "$file is gone: drop it from this test"
        grep -qx "${owner[$file]}" "$REPO/packages.txt" || fail "$file needs ${owner[$file]}, which packages.txt does not install"
    done
}

@test "no listed package needs a repository that install.sh does not enable" {
    need pacman
    pacman -Si pacman >/dev/null 2>&1 || skip "no pacman sync database"
    local pkgs
    mapfile -t pkgs < <(listed_packages "$REPO"/{packages.txt,packages-laptop.txt})
    local outside
    outside="$(pacman -Si "${pkgs[@]}" 2>/dev/null | awk '/^Repository/ {repo=$3} /^Name/ && repo != "core" && repo != "extra" {print $3 " (" repo ")"}')"
    [[ -z "$outside" ]] || fail "not in core/extra, which is all a fresh pacman.conf enables:" "$outside"
}

@test "units the session target pulls in exist" {
    local unit
    for unit in $(sed -n 's/^Wants=//p' "$REPO/$UNITS/hyprland-session.target.d/session.conf"); do
        [[ -f "$REPO/$UNITS/$unit" ]] || fail "hyprland-session.target wants $unit, which is not in the repo"
    done
}

@test "systemd drop-ins use absolute Exec paths" {
    local bad
    bad="$(cd "$REPO" && grep -rnE '^\s*Exec(Start|Reload|Stop)\s*=\s*-?[^/%/\s]' "$UNITS" --include='*.conf' || true)"
    [[ -z "$bad" ]] || fail "relative Exec path in systemd drop-in:" "$bad"
}

@test "shell scripts use locale-safe EPOCHREALTIME" {
    local bad
    bad="$(cd "$REPO" && grep -rnF '${EPOCHREALTIME/./}' home install etc 2>/dev/null || true)"
    [[ -z "$bad" ]] || fail "use \${EPOCHREALTIME/[.,]/} so commas in European locales work:" "$bad"
}

@test "systemd accepts the unit files" {
    need systemd-analyze
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
    # Not this machine's units and drop-ins.
    export XDG_CONFIG_HOME="$HOME/.config"
    mkdir -p "$HOME/.config/systemd" "$HOME/.local" "$XDG_RUNTIME_DIR"
    cp -r "$REPO/$UNITS" "$HOME/.config/systemd/user"
    cp -r "$REPO/home/.local/bin" "$HOME/.local/bin"
    cp -r "$REPO/home/.local/libexec" "$HOME/.local/libexec"
    cd "$HOME/.config/systemd/user"
    run systemd-analyze --user verify ./*.service ./*.timer ./*.socket
    [[ "$output" != *"Failed to initialize manager"* ]] || skip "systemd cannot start a user manager here"
    # A system binary that is simply not installed on this machine is not a unit bug.
    local problems
    problems="$(grep -vE 'Command /usr/bin/\S+ is not executable|^$' <<<"$output" || true)"
    [[ -z "$problems" ]] || fail "$problems"
}

# --- apply-ui ----------------------------------------------------------------

@test "the files apply-ui renders from ui.toml are committed up to date" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    mkdir -p "$XDG_CONFIG_HOME"
    cp -r "$REPO/home/.config/ui" "$XDG_CONFIG_HOME/ui"
    run python3 "$REPO/home/.local/libexec/hal/apply-ui" --no-reload
    assert_status 0
    local f found bad=0
    while IFS= read -r f; do
        found=""
        [[ -f "$REPO/home/.config/$f" ]] && found="$REPO/home/.config/$f"
        if [[ -z "$found" ]]; then
            echo "apply-ui writes $f, which is not in the repo" >&2
            bad=1
        elif ! diff -u "$found" "$XDG_CONFIG_HOME/$f" >&2; then
            echo "STALE: $f (run apply-ui and commit the result)" >&2
            bad=1
        fi
    done < <(cd "$XDG_CONFIG_HOME" && find . -type f ! -path './ui/templates/*' ! -path './ui/ui.toml' | sed 's|^\./||')
    [[ "$bad" -eq 0 ]]
}

# --- stow --------------------------------------------------------------------

# stow_ignored PACKAGE: paths stow refuses to link, with every directory
# already present in the target so nothing is hidden behind a folded dir link.
stow_ignored() {
    local target="$BATS_TEST_TMPDIR/target-$1" dir
    while IFS= read -r dir; do mkdir -p "$target/$dir"; done < <(cd "$REPO/$1" && find . -type d -not -path '*/node_modules*')
    (cd "$REPO" && stow --verbose=4 --simulate --target "$target" "$1" 2>&1) |
        sed -n 's/^ *Ignoring path \(.*\) due to .*/\1/p' | sort -u
}

@test "tracked symlinks point at files that exist" {
    # repo_files skips them (-f follows the link), so nothing else would notice.
    local f bad=0
    while IFS= read -r f; do
        [[ -e "$REPO/$f" ]] || { echo "$f -> $(readlink "$REPO/$f") is broken" >&2; bad=1; }
    done < <(git -C "$REPO" ls-files -s | awk '$1 == 120000 { print $4 }')
    [[ "$bad" -eq 0 ]]
}

@test "stow links every tracked file except the ones meant to stay in the repo" {
    need stow
    # Docs, machine-local files, and apply-ui's runtime theme files stay unlinked so
    # switching themes or machine settings never dirties the repo.
    local allowed='^((.*/)?README\.md|\.config/hypr/local\.lua|\.config/mimeapps\.list|\.config/ui/ui\.(toml|sh)|\.config/hypr/(ui\.lua|hyprtoolkit\.conf)|\.config/nvim/after/plugin/ui\.lua|\.config/gtk-[34]\.0/gtk\.css|\.config/qt6ct/(qt6ct\.conf|colors/ui\.conf)|\.config/ghostty/ui\.conf|\.config/quickshell/ui\.json|\.config/git/delta-ui\.conf)$'
    local path bad=0
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        git -C "$REPO" ls-files --error-unmatch "home/$path" >/dev/null 2>&1 || continue
        [[ "$path" =~ $allowed ]] && continue
        echo "home/$path is tracked but .stowrc keeps stow from linking it" >&2
        bad=1
    done < <(stow_ignored home)
    [[ "$bad" -eq 0 ]]
}

@test "stow never links secrets or machine-local files" {
    need stow
    local pkgs="$BATS_TEST_TMPDIR/pkgs" target="$BATS_TEST_TMPDIR/home"
    mkdir -p "$pkgs/fix/.ssh" "$pkgs/fix/.config/hypr" "$target/.ssh" "$target/.config/hypr"
    cp "$REPO/.stowrc" "$pkgs/.stowrc"
    local secret=(.env .env.local .env-production .ssh/id_ed25519 .ssh/id_rsa .ssh/id_ed25519.pub .ssh/known_hosts
        .ssh/known_hosts.old service.json backup.conf config.local .zshrc.local .zsh_history .config/hypr/local.lua)
    local wanted=(.zshenv .ssh/config.example .config/hypr/local.lua.example .config/hypr/hyprland.lua)
    local f
    for f in "${secret[@]}" "${wanted[@]}"; do : >"$pkgs/fix/$f"; done
    (cd "$pkgs" && stow --target "$target" fix)

    local bad=0
    for f in "${secret[@]}"; do
        [[ ! -e "$target/$f" ]] || { echo "linked although it must stay private: $f" >&2; bad=1; }
    done
    for f in "${wanted[@]}"; do
        [[ -e "$target/$f" ]] || { echo "not linked although it is an ordinary dotfile: $f" >&2; bad=1; }
    done
    [[ "$bad" -eq 0 ]]
}

@test "stowing home leaves no dangling links" {
    need stow
    local target="$BATS_TEST_TMPDIR/target"
    mkdir -p "$target"
    (cd "$REPO" && stow --target "$target" home)
    [[ -z "$(find "$target" -xtype l)" ]] || fail "dangling links:" "$(find "$target" -xtype l)"
}

# --- package lists -----------------------------------------------------------

listed_packages() {
    sed -e 's/\r$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$@" | grep -vE '^(#|$)'
}

@test "package lists have no duplicates or malformed names" {
    local lists=("$REPO"/{packages.txt,packages-laptop.txt})
    local dups
    dups="$(listed_packages "${lists[@]}" | sort | uniq -d)"
    [[ -z "$dups" ]] || fail "listed more than once:" "$dups"
    local odd
    odd="$(listed_packages "${lists[@]}" | grep -vE '^[a-z0-9@._+-]+$' || true)"
    [[ -z "$odd" ]] || fail "not a package name:" "$odd"
    odd="$(listed_packages "$REPO/flatpak.txt" | grep -vE '^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+){2,}$' || true)"
    [[ -z "$odd" ]] || fail "not a flatpak app id:" "$odd"
}

@test "official packages exist in the pacman repositories" {
    need pacman
    pacman -Si pacman >/dev/null 2>&1 || skip "no pacman sync database"
    local pkgs
    mapfile -t pkgs < <(listed_packages "$REPO"/{packages.txt,packages-laptop.txt})
    run pacman -Si "${pkgs[@]}"
    local missing
    missing="$(grep -E "^error: package '.*' was not found" <<<"$output" || true)"
    [[ -z "$missing" ]] || fail "$missing"
}

@test "packages built here are not in the official repositories" {
    need pacman
    pacman -Si pacman >/dev/null 2>&1 || skip "no pacman sync database"
    local pkgs=() dir
    for dir in "$REPO"/home/.local/share/pkgbuilds/*/; do
        pkgs+=("$(basename "$dir")")
    done
    local official
    official="$(pacman -Si "${pkgs[@]}" 2>/dev/null | awk '/^Name[[:space:]]*:/ { print $3 }')"
    [[ -z "$official" ]] || fail "now in official repos (move from home/.local/share/pkgbuilds to packages.txt):" "$official"
}

@test "every PKGBUILD says where its newest release is" {
    local f
    for f in "$REPO"/home/.local/share/pkgbuilds/*/PKGBUILD; do
        grep -q '^_latest()' "$f" || fail "${f#"$REPO"/} has no _latest"
    done
}

@test "the package lists install every program the scripts and units need" {
    need pacman pactree
    pacman -Si pacman >/dev/null 2>&1 || skip "no pacman sync database"
    # Programs the dotfiles call. Keep in step with the scripts; optional
    # tools guarded by `command -v` (showtime, fwupdmgr, ...) are left out.
    local needed=(
        qs notify-send nmcli brightnessctl checkupdates pacdiff paccache cliphist wl-copy wl-paste
        hyprctl Hyprland hypridle hyprsunset hyprpicker pw-record sox uv flock jq grim slurp socat
        tesseract canberra-gtk-play satty wf-recorder pactl wpctl v4l2-ctl powerprofilesctl
        curl playerctl stow python3 dconf systemd-inhibit xdg-open ghostty flatpak git
    )
    # Not here: the browser and the specials' apps (catalog.toml, checked above) and
    # the terminal's tools (.files' packages-arch.txt).
    # Not installable from a list: prime-run only matters on NVIDIA machines.
    local unit_bins
    mapfile -t unit_bins < <(grep -ohE '^Exec[A-Za-z]*=-?/usr/bin/[A-Za-z0-9_.-]+' "$REPO/$UNITS"/*.service | sed 's|.*/||' | sort -u)

    local provided
    provided="$(
        { listed_packages "$REPO"/{packages.txt,packages-laptop.txt}; ls "$REPO/home/.local/share/pkgbuilds"; echo base; } |
            xargs -P "$(nproc 2>/dev/null || echo 4)" -I{} sh -c 'pactree -lu "$1" 2>/dev/null || pactree -slu "$1" 2>/dev/null || echo "$1"' _ {} | sort -u
    )"

    local cmd path owner bad=0
    for cmd in "${needed[@]}" "${unit_bins[@]}"; do
        path="$(command -v "$cmd" 2>/dev/null)" || { echo "skipping $cmd: not installed here" >&3; continue; }
        owner="$(pacman -Qqo "$path" 2>/dev/null)" || continue
        if ! grep -qxF "$owner" <<<"$provided"; then
            echo "'$cmd' comes from '$owner', which no package list installs" >&2
            bad=1
        fi
    done
    [[ "$bad" -eq 0 ]]
}

# --- misc --------------------------------------------------------------------

@test "the default wallpaper that 'wallpaper init' falls back to is in the repo" {
    [[ -s "$REPO/home/.config/hypr/wallpapers/hyprland.webp" ]]
}

@test "example files keep their real counterparts out of git" {
    local example real
    while IFS= read -r example; do
        real="${example%.example}"
        git -C "$REPO" check-ignore -q "$real" || fail "$real would be committed (not in .gitignore), but $example suggests it is machine-local"
    done < <(repo_files '*.example')
}

@test "VERSION is valid SemVer and matches hal --version" {
    local ver
    [[ -s "$REPO/VERSION" ]] || fail "missing root VERSION file"
    ver="$(tr -d '[:space:]' <"$REPO/VERSION")"
    [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "VERSION is not valid SemVer: $ver"
    run "$REPO/home/.local/bin/hal" --version
    assert_status 0
    [[ "$output" == "hal $ver" ]] || fail "hal --version ($output) != hal $ver"
}
