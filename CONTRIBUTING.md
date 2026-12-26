# Contributing to `hal`

Thank you for contributing to `hal`. Keep changes small, hardware-portable, and tested on a running desktop before opening a pull request.

## Development setup

Keep your live shell stowed from `~/.local/share/hal/home` and develop in a separate clone (for example `~/Projects/hal`):

```sh
git clone https://github.com/loureq177/hal.git ~/Projects/hal
cd ~/Projects/hal
git config core.hooksPath .githooks
```

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing module boundaries, IPC seams, or renderers.

## Making changes

- Edit source files only — never rendered outputs (`home/.config/ui/` via `hal apply-ui --no-reload`, `home/.config/apps/catalog.toml` via `hal apply-apps`).
- Keep `hal` hardware-portable: detect optional hardware or services at runtime so behavior no-ops cleanly on other machines.
- Follow the commit message format enforced by `.githooks/commit-msg`:
  - `area: short lowercase summary` (72 characters max, no trailing period)
  - Blank line before an optional body
  - No AI attribution trailers

## Running tests & live verification

Run the full test suite before pushing:

```sh
./tests/run
```

Verify changes live before opening a PR:
- Standalone CLI or libexec changes can run directly as `./home/.local/bin/hal <cmd>` or `./home/.local/libexec/hal/<cmd>`.
- Changes loaded by Quickshell, Hyprland, or systemd can be tested by temporarily swapping stow symlinks from your live install:
  ```sh
  LIVE=$(realpath "$(dirname "$(readlink -f ~/.local/bin/hal)")/../../..")
  [ "$LIVE" != "$PWD" ] && stow -D -t ~ -d "$LIVE" home && stow -R -t ~ home
  hal reload all
  ```
  Swap back to `$LIVE` when done.

## Releases

`hal` follows [Semantic Versioning](https://semver.org/). Maintainers cut releases from a clean `main` branch with:

```sh
scripts/release <X.Y.Z>
git push origin main v<X.Y.Z>
```

Pushing a `v*` tag triggers [.github/workflows/release.yml](.github/workflows/release.yml), which checks that the tag matches `VERSION`, generates release notes via `git-cliff` (`cliff.toml`), and publishes the GitHub Release.
