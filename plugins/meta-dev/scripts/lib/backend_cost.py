#!/usr/bin/env python3
"""Real cost of a headless worker run, from references/backend-prices.tsv.

Claude Code's total_cost_usd prices non-Anthropic models at Anthropic rates
(modelUsage.costBasis == "unknown"). This module prices them from the table and
trusts the CLI only when it knows the model's price.

    run_cost(result_event, when=None) -> (usd or None, basis text)
    input_cost(model, usage_dicts, when=None) -> (usd or None, basis text)

CLI: backend_cost.py <stream-json .raw>   prints "<usd> <basis>" for its result.
"""
import datetime as _dt
import json
import os
import sys

_TABLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'references', 'backend-prices.tsv')


def _prices():
    out = {}
    try:
        for line in open(_TABLE, encoding='utf-8'):
            if not line.strip() or line.startswith('#'):
                continue
            f = line.rstrip('\n').split('\t')
            if len(f) < 6:
                continue
            ranges = []
            for part in filter(None, f[5].split(',')):
                a, b = part.split('-')
                ranges.append((int(a), int(b)))
            out[f[0]] = dict(hit=float(f[1]), miss=float(f[2]), out=float(f[3]), offpeak=float(f[4]), peak=ranges)
    except OSError:
        pass
    return out


def _factor(p, when):
    when = when or _dt.datetime.now(_dt.timezone.utc)
    when = when.astimezone(_dt.timezone.utc)
    peak = when.weekday() < 5 and any(a <= when.hour < b for a, b in p['peak'])
    if not p['peak']:
        return 1.0, 'list'
    return (1.0, 'peak') if peak else (p['offpeak'], 'off-peak')


def _price(model, inp, hit, out, when):
    p = _prices().get((model or '').replace('[1m]', ''))
    if not p:
        return None, ''
    k, label = _factor(p, when)
    usd = k * (inp * p['miss'] + hit * p['hit'] + out * p['out']) / 1e6
    return usd, f'{model} {label} rates'


def run_cost(result, when=None):
    """Price a stream-json result event. Returns (usd or None, basis)."""
    total, bases, unknown = 0.0, [], False
    for model, u in (result.get('modelUsage') or {}).items():
        usd, basis = _price(model, u.get('inputTokens', 0) + u.get('cacheCreationInputTokens', 0),
                            u.get('cacheReadInputTokens', 0), u.get('outputTokens', 0), when)
        if usd is None:
            if u.get('costBasis') == 'unknown':
                unknown = True
                bases.append(f'{model} unpriced: add it to references/backend-prices.tsv')
                continue
            usd, basis = u.get('costUSD', 0.0), f'{model} CLI price'
        total += usd
        bases.append(basis)
    if not bases:
        c = result.get('total_cost_usd')
        return (c, 'CLI price, unverified') if c is not None else (None, 'no usage')
    return (None if unknown and total == 0 else total), '; '.join(bases)


def input_cost(model, usages, when=None):
    """Input-side cost so far from per-message usage (output is only final)."""
    inp = sum(u.get('input_tokens', 0) + u.get('cache_creation_input_tokens', 0) for u in usages)
    hit = sum(u.get('cache_read_input_tokens', 0) for u in usages)
    return _price(model, inp, hit, 0, when)


def fmt(usd):
    return 'unknown' if usd is None else (f'${usd:.4f}' if usd < 0.1 else f'${usd:.2f}')


if __name__ == '__main__':
    res = None
    for line in open(sys.argv[1], errors='replace'):
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get('type') == 'result':
            res = e
    if not res:
        print('unknown no result')
        sys.exit(1)
    usd, basis = run_cost(res, _dt.datetime.fromtimestamp(os.path.getmtime(sys.argv[1]), _dt.timezone.utc))
    print(fmt(usd), basis)
