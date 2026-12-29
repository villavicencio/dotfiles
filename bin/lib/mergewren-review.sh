# shellcheck shell=bash
# mergewren_review: wait for MergeWren's verdict on a PR's current head and print it.
# Source this file (bash or zsh), then run it from a checkout of the repo:
#   source <dotfiles clone>/bin/lib/mergewren-review.sh   # ~/Projects/Personal/dotfiles on the desk Macs
#   mergewren_review <pr> [owner/repo]
# Why it reads comments the way it does: docs/agents/code-review.md, "Merging on a MergeWren
# review". This file is the only copy; edit it here.

# Polls every MERGEWREN_POLL_S seconds (60) for up to MERGEWREN_WAIT_S (1200), re-reading the
# head each time, so a push while waiting moves it to the new head. Prints the review comment
# once one with a verdict exists for the current head and returns 0 unless the fix-round
# budget has been reached (exit 6); 1 on a GitHub error;
# 2 when none arrived in time (PENDING); 3 for a draft, which MergeWren never reviews; 4, with
# the comment printed, when the latest review comment has neither a "MergeWren: " nor a "Mergepike: " verdict line; 5, with
# the comment printed, when its verdict line is a final "MergeWren: no verdict — …" (the review
# didn't complete, e.g. "review incomplete"): nothing follows it, and it isn't a pass; 6, with
# the comment printed, on the fourth or later reviewed head with a non-mergeable verdict
# (FIX-ROUND BUDGET REACHED: bring David the open findings; don't start another fix round).
# On stderr it also prints "ROUND <n>", the number of distinct heads MergeWren has reviewed on
# the PR (comments from David's account starting with the review-stack:head= or
# mergewren:head= marker), and on a
# third reviewed head with a non-mergeable verdict the THIRD FIX ROUND notice, still returning 0.
# The fix-round rules behind those lines are in docs/agents/code-review.md, "Fix rounds".
mergewren_review() {
  local N=${1:-} R=${2:-} poll=${MERGEWREN_POLL_S:-60} wait=${MERGEWREN_WAIT_S:-1200}
  local info h draft reviews selection round id body verdict result now
  # $SECONDS (bash and zsh) rather than summing sleeps, so a 0 s poll still times out.
  local deadline=$((SECONDS + wait))
  [ -n "$N" ] || { echo "usage: mergewren_review <pr> [owner/repo]" >&2; return 1; }
  if [ -z "$R" ]; then
    R=$(gh repo view --json nameWithOwner -q .nameWithOwner) && [ -n "$R" ] \
      || { echo "ERROR: can't tell the repo; pass owner/repo" >&2; return 1; }
  fi
  while :; do
    info=$(gh pr view "$N" -R "$R" --json headRefOid,isDraft -q '"\(.headRefOid) \(.isDraft)"') \
      || { echo "ERROR: gh pr view $N -R $R failed" >&2; return 1; }
    h=${info% *} draft=${info#* }
    [ "$draft" = false ] || { echo "DRAFT: MergeWren skips drafts; gh pr ready $N -R $R" >&2; return 3; }
    # MergeWren posts from David's account, and its comment starts with the marker, so a
    # comment that only quotes the marker doesn't count. The REST list is paged in full.
    reviews=$(gh api --paginate "repos/$R/issues/$N/comments?per_page=100" --jq '.[]
      | select(.user.login == "villavicencio")
      | (if (.body | startswith("<!-- review-stack:head=")) then "review-stack:head="
         elif (.body | startswith("<!-- mergewren:head=")) then "mergewren:head="
         else empty end) as $prefix
      | (.body | split(" ")[1] // "" | ltrimstr($prefix)) as $head
      | select(($head | test("\\A[0-9a-f]{40}\\z")) and (.body | startswith("<!-- \($prefix)\($head) ")))
      | "\($head) \(.id)"') || { echo "ERROR: listing PR $N's comments failed" >&2; return 1; }
    # Count across all pages and use the latest comment for the current head.
    selection=$(printf '%s\n' "$reviews" | awk -v head="$h" '
      NF == 2 && !seen[$1]++ { round++ }
      $1 == head { id = $2 }
      END { print round+0, id }
    ')
    round=${selection%% *} id=${selection#* }
    if [ -n "$id" ]; then
      body=$(gh api "repos/$R/issues/comments/$id" --jq .body) \
        || { echo "ERROR: reading comment $id failed" >&2; return 1; }
      # An incremental round posts "MergeWren: no verdict — incremental round; full confirmation
      # of `<sha>` queued" and the full review of the same head follows, about a minute later on
      # hal-pilot#4: only that placeholder is waited past. Every other "no verdict" line ("review
      # incomplete", a secret scan that didn't finish, an incremental round with no confirmation
      # queued) is final (eagle-hover-save#2, 2026-11-17). Only the verdict line is checked: a
      # finding may quote that text. `|| true`: grep finding no line exits 1, which would end a
      # caller running under `set -e` before exit 4.
      verdict=$(printf '%s\n' "$body" | grep -m 1 -E '^(MergeWren|Mergepike): ' || true)
      result=${verdict#*: }
      case $result in
        "no verdict"*"; full confirmation of "*" queued"*) ;;
        *)
          # A push during the lookup makes this the old head's review: start over on the new one.
          now=$(gh pr view "$N" -R "$R" --json headRefOid -q .headRefOid) \
            || { echo "ERROR: gh pr view $N -R $R failed" >&2; return 1; }
          if [ "$now" = "$h" ]; then
            printf '%s\n' "$body"
            [ -n "$verdict" ] || { echo "NO VERDICT LINE: MergeWren's comment has none; read it" >&2; return 4; }
            case $result in
              "no verdict"*)
                echo "NO VERDICT: the review of $h didn't complete and isn't a pass; read the comment" >&2
                return 5 ;;
            esac
            printf 'ROUND %s\n' "$round" >&2
            case $result in
              "mergeable"|"mergeable "*) return 0 ;;
            esac
            if [ "$round" -ge 4 ]; then
              echo "FIX-ROUND BUDGET REACHED: bring David the open findings; don't start another fix round" >&2
              return 6
            fi
            if [ "$round" -eq 3 ]; then
              echo 'THIRD FIX ROUND: only if every open finding is low or medium and on the last fix'\''s lines (docs/agents/code-review.md, "Fix rounds"); otherwise bring David the open findings' >&2
            fi
            return 0
          fi
          continue ;;
      esac
    fi
    [ "$SECONDS" -lt "$deadline" ] || { echo "PENDING: no MergeWren verdict for ${h} after ${wait}s" >&2; return 2; }
    sleep "$poll"
  done
}
