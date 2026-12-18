#!/usr/bin/env bash
# Key lookup: process env, then Windows User, then Windows Process.
# Drives the shipped claude-headless-exec. A fake powershell.exe stands in
# for Windows. No real key and no real powershell.exe.
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

PROOF_PARENT="${META_DEV_PROOF_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$PROOF_PARENT"
PROOF_DIR="$(mktemp -d "$PROOF_PARENT/auth-key-fallback.XXXXXXXX")"
mkdir -p "$PROOF_DIR/bin" "$PROOF_DIR/nops"
cat > "$PROOF_DIR/bin/claude" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
capture = {
    "token_match": os.environ.get("ANTHROPIC_AUTH_TOKEN") == os.environ.get("EXPECT_TOKEN"),
    "base": os.environ.get("ANTHROPIC_BASE_URL"),
}
Path(os.environ["AUTH_STUB_CAPTURE"]).write_text(json.dumps(capture))
print(json.dumps({"type": "result", "is_error": False, "subtype": "success",
                  "result": "stub ok", "num_turns": 1, "session_id": "stub"}))
STUB
cat > "$PROOF_DIR/bin/powershell.exe" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "${PS_ARGV_LOG:?}"
echo "PS-STDERR-MARKER" >&2
if [ "${FAKE_PS_MODE:-}" = "user" ]; then
  printf '%s\r' "${FAKE_PS_USER_VALUE:-}"
elif [ "${FAKE_PS_MODE:-}" = "process" ]; then
  printf '%s' "${FAKE_PS_PROCESS_VALUE:-}"
fi
FAKE
chmod +x "$PROOF_DIR/bin/claude" "$PROOF_DIR/bin/powershell.exe"
# A PATH with no powershell.exe and no fake.
ln -s "$PROOF_DIR/bin/claude" "$PROOF_DIR/nops/claude"

SAFE_PATH="/usr/bin:/bin"
PROCESS_KEY="ci_live_PROCESS_ENV_WINS_999"
USER_KEY="ci_live_WINDOWS_USER_FALLBACK_999"
WIN_PROCESS_KEY="ci_live_WINDOWS_PROCESS_FALLBACK_999"

echo "=== auth key fallback ==="

run_case() {
  local name="$1" expected="$2" path_dir="$3"
  shift 3
  if env -u DEEPSEEK_API_KEY -u CHEAPER_INFERENCE_API_KEY -u GLM_API_KEY \
      PATH="$path_dir:$SAFE_PATH" STALL_SECS=0 \
      AUTH_STUB_CAPTURE="$PROOF_DIR/$name.capture.json" \
      EXPECT_TOKEN="$expected" \
      "$@" \
      "$PLUGIN_ROOT/scripts/claude-headless-exec" --backend cheaper --readonly \
      --output-file "$PROOF_DIR/$name.json" -- "Return ok" \
      >"$PROOF_DIR/$name.stdout" 2>"$PROOF_DIR/$name.stderr" \
    && python3 - "$PROOF_DIR/$name.capture.json" "$PROOF_DIR/$name.stdout" "$PROOF_DIR/$name.stderr" "$expected" "$PROCESS_KEY" "$USER_KEY" "$WIN_PROCESS_KEY" <<'PY'
import json, sys
from pathlib import Path
capture = json.loads(Path(sys.argv[1]).read_text())
text = Path(sys.argv[2]).read_text() + Path(sys.argv[3]).read_text()
assert capture["token_match"] is True, capture
assert capture["base"] == "https://api.cheaperinference.com", capture
for secret in sys.argv[4:]:
    assert secret not in text, secret
assert "PS-STDERR-MARKER" not in text
PY
  then ok "$name"
  else bad "$name (see $PROOF_DIR)"; fi
}

run_case "process env wins" "$PROCESS_KEY" "$PROOF_DIR/nops" \
  CHEAPER_INFERENCE_API_KEY="$PROCESS_KEY"
if [ -e "$PROOF_DIR/argv-process.txt" ]; then
  bad "process env wins called powershell"
else
  ok "process env wins did not call powershell"
fi

: > "$PROOF_DIR/argv-user.txt"
run_case "windows user fallback" "$USER_KEY" "$PROOF_DIR/bin" \
  PS_ARGV_LOG="$PROOF_DIR/argv-user.txt" FAKE_PS_MODE=user FAKE_PS_USER_VALUE="$USER_KEY"
if python3 - "$PROOF_DIR/argv-user.txt" "$USER_KEY" <<'PY'
import sys
from pathlib import Path
argv = Path(sys.argv[1]).read_text()
assert "-NoProfile" in argv, argv
assert "-NonInteractive" in argv, argv
assert sys.argv[2] not in argv
PY
then ok "windows user fallback argv"
else bad "windows user fallback argv"; fi

: > "$PROOF_DIR/argv-proc.txt"
run_case "windows process fallback" "$WIN_PROCESS_KEY" "$PROOF_DIR/bin" \
  PS_ARGV_LOG="$PROOF_DIR/argv-proc.txt" FAKE_PS_MODE=process FAKE_PS_PROCESS_VALUE="$WIN_PROCESS_KEY"

echo "Proof artifacts retained: $PROOF_DIR"
echo
echo "=== $PASS passed, $FAIL failed ==="
exit "$FAIL"
