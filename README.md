# Dotfiles

[![install-matrix](https://github.com/villavicencio/dotfiles/actions/workflows/install-matrix.yml/badge.svg)](https://github.com/villavicencio/dotfiles/actions/workflows/install-matrix.yml)

Personal dotfiles — the single source of truth for two Macs (a primary
personal machine and a corporate-managed work machine) and a Windows gaming PC.
The Macs are managed by [Dotbot](https://github.com/anishathalye/dotbot):
idempotent symlinking plus a handful of helper scripts that install Homebrew
packages, Oh My Zsh, tmux/nvim plugins, Nerd Fonts, and a gitleaks pre-commit
hook. Windows has its own PowerShell installer (see [Windows](#windows)).

## Install

```sh
git clone https://github.com/villavicencio/dotfiles.git ~/Projects/Personal/dotfiles
cd ~/Projects/Personal/dotfiles
./install
```

`./install` runs a shared `dotbot-conf/base.yaml` then the platform layer
(`dotbot-conf/darwin.yaml` on macOS, `dotbot-conf/linux.yaml` on Linux) automatically. Preview the Dotbot changes without applying them (after the
one-time Dotbot submodule init the wrapper always does):

```sh
./install --dry-run
```

The dry run previews every Dotbot directive (links, created dirs, shell steps)
without applying any of them. One caveat: the `install` wrapper first
syncs/initializes its vendored Dotbot submodule, so on a brand-new clone the
`dotbot/` submodule gets checked out (a one-time git operation) before the
preview runs — the *config* is untouched, but that submodule init is not itself
a dry run. After a first install, make zsh your default shell and re-login:

```sh
chsh -s "$(which zsh)"
```

### Windows

With Developer Mode on (for symlinks), PowerShell 7 and git installed
(`winget install Microsoft.PowerShell Git.Git`):

```powershell
git -c core.autocrlf=input clone https://github.com/villavicencio/dotfiles.git $HOME\Projects\Personal\dotfiles
cd $HOME\Projects\Personal\dotfiles
pwsh -File install.ps1 -DryRun   # preview; changes nothing
pwsh -File install.ps1
```

`install.ps1` installs `windows/packages.json` with winget, links the configs
shared with macOS (git ignore/attributes, Starship, lazygit, the global
`CLAUDE.md`, the Neovim config), writes stubs for `~/.gitconfig` and the PowerShell
profile, installs the gitleaks pre-commit hook, and restores the pinned Neovim
plugins. Details in [`docs/reference/windows.md`](docs/reference/windows.md).

### WSL (Linux on the Windows PC)

The regular Linux layer runs inside WSL Ubuntu, from its own clone:

```sh
# in PowerShell: wsl --install -d Ubuntu-26.04 --no-launch   (same release CI tests)
#   then first launch, which creates your Linux user: wsl -d Ubuntu-26.04
git clone https://github.com/villavicencio/dotfiles.git ~/Projects/Personal/dotfiles
cd ~/Projects/Personal/dotfiles
./install --dry-run
./install        # prompts for your Linux password (sudo, then chsh)
```

Details in [`docs/reference/wsl-linux.md`](docs/reference/wsl-linux.md).

## The `dot` command

`bin/dot` (symlinked to `~/.local/bin/dot`) is a small dispatcher for common
operations — no new dependencies:

| Command | What |
|---|---|
| `dot doctor` | read-only health check (symlinks resolve, OMZ/TPM plugins, brew bundle, alias binaries, gitleaks on tracked files, INDEX/HANDOFF freshness, toolchain shadowing). Exits non-zero on any failure; makes no changes. |
| `dot check` | static checks — `shellcheck` + `zsh -n`/`bash -n` + a Dotbot dry-run parse. A local mirror of what CI would reject. |
| `dot bench` | 10× interactive-`zsh` startup; prints the distribution and median/max against the 300 ms budget. |
| `dot explain <name>` | locate and print an alias / function / key-binding definition. |
| `dot drift` | package/global-install drift report (`helpers/report_drift.sh`). |
| `dot docs-index` | regenerate `docs/solutions/INDEX.md`. |
| `dot install [args…]` | passthrough to `./install`. |
| `dot update` | `topgrade`. |

## Hermes agents: `atlas` and `syd`

Two shell commands start the Hermes agents. They live in `zsh/functions/atlas.sh` and
`syd.sh`. (Axiom, a third agent, was retired on 2026-12-14.)

| Command | Agent | What it does |
|---|---|---|
| `atlas` | Atlas: Hermes's `default` profile, on hal, run by the `david` account (since 2026-12-17) | **On a desk Mac:** opens a tab in Orca's `hermes` project (on hal) and enters Atlas's tmux session as `david`, with no `sudo`. **On hal as `david`:** Hermes's own `atlas` wrapper in `~/.local/bin`, in the current terminal. |
| `syd` | Syd: the `syd` profile, on the personal Mac only | Runs `hermes -p syd --tui` in the current terminal and passes on any arguments. |

From a desk Mac, the first `atlas` starts Atlas in tmux, and later ones attach to it. Quitting
Atlas leaves you at hal's shell, and closing the tab leaves Atlas running. On hal itself,
`atlas` is a plain Hermes session in the current terminal, so closing that terminal ends it;
for the persistent console there, run `tmux -L atlas new -A -s atlas 'hermes -p default; exec zsh -il'`.
The desk Mac `atlas` takes no arguments.

```bash
syd                  # new session in the TUI
syd -c               # continue the last session
syd -r <id>          # resume a session
syd sessions list    # list sessions
```

In Orca, a new terminal (the plus sign) is a plain shell, so type the command. Don't use
Orca's built-in Hermes agent for Syd. It runs `hermes --tui`, which starts the
default profile.

## Layout

| Path | What |
|---|---|
| `brew/` | `Brewfile` — all Homebrew formulae and casks |
| `zsh/` | `zshenv`, `zshrc`, `alias.sh`, `functions.sh`, `functions/` |
| `git/` | `gitconfig`, `gitignore`, `gitattributes` |
| `nvim/` | Neovim config (NvChad v2.5; the whole dir is linked as `~/.config/nvim`, `%LOCALAPPDATA%\nvim` on Windows) |
| `tmux/` | tmux config, status-bar scripts, window-meta persistence |
| `starship/` | Starship prompt config |
| `iterm/` | iTerm2 profile settings |
| `helpers/` | install scripts run by the Dotbot pipeline |
| `claude/` | Claude Code config, statusline, hooks (symlinked into `~/.claude/`) |
| `docs/` | solution write-ups (`docs/solutions/`) and planning artifacts |
| `ci/` | CI assets (Dockerfile for the install-matrix workflow) |
| `windows/` | Windows layer for `install.ps1`: winget packages, gitconfig overrides, PowerShell profile, Windows Terminal fragment, nvim plugin bootstrap |

## Machine-specific overrides (not tracked)

- **`~/env.sh`** — sourced last in `zshrc`; local-only exports, aliases, `PATH`.
- **`~/.gitconfig.local`** — included at the end of `git/gitconfig`; set a
  work email here to override the personal default.
- **`~/.ssh/config`** — per-machine host aliases live here; not tracked.

## Reminders

- **About May 2027:** re-authenticate the Garmin MCP connector on hal; its tokens were
  issued 2026-11-10 and last roughly six months. Steps:
  [`docs/reference/hal-garmin-mcp.md`](docs/reference/hal-garmin-mcp.md).

## Conventions

- Never hardcode `/Users/<name>` (use `$HOME`) or a Homebrew prefix (use
  `$BREW_PREFIX`, set from `uname -m` at shell startup).
- Every commit is scanned by gitleaks via a pre-commit hook (installed by
  `helpers/install_pre_commit.sh`).
- Work on a feature branch and merge via PR; keep `master` green.

See [`CLAUDE.md`](CLAUDE.md) for the conventions as one-line rules, and
[`docs/reference/`](docs/reference/) for the per-machine setup runbooks (Windows, WSL,
the server profile, the work Mac) and the full write-ups behind each rule.

## License

[MIT](LICENSE).
