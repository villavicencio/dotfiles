# 1Password for agents (`op-agent`)

How an agent uses a secret without the secret passing through David's hands or being printed
into the agent's transcript (VIL-399). The secret stays in 1Password, in a vault named
**Agents**, and is read at the moment it's needed through `op-agent`, a wrapper around the
1Password CLI (`op`) that runs it as a read-only **service account**. The command that uses a
secret does receive its value (that's the point). `op-agent` keeps the service-account token
from it, and keeps values off stdout in the ways listed below. That's a guard against
accidents, not a sandbox.

## Rules for agents

- **Never put a secret's value on stdout.** Whatever a command prints lands in the
  transcript. `op-agent` refuses the usual ways to do that: `read` or `inject` without
  `-o`, an `-o` that points at stdout (`-`, `/dev/*`, `/proc/*`, a link, a non-regular
  file, in any of `-o F`, `-oF`, `-o=F`, `--out-file F`, `--out-file=F`), `--reveal` and `--no-masking` in any spelling, and `item get`. Plain `op` has no
  such guard, so use `op-agent`.
- **Never read, print or copy the token file** (`~/.config/op-agent/token`). It is the key to
  every secret in the Agents vault.
- **Prefer references over values.** A repo's `.env` holds `op://` references, which are safe
  to commit, and the command runs under `op-agent run`:

  ```bash
  # .env (committed):  SANITY_API_READ_TOKEN=op://Agents/bryancola-sanity/read-token
  op-agent run --env-file .env -- npm run build
  ```

  `op run` resolves the references into the child's environment and masks the values if the
  child prints them: `<concealed by 1Password>`. `op-agent` starts the child through
  `env -u OP_SERVICE_ACCOUNT_TOKEN`, because `op run` otherwise passes its own environment,
  token included, to the child. The child can still write a value to a file or the
  network, so run only commands you'd trust with that secret.
- **When a tool must read a file** (a `.env.local` that a framework loads by itself), write it
  with `op-agent inject -i .env.tpl -o .env.local` or `op-agent read -o <file> op://…`. Both
  write mode 0600. Keep the file gitignored, and delete it when it's no longer needed.
- **To check that a secret resolves without seeing it:**
  `t=$(mktemp); op-agent read -f -o "$t" op://Agents/<item>/<field> && wc -c < "$t"; rc=$?; rm -f "$t" || rc=1; (exit $rc)`.
- `op-agent whoami`, `op-agent vault list` and `op-agent item list` are safe to run; they
  print names and ids, not values.
- **Don't run it in a loop.** The limits are 1,000 reads per hour per token and **1,000
  requests a day across the whole 1Password account** on the Individual and Families plans.
  `op-agent service-account ratelimit` shows what's left.

`op-agent`'s guard is a seatbelt, not a boundary. Anything that runs as the same account can
read the token file directly.

## Who can read the Agents vault

Each account that holds a token file can read **everything** in the vault. On hal, the
overnight pilot's worker runs as `david`, and the code it runs has `david`'s full access
(`README.md` in the private `villavicencio/hal-pilot` repo, "Accepted risk"). Since `david` holds a token, the worker can read the
whole vault too. **David accepted that exposure on 2026-10-22** (VIL-399), when both accounts
held tokens; only `david` remains on hal. So:

- put in the Agents vault only secrets you'd accept the pilot worker reading;
- revisit this when the pilot gets its own account or a sandbox (the fix that README names).
  At that point `david`'s token can stay and the exposure goes away.

## Setup (human steps)

**On 1Password.com (David):**

Steps 1, 2 and 4 can also be done with `op` on the personal Mac through the 1Password app's
CLI integration. Run `op signin` first in that terminal. Until then, `op whoami` reports
`account is not signed in` even with the integration on, and it never prompts for Touch ID
itself (seen 2026-10-22). The sign-in lasts for that terminal only, until about 10 idle minutes.

1. Create a vault named **Agents**. A service account can't be given the built-in Personal,
   Private or Employee vault, or the default Shared vault.
2. Create a service account (Developer → Service accounts, or `op service-account create`)
   with **read** access to Agents only. Vault access and permissions can't be changed after
   creation; to change them, create a new service account and revoke the old one.
3. Save the token the wizard shows **once**. Put it in your own 1Password, not in a chat or
   a note.
4. Add a test item to Agents, e.g. `op-agent-test` with a password field.

**On hal, as `david`** (Homebrew at `$BREW_PREFIX` belongs to `david`): the server install
(`DOTFILES_PROFILE=server ./install`) installs the cask; the cask alone installs with
`brew install --cask 1password-cli`. `~/.local/bin/op-agent` is a link into `david`'s clone
(seen 2026-11-16). If it's missing:
`ln -s ~/Projects/Personal/dotfiles/bin/op-agent ~/.local/bin/op-agent`.

After changing `bin/op-agent`, run `ci/op-agent-checks.sh` (a stub `op`; no account needed).

**The token file on hal, for `david`.** The section above explains what `david`'s copy exposes.
Run this from the personal Mac, in a terminal with `op signin` done. The token goes from your
1Password straight into the file over SSH and is never shown. `ssh hal` logs in as `david`
with the Mac's main key. The `hal-svc` SSH alias is the MacBook Orca app's connection to hal's
Orca server; it also logs in as `david` with the Mac's main key and stays in the MacBook's SSH
settings. No other login account remains on hal.
```bash
tok="$(op item get "hal-agents service account" --fields label=credential --reveal)"; st=$?
if [ "$st" != 0 ] || [ "${tok#ops_}" = "$tok" ]; then
  echo "op item get failed or returned no service-account token; nothing sent" >&2; unset tok; false
else
  rc=0
  printf '%s\n' "$tok" | ssh hal "n=$(( ${#tok} + 1 ));"' umask 077; d=~/.config/op-agent; mkdir -p "$d" || exit 1; [ ! -d "$d/token" ] || { echo "token destination is a directory; nothing changed" >&2; exit 1; }; t=$(mktemp "$d/token.XXXXXX") || exit 1; cat > "$t"; [ "$(head -c 4 "$t")" = ops_ ] && [ "$(wc -c < "$t" | tr -d " ")" = "$n" ] && OP_AGENT_TOKEN_FILE="$t" op-agent whoami >/dev/null && mv -f "$t" "$d/token" && { echo "written on hal as $(id -un), $n bytes"; exit 0; } || { rm -f "$t"; echo "nothing written on hal as $(id -un); existing token kept" >&2; exit 1; }' || rc=1
  unset tok
  if [ "$rc" = 0 ]; then echo "token written for david"; else echo "FAILED for david; see above" >&2; false; fi
fi
```
The line should report a non-zero byte count. The token is read into a shell variable on the
Mac and checked there first: if `op item get` fails, or returns anything that doesn't start
with `ops_`, nothing is sent. That prefix test and the byte-count comparison are format and
transport checks, not credential validation. On hal, `mktemp` creates a unique mode-600 file
in the destination directory, and the command refuses a directory as the destination. It
validates the staged credential with `OP_AGENT_TOKEN_FILE` and `op-agent whoami` before `mv`
replaces `token`. A failure before the replacement removes only that staged file and leaves
the existing token alone. The last line says whether `david`'s token was written, and the
block exits non-zero if not.

**Verify** (as `david`):
```bash
op-agent whoami                      # the service account, not a person
t=$(mktemp); op-agent read -f -o "$t" op://Agents/op-agent-test/password && wc -c < "$t"; rc=$?; rm -f "$t" || rc=1; (exit $rc)
```

**Personal Mac:** `op` comes from the same cask (`brew/Brewfile`). The desktop-app integration
works there for David. Agents on the Mac use `op-agent` the same way, with a token file of
their own.

## Sources

Read 2026-10-22 11:54 PDT:
- www.1password.dev/service-accounts/get-started/: CLI 2.18.0 or later; the token goes in
  `OP_SERVICE_ACCOUNT_TOKEN`; permissions are immutable; excluded vaults.
- www.1password.dev/service-accounts/rate-limits/: per-plan hourly and daily limits.
- www.1password.dev/cli/reference/commands/run/: values are masked by default.
- www.1password.dev/cli/reference/commands/inject/: `-o` writes with mode 0600 by default.
- Cask `1password-cli` 2.41.0 (`brew info --cask`): a single `op` binary in
  `$BREW_PREFIX/bin`, no pkg.
