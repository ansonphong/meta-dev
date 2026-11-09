"""Independent supervision must not clobber or block another execution."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys

import pytest


PLUGIN = Path(__file__).resolve().parents[1]


@pytest.fixture
def fold(tmp_path, monkeypatch):
    monkeypatch.setenv("META_DEV_PROJECT_ROOT", str(tmp_path))
    monkeypatch.setenv("META_DEV_PLUGIN_ROOT", str(PLUGIN))
    return runpy.run_path(str(PLUGIN / "scripts/state-reduce.py"))["fold"]


def start(watch_id, target="plans/cam/preview.md", session="thread-a"):
    return {"event": "overlord_start", "watch_id": watch_id,
            "watching": target, "executor_session": session,
            "monitor_id": "monitor-" + watch_id, "interval_seconds": 3600}


def test_unrelated_watches_tick_and_stop_independently(fold):
    state = fold({}, start("a"))
    fold(state, start("b", "plans/app/other.md", "thread-b"))
    fold(state, {"event": "overlord_tick", "watch_id": "a", "tick_n": 1,
                 "next_due": "later", "review": {"assessment": "on_track"}})
    watches = state["overlord_watches"]
    assert watches["a"]["review"]["assessment"] == "on_track"
    assert watches["b"]["tick_n"] == 0
    fold(state, {"event": "overlord_done", "watch_id": "b"})
    assert watches["a"]["active"] is True
    assert watches["b"]["active"] is False
    assert watches["b"]["next_due"] is None


def test_replacement_invalidates_only_same_execution_and_target(fold):
    state = fold({}, start("old"))
    fold(state, start("other", session="thread-b"))
    fold(state, start("new"))
    watches = state["overlord_watches"]
    assert watches["old"]["active"] is False
    assert watches["other"]["active"] is True
    assert watches["new"]["active"] is True
    fold(state, {"event": "overlord_tick", "watch_id": "old", "tick_n": 99})
    fold(state, {"event": "overlord_done", "watch_id": "old"})
    assert watches["new"]["active"] is True
    assert watches["new"]["tick_n"] == 0


def test_ownerless_legacy_record_cannot_block_new_watch(fold):
    legacy = {"watch_id": "legacy", "active": True,
              "watching": "plans/cam/old.md", "tick_n": 0}
    state = {"overlord": legacy}
    fold(state, start("current"))
    assert state["overlord_watches"]["current"]["active"] is True
    assert state["overlord_watches"]["legacy"] == legacy
    fold(state, {"event": "overlord_done", "watch_id": "legacy"})
    assert state["overlord"]["watch_id"] == "current"
    assert state["overlord"]["active"] is True


def test_explicit_stop_survives_late_tick_and_unrelated_start(fold):
    state = fold({}, start("stopped"))
    fold(state, {"event": "overlord_done", "watch_id": "stopped", "reason": "user_stop"})
    fold(state, start("other", session="thread-b"))
    fold(state, {"event": "overlord_tick", "watch_id": "stopped", "next_due": "later"})
    fold(state, {"event": "overlord_done", "watch_id": "stopped", "reason": "host_cancel"})
    stopped = state["overlord_watches"]["stopped"]
    assert stopped["active"] is False
    assert stopped["reason"] == "user_stop"
    assert stopped["next_due"] is None


def test_legacy_state_without_event_log_remains_discoverable(tmp_path):
    legacy = {"watch_id": "legacy", "active": True, "watching": "plans/cam/old.md"}
    (tmp_path / "state.json").write_text(json.dumps({"overlord": legacy}))
    env = dict(os.environ, META_DEV_PROJECT_ROOT=str(tmp_path),
               META_DEV_PLUGIN_ROOT=str(PLUGIN), META_DEV_STATE_DIR=str(tmp_path))
    run = subprocess.run([sys.executable, str(PLUGIN / "scripts/state-reduce.py")],
                         env=env, text=True, capture_output=True, check=True)
    assert json.loads(run.stdout)["overlord_watches"]["legacy"] == legacy


def test_full_replay_is_stable_and_preserves_each_watch(tmp_path):
    events = [start("a"), start("b", session="thread-b"),
              {"event": "overlord_tick", "watch_id": "a", "tick_n": 1,
               "time": "2026-11-09T10:00:00Z",
               "review": {"assessment": "drift", "issue_key": "same-cause"}}]
    (tmp_path / "state.events.jsonl").write_text(
        "\n".join(json.dumps(e) for e in events) + "\n")
    env = dict(os.environ, META_DEV_PROJECT_ROOT=str(tmp_path),
               META_DEV_PLUGIN_ROOT=str(PLUGIN), META_DEV_STATE_DIR=str(tmp_path))
    results = []
    for _ in range(2):
        run = subprocess.run([sys.executable, str(PLUGIN / "scripts/state-reduce.py")],
                             env=env, text=True, capture_output=True, check=True)
        results.append(json.loads(run.stdout)["overlord_watches"])
    assert results[0] == results[1]
    assert results[1]["a"]["stalled_ticks"] == 1
    assert results[1]["b"]["active"] is True


def test_concurrent_state_reads_do_not_collide_on_cache_write(tmp_path):
    (tmp_path / "state.events.jsonl").write_text(json.dumps(start("a")) + "\n")
    env = dict(os.environ, META_DEV_PROJECT_ROOT=str(tmp_path),
               META_DEV_PLUGIN_ROOT=str(PLUGIN), META_DEV_STATE_DIR=str(tmp_path))
    processes = [subprocess.Popen([sys.executable, str(PLUGIN / "scripts/state-reduce.py")],
                                  env=env, text=True, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) for _ in range(6)]
    for process in processes:
        stdout, stderr = process.communicate(timeout=15)
        assert process.returncode == 0, stderr
        assert json.loads(stdout)["overlord_watches"]["a"]["active"] is True
    assert json.loads((tmp_path / "state.json").read_text())["overlord_watches"]["a"]["active"]


@pytest.mark.parametrize("target, expected", [
    ("plans/cam/a-plan.md", True),
    ("plans/app/b-plan.md", True),
    ('plans/cam/quoted"-plan.md', True),
    ("src/unrelated.py", False),
])
def test_edit_hook_records_one_event_without_a_watch(tmp_path, target, expected):
    scripts = tmp_path / "plugin/scripts"
    scripts.mkdir(parents=True)
    (scripts / "planctl.sh").write_text("exit 0\n")
    (scripts / "state-append.sh").write_text('printf "%s\\n" "$1" >> "$WATCH_EVENTS"\n')
    events = tmp_path / "events.jsonl"
    env = dict(os.environ, CLAUDE_PLUGIN_ROOT=str(scripts.parent),
               WATCH_EVENTS=str(events))
    edited = str(tmp_path / target)
    run = subprocess.run(["bash", str(PLUGIN / "hooks/scripts/on-edit.sh")],
                         input=json.dumps({"tool_input": {"file_path": edited}}),
                         text=True, capture_output=True, env=env)
    assert run.returncode == 0, run.stderr
    rows = [json.loads(line) for line in events.read_text().splitlines()] if events.exists() else []
    assert rows == ([{"event": "plan_edit", "plan": edited}] if expected else [])
