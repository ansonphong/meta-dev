#!/usr/bin/env bash
# Focused check: real DeepSeek pricing replaces the CLI's Anthropic-rate guess.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 - "$HERE/../scripts/lib" <<'PY'
import sys, datetime as d
sys.path.insert(0, sys.argv[1])
import backend_cost as b
utc = d.timezone.utc
peak = d.datetime(2026, 12, 21, 7, 0, tzinfo=utc)      # Monday 07:00 UTC
off = d.datetime(2026, 12, 21, 5, 0, tzinfo=utc)       # Monday 05:00 UTC (gap)
weekend = d.datetime(2026, 12, 20, 7, 0, tzinfo=utc)   # Sunday
mu = lambda m, basis='unknown', cli=0.23: {'modelUsage': {m: {'inputTokens': 1_000_000, 'cacheReadInputTokens': 1_000_000,
      'outputTokens': 1_000_000, 'cacheCreationInputTokens': 0, 'costUSD': cli, 'costBasis': basis}}}
checks = [
  ('flash peak', b.run_cost(mu('deepseek-flash'), peak)[0], 0.3 + 0.006 + 1.2),
  ('flash off-peak', b.run_cost(mu('deepseek-flash'), off)[0], (0.3 + 0.006 + 1.2) / 2),
  ('flash weekend', b.run_cost(mu('deepseek-flash'), weekend)[0], (0.3 + 0.006 + 1.2) / 2),
  ('flash [1m] suffix', b.run_cost(mu('deepseek-flash[1m]'), peak)[0], 0.3 + 0.006 + 1.2),
  ('pro peak', b.run_cost(mu('deepseek-v4-pro'), peak)[0], 1.32 + 0.044 + 3.96),
  ('unpriced unknown model', b.run_cost(mu('mystery-model'), peak)[0], None),
  ('anthropic model keeps CLI price', b.run_cost(mu('claude-opus-5-5', 'standard', 0.5), peak)[0], 0.5),
]
bad = 0
for name, got, want in checks:
    ok = (got is None and want is None) or (got is not None and want is not None and abs(got - want) < 1e-9)
    print(('PASS' if ok else 'FAIL') + f': {name} got={got} want={want}')
    bad += not ok
print(f'passed={len(checks) - bad} failed={bad}')
sys.exit(1 if bad else 0)
PY
