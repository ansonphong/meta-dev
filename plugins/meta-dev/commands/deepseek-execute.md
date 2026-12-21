---
name: deepseek-execute
argument-hint: <task description> [--cheaper|--api] [--repo <name>] [--readonly] [--flash] [--pro] [--vision] [--tier <flash|pro|vision>] [--effort low|high|max] [--budget auto|low|medium|high] [--model <model>]  # --repo names from .meta-dev/repos.json
description: Execute a task via headless DeepSeek Claude Code — one command for both providers. Default Cheaper Inference (V4.1 Flash 1214, ~7x cheaper); --api switches to the official DeepSeek API (about 2x faster; --pro, images). High reasoning, max for hard tasks
---

# /deepseek-execute — DeepSeek Headless Execution

> Check `meta_dev.ladder.paused` in the merged settings before dispatch. A configured pause blocks this backend; the plugin ships no account-specific quota restriction.

Spawn a headless Claude Code worker on the **DeepSeek** backend to execute a task, then report the results back. The worker runs independently — you stay on your current backend for orchestration while DeepSeek does the work.

Uses `scripts/claude-headless-exec --backend deepseek` under the hood.

## Provider switch

One command, two providers. Same model family, brief, guards, budget and report.

| Switch | Provider | Runner backend | Model |
|---|---|---|---|
| default | setting `meta_dev.execute.deepseek_provider` (ships `cheaper`) | `deepseek` | see below |
| `--cheaper` | Cheaper Inference, `https://api.cheaperinference.com` | `cheaper` | `deepseek-v4.1-flash-1214` |
| `--api` | official DeepSeek, `https://api.deepseek.com/anthropic` | `deep` | `deepseek-flash` |

**Pick the provider.** Same model, same accuracy on the bench; they differ in cost and speed.

