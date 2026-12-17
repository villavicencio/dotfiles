# Orca worktrees

Moved out of the always-loaded `CLAUDE.md` on 2026-10-22 (VIL-402), word for word except
for heading levels. `CLAUDE.md` keeps the one-line rules and points here.

## Orca worktrees — `orca.yaml` setup script
Orca runs `scripts.setup` from `orca.yaml` in each worktree it creates, with `ORCA_ROOT_PATH`
(the main checkout) and `ORCA_WORKTREE_PATH` set. It reads the file from the **new worktree**,
so a change only applies to worktrees cut from a branch that has it. The script checks out the
`dotbot` submodule (a new worktree has none; `./install` checks it out itself, but direct
`dotbot/bin/dotbot` runs such as the dry-run check under "`--dry-run`" need it there) and
copies from the main checkout the gitignored files that the worktree's own `.worktreeinclude`
names (`wt new` reads the main checkout's copy instead, so it copies nothing until the file is
on the main checkout's branch). Today that
is `.claude/settings.local.json`; without it a session falls back to the tracked allowlist.
The pre-commit hook needs nothing: hooks live in the shared `.git/hooks`.

How Orca 1.4.257 runs the script on macOS (2026-11-17, adding `orca.yaml` to eagle-hover-save,
and in the app bundle): it writes it to `.git/worktrees/<name>/orca/setup-runner.sh` and
types `bash <that path>` into an interactive shell in a terminal tab titled "Setup". So the
script runs under bash, not `sh`, and gets the interactive shell's PATH (nvm's `node`, say).
To try a branch's script before pushing it, `orca worktree create --base-branch <branch>`
takes a local branch that isn't on origin (same day).

**Never run `./install` from a worktree, in the setup script or by hand.** Dotbot points the
live `~/.config`, `~/.claude` and `~/.local/bin` links at whichever checkout ran it, and they
dangle once the worktree is removed. Don't launch nvim there either (first launch rewrites
`nvim/lazy-lock.json`).

