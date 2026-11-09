#!/usr/bin/env python3
"""Fold state.events.jsonl into state.json view. Atomic write via tempfile + rename."""
import json
import os
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path


def plugin_root() -> Path:
    configured = (
        os.environ.get("META_DEV_PLUGIN_ROOT")
        or os.environ.get("PLUGIN_ROOT")
        or os.environ.get("CLAUDE_PLUGIN_ROOT")
    )
    return Path(configured).resolve() if configured else Path(__file__).resolve().parents[1]


def project_root(plugin: Path) -> Path:
    """Read the topology contract; standalone use deliberately falls back to cwd."""
    topology = plugin / "scripts" / "lib" / "repo-topology.py"
    try:
        import subprocess
        result = subprocess.run(
            [sys.executable, str(topology), "--root"],
            capture_output=True, text=True, check=False, timeout=5,
        )
        if result.returncode == 0 and result.stdout.strip():
            return Path(result.stdout.strip())
    except (OSError, subprocess.SubprocessError):
        pass
    return Path.cwd()


PLUGIN_ROOT = plugin_root()
PROJECT_ROOT = project_root(PLUGIN_ROOT)
STATE_DIR = Path(os.environ.get("META_DEV_STATE_DIR", PROJECT_ROOT / "plans" / "_dashboard"))
EVENTS_FILE = os.path.join(STATE_DIR, "state.events.jsonl")
STATE_FILE = os.path.join(STATE_DIR, "state.json")
TEMPLATE = PLUGIN_ROOT / "templates" / "state.json"


def load_base() -> dict:
    if os.path.exists(STATE_FILE):
        with open(STATE_FILE) as f:
            return json.load(f)
    if os.path.exists(TEMPLATE):
        with open(TEMPLATE) as f:
            data = json.load(f)
        data["initialized"] = datetime.now(timezone.utc).isoformat()
        return data
    return {"version": "1.0.0", "initialized": datetime.now(timezone.utc).isoformat(),
            "last_updated": "", "active_sessions": [], "sweep_log": [],
            "overlord": {"active": False, "watching": None, "mode": None, "model": None,
                         "auto_fix": None, "tick_n": 0, "last_review": None, "tasks_reviewed": 0},
            "overlord_watches": {},
            "meta_dev_runs": [], "meta_execute_runs": [], "recent_commits": []}


def watch_registry(state: dict) -> dict:
    """Keep independent watches; the legacy summary is never a project lock."""
    watches = state.setdefault("overlord_watches", {})
    legacy = state.get("overlord", {})
    if legacy.get("watch_id") and legacy["watch_id"] not in watches:
        watches[legacy["watch_id"]] = dict(legacy)
    return watches


def fold(state: dict, event: dict) -> dict:
    event_type = event.get("event", "")
    now = datetime.now(timezone.utc).isoformat()
    state["last_updated"] = now

    if event_type == "commit":
        commits = state.setdefault("recent_commits", [])
        commits.insert(0, {"sha": event.get("sha", ""), "message": event.get("message", ""),
                           "time": event.get("time", now)})
        state["recent_commits"] = commits[:50]  # cap

    elif event_type == "overlord_start":
        watch_id = event.get("watch_id")
        if not watch_id:
            return state
        watches = watch_registry(state)
        session = event.get("executor_session")
        # A replacement invalidates callbacks only for this execution/target.
        # Legacy records without a session cannot claim unrelated executions.
        for previous in watches.values():
            if (session and previous.get("executor_session") == session
                    and previous.get("watching") == event.get("watching")):
                previous["active"] = False
                previous["next_due"] = None
        watch = {
            "active": True,
            "watching": event.get("watching"),
            "mode": event.get("mode"),
            "model": event.get("model"),
            "auto_fix": event.get("auto_fix"),
            "tick_n": 0,
            "last_review": None,
            "tasks_reviewed": 0,
            "watch_id": event.get("watch_id"),
            "interval_seconds": event.get("interval_seconds"),
            "scheduler_id": event.get("scheduler_id"),
            "monitor_id": event.get("monitor_id"),
            "executor": event.get("executor"),
            "executor_session": session,
            "next_due": event.get("next_due"),
            "review": {},
            "stalled_ticks": 0,
        }
        watches[watch_id] = watch
        state["overlord"] = watch  # Compatibility summary, not watch authority.

    elif event_type == "overlord_tick":
        ol = watch_registry(state).get(event.get("watch_id"))
        if not ol or not ol.get("active"):
            return state
        review = event.get("review", {})
        previous = ol.get("review", {})
        stalled = review.get("assessment") in ("drift", "stalled") and review.get("issue_key")
        same_issue = previous.get("issue_key") == review.get("issue_key")
        ol["stalled_ticks"] = 0 if not stalled else (
            ol.get("stalled_ticks", 0) + 1 if same_issue else 1
        )
        ol["review"] = review
        ol["tick_n"] = event.get("tick_n", ol["tick_n"] + 1)
        ol["last_review"] = event.get("time", now)
        ol["next_due"] = event.get("next_due")
        if state.get("overlord", {}).get("watch_id") == ol.get("watch_id"):
            state["overlord"] = ol

    elif event_type == "overlord_done":
        ol = watch_registry(state).get(event.get("watch_id"))
        if ol and ol.get("active"):
            ol["active"] = False
            ol["next_due"] = None
            ol["reason"] = event.get("reason")
            if state.get("overlord", {}).get("watch_id") == ol.get("watch_id"):
                state["overlord"] = ol

    elif event_type == "session_start":
        sessions = state.setdefault("active_sessions", [])
        sessions.append({"session_id": event.get("session_id", ""),
                         "plan": event.get("plan", ""), "started": now})
        # Keep last 20
        state["active_sessions"] = sessions[-20:]

    elif event_type == "session_end":
        sessions = state.get("active_sessions", [])
        sid = event.get("session_id")
        state["active_sessions"] = [s for s in sessions if s.get("session_id") != sid]

    elif event_type == "meta_execute_start":
        state.setdefault("meta_execute_runs", []).append({
            "plan": event.get("plan"), "started": now, "status": "running"
        })

    elif event_type == "meta_execute_end":
        for run in state.get("meta_execute_runs", []):
            if run.get("plan") == event.get("plan") and run.get("status") == "running":
                run["status"] = event.get("status", "completed")
                run["ended"] = now
                break

    elif event_type == "sweep_action":
        state.setdefault("sweep_log", []).append({
            "action": event.get("action", ""), "time": now
        })
        state["sweep_log"] = state["sweep_log"][-100:]  # cap

    # NOTE: stage_transition events are NOT folded here. Plan stage/status is no
    # longer derived from the event log — it lives in each plan's YAML frontmatter
    # and is read live by the dashboard via plan-index.py. stage_transition rows
    # remain in state.events.jsonl purely as a HISTORY/timeline record.

    return state


def main():
    state = load_base()
    watch_registry(state)
    if not os.path.exists(EVENTS_FILE):
        json.dump(state, sys.stdout, indent=2)
        return

    with open(EVENTS_FILE) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
                state = fold(state, event)
            except json.JSONDecodeError:
                continue

    # Atomic write
    os.makedirs(STATE_DIR, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=STATE_DIR,
                                     prefix=".state-", suffix=".tmp", delete=False) as f:
        tmp = f.name
        json.dump(state, f, indent=2)
    os.replace(tmp, STATE_FILE)

    json.dump(state, sys.stdout, indent=2)


if __name__ == "__main__":
    main()
