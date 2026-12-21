#!/usr/bin/env bash
# Cheaper Inference prototype: catalog default, short-name lookup, slot pin.
# Worker is a local stub. No live model, API call, or real credential.
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

PROOF_PARENT="${META_DEV_PROOF_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$PROOF_PARENT"
PROOF_DIR="$(mktemp -d "$PROOF_PARENT/cheaper-exec.XXXXXXXX")"
mkdir -p "$PROOF_DIR/bin"
cat > "$PROOF_DIR/bin/claude" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
settings = json.loads(Path(args[args.index("--settings") + 1]).read_text())
capture = {
    "model": args[args.index("--model") + 1],
    "base": os.environ.get("ANTHROPIC_BASE_URL"),
    "token_match": os.environ.get("ANTHROPIC_AUTH_TOKEN") == os.environ.get("EXPECT_TOKEN"),
    "effort": os.environ.get("CLAUDE_CODE_EFFORT_LEVEL"),
    "thinking": settings.get("alwaysThinkingEnabled"),
    "thinking_tokens": os.environ.get("MAX_THINKING_TOKENS"),
    "nested": [os.environ.get(key) for key in (
        "ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL", "CLAUDE_CODE_SUBAGENT_MODEL")],
}
Path(os.environ["CHEAPER_STUB_CAPTURE"]).write_text(json.dumps(capture))
print(json.dumps({"type": "result", "is_error": False, "subtype": "success",
                  "result": "stub ok", "num_turns": 1, "session_id": "stub"}))
STUB
chmod +x "$PROOF_DIR/bin/claude"
export PATH="$PROOF_DIR/bin:$PATH"

FAKE_KEY="ci_live_TESTONLYKEY123456789"
export EXPECT_TOKEN="$FAKE_KEY"

echo "=== cheaper backend: Flash 1214 catalog ==="

if grep -q $'1214\tdeepseek-v4.1-flash-1214' "$PLUGIN_ROOT/references/cheaper-models.tsv"; then
  ok "catalog default row"
else
  bad "catalog default row"
fi

HELP="$("$PLUGIN_ROOT/scripts/claude-headless-exec" --help 2>&1 || true)"
if echo "$HELP" | grep -q 'cheaper → deepseek-v4.1-flash-1214'; then
  ok "help names the 1214 default"
else
  bad "help names the 1214 default"
fi
if echo "$HELP" | grep -q 'deep   → deepseek-flash'; then
  ok "help still names the official DeepSeek default"
else
  bad "help still names the official DeepSeek default"
fi

MISSING="$(env -u CHEAPER_INFERENCE_API_KEY -u DEEPSEEK_API_KEY PATH="/usr/bin:/bin" "$PLUGIN_ROOT/scripts/claude-headless-exec" --backend cheaper --readonly -- "nope" 2>&1 || true )"
if echo "$MISSING" | grep -q 'CHEAPER_INFERENCE_API_KEY is not set' \
  && ! echo "$MISSING" | grep -q 'bashrc'; then
  ok "missing key points at the environment variable"
else
  bad "missing key points at the environment variable"
  echo "$MISSING" | tail -n 20
fi

PRO_REFUSED="$(CHEAPER_INFERENCE_API_KEY="$FAKE_KEY" "$PLUGIN_ROOT/scripts/claude-headless-exec" --backend cheaper --pro -- "nope" 2>&1 || true)"
if echo "$PRO_REFUSED" | grep -q 'official DeepSeek flags'; then
  ok "--pro is refused"
else
  bad "--pro is refused"
  echo "$PRO_REFUSED" | tail -n 20
fi

run_case() {
  local name="$1" expected_model="$2"
  shift 2
  if CHEAPER_INFERENCE_API_KEY="$FAKE_KEY" EXPECT_TOKEN="$FAKE_KEY" \
      MAX_THINKING_TOKENS=0 STALL_SECS=0 \
      CHEAPER_STUB_CAPTURE="$PROOF_DIR/$name.capture.json" \
      "$PLUGIN_ROOT/scripts/claude-headless-exec" --backend cheaper --readonly \
      --output-file "$PROOF_DIR/$name.json" "$@" -- "Return ok" \
      >"$PROOF_DIR/$name.stdout" 2>"$PROOF_DIR/$name.stderr" \
    && python3 - "$PROOF_DIR/$name.capture.json" "$PROOF_DIR/$name.stdout" "$PROOF_DIR/$name.stderr" "$expected_model" "$FAKE_KEY" <<'PY'
import json, sys
from pathlib import Path
capture = json.loads(Path(sys.argv[1]).read_text())
stdout = Path(sys.argv[2]).read_text()
stderr = Path(sys.argv[3]).read_text()
model, key = sys.argv[4], sys.argv[5]
assert capture["model"] == model, capture
assert capture["base"] == "https://api.cheaperinference.com", capture
assert capture["token_match"] is True, capture
assert capture["effort"] == "high", capture
assert capture["thinking"] is True, capture
assert capture["thinking_tokens"] is None, capture
assert capture["nested"] == [model] * 4, capture
assert key not in stdout and key not in stderr
assert "/v1" not in capture["base"]
PY
  then ok "$name"
  else bad "$name (see $PROOF_DIR)"
  fi
}

run_case default deepseek-v4.1-flash-1214
run_case short-name deepseek-v4.1-flash-1214 --model 1214
run_case exact-id some-future-catalog-id --model some-future-catalog-id

echo "Proof artifacts retained: $PROOF_DIR"
echo
echo "=== $PASS passed, $FAIL failed ==="
exit "$FAIL"
