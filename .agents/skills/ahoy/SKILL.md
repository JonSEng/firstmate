---
name: ahoy
description: Produce a short, colored-status, plain-language fleet update for the captain. Use when the captain invokes $ahoy or "ahoy update", asks for fleet/project status, or a periodic ~30-minute wake arrives while work is in flight. Distinct from `bearings` (a dated markdown catch-up file) - Ahoy is chat-native prose meant to be read in under a minute, and every claim in it is independently re-verified against live evidence (gh/glab, tmux panes, git) before being reported, never copied from data/backlog.md prose as-is.
user-invocable: true
metadata:
  internal: true
---

# Ahoy

A fast, trustworthy fleet update, delivered as colored-status prose in chat - not a table, not a file dump.
The whole point of Ahoy is that every fact in it was checked this pass, not recalled from `data/backlog.md`'s own words.
`data/backlog.md` and `state/*.meta` tell you what to go check, not what happened.

This skill is read-mostly, same discipline as `bearings`: it never merges, tears down, dispatches, or mutates project or backlog state as a side effect of reporting. If what you find while verifying implies an action (a PR ready to merge, a crew stuck, a decision needed), name it in the report and let the captain decide - do not act on it from inside this skill.

## When to invoke

- The captain types `$ahoy`, "ahoy update", "ahoy", or otherwise directly asks for a fleet/project status update.
- A periodic wake arrives (see Schedule below) while at least one task is in flight.
- Manual invocation always reports immediately and never touches any schedule state.

## Step 1 - gather live state cheaply

Read each source once; do not re-derive what a script already computed.

- `bin/fm-fleet-snapshot.sh --json` - the deterministic fleet source (backlog rows, task metadata, current state, endpoint facts, PR/report pointers). Prefer this over re-parsing `data/backlog.md` by hand.
- If the snapshot is unavailable, fall back to `data/backlog.md` plus each `state/<id>.meta` plus `bin/fm-crew-state.sh <id>` per in-flight task.
- `data/secondmates.md` only if a secondmate scope is relevant this pass.
- `data/captain.md` / `data/learnings.md` only when a specific pending decision needs that background (e.g. a standing delivery-mode exception).

Everything gathered in this step is a set of **claims to verify**, not facts to report yet.

## Step 2 - independently re-verify every claim before reporting it as fact

This is the step that makes Ahoy worth reading. Do not skip it, do not sample only one item - verify every PR/MR and every live crew mentioned in the report.