**Removing an Orca worktree takes Force delete.** `git worktree remove` refuses a worktree
with an initialized submodule ("working trees containing submodules cannot be moved or
removed"), and Orca's plain delete doesn't pass `--force`. The CLI then reports `removed: true,
removing: true` while the worktree stays, stuck in Orca's "removing" state. Use Force delete
(CLI: `orca worktree rm --force`). It deletes the whole worktree directory, gitignored files
included, and the worktree's dotbot clone with its own branches, tags and stash. It also
removes the worktree's git registration and Orca's entry for it. It keeps the worktree's
branch (see the last point below). The main checkout's files
are left alone. No status command proves that's safe, so before Force, check **the
worktree you're removing**, not the main checkout. Set `W` to its path first, using the name
Orca shows for it:

```bash
W=$(orca worktree show --worktree "name:<display name>" --json | jq -r .result.worktree.path)
```

- `git -C "$W" status --porcelain --ignored --untracked-files=all` lists every untracked and
  ignored file that goes with the directory, one per line. Run from the main checkout without
  `-C`, it would inspect the main checkout instead. Without `--untracked-files=all`, git
  collapses a directory into one `?? dir/` or `!! dir/` line and hides what's in it (`wt done`
  runs that shorter form, which is enough for its yes/no check). Files inside `dotbot/` aren't
  listed; see the next point. The `.claude/settings.local.json` setup copied in is expected; if
  `cmp "$W/.claude/settings.local.json" <main checkout>/.claude/settings.local.json` shows it
  changed (rules approved in this worktree), copy back what you want to keep.
- If you changed anything inside `$W/dotbot/`, push it or copy it out first. A clean
  `git -C "$W/dotbot" status` doesn't show commits, tags or stash entries that exist only in
  that clone.
- For ordinary removal, run the removal form of “The worktree process scan” in
  `dv:director-mode` from another checkout. The scan can inspect the current user’s processes.
  If another account might still be using the checkout and its processes cannot be verified,
  keep the checkout. If `cleanup_merged_branch` can remove the worktree, run this scan before
  invoking the helper.
- The branch's commits aren't at risk. In Orca 1.4.257 (checked 2026-11-17) `orca worktree rm`
  keeps the local branch by default, `--force` included. `--delete-branch` attempts a safe
  delete: it deletes the branch only when Orca can prove it's already merged, and keeps it
  otherwise (`orca worktree rm --help`). Older hosts keep their old policy, which deleted a
  branch Orca could prove merged without the flag.

**After a merge, normally run the cleanup before Force delete.** The [Director exception
below](#removing-a-finished-ordinary-managers-worktree) changes this order only while the
matched ordinary Manager is alive. This repo squash-merges, so Orca can
never prove the branch merged, and Force delete leaves it locally and on origin.
`cleanup_merged_branch <pr> master` (`docs/agents/code-review.md`, "After the merge") deletes
it in both places. git can't remove a worktree with a submodule, so the function detaches it
at its own HEAD instead and prints `<path> is detached at <sha>`. Ignored files stay, so the
checks above still apply before Force. It works from inside that worktree, so a session that
merged its own PR cleans up before the Force delete closes it (VIL-414); source the
worktree's own copy of the function, since the main checkout may not be pulled yet.

**On the ordinary path in a repo with no submodules, detach the Orca worktree before
running the cleanup from another checkout.** There `cleanup_merged_branch` removes a linked worktree on the PR's branch,
so run from the main checkout it deletes the directory an Orca session is still working in.
Run `git -C <worktree> switch --detach` first, which detaches at the worktree's own HEAD and
changes no files: the function then finds no worktree on the branch and deletes only the branch
(skills, VIL-843 closeout, 2026-11-19).

### Removing a finished ordinary Manager's worktree

The global Git rule gives each department's Director one exception to the removal-form
process scan for that department's own ordinary Managers. It covers one verified,
closed-out ordinary Manager chat in its own finished Orca worktree. Heads' side chats
are outside this exception. Supervised workers follow their dispatch lifecycle. Every
other removal still requires the removal-form scan with no session or process using the
worktree. The following checks run from another checkout.

1. **Match the exact worktree and chat.** Resolve the execution host, Orca worktree instance
   identity and canonical checkout path. Match them to Git's registered linked worktree and
   to the Manager's closeout, and verify custody by the Director for that department.
   Confirm that it is neither the main checkout nor a folder workspace. Read the
   host-scoped Orca chat and terminal inventories for that instance.
   Require complete results, exactly the closeout's ordinary Manager session ID, and no
   other chat or terminal, including Setup. Use the process identity and worktree evidence
   from [Launching an agent in a worktree](#launching-an-agent-in-a-worktree). If reading
   `ORCA_AGENT_SESSION_ID` from a process, reveal only that field.
2. **Verify closeout and transcript independently.** Rerun `dv:director-mode`'s safe-closeout
   recheck against the acknowledged note, including current ticket and PR disposition,
   branch and HEAD, and the handoff check. Verify the Manager went idle after the note and
   the owning Director's acknowledgement. Confirm there is no outstanding turn, queued
   input, dispatch, child work, pending prompt or owed reply. An Orca state of `done` alone
   establishes none of this. Verify the transcript for the exact session through closeout is
   readable independently of the live chat. Retain or verify a readable copy outside the
   checkout, at a location that survives removal and remains accessible to the Director.
   Check it for activity since closeout. Record its location in the Director's evidence
   without exposing transcript contents.
3. **Account for every process using the checkout.** Use the existing worktree process
   scan to inventory worktree users and verify the live Manager's process tree against its
   Orca session ID. The only
   allowed worktree users are the matched Manager process and its individually identified,
   session-owned Orca provider wrappers. Prove the process IDs, parentage and ownership,
   including wrappers above the Manager in the tree. A process name or descendant
   relationship alone proves neither wrapper identity nor ownership. With the Manager PID
   as the scan target, a wrapper above it can appear as `OTHER`. Only the individual
   identity and ownership check can account for that row. Hold on any remaining `OTHER`
   row, unknown child, unreadable or missing process, incomplete scan, or host or account
   whose worktree use cannot be ruled out.
4. **Verify the data before Force.** Apply the worktree inventory above and closeout's Git
   checks to the exact target. Account for tracked, untracked and ignored content, stashes,
   HEAD, commits and reflogs, including worktree-local history. Inspect initialized
   submodules and other nested repositories for their own files, refs, stashes, reflogs and
   local objects. Keep the checkout if the removal would lose unique data or if any
   preservation claim cannot be verified. Use the current origin default branch or verified
   merged PR as the existing procedures require. Record branch and tip before removal.
5. **Protect the checkout and recheck immediately before removing.** Establish a
   supported way to keep the checkout quiescent from the final check through removal.
   It must prevent a new turn by the matched session, another session or terminal
   taking custody, or any other process writing to the checkout. David accepted that
   Orca can still receive a message during removal. Verify up front that the host
   retains any accepted late message outside the checkout and prevents it from
   starting work before removal completes. That message may go unprocessed as the chat ends.
   An idle snapshot alone cannot establish these guarantees. Hold if the host cannot
   provide this protection. With it in effect, recheck the host, instance, path,
   session and process identity, exclusive use, closeout and idle-after-note evidence,
   the retained transcript, observed activity and queued work, and Git state. Hold if
   any check is missing, changed or ambiguous. When the checks still pass, proceed
   directly to Orca removal.
6. **Remove through Orca before any Git cleanup.** On the verified execution host, use
   `orca worktree rm --worktree "identity:<identity key>" --force --json` with the exact
   identity from Orca's read-back. Require the host's CLI to support that selector and to
   keep the branch. Omit `--delete-branch` and archive hooks. Confirm completion by checking
   that the exact Orca worktree registration, Git registration, directory and matched
   processes are gone and that the transcript remains readable. A pending or ambiguous
   receipt stops cleanup until the Director reconciles the live state. While the Manager
   lives, this is the only permitted removal route. Defer any Git helper that can remove or
   detach the worktree or alter the branch until removal is confirmed. Then apply the
   existing independent, conditional branch gates in [After the merge](../agents/code-review.md#after-the-merge-delete-the-branch)
   or [Leftover local branch](../agents/code-review.md#leftover-local-branch-delete-without-asking),
   as applicable. Reconcile the branch with the saved ref and tip. For merged-PR cleanup,
   verify the merged PR's head branch is that exact ref. From the main checkout, inspect
   the complete `git worktree list --porcelain` for that branch, including the primary
   checkout, and check rebase and bisect state as in the leftover-branch procedure.
   Verify no worktree uses the branch and exclude a new checkout of it through cleanup.
   The merged-branch helper can act on every worktree on the branch. If the branch moved,
   any worktree uses it, or any check or exclusion is unverifiable, keep the branch
   and leave the helper unrun.

If any prerequisite is missing, changed or ambiguous, keep the checkout and record the
failed check for its Director. Recheck it at the next relevant lifecycle event, such as
new closeout evidence, a custody change or the session ending. If the Manager has already
ended, use the ordinary removal procedure. Routine tab closure stays with the Director.
Neither an eligible cleanup nor a hold calls for an owner click, a screen fallback or a
routine confirmation.

The [scratch probe](https://linear.app/villavicencio/issue/VIL-1503#comment-8f14cebd) observed
the matched Manager and its wrappers exit and the tab disappear. The owning Director
checks transcript retention and activity for each removal.

### Other cleanup notes

**`gh pr close --delete-branch` while a worktree has the branch checked out closes the PR and
leaves the branch on origin.** For a PR from a branch in this repo (not a fork), delete it only
while it still points at the PR's head:
`git push --force-with-lease=refs/heads/<branch>:<head> origin :refs/heads/<branch>`, with
`<head>` from `gh pr view <N> --json headRefOid -q .headRefOid`. A branch that moved since is
refused; check with `git ls-remote origin refs/heads/<branch>` (skills PR 72, 2026-11-19).

**There is deliberately no `scripts.archive` to clear the submodule first.** #225 tried one,
and four review rounds each found a new way an automatic delete could lose work: a staged
gitlink, remote-tracking refs that outlive their branch, a tag-only pin, branch and tag names,
objects the main clone holds unreferenced. A script can't prove a git clone is safe to
delete; Force with a human check is the simpler contract. If one is ever added, two facts from
Orca's code (2026-10-18): Orca reads the archive hook from the **main checkout's** `orca.yaml`,
not the worktree's, and `orca worktree rm` skips it unless passed `--run-hooks`.

**Never `git submodule deinit` in a worktree.** It unsets `submodule.dotbot.*` in the shared
`.git/config`, so the main checkout's dotbot reads as uninitialized (`-a7fe585 dotbot`) even
though its files are intact. `git -C <main checkout> submodule init dotbot` restores it, and so
does the next `./install`.

Orca's file parser isn't full YAML: keys under `scripts:` take two spaces and script lines
four, as in Orca's own template. Orca worktrees live under `~/orca/workspaces/`, not
`.claude/worktrees/`, so `wt done` doesn't manage them; remove them from Orca. The other way
round, `orca worktree list` leaves out worktrees under `.claude/worktrees/` when the repo's
`externalWorktreeVisibility` is `hide` (`orca repo show --repo <selector> --json`; Orca
1.4.257, 2026-11-17).

**A project whose sidebar fills with worktrees Orca didn't make has
`externalWorktreeVisibility: show`.** Tools that run `git worktree add` in the clone (hal-pilot's
runner, MergeWren review checkouts at a detached HEAD) then show up as `[pilot] …` and
`Detached HEAD @ <sha>` entries. On 2026-11-21 review-stack in the `hal-orca` environment was
`show`, while every project in hal's local runtime was `hide`. Check and fix it from the
personal Mac, whose Orca is paired with `hal-orca` (a session on hal as `david` has no paired
environments):

```
orca repo show --repo name:<repo> --environment hal-orca --json | grep -i externalWorktree
orca repo set --repo name:<repo> --environment hal-orca --external-worktree-visibility hide
```

This only hides them from the sidebar; the worktrees stay on disk.

## Launching an agent in a worktree

- `--agent` without `--surface` can open a terminal even when the agent's Chat UI default is Chat; pass `--surface chat` and read `launch.outcome` / `launch.receipt.detail` from `--json`. Source: on 2026-11-25, VIL-925's worktree was created without the flag and Claude opened as a terminal although Settings > Chat UI had Chat as Claude's default; the cause is unknown.
- `orca agent launch --agent opencode --surface chat --json` opened a chat: `result.outcome.kind` was `structured`, `result.receipt.mode` `structured`, and `receipt.detail` "Started a structured chat session, as requested." On `orca agent launch` the outcome sits at `result.outcome`, with no `launch` level (the first bullet's `launch.` prefix was not re-checked for `orca worktree create --agent`). The new chat wasn't in `orca agent list --worktree path:<dir>` right after the launch, so the launch result's `sessionId` is the only handle. `orca agent installed` lists `opencode` once the Homebrew formula is installed (`brew/Brewfile` behind `HOMEBREW_DOTFILES_OPENCODE`, `brew/Brewfile.server` on hal). Source: personal Mac, Orca 1.4.282, 2026-11-30 (VIL-1338); a terminal launch wasn't tried.
- `orca project setup-delete --force` detaches a chat from its worktree but leaves the chat's Claude process running. Find and stop that process yourself before treating the worktree as free (`lsof +D <worktree>` lists it). Source: the VIL-1178 session's closeout note, 2026-11-26 on hal (Orca 1.4.277). It was seen while removing a disposable test clone and hasn't been re-run since.
- A disposable agent that must later be ended (a test fixture's "unavailable owner") goes in a terminal: `orca worktree create --agent claude --surface terminal --setup skip --prompt ...`. `orca terminal close --terminal <handle>` then ends it through Orca (`ptyKilled: true`; the `claude` pid and its SendMessage socket are gone within seconds). A chat can't be ended that way: Orca has no CLI to close a chat. A chat in state `done` doesn't show whether its `claude` process is still alive. The process ends when the chat is closed (`user-close`), when its context is cleared (`context-clear`), or when Orca stops it as idle (`evict`; see "Orca stops idle chats after 30 minutes"). Source: VIL-1218 live test case B, 2026-11-27 on hal (Orca 1.4.277). A terminal agent
  still has an Orca session UUID (`orca agent list --worktree path:<dir>` and `orca agent show`
  print it, kind `terminal`); Orca just doesn't export `ORCA_AGENT_SESSION_ID` into its shell, so
  read the id from the CLI, not from inside the pane (VIL-1218 T8 fixture, 2026-11-27).
- A chat whose process has gone (state `done` in `orca agent list`, missing from ListAgents, so
  SendMessage to its old socket fails with ENOENT) wakes on
  `orca orchestration send --to orca_session_id:<id> --body-file <file>`: its state goes to
  `working`, and it comes back with a new SendMessage name. Source: the skills Director waking
  four finished worktree chats on hal, 2026-11-27 (Orca 1.4.277).
- `ORCA_AGENT_HOOK_TOKEN`, which every agent pane gets in its environment, is not per session. Orca's agent-status hook server makes it once with `randomUUID()` when it starts and gives the same value to every pane it spawns. Hook scripts send it as `X-Orca-Agent-Hook-Token` to `127.0.0.1` only. It changes only when the Orca runtime, or its hook transport, restarts. So a pane that prints `env` puts a still-live local token in its transcript. Restarting the Orca runtime rotates it. Source: orcad `0.1.0+7aef96f6a2a4` `orcad-server.js`, read 2026-11-27 for VIL-1191's lab leak.
- Supervised workers (`orca orchestration worker-*`), Orca 1.4.277 on hal, 2026-11-26. Read from Orca's server code and live probes by the VIL-1206 and VIL-1207 sessions.
  - `worker-stop` also closes the worker's bound terminals, though its help text says otherwise. Don't use it on a worker whose terminals matter.
  - `worker-release` never lists the bound terminals it closed in its receipt, and a failed close appears only in Orca's log.
  - `worker-start` picks chat or terminal from the "new agent tabs" setting and has no flag to override it.
  - A chat handed a task with `--terminal orca_session_id:<id>` is recorded as external (mode terminal, ownership external). `worker-release` then always returns `retained`, so Orca never closes that chat.

**Identifying an ordinary Manager chat on hal.** In the 2026-12-05 read-only
and 2026-12-06 live probes (UTC, Orca 1.4.287 on hal), the Manager's
`claude` process had an `ORCA_AGENT_SESSION_ID` matching its chat ID in Orca.
Read only that named variable from the identified process. A receipt may
show `ORCA_AGENT_SESSION_ID=<chat-id>` alone from the process environment.
Keep the rest of the environment out of the receipt and transcript.
`orca agent list --worktree path:<dir> --json` returns the entries under
`result.agents`. Check `result.truncated` for completeness and
`result.hostScope` for which hosts the response covers before using the
list to account for sessions. A chat listed as `done` can still have live
processes.

**Scratch removal observation.** In the 2026-12-06 live probe (UTC), Orca
1.4.287 on hal removed a disposable worktree with one finished Manager
chat via `orca worktree rm --worktree path:<scratch-dir> --force`. Its
`claude` process and both
`orca-provider-exec` processes exited, and its tab disappeared from the
MacBook app (Orca 1.4.291). For authorization and prerequisites, follow the
[global Git worktree-removal rules](../../codex/AGENTS.md#git).
[Read-only probe retro](https://linear.app/villavicencio/issue/VIL-1503#comment-4984abd3)
· [Live probe](https://linear.app/villavicencio/issue/VIL-1503#comment-8f14cebd)
· [Live probe retro](https://linear.app/villavicencio/issue/VIL-1503#comment-2e3f4bdf)

## Orca stops idle chats after 30 minutes

Read from orcad `0.1.0+4a78f382ffff` (Orca 1.4.287) `orcad-server.js` and its log on hal,
2026-12-04 (VIL-1415). On hal it ended the Skills Director chat five times on 2026-12-03 (UTC).
The setting below was not changed, so turning it off is known from the code only.

- **What it looks like.** The chat's agent process ends, and the active daemon's log,
  `~/.orca-remote/orcad-<build>/orcad.log` with `<build>` from
  `jq -r .active ~/.orca-remote/orcad-active.json`, records:
  ```text
  [agent-session] provider-exit: agent process ended by Orca {
    ...
    endedBy: 'orca',
    reason: 'closed by Orca',
    closeCause: 'evict',
    ...
  }
  ```
  The other causes in that log are `context-clear` and `user-close`. `orca agent list` shows
  the chat as `done` before and after the stop, so `done` alone doesn't say whether the process
  is alive. The chat drops out of ListAgents and a SendMessage to its old address fails with
  ENOENT (VIL-1415's evidence from other sessions, not re-checked here).
- **Trigger.** A sweep runs every 5 minutes (on hal since 2026-12-02: at `:x4:03` and `:x9:03`
  UTC). It stops a chat whose last activity is older than the idle window. A chat that still owes
  work (an active turn, queued input, an open dispatch, child work or a pending prompt) is
  marked active instead, which restarts its idle clock. The tick doesn't check whether a client
  has the chat open. The window is the setting `nativeChatIdleStopMinutes`: default `30`, and
  `0` turns the sweep off. The daemon reads it at each tick, so a change needs no restart.
- **Finished bot runs use the same setting.** When a bot run finishes, Orca stops its chat at
  once unless a client has it open; with `0` it doesn't, so finished runs keep their agent
  processes. On hal most stops off the 5-minute tick land in the first minutes of each hour,
  on chats with no workspace (bot runs by inference; the log doesn't name the caller).
- **The control is a per-host setting, not Agent hibernation.** The value the daemon uses lives
  on the host that runs the chat, in `~/.orca/profiles/<profile>/profile-state.db` (SQLite,
  `settings` document), where `<profile>` is `activeProfileId` in
  `~/.orca/orca-profile-index.json` (`local-default` on hal). Orca's docs put an option for when
  idle chat agents stop under Settings → Chat UI → Behavior ("select Never to keep them
  running", https://orca.dev/docs/agents/native-chat, fetched 2026-12-04 02:30 UTC); the
  app's code isn't on hal, so that this option writes `nativeChatIdleStopMinutes` is inferred
  from the docs and the setting's name. Settings → Experimental → Agent hibernation, with its
  30-minute "Hibernate after", pauses agent terminals only, and the daemon never reads its
  window (`agentHibernationIdleMs`), so turning it off leaves chats alone.
- **No checked way to change it on hal.** hal has no Orca app, and the CLI has no command for
  this setting. Editing the SQLite file isn't a documented route. The open
  question is whether the Chat UI option, in the app on the Mac that drives hal's server, edits
  hal's value (for example through the settings host picker); until someone tries it and the
  check below prints the new value, treat that route as untested.
- **Check it (read-only):**
  ```bash
  p=$(jq -r .activeProfileId ~/.orca/orca-profile-index.json)
  sqlite3 "file:$HOME/.orca/profiles/$p/profile-state.db?mode=ro" \
    "select json_extract(payload, '$.nativeChatIdleStopMinutes') from profile_state_documents where domain = 'settings'"
  ```
  `30`, or nothing (the default), means idle chats stop after 30 minutes; `0` means never. hal's
  `david` runtime printed `30` on 2026-12-04. It covers every chat on that runtime, not only
  Skills. The `hal` account runs its own daemon with its own settings (not checked).
- **Daemon upgrade.** The installed, not yet active build `0.1.0+afe83e9b5831` has the same
  sweep, default and setting. Settings live in `~/.orca`, not in the build folder, so a value set
  now carries over; only the log moves to that build's folder.
- **Workaround.** Open the chat in Orca: it resumes with its conversation ("Stopping an idle
  agent does not delete its conversation", same page) and comes back under a new SendMessage
  name (the Skills Director, 2026-12-04, per VIL-1415). `orca orchestration send --to
  orca_session_id:<id> --body-file <file>` wakes it too (see "Launching an agent in a
  worktree"). Until then every message to its old address fails.

## What survives an Orca restart or update, and a reboot

Checked 2026-11-03 on the personal Mac, Orca 1.4.238.

- **Orca's terminals don't live in the app.** Each runs under an `Orca Terminal Host` daemon
  (`~/Library/Application Support/orca/daemon-host/macos/terminal-host-<build hash>/`), whose
  parent is launchd, not Orca. Quitting, restarting or updating Orca leaves the shells and
  whatever runs in them (Claude Code, Hermes) running, mid-turn included.
- **An update doesn't cut them off.** A new build starts a new host with a new hash, and the
  old host keeps serving its terminals. On 2026-11-03 the app started on 2026-10-23 was showing
  5 terminals: 2 from the host started 2026-10-20 (shells from 10-21 and 10-22) and 3 from its
  own host. A host with no shells left (here, one from 2026-10-18) idles until logout.
- **A reboot ends every local process**, the hosts included. The conversations stay on disk:
  Claude Code resumes with `claude --resume` (or `claude -c`) in the same directory, and Syd
  lists its sessions with `syd sessions list`. Whether Orca reopens the tabs by itself after a
  reboot hasn't been tested (the Mac had been up since 2026-09-22).
- **Atlas doesn't run on the Mac.** It runs in tmux on hal as `david` (as `hal` before
  2026-12-17), and its Orca tabs are on the `hal-svc` environment, so neither an Orca restart
  nor a Mac reboot touches it. `atlas` reattaches (`tmux new -A`). Rebooting hal ends it.
