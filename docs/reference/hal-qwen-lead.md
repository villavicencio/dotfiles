# Dispatching a local Qwen Lead on hal

Muse Glimmer 1.5 is the local model. The Qwen Lead name, slot and `local_qwen`
routing key keep their existing names. See [Switch models](hal-splash.md#switch-models)
for the commands to switch to Qwen and return to Muse Glimmer.

Every Head uses the same launcher on hal as `david`. Keep using hosted OpenCode Go
until existing unguarded local Qwen Leads have exited and all Heads have switched
to this route. Let active Leads finish in place. The launcher cannot reserve
capacity against a caller that bypasses it.

1. Use the merged helper from hal's Dotfiles main checkout and an exact Orca
   worktree on hal. Fill in the worktree, environment before running the following. Use `local` as the environment when the
   coordinator already runs on hal. If your Run cannot adopt an existing
   terminal on that runtime, use hosted dispatch before creating a terminal.

   ```sh
   orca terminal create --environment <hal-environment> --worktree <hal-worktree> \
     --title "Local Qwen Lead" \
     --command 'OPENCODE_CONFIG_CONTENT='\''{"model":"splash/muse-glimmer-1.5-30b"}'\'' python3 ~/Projects/Personal/dotfiles/helpers/hal_qwen_lead.py opencode --standalone' --json
   ```

2. Check the exact returned terminal on that same environment with
   `orca terminal read --environment <hal-environment> --terminal <handle> --json`.
   If the launcher says
   `Qwen Lead slot busy` (exit 75), skip local immediately and use the normal
   hosted OpenCode Go dispatch with an approved hosted model. If OpenCode is
   ready with the requested local model, use the existing-terminal Orca
   dispatch route. For a coordinator on the same runtime:

   ```sh
   orca orchestration worker-start --task <task-id> --terminal <handle> --json
   ```

   Only the Head can adopt the terminal: the Head runs
   `worker-start --terminal`; a dispatched worker's CLI refuses it.
   An Orca terminal handle belongs to its runtime. For a lost receipt or
   unclear launch, inspect the exact terminal before retrying or assigning the
   same work elsewhere. Never dispatch into a shell left behind by a failed launch.
3. Keep OpenCode in the foreground with its private server. After the Lead
   settles, let Orca close the terminal or have the Lead exit OpenCode. A
   completion message, idle tab, or lost connection alone does not release the
   slot. The kernel releases it when the last process with the inherited
   descriptor exits, including on crash or reboot. Leave `~/.qwen-lead/slot`
   in place. Removing or replacing it can split the lock across two files.

Run `python3 ci/hal-qwen-lead-checks.py` on hal to check contention, crash and
failed exec with isolated state and no model traffic. For rollout, validate
the installed OpenCode in a private session and confirm the second launcher
reports busy until the first OpenCode process exits.
