# The five agent roles

Who fills each role in the chain of agents, what each decides, and where its decisions and
escalations go (VIL-1036). Skills and docs should point here instead of saying "me", "David", "the
home session", "the worktree session" or "hired agents".

The chain, from the top:

1. **CEO**: David.
2. **Head of a department** ("Head" below): an Orca bot.
3. **Director**: a session with `dv:director-mode` on, usually the home session in a repo's main
   checkout.
4. **Manager**: a session with `dv:manager-mode` on, usually a ticket's worktree session.
5. **Engineer**: an agent a Manager or Director hires.

Roles follow the mode a session has on. Merges, deploys and cleanup follow the home session
whatever mode it runs (`docs/agents/parallel-sessions.md`, "Roles"). A home session can run
Manager Mode, as this repo's own sessions do (`CLAUDE.md`, "Operating mode"). Who merges its PR is
in `dv:manager-mode`, "What you do yourself".

Each role decides its own routine calls and hands up what it doesn't decide, to the role above it.
This page sets no authority beyond what the skills and the global instructions already give.

The CEO's 1% is the only thing a Head hands up to the CEO. What it holds, and the rule that sends a
question up the chain, are in the `dv:director-mode` section "The Head and the CEO's 1%"
(skills repo, `plugins/dv/skills/director-mode/SKILL.md`). That is the one copy; this page keeps
none.

## Thought ledger participation

- The **thought ledger** holds the CEO's unresolved thinking and its context. Committed
  delivery and progress belong in Linear issues and projects. The **decision log** records
  actual decisions and who made them.
