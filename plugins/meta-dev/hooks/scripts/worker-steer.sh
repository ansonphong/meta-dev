#!/usr/bin/env bash
# ============================================================================
# worker-steer.sh — PostToolUse hook, HEADLESS-WORKER context only.
#
# Lets the conductor message a running headless worker. The conductor writes
# text to <OUTPUT_FILE>.steer (`headless-tail <run> --steer "..."`); after the
# worker's next tool call this hook hands that text to the model as added
# context and renames the file to .steer.delivered.<ts>. Delivery waits for a
# tool call: a worker stuck inside one long thinking turn sees it afterwards.
#
# Self-gating on META_WORKER_MANIFEST (set only by claude-headless-exec).
# ============================================================================
set -uo pipefail

MANIFEST="${META_WORKER_MANIFEST:-}"
[ -n "$MANIFEST" ] || exit 0
cat >/dev/null 2>&1 || true   # drain the hook payload

STEER="${MANIFEST%.manifest.jsonl}.steer"
[ -s "$STEER" ] || exit 0

TS="$(date +%s)"
DELIVERED="${STEER}.delivered.${TS}"
mv "$STEER" "$DELIVERED" 2>/dev/null || exit 0

jq -n --rawfile msg "$DELIVERED" '{
  hookSpecificOutput: {
    hookEventName: "PostToolUse",
    additionalContext: ("MESSAGE FROM THE CONDUCTOR (binding, overrides your current plan):\n" + $msg)
  }
}'
exit 0
