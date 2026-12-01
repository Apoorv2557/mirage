"""dashboard/queries.py — Secure, read-only data access layer for MIRAGE dashboard.

Strictly reads data from the filesystem (runtime/sessions and results/experiments)
and optional sqlite3 database. Provides safe session lifecycle operations through
the authoritative Bash engine.
"""

import json
import os
import re
import shutil
import socket
import sqlite3
import subprocess
from typing import Any, Dict, List, Optional, Tuple

# Security regex for identifiers: alphanumeric, underscore, hyphen, dot.
ID_REGEX = re.compile(r"^[a-zA-Z0-9_\-\.]+$")


def validate_id(identifier: Optional[str]) -> bool:
    """Validate identifier to prevent path traversal and shell injection."""
    if not identifier or not isinstance(identifier, str):
        return False
    if ".." in identifier or "/" in identifier or "\\" in identifier:
        return False
    return bool(ID_REGEX.match(identifier))


def get_mirage_home() -> str:
    """Resolve the MIRAGE_HOME directory path."""
    return os.environ.get(
        "MIRAGE_HOME", os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    )


def get_db_path() -> str:
    """Return path to mirage.db."""
    return os.path.join(get_mirage_home(), "runtime", "mirage.db")


def get_connection() -> Optional[sqlite3.Connection]:
    """Open a read-only connection to SQLite database if it exists."""
    db_path = get_db_path()
    if not os.path.isfile(db_path):
        return None
    try:
        uri = f"file:{os.path.abspath(db_path)}?mode=ro"
        conn = sqlite3.connect(uri, uri=True)
        conn.row_factory = sqlite3.Row
        return conn
    except Exception:
        return None


def get_health_status() -> Dict[str, Any]:
    """Inspect system health, Linux tool dependencies, directories, and database."""
    home = get_mirage_home()

    # Required dependencies
    required_tools = ["bash", "jq", "gawk", "sed", "grep", "date", "flock", "sha256sum"]
    # Optional dependencies
    optional_tools = ["sqlite3", "inotifywait", "auditctl", "docker", "shellcheck", "python3"]

    dep_status: Dict[str, Any] = {"required": {}, "optional": {}, "all_required_met": True}

    for tool in required_tools:
        path = shutil.which(tool)
        present = path is not None
        dep_status["required"][tool] = {"present": present, "path": path}
        if not present:
            dep_status["all_required_met"] = False

    for tool in optional_tools:
        path = shutil.which(tool)
        dep_status["optional"][tool] = {"present": path is not None, "path": path}

    # Directory checks
    dirs = {
        "home": home,
        "runtime": os.path.join(home, "runtime"),
        "sessions": os.path.join(home, "runtime", "sessions"),
        "results": os.path.join(home, "results"),
        "experiments": os.path.join(home, "results", "experiments"),
    }
    dir_status = {k: {"path": v, "exists": os.path.isdir(v)} for k, v in dirs.items()}

    # Database check
    db_path = get_db_path()
    db_status = {
        "path": db_path,
        "exists": os.path.isfile(db_path),
        "size_bytes": os.path.getsize(db_path) if os.path.isfile(db_path) else 0,
    }

    # Sessions count
    sessions = get_sessions()
    active_sessions = sum(1 for s in sessions if s.get("status") == "active")
    completed_sessions = sum(1 for s in sessions if s.get("status") in ("ended", "completed"))

    # Experiments count
    experiments = get_experiments()

    status = "healthy" if dep_status["all_required_met"] else "degraded"

    # Gateway status
    gw_status = get_gateway_status()

    return {
        "status": status,
        "version": "v2.0",
        "platform_version": "v3.0.0",
        "mirage_home": home,
        "dependencies": dep_status,
        "directories": dir_status,
        "database": db_status,
        "gateway": gw_status,
        "counts": {
            "total_sessions": len(sessions),
            "active_sessions": active_sessions,
            "completed_sessions": completed_sessions,
            "total_experiments": len(experiments),
        },
    }


def get_sessions() -> List[Dict[str, Any]]:
    """Scan runtime/sessions directory and return list of sessions."""
    home = get_mirage_home()
    sessions_dir = os.path.join(home, "runtime", "sessions")
    result: List[Dict[str, Any]] = []

    if not os.path.isdir(sessions_dir):
        return result

    try:
        entries = sorted(os.listdir(sessions_dir), reverse=True)
    except Exception:
        return result

    for s_name in entries:
        if not validate_id(s_name):
            continue
        s_path = os.path.join(sessions_dir, s_name)
        if not os.path.isdir(s_path):
            continue

        settings_f = os.path.join(s_path, "settings.json")
        session_json_f = os.path.join(s_path, "session.json")
        state_f = os.path.join(s_path, "state.json")
        events_f = os.path.join(s_path, "events.jsonl")
        decoys_f = os.path.join(s_path, "decoys.tsv")
        decisions_f = os.path.join(s_path, "decisions.jsonl")

        is_remote = s_name.startswith("s-rem-")
        item: Dict[str, Any] = {
            "session_id": s_name,
            "mode": "remote_deception" if is_remote else "simulation",
            "source_type": "remote" if is_remote else "simulation",
            "arm": "adaptive",
            "status": "active",
            "created_at": "",
            "ended_at": None,
            "risk_score": 0,
            "risk_level": "low",
            "primary_interest": "recon",
            "event_count": 0,
            "decoy_count": 0,
            "canary_hits": 0,
            "adaptation_count": 0,
            "remote_ip": None,
        }

        # 1. Read settings.json or session.json
        for f_cand in (settings_f, session_json_f):
            if os.path.isfile(f_cand):
                try:
                    with open(f_cand, "r", encoding="utf-8") as f:
                        settings = json.load(f)
                        item.update(settings)
                except Exception:
                    pass

        if item.get("source") == "remote_gateway" or s_name.startswith("s-rem-"):
            item["source_type"] = "remote"
            item["mode"] = "remote_deception"
        else:
            item["source_type"] = "simulation"

        # 2. Read state.json
        if os.path.isfile(state_f):
            try:
                with open(state_f, "r", encoding="utf-8") as f:
                    st = json.load(f)
                    item["risk_score"] = st.get("risk_score", 0)
                    item["risk_level"] = st.get("risk_level", "low")
                    top = st.get("top", [])
                    if top:
                        item["primary_interest"] = top[0]
                    if "event_count" in st:
                        item["event_count"] = st["event_count"]
            except Exception:
                pass

        # 3. Quick event count and canary hits
        if os.path.isfile(events_f):
            try:
                ev_cnt = 0
                c_hits = 0
                with open(events_f, "r", encoding="utf-8") as f:
                    for line in f:
                        s_line = line.strip()
                        if not s_line:
                            continue
                        ev_cnt += 1
                        if '"canary_seen"' in s_line or '"canary_id"' in s_line:
                            c_hits += 1
                if item["event_count"] == 0:
                    item["event_count"] = ev_cnt
                item["canary_hits"] = c_hits
            except Exception:
                pass

        # 4. Decoy count
        if os.path.isfile(decoys_f):
            try:
                with open(decoys_f, "r", encoding="utf-8") as f:
                    item["decoy_count"] = sum(1 for line in f if line.strip())
            except Exception:
                pass

        # 5. Adaptations count
        if os.path.isfile(decisions_f):
            try:
                with open(decisions_f, "r", encoding="utf-8") as f:
                    item["adaptation_count"] = sum(1 for line in f if line.strip())
            except Exception:
                pass

        result.append(item)

    return result


