#!/usr/bin/env bash
# Focused contract: worker-scan-guard denies unbounded scans only in worker context.
set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$PLUGIN_ROOT/hooks/scripts/worker-scan-guard.sh"

PASS=0
FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

echo "=== worker-scan-guard contract ==="

run_hook() {
    local cmd="$1"
    local payload
    payload="$(jq -nc --arg c "$cmd" '{tool_input:{command:$c}}')"
    if [[ "${2:-manifest}" == "no-manifest" ]]; then
        printf '%s' "$payload" | env -u META_WORKER_MANIFEST bash "$HOOK"
    else
        printf '%s' "$payload" | META_WORKER_MANIFEST=/tmp/worker-manifest.json bash "$HOOK"
    fi
}

expect_deny() {
    local cmd="$1"
    local out
    out="$(run_hook "$cmd")"
    local decision
    decision="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null || true)"
    if [[ "$decision" == "deny" ]]; then
        ok "deny: $cmd"
    else
        bad "deny: $cmd → ${out:-<empty>}"
    fi
}

expect_allow() {
    local cmd="$1"
    local out
    out="$(run_hook "$cmd")"
    if [[ -z "$out" ]]; then
        ok "allow: $cmd"
    else
        bad "allow: $cmd → $out"
    fi
}

# Deny: unbounded scans in worker context
expect_deny 'grep -rn "a\|b" backend | head'
expect_deny 'grep -n foo -r .'
expect_deny 'FOO=1 grep -R x .'
expect_deny 'echo $(grep -rl x .)'
expect_deny 'find . -name "*.py"'
expect_deny 'ls -R /tmp | head'
expect_deny 'git log --all -S foo'

# Allow: bounded or non-scanning commands
expect_allow 'grep -n foo file.py'
expect_allow 'find . -maxdepth 2 -name x'
expect_allow 'ls -la'
expect_allow 'git log -n 5 -- a.py'
expect_allow 'git grep -n foo -- backend'
expect_allow 'rg -n foo src'
expect_allow 'python -m pytest a.py -q'

# Without META_WORKER_MANIFEST the hook stays silent even for a deny case
out="$(run_hook 'find . -name "*.py"' no-manifest)"
if [[ -z "$out" ]]; then
    ok "no META_WORKER_MANIFEST → silent"
else
    bad "no META_WORKER_MANIFEST → $out"
fi

# Deny payload is a complete PreToolUse decision with a reason
out="$(run_hook 'ls -R /tmp')"
if printf '%s' "$out" | jq -e '
    .hookSpecificOutput.hookEventName == "PreToolUse"
    and .hookSpecificOutput.permissionDecision == "deny"
    and (.hookSpecificOutput.permissionDecisionReason | length) > 0
' >/dev/null 2>&1; then
    ok "deny payload carries PreToolUse event and reason"
else
    bad "deny payload malformed → ${out:-<empty>}"
fi

echo
echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
