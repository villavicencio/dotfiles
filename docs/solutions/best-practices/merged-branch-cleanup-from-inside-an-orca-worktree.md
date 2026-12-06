---
title: "Clean up a merged branch before Force-deleting the Orca worktree your session runs in"
date: 2026-10-21
category: best-practices
module: code-review-workflow
problem_type: workflow_issue
component: tooling
severity: medium
applies_when:
  - "A Claude Code session running inside an Orca worktree (~/orca/workspaces/dotfiles/<name>) has merged its own PR"
  - "An older copy of cleanup_merged_branch (before VIL-414) prints '<worktree> has initialized submodules: keeping <branch>'"
  - "Planning a Force delete while the session responsible for branch cleanup still runs in that worktree"
root_cause: missing_workflow_step
resolution_type: workflow_improvement
tags: [orca, worktree, force-delete, cleanup-merged-branch, submodule, squash-merge, branch-cleanup]
---

# Clean up a merged branch before Force-deleting the Orca worktree your session runs in

## Context

The global rule is to delete a merged PR's branch, locally and on origin, as part of the
merge (`docs/agents/code-review.md`, "After the merge"). The tool for that is
`cleanup_merged_branch`, which clears every worktree on the branch: it removes a linked
worktree (since VIL-414, detaches one with initialized submodules and leaves it in place) and
switches the main checkout to the default branch. Until VIL-414 it refused an
Orca worktree, because Orca's setup script checks out the dotbot submodule in every worktree
and `git worktree remove` can't remove one with an initialized submodule. This was its output
on #234 (before VIL-414):

```
<worktree> has initialized submodules: keeping feat/axiom-command
```

(It was `bin/lib/cleanup-merged-branch.sh:46` then.) Removing such a worktree takes Orca's
Force delete (`docs/reference/orca-worktrees.md`, "Removing an Orca worktree takes Force
delete"). Orca doesn't delete the branch either: in Orca 1.4.257 `orca worktree rm` keeps the
local branch by default, `--force` included, and `--delete-branch` deletes it only when Orca
can prove it's merged (`orca worktree rm --help`, checked 2026-11-17;
`docs/reference/orca-worktrees.md`). This repo squash-merges, so the branch's commit is never
an ancestor of master and Orca can never prove it merged.

On dotfiles #234 the session that opened the PR ran inside its Orca worktree and merged
the PR there. The agent hit the refusal and told David to Force delete the worktree and then
come back so it could run the cleanup. David pointed out the flaw: the session lives in that
worktree, so Force delete closes it, and nobody is left to come back. The branch would have
been left behind on origin and locally.

## Guidance

**Guarded Director route.** For a verified finished ordinary Manager whose chat is still
alive, the owning Director follows the
[Director exception](../../reference/orca-worktrees.md#removing-a-finished-ordinary-managers-worktree)
from another checkout. Verify its safeguards, including late-mail protection, then confirm
Orca removal before running any conditional Git branch cleanup. If a check fails or cannot
be verified, record the hold and keep the checkout. The Director handles this without an
owner tab-close request.

For ordinary cleanup, the route depends on who merges.

**Ordinary default: the home session merges and cleans up.** `docs/agents/parallel-sessions.md`
("Roles") gives merges and the cleanup after each to the home session (the main checkout).
A worktree session pushes, opens the PR, and hands it over (`SendMessage`). The home session
merges, then updates and re-sources its copy of the function before running it:

```bash
git pull --ff-only
# again, even if loaded: the shell keeps the old definition
source "$(git rev-parse --show-toplevel)/bin/lib/cleanup-merged-branch.sh"
cleanup_merged_branch <pr> master
```

A copy from before VIL-414 refuses the worktree instead of detaching it. On this ordinary
route, the function detaches the worktree and deletes the branch after the required process
scan. If the checkout remains, the home session verifies the pre-Force checks and removes it
through Orca from outside the worktree.

**Ordinary exception when the worktree session merged its own PR** (David asked it to).
It cleans up from inside the worktree, before the worktree is deleted:

```bash
source "$(git rev-parse --show-toplevel)/bin/lib/cleanup-merged-branch.sh"
cleanup_merged_branch 234 master
```

Source it from the worktree you're in, not the main checkout: merging on GitHub doesn't
update the main checkout, which can still hold an older copy of the function.

Since VIL-414 the function handles a worktree it can't remove (one with initialized
submodules, which every Orca worktree has) instead of refusing. It deletes the branch on origin
first, only while origin still points at the merged head. Then it detaches the worktree at its
own HEAD, so no file changes, and deletes the local branch only while it's still at the commit
it checked. If the detach or the local delete fails, it pushes origin back and re-attaches the
worktree if HEAD was detached (a failing post-checkout hook fails the switch after detaching),
the branch hasn't moved, and no other worktree has checked it out. It then prints `<path> is detached at <sha>` and how to
remove it, and ends with `git fetch --prune origin`. That fetch runs after both deletes and isn't
rolled back: if it fails, only a stale `origin/<branch>` tracking ref is left. The branch
is kept, and the worktree stays on it, whenever the local tip holds work the merge didn't
take or the worktree has changes or untracked files.

