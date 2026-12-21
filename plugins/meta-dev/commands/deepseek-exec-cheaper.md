---
name: deepseek-exec-cheaper
argument-hint: <task> [--repo <name>] [--readonly] [--model <short-or-id>] [--effort low|high|max] [--budget auto|low|medium|high]
description: DeepSeek on Cheaper Inference — about 7x cheaper than the DeepSeek API, same accuracy; for small one-repo slices in parallel with deepseek-exec. Default model is deepseek-v4.1-flash-1214. Add models in references/cheaper-models.tsv.
---

# /deepseek-exec-cheaper

Same brief, budget, readonly, commit, and report rules as `/deepseek-exec`. This command uses a different provider and is never the automatic DeepSeek route.

- Runner: `claude-headless-exec --backend cheaper`
- URL: `https://api.cheaperinference.com` with no `/v1`
- Key: `CHEAPER_INFERENCE_API_KEY`, the Windows user variable next to `DEEPSEEK_API_KEY`. WSL reads that Windows user value when the process does not already have it. Do not paste it into chat, the repo, or a shell profile.
- Models live in `references/cheaper-models.tsv`. The first row is the default: `1214` → `deepseek-v4.1-flash-1214`.
- `--model` takes that short name or an exact catalog id. A new model is a new row. A separate slash command is optional.
- `--flash`, `--pro`, `--vision`, and `--tier` are official DeepSeek flags and are refused here.
- The main model and the three background slots all use the selected id.
- Effort defaults to high: at max the 1214 serving over-thinks (measured 2026-12-20). Routing: small one-repo slices, sweeps and lookups, in parallel with `/deepseek-exec` (bench 2026-12-21: 6/6 correct, about 7x cheaper, about 1.6x slower; see the routing table there). `--model 1214-fast` only when someone is waiting. A stub check does not prove later-turn reasoning replay on this provider.

```bash
${PLUGIN_ROOT}/scripts/claude-headless-exec \
  --backend cheaper \
  --repo <repo> \
  ${MODEL:+--model "$MODEL"} \
  ${EFFORT:+--effort "$EFFORT"} \
  ${READONLY:+--readonly} \
  --budget "$BUDGET" \
  -- <task>
```

Read `/deepseek-exec` for the brief, the host timeout rules, and the result files. Report the catalog id that was selected.
