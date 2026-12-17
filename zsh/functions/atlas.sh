#!/usr/bin/env zsh

# atlas — open the Atlas console on hal in an Orca tab. Atlas is Hermes's
# default profile and runs as `david` on hal, from david's ~/.hermes (moved from
# the `hal` account on 2026-12-17, VIL-1812). Orca's hal host logs in as `david`,
# so the tab runs the tmux session `atlas` on its own socket directly, with no
# sudo. The session runs `hermes -p default` (Atlas) itself, so it needs no
# `atlas` command inside the pane. The first visit starts Atlas; later visits
# attach to the same one. When
# Atlas exits, the window drops to hal's shell instead of closing. Closing the
# tab leaves Atlas running.
#
# The tab opens in Orca's ~/Projects/hermes project (shown as Atlas). Both
# paths are in _hal_console (hal_console.sh).
#
# On hal as `david`, `atlas` is Hermes's own wrapper (~/.local/bin/atlas =
# `hermes -p default`), run in the current terminal. A function would win
# over it, so this one is only defined where that wrapper doesn't exist (and is
# dropped on a re-source once the wrapper appears).
#
# ATLAS_ORCA_ENV overrides the Orca environment (default: hal-svc).
if [[ -e "$HOME/.local/bin/atlas" ]]; then
  unfunction atlas 2>/dev/null
  return 0
fi

function atlas() {
  _hal_console atlas Atlas /Projects/hermes "${ATLAS_ORCA_ENV:-hal-svc}" \
    tmux -L atlas new -A -s atlas 'hermes -p default; exec zsh -il'
}
