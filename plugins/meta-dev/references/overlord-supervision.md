# OVERLORD execution supervision

At the requested interval, inspect whether the current execution is delivering
what the user asked for, send one useful correction, and continue. Supervision
never becomes a prerequisite for implementation or replaces required final review.

## Scope and controls

- `/overlord` or `start`: watch this session's current execution. An explicit
  plan, task or scope selects that target; do not invent a plan for supervision.
- `--every N`: positive minutes, converted once to 30–3600 seconds. `--tick N`
  accepts seconds. Reject conflicting flags. Explicit timing wins over settings;
  otherwise use `meta_dev.overlord.interval_minutes`, falling back to 10 minutes.
- `status`: show this execution's watch, actual timer/monitor identity, interval,
  last review and next due time. Do not start another review.
- `stop`: stop only this execution's watch and its owned timer/reviewer. Leave
  implementation and unrelated watches running.
- `--event-driven`: inspect matching unconsumed `plan_edit` events once; no timer.
  With no delta, return. If this execution already has a live watch, queue its
  delta rather than starting a duplicate review.
  Edits are recorded once regardless of watch state; each consumer filters by
  normalized target and its own cursor. Recording an edit starts no review.
  With a delta and no live watch, record a one-shot start/tick/done lifecycle
  using a fresh watch ID and the consumed cursor; arm no timer.

Read settings with `scripts/config-get.sh meta_dev.overlord`. Read watch records
with `scripts/state-read.sh overlord_watches`. Applicable project/user rules win.

**There is no project-wide watch slot or supervision lock.** Independent
executions may have independent watches, subject only to actual host capacity.
Match a watch by the stable native executor session/thread ID (`executor_session`)
and normalized target (`watching`). `/root` alone is not a session identity.
The old `overlord` object is a compatibility summary, never ownership authority.

## Start or resume

1. Resolve the current execution, native session identity, target and interval.
   Look only for a matching session/target watch. Reuse it when its actual native
   timer/monitor is alive. A saved `active: true` is not proof of liveness.
   Automatic resume preserves an explicit user stop; an explicit new start may
   create a fresh watch.
2. If that matching watch is dead or unverifiable, retire its record with
   `overlord_done` and start a fresh watch. Missing historical ownership is not
   a reason to refuse. Do not kill an unidentified process. Leave other targets
   and sessions untouched; their records cannot block this start.
3. Prefer a real host-native scheduler that wakes this context at the next due
   time. Each wake invokes one native reviewer and rearms after review finishes.
   Use only exposed scheduling tools; never invent a scheduling API.
4. Without a scheduler, start **one native reviewer-monitor agent**, using the
   selected reviewer model below. That agent waits using cancellable native
   wait/sleep tools, performs each checkpoint itself, sends findings to the
   executor, then waits again. It does not spawn a supervisor or child reviewer.
   Reserve one native slot without displacing implementation work.
5. Confirm activation only after that timer/agent exists and executor messaging
   works. Report identity, model/effort, interval and first due time. Append
   `overlord_start` with a unique `watch_id`, `executor_session`, executor address,
   normalized target, timer/monitor identity, interval and `next_due`.

When neither route is available, report the specific missing capability once
and keep implementation moving. During active execution, use an inline native
checkpoint at the next natural boundary after the requested interval; label it
inline, not an armed timer. Do not start a daemon, another harness, a new ledger
or a monitoring framework. Retry native activation only when availability changes.

Every callback/monitor reads **its own** `overlord_watches[watch_id]` and stops
when inactive or superseded. Never check another watch or the legacy summary to
establish ownership. A replacement start invalidates only the same session/target;
late ticks/stops from its predecessor cannot affect the replacement or other work.
Keep at most one review in flight per watch, with no catch-up bursts. Native
monitoring is session-bound and cannot survive a closed/killed host.

## Reviewer

| Host | Default native reviewer |
|------|-------------------------|
| Codex | Newest Sol (`sol`), high effort |
| Grok Build | `grok-4.7`, high effort |
| Claude Code | Sonnet |

An explicitly selected available native model/effort overrides the default,
including Astra on Codex. State the actual selection. Do not switch families or
launch an external backend to work around unavailable native capacity. Reviewers
read scoped evidence and report; they do not edit code or launch workers.

## Each checkpoint

Use `review_budget_seconds` (default 120), below the interval. Collect only the
delta: working changes, relevant commits/plan handles, actual results, current
blocker and previous correction. Reuse valid evidence; do not rerun tests for a
status report. Useful uncommitted work counts; activity volume is not progress.
Timed checkpoints still review when there are no new commits or edit events.

Return at most 250 words:

- Assessment: `on_track`, `drift`, `stalled`, `waiting`, `unknown` or `complete`.
- Concrete progress and evidence; unsupported claims or violated boundaries.
- One smallest corrective action with its owner, if needed.
- The result expected at the next checkpoint.

Check direction, truth and proportionate effort: repeated unchanged tests,
planning that does not narrow uncertainty, needless test infrastructure,
scope creep, unnecessary abstractions and idle ready work. Do not manufacture
findings, unrelated refactors, extra suites or approval gates. Legitimate waits
name the dependency; unknown evidence stays unknown.

Send the result through native executor messaging. The owner applies justified
corrections within existing authority or gives a concrete rebuttal and continues.
On-track output needs only a short acknowledgement. If delivery fails, report it
as undelivered. Cancel an over-budget review before another begins.

Append one `overlord_tick` with this watch ID, time, next due time and review.
Retain the consumed event cursor. For repeated drift/stall, use a stable
`issue_key`; at `stall_review_limit` (default 2), alert the user once for that
unchanged cause. Waiting/unknown are not stalls. Add actual actionable findings
to the existing inbox and reuse its open issue; do not create administrative work
when there is no finding. Existing dashboard rendering may show this checkpoint.
The conductor alone reconciles acceptance through planctl; supervision cannot
accept work from a commit message or checkbox alone.

## Stop and storage

Stop on explicit request, lost executor/session, host cancellation, `max_loops`
(default 100), or proven completion. Cancel only owned resources and append
`overlord_done` with the matching watch ID and reason. Do not silently restart a
watch explicitly stopped by the user. `status` and automatic resume preserve that
stop; an explicit new `start` may create a fresh watch.

Append lifecycle events through `scripts/state-append.sh`; never edit state.json
by hand. Watches are keyed by `watch_id` in `overlord_watches`. Stop/tick affect
only that ID. Old single-watch events remain readable; legacy metadata grants no
project-wide ownership and no authority to kill another execution's resources.

When `meta_dev.overlord.auto_start_campaign` is true, the owner requests one watch
for an explicitly authorized multi-delivery campaign at 15 minutes, unless the
user selected another interval or stopped it. Reuse a matching live watch.
Unrelated watches and stale records never delay implementation or activation.
