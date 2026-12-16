# Dotfiles ticket loop on hal

Infrastructure runs this opt-in pilot from its own Orca Home chat on hal.
The installer leaves it off. Run from the merged default branch. First run
`python3 -B ci/dotfiles-ticket-loop-checks.py` and
`python3 helpers/dotfiles_ticket_loop.py`. The latter only reads. Keep its
output private. It shows ranked candidates, serial holds and the proposed action.

## Before activating

Infrastructure must first verify existing authorization, the merge queue,
the exact approved tickets, and the absence of other launchers. Suspend manual
and scheduled starts for Dotfiles for the entire window. The local file lock
serializes copies of this script only. Orca, Linear and GitHub have no shared
transaction. Reconcile stale In Progress and In Review tickets with their owners.
Keep VIL-1761 In Progress during measurement. The preview verifies that exact
pilot separately in the same workspace, even when it belongs to another project.
Only that issue is excluded from competing tickets. Check that another active
Dotfiles issue appears under `active` and prevents a start (the offline
`test_pilot_exemption` fixture exercises both cases without changing Linear).
No worker or PR gets this exemption.
Any open Dotfiles PR holds the queue, including parked work until Infrastructure
handles it. The Director retains merge custody and the usual CI, review,
thread, Linear and cleanup checks. No checkout or branch is removed here.

Use the ready list as a shortlist. Todo, groomed, unassigned, one to three
points, content under Done means before the next heading and checked dependencies are required. Inspect the
named files or area, scope and acceptance checks before granting each ticket.
The script sorts by Linear priority (unset last), creation time and identifier.
It skips grants whose ticket changed. A Lead returns an unready ticket to
Backlog with a note. Below three Todo tickets, a passive pilot item comment
requests one grooming worker, including when the verified project is empty.
Alerts and current Lead reconciliation take priority. The request rearms
after a successful snapshot with at least three Todo tickets or a new
authorized window. The script never grooms.

Use a dedicated planned Home item for each approved ticket. Give it only the
canonical URL link `https://linear.app/villavicencio/issue/VIL-N` and exactly
`VIL-N Done and its Dotfiles PR merged` as done-means, substituting its number.
Never reuse a shared or existing decision item. Read the item UID, number and
version from `orca bot item show <number> --json`. Confirm the bot and Home IDs from the pilot
item, the local repo ID from `orca repo list`, and project and workspace IDs
from `orca linear list-issues --project Dotfiles --state open --json`.

## Private state and launch

Use `~/.local/state/dotfiles-ticket-loop` owned by the operator with mode 0700.
On first activation only, create `ledger.json` exclusively with
`{"used":[],"sent":[],"current":null,"low":false}`. Never overwrite an existing
ledger. Prepare `activation.json` in the same directory from this example.
Replace every placeholder, including the sample numbers, with verified data.
Start and end are UTC epoch seconds exactly 86400 apart. Use the ticket's
exact updatedAt value and the planned item's version. Changes require a new
authorization check. Keep all identifiers and captured logs off Git.

```json
{
  "enabled": false, "start": 0, "end": 86400,
  "repo": "repo-id", "project": "project-id", "workspace": "workspace-id",
  "home": "home-session-uuid", "bot": "bot-id",
  "pilot": {"number": 1, "uid": "pilot-uid"},
  "tickets": {
    "VIL-1": {"number": 2, "uid": "item-uid", "version": 1, "updatedAt": "exact timestamp"}
  }
}
```

Repeat the preview in Home. It needs worker-list scope all and every cursor.
Do not bypass a bound inventory or copy session secrets. Confirm the planned
action before setting enabled true. Run
`python3 helpers/dotfiles_ticket_loop.py --live` for a supervised first tick.
The supervised tick must finish within the first five minutes from the
authorized start. Verify the actual worker and linked item before continuing.
Run `python3 helpers/dotfiles_ticket_loop.py --live --day` in the same authorized
Home context with private output. It holds the lock and resumes the first
unrecorded five-minute interval of the same 288, including after a restart.
For example, starting at minute six leaves four minutes to finish interval
two. The ledger records the window start and each successful completion time,
including holds. A missed interval or overrun invalidates the day. Preserve
the evidence, reconcile any effects and obtain a new authorized window.
Never move the start to disguise missing coverage.

Disable by setting enabled false. The runner rechecks the unchanged policy,
Home identity and interval immediately before every external write, after
preparatory reads and journaling. A failed preflight clears the unattempted
write. A command already past that check can finish. Confirm process exit
and reconcile outstanding work before resuming manual control.

A write is journaled before execution. A pending entry after failure requires
Infrastructure to inspect the CLI recovery receipt, exact dispatch, item,
Linear and PR before reconciling the ledger under exclusive custody. Never
replay an uncertain start or close. A completed transfer can lack terminal
state, so the inventory checks the dispatch outcome and transfer and counts
the successor independently. Only a confirmed successful linked dispatch,
the Lead's exact ready report, Done and the matching merged ticket branch
permit an ordinary item close. Require `Fixes VIL-N` alone on the first line
of the merged PR body with the exact ticket number and no other ticket
mentions. Hold partial `Refs`, missing or ambiguous declarations for
Infrastructure even if Linear already says Done. Reconcile premature closure
using the ticket procedure. Orca's own refusal remains final.

The script sends exception mail only for a tracked stuck Lead or question,
a reported park after the fix round or needs-david. The runner distinguishes
questions from stuck workers and rearms cleared conditions after an observed
absence. Native worker questions
and completion notifications still follow Orca delivery. Verify actual Home
wake behavior in the supervised trial. A park stays held for Infrastructure.
The lock and journal cannot protect against a separate manual launcher.

## Evidence

Record the UTC window, successful tick coverage, starts, exceptions, merges,
item outcomes and any holds on the pilot issue. Verify the final interval
through the end of the day. Missing coverage means the day is unverified.
Divide Infrastructure Head tokens attributable to Dotfiles during that window
by the number of distinct Dotfiles tickets finished by merges in the window.
Compare with 336,000 per ticket. Report unknown for missing attribution,
incomplete usage or zero qualifying tickets. Exclude Lead usage and other repos.