def get_session_detail(session_id: str) -> Optional[Dict[str, Any]]:
    """Retrieve full detail for a single session."""
    if not validate_id(session_id):
        return None

    home = get_mirage_home()
    s_path = os.path.join(home, "runtime", "sessions", session_id)
    if not os.path.isdir(s_path):
        return None

    detail: Dict[str, Any] = {
        "session_id": session_id,
        "arm": "adaptive",
        "status": "active",
        "created_at": None,
        "ended_at": None,
        "state": {
            "risk_score": 0,
            "risk_level": "low",
            "stage": "recon",
            "stages": ["recon"],
            "interest": {
                "credentials": 0.0,
                "database": 0.0,
                "configuration": 0.0,
                "ssh": 0.0,
                "backups": 0.0,
                "privilege": 0.0,
                "recon": 0.0,
            },
            "recent": {},
            "top": [],
            "event_count": 0,
            "context_dir": "Documents",
        },
        "events": [],
        "decoys": [],
        "adaptations": [],
        "profile": None,
        "fingerprint": None,
        "metrics": None,
        "ai_advisor_summary": {
            "recommendations": 0,
            "fallbacks": 0,
            "last_status": "disabled",
            "last_confidence": None,
            "last_strategy": "rule_based",
        },
    }

    # Load settings
    settings_f = os.path.join(s_path, "settings.json")
    if os.path.isfile(settings_f):
        try:
            with open(settings_f, "r", encoding="utf-8") as f:
                detail.update(json.load(f))
        except Exception:
            pass

    # Load state
    state_f = os.path.join(s_path, "state.json")
    if os.path.isfile(state_f):
        try:
            with open(state_f, "r", encoding="utf-8") as f:
                detail["state"] = json.load(f)
        except Exception:
            pass

    # Load events and count interactions per decoy
    events_f = os.path.join(s_path, "events.jsonl")
    decoy_touches: Dict[str, int] = {}
    if os.path.isfile(events_f):
        try:
            with open(events_f, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if line:
                        ev = json.loads(line)
                        detail["events"].append(ev)
                        did = ev.get("decoy_id")
                        if did:
                            decoy_touches[did] = decoy_touches.get(did, 0) + 1
        except Exception:
            pass

    # Load decoys
    decoys_f = os.path.join(s_path, "decoys.tsv")
    if os.path.isfile(decoys_f):
        try:
            with open(decoys_f, "r", encoding="utf-8") as f:
                for line in f:
                    parts = line.strip().split("\t")
                    if len(parts) >= 5:
                        did = parts[0]
                        req_id = parts[1] if len(parts) > 1 else ""
                        cat = parts[2] if len(parts) > 2 else ""
                        path = parts[3] if len(parts) > 3 else ""
                        token = parts[4] if len(parts) > 4 else ""
                        created_at = parts[5] if len(parts) > 5 else ""
                        is_seed = (req_id == "seed" or did.startswith("seed-") or did.startswith("dcy-seed-"))
                        touches = decoy_touches.get(did, 0)
                        detail["decoys"].append(
                            {
                                "decoy_id": did,
                                "request_id": req_id,
                                "category": cat,
                                "path": path,
                                "token": token,
                                "created_at": created_at,
                                "is_seed": is_seed,
                                "creation_source": "seed_catalog" if is_seed else "adaptive_policy",
                                "interacted": touches > 0,
                                "interaction_count": touches,
                            }
                        )
        except Exception:
            pass

    # Load decisions / adaptations
    decisions_f = os.path.join(s_path, "decisions.jsonl")
    if os.path.isfile(decisions_f):
        try:
            with open(decisions_f, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if line:
                        d_obj = json.loads(line)
                        detail["adaptations"].append(d_obj)

                        # Track AI advisor statistics
                        ai_block = d_obj.get("ai_advisor")
                        if isinstance(ai_block, dict):
                            detail["ai_advisor_summary"]["last_status"] = ai_block.get("status", "disabled")
                            detail["ai_advisor_summary"]["last_strategy"] = ai_block.get("effective_strategy", "rule_based")
                            if ai_block.get("status") == "success":
                                detail["ai_advisor_summary"]["recommendations"] += 1
                                detail["ai_advisor_summary"]["last_confidence"] = ai_block.get("confidence")
                            elif ai_block.get("fallback_used") is True:
                                detail["ai_advisor_summary"]["fallbacks"] += 1
        except Exception:
            pass

    # Load profile
    profile_f = os.path.join(s_path, "profile.json")
    if os.path.isfile(profile_f):
        try:
            with open(profile_f, "r", encoding="utf-8") as f:
                detail["profile"] = json.load(f)
        except Exception:
            pass

    # Load fingerprint verdict
    fp_f = os.path.join(s_path, "fingerprint_verdict.json")
    if os.path.isfile(fp_f):
        try:
            with open(fp_f, "r", encoding="utf-8") as f:
                detail["fingerprint"] = json.load(f)
        except Exception:
            pass

    # Load metrics
    m_f = os.path.join(s_path, "metrics.json")
    if os.path.isfile(m_f):
        try:
            with open(m_f, "r", encoding="utf-8") as f:
                detail["metrics"] = json.load(f)
        except Exception:
            pass

    return detail


def get_sessions_summary_stats() -> Dict[str, Any]:
    """Calculate aggregate statistics across all sessions."""
    sessions = get_sessions()
    total = len(sessions)
    active = sum(1 for s in sessions if s.get("status") == "active")
    completed = total - active
    total_events = sum(s.get("event_count", 0) for s in sessions)
    total_decoys = sum(s.get("decoy_count", 0) for s in sessions)
    total_adaptations = sum(s.get("adaptation_count", 0) for s in sessions)
    
    return {
        "total_sessions": total,
        "active_sessions": active,
        "completed_sessions": completed,
        "total_events": total_events,
        "total_decoys": total_decoys,
        "total_adaptations": total_adaptations,
    }


def create_session(arm: str = "adaptive", session_id: Optional[str] = None) -> Tuple[bool, str, Optional[str]]:
    """Create a new session using core/session.sh."""
    from jobs import ALLOWED_ARMS
    if arm not in ALLOWED_ARMS:
        return False, "", f"Invalid arm '{arm}'. Allowed: {sorted(ALLOWED_ARMS)}"

    if session_id and not validate_id(session_id):
        return False, "", f"Invalid session identifier '{session_id}'"

    home = get_mirage_home()
    sess_script = os.path.join(home, "core", "session.sh")
    cmd = [sess_script, "new", arm]
    if session_id:
        cmd.append(session_id)

    try:
        res = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=10,
            cwd=home,
            check=False,
        )
        if res.returncode == 0:
            created_id = res.stdout.strip().splitlines()[-1] if res.stdout.strip() else (session_id or "")
            return True, created_id, None
        return False, "", res.stderr.strip() or "Session creation exited with non-zero status"
    except Exception as e:
        return False, "", str(e)


def end_session(session_id: str) -> Tuple[bool, Optional[str]]:
    """Safely terminate an active session using core/session.sh."""
    if not validate_id(session_id):
        return False, f"Invalid session identifier '{session_id}'"

    home = get_mirage_home()
    s_path = os.path.join(home, "runtime", "sessions", session_id)
    if not os.path.isdir(s_path):
        return False, f"Session '{session_id}' does not exist"

    sess_script = os.path.join(home, "core", "session.sh")
    try:
        res = subprocess.run(
            [sess_script, "end", session_id],
            capture_output=True,
            text=True,
            timeout=10,
            cwd=home,
            check=False,
        )
        if res.returncode == 0:
            return True, None
        return False, res.stderr.strip() or "Session termination exited with non-zero status"
    except Exception as e:
        return False, str(e)


def get_session_events(
    session_id: str,
    limit: int = 100,
    offset: int = 0,
    category: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Retrieve normalized events for a session with pagination and category filtering."""
    if not validate_id(session_id):
        return None

    home = get_mirage_home()
    s_path = os.path.join(home, "runtime", "sessions", session_id)
    events_f = os.path.join(s_path, "events.jsonl")
    if not os.path.isdir(s_path):
        return None

    all_events: List[Dict[str, Any]] = []
    if os.path.isfile(events_f):
        try:
            with open(events_f, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        ev = json.loads(line)
                        if category and ev.get("category") != category:
                            continue
                        all_events.append(ev)
                    except Exception:
                        pass
        except Exception:
            pass

    total = len(all_events)
    paged = all_events[offset : offset + limit] if offset < total else []

    return {
        "session_id": session_id,
        "total": total,
        "limit": limit,
        "offset": offset,
        "events": paged,
    }


def get_session_decisions(session_id: str) -> Optional[Dict[str, Any]]:
    """Retrieve decision and policy adaptation logs for a session."""
    if not validate_id(session_id):
        return None

    home = get_mirage_home()
    s_path = os.path.join(home, "runtime", "sessions", session_id)
    decisions_f = os.path.join(s_path, "decisions.jsonl")
    if not os.path.isdir(s_path):
        return None

    decisions: List[Dict[str, Any]] = []
    ai_summary = {
        "total_evaluations": 0,
        "recommendations": 0,
        "fallbacks": 0,
        "effective_strategies": {},
        "fallback_reasons": {},
    }

    if os.path.isfile(decisions_f):
        try:
            with open(decisions_f, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        d = json.loads(line)
                        decisions.append(d)
                        ai_summary["total_evaluations"] += 1
                        ai_block = d.get("ai_advisor")
                        if isinstance(ai_block, dict):
                            strat = ai_block.get("effective_strategy", "rule_based")
                            ai_summary["effective_strategies"][strat] = (
                                ai_summary["effective_strategies"].get(strat, 0) + 1
                            )
                            if ai_block.get("status") == "success":
                                ai_summary["recommendations"] += 1
                            if ai_block.get("fallback_used") is True:
                                ai_summary["fallbacks"] += 1
                                reason = ai_block.get("failure_reason") or "unknown"
                                ai_summary["fallback_reasons"][reason] = (
                                    ai_summary["fallback_reasons"].get(reason, 0) + 1
                                )
                    except Exception:
                        pass
        except Exception:
            pass

    return {
        "session_id": session_id,
        "total_decisions": len(decisions),
        "ai_summary": ai_summary,
        "decisions": decisions,
    }


def get_session_decoys(session_id: str) -> Optional[Dict[str, Any]]:
    """Retrieve active decoys inventory with interaction status and seed distinction."""
    if not validate_id(session_id):
        return None

    home = get_mirage_home()
    s_path = os.path.join(home, "runtime", "sessions", session_id)
    decoys_f = os.path.join(s_path, "decoys.tsv")
    events_f = os.path.join(s_path, "events.jsonl")
    if not os.path.isdir(s_path):
        return None

    decoy_interactions: Dict[str, int] = {}
    if os.path.isfile(events_f):
        try:
            with open(events_f, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        ev = json.loads(line)
                        did = ev.get("decoy_id")
                        if did:
                            decoy_interactions[did] = decoy_interactions.get(did, 0) + 1
                    except Exception:
                        pass
        except Exception:
            pass

    decoys: List[Dict[str, Any]] = []
    seed_count = 0
    adaptive_count = 0
    interacted_count = 0

    if os.path.isfile(decoys_f):
        try:
            with open(decoys_f, "r", encoding="utf-8") as f:
                for line in f:
                    parts = line.strip().split("\t")
                    if len(parts) >= 5:
                        did = parts[0]
                        req_id = parts[1] if len(parts) > 1 else ""
                        cat = parts[2] if len(parts) > 2 else ""
                        path = parts[3] if len(parts) > 3 else ""
                        token = parts[4] if len(parts) > 4 else ""
                        created_at = parts[5] if len(parts) > 5 else ""

                        is_seed = (req_id == "seed" or did.startswith("seed-") or did.startswith("dcy-seed-"))
                        if is_seed:
                            seed_count += 1
                        else:
                            adaptive_count += 1

                        touch_count = decoy_interactions.get(did, 0)
                        if touch_count > 0:
                            interacted_count += 1

                        decoys.append({
                            "decoy_id": did,
                            "request_id": req_id,
                            "category": cat,
                            "path": path,
                            "token": token,
                            "created_at": created_at,
                            "is_seed": is_seed,
                            "creation_source": "seed_catalog" if is_seed else "adaptive_policy",
                            "interacted": touch_count > 0,
                            "interaction_count": touch_count,
                        })
        except Exception:
            pass

    return {
        "session_id": session_id,
        "total_decoys": len(decoys),
        "seed_decoys": seed_count,
        "adaptive_decoys": adaptive_count,
        "interacted_decoys": interacted_count,
        "decoys": decoys,
    }


def get_experiments() -> List[Dict[str, Any]]:
    """Scan results/experiments directory and return list of experiment summaries."""
    home = get_mirage_home()
    exp_dir = os.path.join(home, "results", "experiments")
    results: List[Dict[str, Any]] = []

    if not os.path.isdir(exp_dir):
        return results

    try:
        entries = sorted(os.listdir(exp_dir), reverse=True)
    except Exception:
        return results

    for e_name in entries:
        if not validate_id(e_name):
            continue
        e_path = os.path.join(exp_dir, e_name)
        if not os.path.isdir(e_path):
            continue

        config_f = os.path.join(e_path, "config.json")
        summary_f = os.path.join(e_path, "summary.json")
        csv_f = os.path.join(e_path, "summary.csv")

        item: Dict[str, Any] = {
            "experiment_id": e_name,
            "created_at": None,
            "arms": [],
            "personas": [],
            "seeds": [],
            "repetitions": 1,
            "max_steps": 0,
            "total_runs": 0,
            "successful_runs": 0,
            "has_summary": False,
            "has_csv": os.path.isfile(csv_f),
        }

        # Read config.json
        if os.path.isfile(config_f):
            try:
                with open(config_f, "r", encoding="utf-8") as f:
                    cfg = json.load(f)
                    item.update(cfg)
            except Exception:
                pass

        # Read summary.json
        if os.path.isfile(summary_f):
            try:
                with open(summary_f, "r", encoding="utf-8") as f:
                    summ = json.load(f)
                    item["has_summary"] = True
                    item["total_runs"] = summ.get("total_runs", item["total_runs"])
                    item["successful_runs"] = summ.get("successful_runs", 0)
                    item["aggregated_at"] = summ.get("aggregated_at") or summ.get("generated_at")
                    item["arms_summary"] = summ.get("arms_summary", [])
            except Exception:
                pass

        # Count runs by counting run-* directories if total_runs is 0
        if item["total_runs"] == 0:
            try:
                runs = [d for d in os.listdir(e_path) if d.startswith("run-") and os.path.isdir(os.path.join(e_path, d))]
                item["total_runs"] = len(runs)
            except Exception:
                pass

        results.append(item)

    return results


def get_experiment_detail(exp_id: str) -> Optional[Dict[str, Any]]:
    """Retrieve full detail for a single experiment."""
    if not validate_id(exp_id):
        return None

    home = get_mirage_home()
    e_path = os.path.join(home, "results", "experiments", exp_id)
    if not os.path.isdir(e_path):
        return None

    detail: Dict[str, Any] = {
        "experiment_id": exp_id,
        "config": {},
        "summary": None,
        "csv_preview": [],
        "runs": [],
    }

    # Load config.json
    config_f = os.path.join(e_path, "config.json")
    if os.path.isfile(config_f):
        try:
            with open(config_f, "r", encoding="utf-8") as f:
                detail["config"] = json.load(f)
        except Exception:
            pass

    # Load summary.json
    summary_f = os.path.join(e_path, "summary.json")
    if os.path.isfile(summary_f):
        try:
            with open(summary_f, "r", encoding="utf-8") as f:
                detail["summary"] = json.load(f)
        except Exception:
            pass

    # Load summary.csv preview (first 25 rows)
    csv_f = os.path.join(e_path, "summary.csv")
    if os.path.isfile(csv_f):
        try:
            with open(csv_f, "r", encoding="utf-8") as f:
                lines = [line.strip() for line in f if line.strip()]
                detail["csv_preview"] = lines[:25]
        except Exception:
            pass

    # Scan run-* subdirectories
    try:
        run_names = sorted(
            [d for d in os.listdir(e_path) if d.startswith("run-") and os.path.isdir(os.path.join(e_path, d))]
        )
        for r_name in run_names:
            run_json_f = os.path.join(e_path, r_name, "run.json")
            if os.path.isfile(run_json_f):
                try:
                    with open(run_json_f, "r", encoding="utf-8") as f:
                        detail["runs"].append(json.load(f))
                except Exception:
                    pass
    except Exception:
        pass

    return detail


def export_experiment_file(exp_id: str, file_format: str) -> Optional[Tuple[str, str, str]]:
    """Validate and return (file_path, mimetype, filename) for experiment export."""
    if not validate_id(exp_id):
        return None

    file_format = file_format.lower()
    if file_format not in ("csv", "json"):
        return None

    home = get_mirage_home()
    exp_dir = os.path.join(home, "results", "experiments", exp_id)
    if not os.path.isdir(exp_dir):
        return None

    if file_format == "csv":
        target = os.path.join(exp_dir, "summary.csv")
        if os.path.isfile(target):
            return target, "text/csv", f"{exp_id}_summary.csv"
    elif file_format == "json":
        target = os.path.join(exp_dir, "summary.json")
        if os.path.isfile(target):
            return target, "application/json", f"{exp_id}_summary.json"

    return None


# ===========================================================================
# MIRAGE v3 Remote Gateway & Test Asset Protection Queries
# ===========================================================================


def get_gateway_status() -> Dict[str, Any]:
    """Inspect Remote Deception Gateway PID, port, bind host, and active sessions."""
    home = get_mirage_home()
    pid_file = os.path.join(home, "runtime", "gateway", "gateway.pid")
    config_file = os.path.join(home, "config", "gateway.json")

    pid = None
    is_running = False
    if os.path.isfile(pid_file):
        try:
            with open(pid_file, "r") as f:
                c_pid = int(f.read().strip())
            os.kill(c_pid, 0)
            pid = c_pid
            is_running = True
        except Exception:
            pass

    port = 2222
    host = "0.0.0.0"
    if os.path.isfile(config_file):
        try:
            with open(config_file, "r") as f:
                c = json.load(f)
                port = c.get("server", {}).get("port", 2222)
                host = c.get("server", {}).get("bind_address", "0.0.0.0")
        except Exception:
            pass

    gw_sessions = get_gateway_sessions()
    active_count = sum(1 for s in gw_sessions if s.get("status") == "active")

    # Count total gateway events
    gw_ev_file = os.path.join(home, "runtime", "gateway", "gateway_events.jsonl")
    total_ev = 0
    if os.path.isfile(gw_ev_file):
        try:
            with open(gw_ev_file, "rb") as f:
                total_ev = sum(1 for line in f if line.strip())
        except Exception:
            pass

    return {
        "running": is_running,
        "pid": pid,
        "bind_address": host,
        "port": port,
        "service_name": "MIRAGE Remote Deception Gateway",
        "container_status": "native_daemon",
        "active_sessions_count": active_count,
        "total_sessions_count": len(gw_sessions),
        "total_events_logged": total_ev,
        "synthetic_root": "/ (Isolated Virtual Memory)",
        "demonstration_accounts": ["admin", "jmartin", "developer", "guest"],
    }


def get_gateway_sessions() -> List[Dict[str, Any]]:
    """Return all remote sessions (s-rem-*) from runtime/sessions."""
    all_sessions = get_sessions()
    return [s for s in all_sessions if s.get("mode") == "remote_deception" or s["session_id"].startswith("s-rem-")]


def get_gateway_events(limit: int = 50) -> List[Dict[str, Any]]:
    """Return latest structured events from runtime/gateway/gateway_events.jsonl."""
    home = get_mirage_home()
    log_file = os.path.join(home, "runtime", "gateway", "gateway_events.jsonl")
    events: List[Dict[str, Any]] = []

    if not os.path.isfile(log_file):
        return events

    try:
        with open(log_file, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line:
                    try:
                        events.append(json.loads(line))
                    except Exception:
                        pass
    except Exception:
        pass

    return list(reversed(events))[:limit]


def get_all_decoys_activity() -> List[Dict[str, Any]]:
    """Aggregate active and deployed decoys across all sessions."""
    home = get_mirage_home()
    sessions_dir = os.path.join(home, "runtime", "sessions")
    decoys = []

    if not os.path.isdir(sessions_dir):
        return decoys

    try:
        for sid in sorted(os.listdir(sessions_dir), reverse=True):
            decoy_file = os.path.join(sessions_dir, sid, "decoys.tsv")
            if os.path.isfile(decoy_file):
                try:
                    with open(decoy_file, "r", encoding="utf-8") as f:
                        for line in f:
                            parts = line.strip().split("\t")
                            if len(parts) >= 6:
                                decoys.append({
                                    "session_id": sid,
                                    "decoy_id": parts[0],
                                    "source": parts[1],
                                    "category": parts[2],
                                    "path": parts[3],
                                    "canary_token": parts[4],
                                    "created_at": parts[5],
                                })
                except Exception:
                    pass
    except Exception:
        pass

    return decoys


def get_all_policy_decisions(limit: int = 100) -> List[Dict[str, Any]]:
    """Aggregate decisions from all sessions' decisions.jsonl."""
    home = get_mirage_home()
    sessions_dir = os.path.join(home, "runtime", "sessions")
    decisions = []

    if not os.path.isdir(sessions_dir):
        return decisions

    try:
        for sid in sorted(os.listdir(sessions_dir), reverse=True):
            d_file = os.path.join(sessions_dir, sid, "decisions.jsonl")
            if os.path.isfile(d_file):
                try:
                    with open(d_file, "r", encoding="utf-8") as f:
                        for line in f:
                            line = line.strip()
                            if line:
                                try:
                                    rec = json.loads(line)
                                    rec["session_id"] = sid
                                    decisions.append(rec)
                                except Exception:
                                    pass
                except Exception:
                    pass
    except Exception:
        pass

    decisions.sort(key=lambda d: d.get("timestamp", ""), reverse=True)
    return decisions[:limit]


def get_platform_overview() -> Dict[str, Any]:
    """Aggregate plain-language security overview KPIs, live timeline, and latest action."""
    sessions = get_sessions()
    sim_sessions = [s for s in sessions if s.get("source_type") != "remote"]
    rem_sessions = [s for s in sessions if s.get("source_type") == "remote"]

    active_sim = sum(1 for s in sim_sessions if s.get("status") == "active")
    active_rem = sum(1 for s in rem_sessions if s.get("status") == "active")
    active_sessions = active_sim + active_rem

    experiments = get_experiments()
    gw_status = get_gateway_status()

    total_events = sum(s.get("event_count", 0) for s in sessions)
    canary_hits_total = sum(s.get("canary_hits", 0) for s in sessions)
    decoys_planted_total = sum(s.get("decoy_count", 0) for s in sessions)
    critical_risk_sessions = [s for s in sessions if s.get("risk_score", 0) >= 75 or s.get("risk_level") == "critical"]

    highest_risk = 0
    highest_risk_level = "low"
    highest_risk_session = None
    for s in sessions:
        r = int(s.get("risk_score", 0) or 0)
        if r >= highest_risk:
            highest_risk = r
            highest_risk_level = s.get("risk_level", "low")
            if r > 0:
                highest_risk_session = s.get("session_id")

    # Build combined live timeline across recent events + adaptation decisions
    home = get_mirage_home()
    recent_activity: List[Dict[str, Any]] = []
    latest_action: Optional[Dict[str, Any]] = None

    for s in sessions[:12]:
        sid = s["session_id"]
        sdir = os.path.join(home, "runtime", "sessions", sid)
        ev_f = os.path.join(sdir, "events.jsonl")
        dec_f = os.path.join(sdir, "decisions.jsonl")
        if os.path.isfile(ev_f):
            try:
                with open(ev_f, "r", encoding="utf-8") as f:
                    lines = [ln.strip() for ln in f if ln.strip()][-8:]
                for ln in lines:
                    ev = json.loads(ln)
                    et = ev.get("event_type", "command_exec")
                    if et in ("session_start", "session_end"):
                        continue
                    cmd = ev.get("command") or ""
                    res = ev.get("resource") or ""
                    cat = ev.get("category") or "general"
                    if et == "canary_seen":
                        sentence = f"Canary tripwire triggered in {sid} on {res or cmd}."
                        sev = "critical"
                    elif et == "file_access":
                        sentence = f"Session {sid} accessed {res or 'a file'} ({cat})."
                        sev = "high" if ev.get("decoy_id") else "medium"
                    else:
                        sentence = f"Session {sid} ran '{cmd or et}' ({cat})."
                        sev = "medium" if cat in ("credentials", "privilege", "database", "ssh") else "low"
                    recent_activity.append({
                        "timestamp": ev.get("timestamp", ""),
                        "session_id": sid,
                        "kind": "event",
                        "source": s.get("source_type", "simulation"),
                        "type": et,
                        "sentence": sentence,
                        "severity": sev,
                    })
            except Exception:
                pass

        if os.path.isfile(dec_f):
            try:
                with open(dec_f, "r", encoding="utf-8") as f:
                    for ln in f:
                        ln = ln.strip()
                        if not ln:
                            continue
                        d = json.loads(ln)
                        status = d.get("status", "suppressed")
                        cat = d.get("category", "")
                        lvl = d.get("level", "L1")
                        trig = d.get("trigger", "")
                        ts = d.get("event_ts") or d.get("timestamp") or ""
                        created = (d.get("result") or {}).get("created") or []
                        if status == "approved":
                            sentence = (
                                f"Policy {lvl} triggered ({trig}) in {sid}: placed {len(created) or d.get('count', 0)} "
                                f"{cat} decoy(s)."
                            )
                            action_obj = {
                                "session_id": sid,
                                "timestamp": ts,
                                "level": lvl,
                                "trigger": trig,
                                "category": cat,
                                "count": len(created) or d.get("count", 0),
                                "status": status,
                                "reason": d.get("reason", ""),
                                "sentence": sentence,
                            }
                            if not latest_action or (ts >= (latest_action.get("timestamp") or "")):
                                latest_action = action_obj
                        else:
                            sentence = (
                                f"Policy {lvl} ({trig}) in {sid} was suppressed: {d.get('reason', 'guard rail')}."
                            )
                        recent_activity.append({
                            "timestamp": ts,
                            "session_id": sid,
                            "kind": "adaptation",
                            "source": "policy",
                            "type": f"{lvl}_{status}",
                            "sentence": sentence,
                            "severity": "info" if status == "approved" else "low",
                        })
            except Exception:
                pass

    recent_activity.sort(key=lambda x: x.get("timestamp", ""), reverse=True)

    return {
        "active_sessions": active_sessions,
        "active_simulations": active_sim,
        "active_remote_sessions": active_rem,
        "canary_hits": canary_hits_total,
        "highest_risk": highest_risk,
        "highest_risk_level": highest_risk_level,
        "highest_risk_session": highest_risk_session,
        "decoys_planted": decoys_planted_total,
        "total_sessions": len(sessions),
        "total_events": total_events,
        "critical_risk_count": len(critical_risk_sessions),
        "completed_experiments": len(experiments),
        "gateway_status": gw_status,
        "recent_activity": recent_activity[:15],
        "latest_action": latest_action,
    }


def get_analytics_summary() -> Dict[str, Any]:
    """Aggregate cross-arm metrics across completed experiments."""
    experiments = get_experiments()
    arm_stats: Dict[str, Dict[str, Any]] = {
        "static_minimal": {"name": "Static Minimal", "runs": 0, "avg_engagement": 0.0, "avg_decoys": 12.0},
        "static_full": {"name": "Static Full", "runs": 0, "avg_engagement": 0.0, "avg_decoys": 40.0},
        "adaptive": {"name": "Adaptive", "runs": 0, "avg_engagement": 0.0, "avg_decoys": 0.0},
    }

    accum: Dict[str, Dict[str, float]] = {k: {"eng_sum": 0.0, "dec_sum": 0.0, "n": 0} for k in arm_stats}

    for exp in experiments:
        eid = exp.get("experiment_id")
        if not eid:
            continue
        detail = get_experiment_detail(eid) or {}
        summary = detail.get("summary") or {}
        if isinstance(summary, dict):
            for entry in summary.get("arms_summary", []) or []:
                arm_name = entry.get("arm")
                if arm_name in arm_stats:
                    runs = int(entry.get("runs_evaluated", 0) or 0)
                    arm_stats[arm_name]["runs"] += runs
                    mean_stats = entry.get("metrics_mean", {}) or {}
                    rate = mean_stats.get("decoy_engagement_rate")
                    decoys_exp = mean_stats.get("decoys_exposed")
                    if rate is not None:
                        accum[arm_name]["eng_sum"] += float(rate) * 100.0
                    if decoys_exp is not None:
                        accum[arm_name]["dec_sum"] += float(decoys_exp)
                    accum[arm_name]["n"] += 1

    for arm_name, st in accum.items():
        if st["n"] > 0:
            arm_stats[arm_name]["avg_engagement"] = round(st["eng_sum"] / st["n"], 1)
            arm_stats[arm_name]["avg_decoys"] = round(st["dec_sum"] / st["n"], 1)

    return {
        "total_experiments": len(experiments),
        "arms": arm_stats,
        "experiments": experiments,
    }


def get_experiment_verdicts(exp_detail: Optional[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Compute plain-language hypothesis verdicts from an experiment summary."""
    if not exp_detail or not isinstance(exp_detail.get("summary"), dict):
        return []
    arms_list = exp_detail["summary"].get("arms_summary") or []
    by_arm = {a.get("arm"): a for a in arms_list if a.get("arm")}
    verdicts: List[Dict[str, Any]] = []

    s_min = (by_arm.get("static_minimal") or {}).get("metrics_mean") or {}
    s_full = (by_arm.get("static_full") or {}).get("metrics_mean") or {}
    adap = (by_arm.get("adaptive") or {}).get("metrics_mean") or {}

    if s_min and adap:
        u_adap = float(adap.get("unique_resources", 0) or 0)
        u_min = float(s_min.get("unique_resources", 0) or 0)
        st_adap = float(adap.get("stages_reached", 0) or 0)
        st_min = float(s_min.get("stages_reached", 0) or 0)
        passed = (u_adap > u_min) or (st_adap > st_min)
        verdicts.append({
            "id": "H1",
            "title": "Adaptive telemetry vs static minimal baseline",
            "verdict": "Held" if passed else "Did not hold",
            "passed": passed,
            "explanation": (
                f"Adaptive touched {u_adap:.2f} unique resources ({st_adap:.2f} stages) "
                f"vs static_minimal {u_min:.2f} ({st_min:.2f} stages)."
            ),
        })

    if s_full and adap:
        d_adap = float(adap.get("decoys_exposed", 0) or 0)
        d_full = float(s_full.get("decoys_exposed", 0) or 0)
        i_adap = float(adap.get("decoy_interactions", 0) or 0)
        i_full = float(s_full.get("decoy_interactions", 0) or 0)
        passed = (d_adap < d_full) and (i_adap >= i_full * 0.9)
        verdicts.append({
            "id": "H2",
            "title": "Comparable engagement with smaller decoy footprint",
            "verdict": "Held" if passed else "Did not hold",
            "passed": passed,
            "explanation": (
                f"Adaptive exposed {d_adap:.1f} decoys ({i_adap:.2f} interactions) "
                f"vs static_full {d_full:.1f} ({i_full:.2f} interactions)."
            ),
        })

    if adap:
        acc = float(adap.get("prediction_accuracy", 0) or 0)
        passed = acc > (1.0 / 6.0)
        verdicts.append({
            "id": "H3",
            "title": "Next-category prediction accuracy above random chance (16.7%)",
            "verdict": "Held" if passed else "Did not hold",
            "passed": passed,
            "explanation": f"Adaptive observed prediction accuracy: {acc * 100:.1f}%.",
        })

    return verdicts


def get_local_host_ip() -> str:
    """Determine local LAN IP without sending external traffic."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("10.255.255.255", 1))
        ip = sock.getsockname()[0]
        if ip and not ip.startswith("127."):
            return ip
    except Exception:
        pass
    finally:
        sock.close()
    return "127.0.0.1"


def get_attackers_summary() -> Dict[str, Any]:
    """Group session profiles by profile label and summarize remote source IPs."""
    home = get_mirage_home()
    sessions = get_sessions()
    grouped: Dict[str, List[Dict[str, Any]]] = {}
    ip_map: Dict[str, Dict[str, Any]] = {}

    for s in sessions:
        sid = s["session_id"]
        sdir = os.path.join(home, "runtime", "sessions", sid)
        profile_f = os.path.join(sdir, "profile.json")
        prof: Dict[str, Any] = {}
        if os.path.isfile(profile_f):
            try:
                with open(profile_f, "r", encoding="utf-8") as f:
                    prof = json.load(f)
            except Exception:
                pass

        label = prof.get("attacker_type") or {
            "credentials": "Credential Hunter",
            "database": "Data Thief",
            "configuration": "Config Seeker",
            "ssh": "SSH Harvester",
            "backups": "Backup Raider",
            "privilege": "Privilege Escalator",
        }.get(s.get("primary_interest", "recon"), "Reconnaissance")

        beh = prof.get("behavior_hint") or {}
        entry = {
            "session_id": sid,
            "source_type": s.get("source_type", "simulation"),
            "risk_score": s.get("risk_score", 0),
            "risk_level": s.get("risk_level", "low"),
            "primary_interest": s.get("primary_interest", "recon"),
            "behavior_label": beh.get("classification", "unknown"),
            "behavior_confidence": beh.get("confidence", "low"),
            "canary_hits": s.get("canary_hits", 0),
            "created_at": s.get("created_at", ""),
        }
        grouped.setdefault(label, []).append(entry)

        if s.get("source_type") == "remote":
            ip = s.get("remote_ip") or "unknown"
            ip_rec = ip_map.setdefault(ip, {
                "ip": ip,
                "sessions": [],
                "usernames": set(),
                "last_seen": s.get("created_at", ""),
                "highest_risk": 0,
            })
            ip_rec["sessions"].append(sid)
            if s.get("user"):
                ip_rec["usernames"].add(s["user"])
            if int(s.get("risk_score", 0) or 0) > ip_rec["highest_risk"]:
                ip_rec["highest_risk"] = int(s.get("risk_score", 0) or 0)
            if (s.get("created_at") or "") > ip_rec["last_seen"]:
                ip_rec["last_seen"] = s.get("created_at") or ""

            ev_f = os.path.join(sdir, "events.jsonl")
            if os.path.isfile(ev_f):
                try:
                    with open(ev_f, "r", encoding="utf-8") as f:
                        for ln in f:
                            if not ln.strip():
                                continue
                            ev = json.loads(ln)
                            u = ev.get("user") or ((ev.get("detail") or {}).get("metadata") or {}).get("username")
                            if u and u != "authenticating...":
                                ip_rec["usernames"].add(u)
                            ts = ev.get("timestamp") or ""
                            if ts > ip_rec["last_seen"]:
                                ip_rec["last_seen"] = ts
                except Exception:
                    pass

    remote_ips = []
    for rec in ip_map.values():
        remote_ips.append({
            "ip": rec["ip"],
            "sessions_count": len(rec["sessions"]),
            "session_ids": rec["sessions"],
            "usernames": sorted(rec["usernames"]),
            "last_seen": rec["last_seen"],
            "highest_risk": rec["highest_risk"],
        })
    remote_ips.sort(key=lambda x: x["highest_risk"], reverse=True)

    return {
        "grouped_profiles": grouped,
        "remote_ips": remote_ips,
        "total_sessions": len(sessions),
    }


def _parse_kv_conf(path: str) -> List[Dict[str, str]]:
    """Parse key = value config file cleanly without executing anything."""
    rows: List[Dict[str, str]] = []
    if not os.path.isfile(path):
        return rows
    try:
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("#") or "=" not in s or " :: " in s:
                    continue
                k, v = s.split("=", 1)
                key = k.strip()
                val = v.strip()
                if any(sec in key.lower() for sec in ("password", "secret", "token", "webhook_url")):
                    val = "(hidden)" if val else "(unset)"
                rows.append({"key": key, "value": val})
    except Exception:
        pass
    return rows


def get_readonly_configs() -> Dict[str, Any]:
    """Return read-only configuration summaries from config/*.conf (no secrets)."""
    home = get_mirage_home()
    cfg_dir = os.path.join(home, "config")
    return {
        "mirage": _parse_kv_conf(os.path.join(cfg_dir, "mirage.conf")),
        "alerts": _parse_kv_conf(os.path.join(cfg_dir, "alerts.conf")),
        "gateway": get_settings(),
    }


def get_settings() -> Dict[str, Any]:
    """Read sanitized gateway and platform settings (never exposes passwords/hashes)."""
    home = get_mirage_home()
    cfg_file = os.path.join(home, "config", "gateway.json")
    if os.path.isfile(cfg_file):
        try:
            with open(cfg_file, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict) and isinstance(data.get("accounts"), dict):
                sanitized_accounts = {}
                for uname, info in data["accounts"].items():
                    if isinstance(info, dict):
                        sanitized_accounts[uname] = {
                            "role": info.get("role"),
                            "home": info.get("home"),
                        }
                data["accounts"] = sanitized_accounts
            return data
        except Exception:
            pass
    return {}


def save_settings(new_settings: Dict[str, Any]) -> Tuple[bool, str]:
    """Safely update gateway settings with validation."""
    home = get_mirage_home()
    cfg_file = os.path.join(home, "config", "gateway.json")

    # Validate port
    port = new_settings.get("server", {}).get("port", 2222)
    if not isinstance(port, int) or port < 1024 or port > 65535:
        return False, "Port must be an integer between 1024 and 65535."

    try:
        with open(cfg_file, "w", encoding="utf-8") as f:
            json.dump(new_settings, f, indent=2)
        return True, "Settings updated successfully."
    except Exception as e:
        return False, f"Failed to save settings: {e}"