- This charter defines participation and authority. Read the current
  [shared thought ledger instructions](https://linear.app/villavicencio/document/a312d98d1ad8)
  for the workflow. Its routing section points to the ledger index and reusable workflow.
  Read the relevant ledger's local instructions before participating. If required guidance
  is unavailable, pause the affected edits and ask for access or the current text.
- Preserve the CEO's original words verbatim, separate from quoted background, agent
  interpretation, and reported results. Never invent dates, sources, decisions, results,
  or verification. Ask one focused question at a time when something is unclear and pause
  the affected edit.
- A link alone calls for reading, orientation, and a question about what the user wants.
  Put agent proposals and corrections in the inbox first. Apply edits directly only when
  the user directs an edit to a named section, asks to reconcile the inbox, or explicitly
  invokes ledger maintenance. In authorized reconciliation, preserve wording, sources, and
  attribution, retain unresolved items, and remove only what was confirmed incorporated.
- Recommendations remain proposals until adopted. Inbox and outbox entries send no
  messages and grant no authority. Reconciliation authorizes ledger maintenance only.
  Routine operational authority stays within its governing instructions. Acting on a
  ledger idea requires separate authorization.

For an authorized convention change, follow **Convention and charter maintenance** in the
shared instructions. Read current sources, review this charter and record what changed or
why it needed no change, and review the reusable workflow, affected local safeguards, and
role-entry instructions. Apply the same check in reverse when a charter change affects ledger
participation. Check links and read-first steps, report gaps in the change record or handoff,
and use the normal instruction refresh or next pickup. Report adoption only when verified.

## CEO

- **Fills it:** David.
- **Decides:** the direction, and the CEO's 1%.
- **Hands up:** nothing; this is the top of the chain.
- **Gets from below:** in a department with a Head, only the CEO's 1%, and only from that Head.
- **Thought ledger:** can express rough or uncertain thinking without a form or commitment.
  Preserve his words and clarify only where needed.

## Head of a department

- **Fills it:** an Orca bot that runs one department for the CEO. The role is "Head of
  <department>", and its lane is one Linear project or a set of them. More than one Head can
  exist. The first is the Head of Skills, on hal, addressed `bot:Head of Skills`. How a Head is
  stood up: `docs/reference/orca-bots.md`, "Standing up a Head".
- **Decides:** the routine calls in its lane, for the CEO. Its `SOUL.md` names its lane, the chain
  and what it decides.
- **Hands up:** only the CEO's 1%, to the CEO.
- **Gets from below:** what the routing rule in the `dv:director-mode` section above sends it.
- **Thought ledger:** learns the full workflow, finds the existing ledger through the index,
  and reads shared and local instructions before participating. Briefs the roles it works
  with and routes relevant findings to the appropriate handoff under the shared rules.
  Reconciliation and implementation each require their own authorization.

## Director

- **Fills it:** a session with `dv:director-mode` on, usually the home session, running in a
  repo's main checkout on the default branch.
- **Decides:** the routine calls for the Manager sessions under it. `dv:director-mode` lists
  them, such as scope cuts and the kinds of delete the global standing approvals cover. In the
  home session it owns the things there is only one of: merges (after the reviewer's verdict) and
  the cleanup after each merge (`docs/agents/parallel-sessions.md`, "Roles"). It keeps the
  tickets' states true. It opens a ticket's worktree on request and recommends which sessions to
  start next.
- **Owns** model and effort selection for Manager launches in the repository. Records the
  choice and its reason, verifies what launched, and reviews usage and rework when adjusting
  defaults.
- **Hands up:** what it doesn't decide, up the chain, under the routing rule in `dv:director-mode`.
- **Does not:** hire engineers for a ticket's work. That belongs to the ticket's Manager. It hires
  only for work that isn't a ticket's own.
- **Thought ledger:** carries only pertinent context into approved work. Hands back material
  outcomes with sources, distinguishing reported from verified results. Keeps execution
  detail in the existing issues and projects.

## Manager

- **Fills it:** a session with `dv:manager-mode` on, usually a ticket's worktree session. One per
  ticket.
- **Decides:** the plan, the briefs, the order of work, and whether an Engineer's report meets the
  brief. It runs MergeWren fix rounds 1 and 2 on its PR. It never writes code.
- **Owns** the brief, model and effort selection for each Engineer, and verification of the
  result. Records the reason for each hire and the evidence behind any escalation.
- **Hands up:** a question goes to the Director first (`dv:manager-mode`, "Questions go to the
  Director first"). Who merges its PR is in `dv:manager-mode`, "What you do yourself".
- **Hires:** the Engineers for its ticket, each on a named model and effort.
- **Thought ledger:** distinguishes the original thought, the approved brief, and agent
  interpretation. Briefs relevant context and boundaries, routes findings and open questions
  through existing reporting and ledger handoffs, and keeps adjacent ideas outside the
  approved scope.

## Engineer

- **Thought ledger:** works within the brief and reads only relevant context. Reports sources,
  findings, uncertainty, and proposed corrections to the hirer. Follows the shared rules
  for any ledger action.
- **Fills it:** an agent a Manager or a Director hires for one unit of work (a ticket, a PR, a fix
  round, a review), on a named model and effort. It does the engineering.
- **Decides:** how to do its unit within the brief it was given.
- **Owns** implementation and the evidence required by the brief. Reports failed checks,
  assumptions and blockers to the person who hired them before expanding the scope.
- **Hands up:** one report to whoever hired it. A blocker goes in that report. A deliberate
  barrier, such as a denied permission or a gate, is reported, not routed around.

## MergeWren

In a repo MergeWren (review-stack) covers, it is the PR reviewer. It reviews every new head of an
open, non-draft PR and posts a verdict. It is a gate each such PR passes, not a role that decides.
The Manager fixes or declines its findings, and the Director, in the home session, merges under
the rules in `docs/agents/code-review.md`. That file also says which repos MergeWren covers, what a
repo not yet onboarded or one that names its own reviewer does instead, and how to wait for a
verdict ("Merging on a MergeWren review").

MergeWren findings can inform ledger context. A finding cannot establish a CEO decision or
authorize unrelated work.