- **Every PR/MR named as merged, ready, or blocked** - check it live, do not trust the backlog's prose:
  - GitHub: from the task worktree, use `gh-axi pr view <n>` for its current state and terminal merge evidence. Before calling a PR ready or blocked, also use `gh-axi pr checks <n>` and `gh-axi pr view <n> --reviews`; otherwise report only the state that the available evidence establishes.
  - GitLab: `glab mr view <n> -R <host>/<namespace>/<repo>`. Private NVIDIA GitLab MRs live on `gitlab-master.nvidia.com`, **not** `gitlab.com` - always pass an explicit `-R host/namespace/repo`, or the lookup 404s against the wrong host and looks like the MR doesn't exist when it does.
  - If `gh-axi`/`glab` 404s or is unauthorized for a given project (a known, already-documented gap for some private repos - check `data/learnings.md` before assuming it's new), fall back to `git ls-remote <remote>` from the task's worktree to confirm the claimed branch and head SHA are genuinely live on the remote. Report plainly that merge/MR state itself could not be independently confirmed and why (e.g. "bot token has no access to this project") - never assert "merged" or "ready" from backlog prose alone when the live check fails.
- **Every ordinary task worker** named in a `state/<id>.meta`'s `window=` field - `tmux capture-pane -t <window> -p -S -150` (or `bin/fm-peek.sh <window>`) to see what it is doing *right now*: mid-tool-call and actively working, sitting idle at a prompt after finishing, or stuck/looping. A status file's last line is a wake **event**, not current state - it can be stale the moment a gate resolves and the crew silently resumes.
- **Every secondmate** - never inspect its pane or chat. Use its authorized structured status or returned document pointer instead.
- **Any specific commit/branch claim** - `git log --oneline -5` and `git branch --show-current` in the worktree path recorded in the task's meta.

Only use a fact you personally re-checked this pass. When live evidence isn't obtainable, say so explicitly in the report rather than repeating the unverified claim as though it were confirmed.

## Step 3 - classify every project/lane into exactly one status

Use the legend below. When evidence is mixed (e.g. one MR shipped, one still ready), give the project multiple markers within its paragraph rather than forcing one status for the whole project.

## Status legend (colored markers)

Raw ANSI escapes do not render in most chat surfaces, so use this fixed emoji + bolded status word convention instead. Never invent a new marker and never apply color/emphasis to anything other than these six canonical states, so the captain can pattern-match at a glance.

| Marker | Status word | Meaning | Evidence required to use it |
|---|---|---|---|
| 🟢 | **SHIPPED** | Landed, terminal evidence | An actual confirmed merge - real `mergedAt`/merged state from `gh`/`glab`, or content independently verified on the default branch. Never award this from an optimistic status line or a bare `merged:`/`shipped:` prefix without checking it live. |
| 🟡 | **IN PROGRESS** | Actively working, right now | Live pane evidence of real activity this pass - mid-tool-call, a running validation step - not just "was working an hour ago." |
| 🟠 | **NEEDS YOUR CALL** | Blocked on a captain decision | Nothing an agent can do until the captain answers. Always paired with an entry in Decisions Pending. |
| ⚪ | **WAITING** | Idle / parked / done-and-holding | Work is complete or intentionally paused for a non-captain reason (holding for another lane to land first, holding for external review). |
| 🔴 | **BLOCKED** | Stuck on something other than a captain decision | A missing tool/credential, a failing check, or an external dependency is preventing progress. |
| 🔵 | **QUEUED** | Not yet started | Backlog item with no crew dispatched yet. |

## Step 4 - compose the report

- Flowing paragraph(s) per project - never a table of rows, never a bare bullet list of ticket ids.
- **Every paragraph opens by naming the real project**: the repo name plus a short clause on what it is, and, when it helps orient the captain, roughly where the work lives (branch name, worktree, rough code area - e.g. "in `superset`, on the private GitLab upstream, in the dashboard-export script"). Never lead a paragraph with just a ticket id like "NV-11" or "issue #40" - name the project first, cite the ticket as a secondary identifier.
- Ahoy is the captain-approved exception to outcome-only reporting: preserve meaningful branch names, locations, and concrete identifiers when they let the captain verify or decide the work. Omit only gratuitous implementation mechanics.
- Status marker(s) appear inline as colored bold words, not as a separate column.
- Each paragraph covers: what's landed, what's currently in flight, what's blocked, and what's different since the last Ahoy. If `data/ahoy-last-report.md` exists, quickly diff against it for the delta; if it doesn't exist, say this is the first Ahoy this session instead of guessing at history.
- Keep each project to roughly 2-5 sentences. The whole report should be skimmable in under a minute - if a project needs more than that, it probably belongs in a scout report or a `bearings` catch-up instead, and Ahoy should just point at it.
- Group naturally (e.g. all lanes under one program together) rather than mechanically alphabetizing.

## Step 5 - decisions pending, phrased as real questions

Every item under "Decisions pending" must be a specific, answerable question with enough context to decide from the message alone - never a bare label.

- Bad: `needs-decision: superset-phase2 MR`
- Good: "Captain - `superset-phase2` (NV-2327, repo `superset` on the private GitLab upstream, branch `codex/nv-2327-local-superset-proof`) is code-complete and idle: the crew has no write-capable GitLab token to open the MR itself. Do you want to open the MR yourself and hand back the `.../merge_requests/<N>` URL for me to track, or should I pursue provisioning a scoped write token so future phases can open their own MRs?"

Always use full `https://...` URLs, never a bare `#123` or `!45`. A bare number is acceptable only as a back-reference after the full URL has already appeared earlier in the same report.

## Step 6 - persist and send

- Overwrite `data/ahoy-last-report.md` with the exact report just composed, so the next Ahoy can compute "what changed since last check" without re-deriving history from scratch.
- Send the report in chat. A manual `$ahoy` needs no additional file deliverable beyond that persisted snapshot (unlike `bearings`, which writes a dated file as its primary artifact).

## Safety (retained from the retired ahoy skill; do not weaken these)

- Report evidence you personally re-checked this pass - never transcript activity, never inferred or guessed progress.
- **SHIPPED requires explicit terminal evidence.** A status line that merely starts with `merged:`/`shipped:` is a claim to go verify this pass, not evidence by itself - confirm it live (`gh`/`glab` merged state, or content verified on the default branch) before using the 🟢 marker. Incidental words like "unmerged" appearing near "merged" do not signal shipment either way - check the actual state.
- This report confers no authority by itself. Never infer merge, destructive, irreversible, or security-sensitive authority from having produced or sent an Ahoy update - every such action still needs the captain's own separate, explicit word, exactly as AGENTS.md's escalation rules require.
- A no-change interval is healthy: report it plainly ("nothing new in `<project>` since the last Ahoy") rather than padding it with invented detail.
- Never include secret values, tokens, or credentials in the report, even if one was visible while verifying something.

## Schedule

A periodic wake roughly every 1800 seconds (30 minutes) while at least one task is in flight is a reasonable default cadence for an automatic Ahoy, matching the retired skill's schedule. This skill does not itself own or reimplement the watcher/timer machinery (`bin/fm-watch.sh`, AGENTS.md section 8); it only defines what to do once a wake or a manual invocation triggers it. A manual `$ahoy`/"ahoy update" always reports immediately and never adjusts any schedule state.

## Worked example

The following illustrates the target style - colored status words inline in prose, real project/location identification, specific decision questions. Match this pattern, not its literal content.

> Captain, three lanes are live in `exercise-hub` (the skills-practice repo). Two slices of issue https://github.com/example-org/exercise-hub/issues/40's advanced set are now 🟢 **SHIPPED**: https://github.com/example-org/exercise-hub/pull/41 (AI-focused exercise) and https://github.com/example-org/exercise-hub/pull/42 (backend exercise) - I independently confirmed both show a real merge timestamp with `gh-axi pr view`, not just an optimistic status line. The data/SQL cohort-retention slice is now 🟡 **IN PROGRESS** on branch `feature/issue-40-sql`; nothing needed from you yet.
>
> In `analytics-console` (private GitLab upstream `gitlab.example.internal/teams/analytics-console`, under the Q3 workflow program), phase 1's two stacked MRs are 🟠 **NEEDS YOUR CALL**: https://gitlab.example.internal/teams/analytics-console/-/merge_requests/84 (`export`, branch `workflow/phase-1-export`) and https://gitlab.example.internal/teams/analytics-console/-/merge_requests/85 (AI-assisted commit messages for `submit`, branch `workflow/phase-1-message`, stacked on `!84`). Merge order matters: `!84` needs to land before `!85`. Meanwhile phase 3 (TASK-2341, branch `workflow/synthetic-input-builders`) is 🟡 **IN PROGRESS**, and phase 2 (TASK-2327) is 🟠 **NEEDS YOUR CALL**: its work is done on branch `feature/local-proof` but the crew has no write-capable GitLab token to open an MR for it.
>
> Decisions pending: (1) `analytics-phase1` - merge `!84` first, then `!85`? Note `!84` shares its branch with a pre-existing draft https://gitlab.example.internal/teams/analytics-console/-/merge_requests/83 - which one should I have the crew close? (2) `analytics-phase2` - want to open the MR for `feature/local-proof` yourself and hand me the URL, or should I chase provisioning a write-capable token so future phases can self-open MRs?