| | `--cheaper` (default) | `--api` |
|---|---|---|
| Cost | about 7x cheaper (Cheaper's live prices run about 86% under DeepSeek list); no peak-hour surcharge | DeepSeek list price; 2x during weekday peak hours (01–04, 06–10 UTC) |
| Speed | about 2x slower (bench: 213 s vs 97 s for six tasks); slower first response | fastest |
| Models | Flash 1214 only (`--model 1214-fast` is faster but costs more than the API) | Flash 1214, Pro (`--pro`), images (`--vision`) |
| Reach for it | small one-repo slices, sweeps, lookups, many workers in parallel, nobody waiting | bigger or trickier slices, anything someone is waiting on, Pro or images |

Cheaper Inference is a reseller: no public reliability record, and its prices change (read live from its `/v1/models`). If a cheaper run stalls or errors, rerun with `--api` rather than retrying the same provider.

- `--flash`, `--pro`, `--vision` and `--tier` exist only on the official API, so they imply `--api`.
- Change the default per project in `plans/_dashboard/settings.json` (`"execute": {"deepseek_provider": "api"}`) or per shell with `META_DEEPSEEK_PROVIDER=api|cheaper`.
- Cheaper models live in `references/cheaper-models.tsv`; the first row is the default (`1214` → `deepseek-v4.1-flash-1214`). With `--cheaper`, `--model` takes that short name or an exact catalog id, for example `--model 1214-fast`. A new model is a new row.
- Keys: `DEEPSEEK_API_KEY` for the API and `CHEAPER_INFERENCE_API_KEY` for Cheaper, both Windows user variables. WSL reads the Windows user value when the process does not already have it. Never paste them into chat, the repo or a shell profile.
- The runner prints `[INFO] DeepSeek provider: <backend>`; report it with the model and effort.

The rest of this page describes the official API's models; Cheaper serves the same Flash 1214 weights.

**Default model: `deepseek-flash`; default reasoning: `high`.** The canonical API ID serves **DeepSeek-V4.1-Flash-1214** (DeepSeek pricing page, 2026-12-20). It supports text and images with a **1M** context window. `--pro` selects the separate `deepseek-v4-pro` (V4 Pro 0813), which does not support vision. `--vision` remains a compatibility flag for the same multimodal Flash model. Legacy API IDs `deepseek-v4-flash` and `deepseek-v4-flash-vision-exp` are accepted by DeepSeek as aliases to the current Flash; prefer `deepseek-flash` for new calls.

**Effort is explicit.** The runner sets `CLAUDE_CODE_EFFORT_LEVEL=high` (pass `--effort max` for hard reasoning; DeepSeek's guide documents `CLAUDE_CODE_EFFORT_LEVEL=max`) and `alwaysThinkingEnabled: true` in the worker settings, and removes inherited `MAX_THINKING_TOKENS` so a value of `0` cannot disable thinking. Explicit `--effort low|high|max` overrides the default. `--budget` bounds turns and wall time without lowering DeepSeek effort. DeepSeek's API default is **high**; `medium` and `xhigh` map to **high**, while `max` maps to **max**. Asking for “think harder” in the prompt does not configure effort.

**Evidence and limits.** [DeepSeek's Claude Code guide](https://api-docs.deepseek.com/quick_start/agent_integrations/claude_code/) documents `CLAUDE_CODE_EFFORT_LEVEL=max`. The [Anthropic API guide](https://api-docs.deepseek.com/guides/anthropic_api/) supports `thinking: {"type": "enabled"}` and `output_config: {"effort": "max"}`; `thinking.budget_tokens` is ignored. See the [effort mapping](https://api-docs.deepseek.com/guides/thinking_mode/) and [current model IDs](https://api-docs.deepseek.com/quick_start/pricing/). The focused stub test checks the child environment/settings; only a captured outgoing request proves what an installed Claude Code version sends. Never label a stub check as a live API verification or promise answer quality.

[Artificial Analysis](https://artificialanalysis.ai/models/creators/deepseek) ranked Flash 1017 (Max) above Pro 0813 (Max) on 2026-10-30: Intelligence Index **32 vs 23**, roughly **175 vs 81 tokens/s**, and benchmark cost/task **$0.60 vs $1.77**. These are dated measurements, not a universal quality guarantee; recheck before making a new model recommendation.

**The worker is a full Claude Code instance — it is not limited to code execution.** Its "task" can be any prompt (research, audit, summarize, refactor, investigate) **or an explicit meta-dev command to run internally** — `/meta-execute`, `/meta-planner`, `/loop-gap`, `/meta-eval`, `/sniff`, etc. Pair with `--readonly` for read-only ops (research/review/audit). This makes it a general worker for any waterfall stage, not just EXECUTE.

**Harness:** this worker **is** Claude Code, so Claude slash commands work inside it when launched with `META_WORKER_AMBIENT=1` (write workers load no ambient plugins by default). Interactive Grok and Codex hosts **also** have meta-dev (Grok skills/slash; Codex `$meta-dev:*`). A **headless** `/grok-execute` or `/codex-execute` worker is not Claude Code — brief those with a direct task (Codex: `--skill`/`--command`), not "run `/loop-gap`". Host loading and routing: `references/work-ladder.md` and `references/adaptive-workflow.md`.

**Brief:** prepare a concise, task-proportional contract for the worker; the user need not write it. Reuse the shared brief in `references/execute-briefs.md` rather than duplicating project policy. Include:

- **Objective:** observable behavior or outcome required.
- **Context:** relevant files, interfaces, versions and established decisions; give useful anchors and let the worker inspect adjacent code needed for understanding.
- **Scope and authority:** the coherent work and owned paths, routine decisions and repairs it may make, and consequential decisions or conflicts to escalate.
- **Constraints:** behavior to preserve and applicable project gates, including build, desktop/GPU, ownership and external-action restrictions where relevant.
- **Acceptance:** concrete outcomes and focused checks; identify unavailable evidence and any human-only checks. For `--readonly`, supply the necessary diff and evidence because the worker has no shell.
- **Report:** files changed, actual commands and results, and unresolved issues or missing evidence.

Describe outcomes and boundaries first. Supply a design when already decided or required for compatibility; otherwise let the worker choose routine implementation details. Bound ambiguity and ownership rather than assigning arbitrary tiny tasks; keep coupled implementation, callers and verification together. Start with a coherent, verifiable assignment and adjust scope based on actual results, not a fixed model hierarchy. A difficult well-specified task is valid. Do not add mandatory checkpoints or automatically spawn nested workers. See `references/adaptive-workflow.md` for routing and capacity.

**Example brief:** “Fix the retry handler so a cancelled request never retries. Own `src/retry.ts` and its directly affected callers; preserve the public API. Inspect the existing cancellation path before choosing the implementation. Run the named focused retry test, report the command and result, and escalate if cancellation requires a public-interface change.” Adapt paths, checks and gates to the real task; do not invent them.

The conductor inspects the actual change against the whole objective and obtains the required independent review. A focused passing check is evidence for its covered behavior, not acceptance of the whole task; retain and report uncovered requirements.

## Make it fast: brief, watch, poke (measured 2026-12-20)

Today's slow runs were not slow thinking. About 40% of DeepSeek wall time went to
`grep -r`, `find` and `git log -S` on slow mounts. The worker wandered there
because briefs pointed it at plans and proofs. Model time was 27% of wall.

**Runner guards (automatic for `deep` and `cheaper`):**
- Shell calls time out at 3 min by default, 10 min max.
- `worker-scan-guard.sh` denies unbounded scans and names `git grep` and `rg` instead.
- The worker gets only its brief's tools: no ambient MCP servers, no Task.
- It loads only its own guard and steer hooks, not your user or project plugins
  (those injected "invoke skills first" prompts, ran ~5 hooks per shell call and
  a slow Stop hook). Set `META_WORKER_AMBIENT=1` when a brief must run a slash command.
- Hook events are in the trace (`--include-hook-events`), so `headless-tail`
  can show scan-guard denials and steer delivery.
- The turn cap is 150; the wall still bounds the run.
- The brief wrapper says the brief is complete, bans plan and proof reading, and
  requires a first edit within 10 minutes.

**Brief template.** Use one repo and one behavior per worker:

```
Implement <one behavior> in <repo root>. Edit only: <2-6 paths>.
At <file:symbol/line>, change <current> to <expected>. Keep <invariant>.
Spec (pasted, not a path): <the 20-60 plan lines that matter>.
New symbols you create: <names>. Example: <input -> output>.
Verify: <one focused command>. Commit exact paths: git -C <root> commit --only -m "..." -- <paths>.
Report: files, commit, Verify output, choices made, anything not done.
```

Never write "read the plan" or point at a proof folder. Split anything that spans
several repos or layers into separate workers.

**Watch and poke.**
- `scripts/headless-tail [run]` prints state, pace, edits and the last tool calls.
  It also prints an `IN FLIGHT` line for a shell call running over 180 s.
- `scripts/headless-tail --list` lists recent runs.
- `scripts/headless-tail <run> --steer "Stop reading. Edit keys.py now."` delivers a
  binding message after the worker's next tool call. It cannot interrupt a call
  already running; the shell timeout handles that.

**Check early, not at the end.** Run `headless-tail` about 3 minutes after launch and
again about 10 minutes in. No edit after 10 minutes, or an `IN FLIGHT` call over
3 minutes, means steer it now; a run that has not edited after 20 minutes will not
recover. Stop that run and rebrief it narrower, or rerun with `--api`.

**Pitfalls we hit (2026-12-20), and the fix for each:**
| Symptom | Cause | Fix |
|---|---|---|
| 30–47 min, no edits | `grep -r`/`find`/`git log -S` on slow mounts, hung in the kernel | scan guard + `git grep`/`rg`; one repo per brief |
| Worker reads plans and proofs "for context" | brief pointed at them | paste the 20–60 spec lines; never name a plan path |
| Long silences that look like thinking | a hung shell call, hidden by progress heartbeats | 3-min shell timeout; `headless-tail` `IN FLIGHT` line |
| Slow every call, odd "invoke skills first" behaviour | your own plugins and hooks loaded into the worker | isolated by default; `META_WORKER_AMBIENT=1` only to run a slash command |
| Cost shown as $0.2+ for a tiny task | Claude Code bills unknown models at Opus rates | trust the `Cost` line (price table), not the CLI estimate |
| Max effort over-thinks | slower, no accuracy gain on the bench | default high; `--effort max` only for hard reasoning |
| Worker killed early | host tool timeout shorter than the run | background it; never set a short host timeout |
| Run dies with `syntax error` or `command not found` in the runner, empty transcript | the runner script was edited or updated while it ran (bash reads scripts as it goes) | fixed in 1.5.45: runners parse in full first; runs started on older versions still break if the file is rewritten in place |

**Real cost.** Claude Code prices DeepSeek tokens at Anthropic rates, about 20x
too high. The run summary's `Cost` line, the result file's `cost_usd` and
`headless-tail` use `references/backend-prices.tsv` (DeepSeek peak and off-peak
rates; Cheaper Inference's dynamic prices from its `/v1/models`). Update that table when
prices change. Measured 2026-12-21 on six small tasks: main API about $0.008 per task,
Cheaper 1214 about $0.0012 (86% off list, no peak hours), Cheaper 1214-fast about $0.013.

**Routing (bench 2026-12-21: 6 tasks x 4 setups, 24/24 passed every hidden check).**

| Setup | Use for | 6-task time | 6-task cost |
|---|---|---|---|
| `--cheaper` 1214, high (default) | small one-repo slices, sweeps, lookups; run several in parallel | 213 s | $0.007 |
| `--api`, high | bigger or trickier slices; when speed matters | 97 s | $0.047 |
| `--api --effort max` | hard reasoning (subtle math, cross-module design) | 132 s | $0.055 |
| `--cheaper --model 1214-fast` | only when someone is waiting on the result | 89 s | $0.077 |

Correctness did not differ between providers. The bench tasks were small and well
briefed; brief quality and the scan guard matter more than the provider. Harness and
briefs: re-run them before changing these defaults.

## Flash vs Pro — pick the model

| | **Flash** (`deepseek-flash`) — **default** | **Pro** (`deepseek-v4-pro`) |
|--|----------------------------------------|---------------------------|
| Version | V4.1 Flash 1214 | V4 Pro 0813 |
| Context | 1M | 1M |
| Images | JPEG, PNG, GIF, WebP | Not supported |
| Default effort | High | High |
| Flag | default / `--flash` / `--vision` | `--pro` |

**Flash-first. Conductor judgment:** use Flash for text and visual work. Use Pro when explicitly requested; do not assume its name means it outperforms the newer Flash. `--flash`, `--pro`, and `--vision` remain exclusive; `--tier flash|pro|vision` is equivalent. A user `--model` overrides tier selection, and an explicit `--effort` overrides High. Nested worker slots default to multimodal Flash with the same process-wide effort setting.

Report the selected model **and effort** before dispatch. For example:

```bash
# default provider (cheaper unless the setting says api) + high reasoning
claude-headless-exec --backend deepseek --repo app -- "Small one-repo slice"

# official API, Flash + high reasoning
claude-headless-exec --backend deep --repo app -- "Bounded multi-file slice"

# hard reasoning
claude-headless-exec --backend deep --effort max --repo app -- "Hard multi-step agentic refactor"

# explicit Pro
claude-headless-exec --backend deep --pro --repo app -- "Use the Pro model ID"

# explicit lower effort when requested
claude-headless-exec --backend deep --effort high --repo app -- "Bounded task"
```

## Scope and routing

Use DeepSeek when selected by the user or configured backend pool and supported by current credentials. Start with bounded tasks. Model capability profiles and project measurements, not a fixed provider ranking, determine whether coherent slices are appropriate.

For a delegated phase, retain its explicit scope and per-task acceptance records. Read the master once for relevant dependencies; do not launch `/meta-execute` recursively merely because the assignment contains several checkboxes. Only invoke that procedure when the dispatcher explicitly requested orchestration. `planctl` is the only state writer.

See `references/work-ladder.md` and `references/adaptive-workflow.md` for routing, risk floors, ownership, and resource caps.

## Read-only evidence

`--readonly` overrides `--tools` in either argument order and exposes only
Read, Glob, and Grep. It disables shell commands, delegation, skill execution,
MCP integrations, and ambient customization sources; it does not use permission
bypass. Supply a scoped diff artifact and relevant files in the brief, because
this worker cannot run `git diff` or tests. If evidence requires commands, use
an authorized native reviewer with verified read-only tooling, or have the
caller produce the artifact. Missing evidence must be reported, not invented.
The launcher still writes its own result/log artifacts; the worker cannot edit
project files through its available tools.

## Test discipline — keep every test cycle cheap

When the task runs tests, **focus-scope, always.** Run only the named test file/node. NEVER bare/directory pytest, `-k` without a file, package-wide npm/Vitest/Jest, `npm run check`, `svelte-check`, project-wide `tsc`, a build, or a full suite—not per task and not at phase end. Those belong to CI/ship or a separate explicit request. Reuse green evidence only while its relevant code and dependencies remain unchanged. Unrelated/unchanged `BASELINE_RED` never blocks optimistic momentum. (Canonical: `references/execute-charter.md` → Focused Verification Doctrine.)

## Step 1: Parse Arguments

The user's input is: `$ARGUMENTS`

Parse these optional flags:
- `--cheaper` / `--api` — provider switch (see Provider switch). Neither: `--backend deepseek`, which follows the setting.
- `--repo <name>` — target repo (default: auto-detect from cwd; names from .meta-dev/repos.json)
- `--readonly` — expose only Read,Glob,Grep (no shell, writes, delegation, MCP, or skills)
- `--claim <plan-dir>` — **concurrency safety (shared tree):** claim this plan directory before dispatch. The wrapper ABORTS if another live session holds an overlapping scope, and auto-releases on exit. Use whenever the worker edits `plans/**`. (`--claim-warn` warns instead of aborting.) See `references/execute-charter.md` → Concurrency Safety.
- `--flash` — force `deepseek-flash`; alias of `--tier flash`.
- `--pro` — force `deepseek-v4-pro`; alias of `--tier pro`.
- `--vision` — compatibility alias of `--tier vision`, selecting the same multimodal `deepseek-flash`. No separate vision model is needed.
- `--tier <flash|pro|vision>` — default **flash**; `--model` takes precedence.
- `--model <model>` — exact API model ID override; forwarded unchanged. Prefer `deepseek-flash` or `deepseek-v4-pro`; DeepSeek also accepts the legacy Flash aliases above.
- `--effort <low|high|max>` — reasoning effort, default **high**; use **max** for hard reasoning. The shared runner also accepts `medium` / `xhigh`, but DeepSeek maps both to **high**. An explicit override is binding.
- `--budget auto|low|medium|high` — depth cap (default `auto`). Classify the actual task; use focused bounds and configured capability policy. See `references/execute-budget.md`.
- `--max-turns <n>` — cap agent turns (default: from `--budget`)

Everything else is the task description.

If no task description is provided, ask the user what task to execute.

## Step 2: Confirm the Plan

Summarize what will be executed:
- **Provider/model/effort:** the provider (`cheaper` by default, `deep` for `--api` or official-only flags), model and effort (**high** by default); report explicit overrides.
- **Repo:** (detected or specified)
- **Task:** (the task description)
- **Mode:** read-only or read-write

If the task is destructive (deletes files, drops data, modifies prod), confirm with the user before proceeding.

## Step 3: Execute

Run the headless worker. Always background it — these jobs routinely take 30–180 minutes.

**BINDING — host tool timeout.** The runner owns the wall (`--budget`: low 30m / medium 90m / high 180m). A 5-second or 5-minute host bash/spawn timeout kills a healthy worker and wastes the tokens already spent.

- **Grok:** `background: true` **and** `timeout: 0` (disables wrapper kill). Never `timeout: 5000`, `120000`, or `300000`.
- **Claude Code:** `run_in_background: true`. Do not set a Bash timeout under 2 hours.
- Pass `--timeout` on the runner **only** if the user typed `--timeout` in `$ARGUMENTS`. Never copy the host tool timeout into `--timeout`.
- Waiting on the job: `timeout_ms` ≥ 1800000 (30 min) or poll until exit. `timeout_ms: 300000` is a 5-minute cut-off.

```bash
# BACKEND: cheaper for --cheaper, deep for --api, otherwise deepseek (setting decides)
${PLUGIN_ROOT}/scripts/claude-headless-exec \
  --backend "$BACKEND" \
  --repo <repo> \
  ${FLASH:+--flash} \
  ${PRO:+--pro} \
  ${VISION:+--vision} \
  ${TIER:+--tier "$TIER"} \
  ${MODEL:+--model "$MODEL"} \
  ${EFFORT:+--effort "$EFFORT"} \
  ${READONLY:+--readonly} \
  --budget "$BUDGET" \
  ${MAX_TURNS:+--max-turns "$MAX_TURNS"} \
  -- <task description>
```


**Repo detection:**
- If `--repo` is specified, use that
- Otherwise, check `pwd` — if we're inside a child repo, use that repo
- If ambiguous (in parent repo), ask which repo to target

**Background execution:** when a backgrounded task completes, read the output file and report.

## Step 4: Report Results

The script distills the worker's output for you — three files per run:
- **`OUTPUT_FILE`** (printed as `OUTPUT_FILE=<path>`) — a **clean, parseable JSON object**: `{is_error, subtype, num_turns, duration_ms, session_id, result}`. `result` is the worker's final message text. `json.load()` this directly.
- **`<OUTPUT_FILE>.raw`** — the full raw event transcript (only needed for deep debugging).
- **`<OUTPUT_FILE>.stderr`** — the worker's stderr (the harmless `claude.ai connectors` notice lands here, not in the result).

The script also prints the distilled `result` text to stdout between `RESULT` rules, so for a foreground run you can read it straight from the command output.

When execution completes:
1. **Read `OUTPUT_FILE`** (or the printed `RESULT` block) — it is already clean JSON; no array-parsing needed.
2. **Check `is_error`** (and the `Exit code`/`is_error` lines in the summary) — exit `3` = distill failed (inspect `.raw`), exit `4` = the worker reported `is_error:true`.
3. **Summarize** — what the worker did, files touched, any issues.
4. **Next steps** — report scoped commit SHAs, per-outcome verification, and unfinished work. Do not push from the worker.

## Safety Notes

- The headless worker runs with the tools specified (default: Read,Write,Edit,Bash,Grep,Glob)
- `--readonly` restricts to Read,Glob,Grep — use for audits/reviews
- For authorized edits, the worker commits only its scoped files; read-only work creates no commit.
- Keys: see Provider switch. Never paste them anywhere.
