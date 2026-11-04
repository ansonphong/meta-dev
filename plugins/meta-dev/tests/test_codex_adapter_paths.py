"""Exercise the real Bash bridge from the host Python runtime."""
import importlib.util
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "codex_adapter", ROOT / "hooks" / "scripts" / "codex-adapter.py"
)
adapter = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(adapter)


class LegacyBridgeTests(unittest.TestCase):
    def test_real_guard_allows_safe_command_and_denies_destructive_command(self):
        with patch.object(adapter, "ROOT", str(ROOT)):
            for command, decision in (("pwd", "allow"), ("rm -rf /important", "deny")):
                with self.subTest(command=command):
                    output = adapter.run_legacy("guard-check.sh", json.dumps({
                        "tool_name": "Bash", "tool_input": {"command": command},
                    }))
                    self.assertEqual(
                        json.loads(output)["hookSpecificOutput"]["permissionDecision"],
                        decision,
                    )

    def test_bridge_preserves_caller_cwd_and_reports_failed_runtime(self):
        result = subprocess.CompletedProcess([], 127, b"", b"missing runtime dependency")
        with patch.object(adapter.subprocess, "run", return_value=result) as run:
            with self.assertRaisesRegex(ValueError, "127: missing runtime dependency"):
                adapter.run_legacy("guard-check.sh", "{}")
        self.assertNotIn("cwd", run.call_args.kwargs)


if __name__ == "__main__":
    unittest.main()