Ignored files don't block the detach, since nothing is deleted, so the worktree can still hold
some that exist nowhere else. The session responsible for removing the checkout runs the
pre-Force checks below.

Before VIL-414 the function refused here (`<worktree> has initialized submodules: keeping
<branch>`), and #234's branch was cleaned up by hand with the same steps: a conditional
`git push --force-with-lease=refs/heads/<b>:<oid> origin --delete <b>`, `git switch --detach`,
then `git update-ref -d refs/heads/<b> <oid>`.

Before Force delete, run the pre-Force checks against the worktree
(`docs/reference/orca-worktrees.md`, "Removing an Orca worktree takes Force delete"):
`git -C "$W" status --porcelain --ignored --untracked-files=all` (only the copied
`.claude/settings.local.json` is expected; `cmp` it against the main checkout's copy), and the
dotbot check. A clean `git -C "$W/dotbot" status` doesn't show stash entries, tags or unpushed
commits in that clone, so list those too. This doc adds one more: check that the branch's
patch is on master. `git cherry origin/master <tip>` shows `-` only for a one-commit branch; a
squash of several commits matches none of them, so every line reads `+` even when nothing is
lost (#236, 10 commits). For that case compare the whole patch with the squash commit's, ignoring
blob hashes and hunk offsets; no output means they match:

```bash
diff <(git diff "$(git merge-base <tip> <squash>)" <tip> | grep -v '^index ' | sed 's/^@@ .* @@/@@/') \
     <(git diff <squash>^ <squash> | grep -v '^index ' | sed 's/^@@ .* @@/@@/')
```

## Why This Matters

Without this, the "delete the branch at merge" rule silently fails for every PR merged from
an Orca worktree: the cleanup tool refused (until VIL-414), Force delete takes the session with it, and Orca
keeps a squash-merged branch. The branches pile up on origin, and the next agent sees stale
`feat/*` branches it has to investigate. Telling David to "come back after the delete" also
hands him a step that can't be completed, in the session that just promised to finish it.

## When to Apply

- Any agent session whose working directory is an Orca worktree of this repo (path under
  `~/orca/workspaces/`) and that is about to merge, or has merged, its own PR.
- The home session cleans up from outside the worktree using the applicable route above.
  For a worktree made with `wt new`, use `wt done` to remove it. Orca worktree removal
  stays with Orca.

## Examples

What went wrong on #234, and the fix:

| Step | Before | After |
|---|---|---|
| Merge | `gh pr merge 234 --squash` from inside the worktree | same |
| Cleanup | `cleanup_merged_branch` refused (submodule) | conditional origin delete, detach, conditional local delete, from inside |
| Hand-off | "Force delete it, then tell me and I'll run the cleanup" | "Branch is gone on origin and locally; the worktree is detached at its own HEAD (the branch's last local commit). Run the pre-Force checks, then Force delete it" |

## Related

- `docs/reference/orca-worktrees.md`, "Orca worktrees — `orca.yaml` setup script": Force
  delete, the pre-Force checks, and why there's no `scripts.archive`.
- `docs/agents/code-review.md`, "After the merge": `cleanup_merged_branch` and its refusals.
- `docs/agents/parallel-sessions.md`, "Roles": the home session owns merges.
