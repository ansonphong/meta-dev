#!/usr/bin/env bash
# ============================================================================
# worker-scan-guard.sh — PreToolUse Bash hook, HEADLESS-WORKER context only.
#
# Denies unbounded recursive scans: grep -r/-R, find without -maxdepth,
# ls -R, git log --all / -S / -G. On slow or network filesystems (WSL drvfs,
# NFS, SMB) these walk venv/node_modules/build trees and run for 10-40 minutes
# while the worker looks "active" (measured 2026-12-20: ~40% of all DeepSeek
# worker wall time). The deny reason names the fast alternative.
#
# Self-gating on META_WORKER_MANIFEST (set only by claude-headless-exec).
# ============================================================================
set -uo pipefail

[ -n "${META_WORKER_MANIFEST:-}" ] || exit 0
PAYLOAD=$(cat 2>/dev/null || echo "")
CMD=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null || echo "")
[ -n "$CMD" ] || exit 0

REASON=$(python3 - "$CMD" <<'PY'
import re, shlex, sys
cmd = sys.argv[1]
for seg in re.split(r'\|\||&&|[|;&\n]|\$\(|`', cmd):
    try:
        t = shlex.split(seg, comments=True)
    except ValueError:
        t = seg.split()
    while t and ('=' in t[0] and not t[0].startswith('-')) or (t and t[0] in ('sudo', 'xargs', 'time', 'nice', 'command', 'env')):
        t = t[1:]
    if not t:
        continue
    prog = t[0].rsplit('/', 1)[-1]
    shorts = ''.join(a[1:] for a in t[1:] if a.startswith('-') and not a.startswith('--'))
    longs = [a for a in t[1:] if a.startswith('--')]
    if prog in ('grep', 'egrep', 'fgrep') and ('r' in shorts or 'R' in shorts or any(a.startswith(('--recursive', '--dereference-recursive')) for a in longs)):
        print("recursive grep. Use `git grep -n 'PATTERN' -- <dir>` (tracked files only, seconds) or `rg -n 'PATTERN' <dir>`."); break
    if prog == 'find' and '-maxdepth' not in t:
        print("find without -maxdepth. Use `git ls-files '<dir>/*pattern*'` or `find <dir> -maxdepth 2 ...`."); break
    if prog == 'ls' and 'R' in shorts:
        print("ls -R. Use `git ls-files <dir>` or `ls <dir>`."); break
    if prog == 'git' and len(t) > 1 and t[1] == 'log' and ('--all' in t or any(re.match(r'^-[SG]', a) for a in t[2:])):
        print("git log --all / -S / -G scans all history. Use `git grep -n 'PATTERN'` on the current tree, or `git log -n 20 -- <path>`."); break
PY
)
[ -n "$REASON" ] || exit 0

jq -nc --arg r "BLOCKED unbounded scan: $REASON Everything you need should be in your brief; search only inside the named repo paths." \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
exit 0
