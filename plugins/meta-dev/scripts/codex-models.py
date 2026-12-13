#!/usr/bin/env python3
"""Resolve a Codex family (astra, sol, terra, luna, spark) to its newest model id.

The source is Codex's own model catalog, which lists what the current login can
run. It needs no API key. Any other name passes through unchanged.

Usage: codex-models.py [--live] [name]
  name     prints two lines: the model id, then its supported efforts
  no name  prints the newest id of every family
  --live   refresh through `codex debug models` instead of reading the cache
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

# Used only when no catalog can be read, or it lists nothing for a family.
FALLBACK = {
    "astra": "gpt-6.3-astra",
    "sol": "gpt-6.2-sol",
    "terra": "gpt-6.1-terra",
    "luna": "gpt-6-luna",
    "spark": "gpt-5.3-codex-spark",
}
MODEL_ID = re.compile(r"gpt-(\d+(?:\.\d+)*)-(?:codex-)?(" + "|".join(FALLBACK) + ")")


def family_of(model):
    match = MODEL_ID.fullmatch(model)
    return match.group(2) if match else None


def catalog(live=False):
    if live:
        try:
            run = subprocess.run(["codex", "debug", "models"], capture_output=True,
                                 text=True, timeout=30, stdin=subprocess.DEVNULL, check=True)
            return json.loads(run.stdout)["models"]
        except (OSError, subprocess.SubprocessError, ValueError, KeyError):
            print("[codex-models] live catalog unavailable; reading the cache", file=sys.stderr)
    home = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
    try:
        return json.loads((home / "models_cache.json").read_text(encoding="utf-8"))["models"]
    except (OSError, ValueError, KeyError):
        return []


def latest(family, models):
    found = []
    for entry in models:
        match = MODEL_ID.fullmatch(entry.get("slug", ""))
        if match and match.group(2) == family and entry.get("visibility") != "hide":
            found.append((tuple(int(part) for part in match.group(1).split(".")), entry["slug"]))
    if found:
        return max(found)[1]
    print(f"[codex-models] no {family} model in the catalog; using {FALLBACK[family]}", file=sys.stderr)
    return FALLBACK[family]


def efforts(model, models):
    for entry in models:
        if entry.get("slug") == model:
            return [level["effort"] for level in entry.get("supported_reasoning_levels", [])]
    return []


def main(argv):
    live = "--live" in argv
    names = [arg for arg in argv if arg != "--live"]
    models = catalog(live)
    if not names:
        for family in FALLBACK:
            print(f"{family}\t{latest(family, models)}")
        return
    model = latest(names[0], models) if names[0] in FALLBACK else names[0]
    print(model)
    print(" ".join(efforts(model, models)))


if __name__ == "__main__":
    main(sys.argv[1:])
