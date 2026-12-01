#!/usr/bin/env python3
"""
dashboard/app.py — MIRAGE Cyber-Deception & Attacker Intelligence Control Center

Authoritative web interface for MIRAGE.
Integrates Python Flask with the authoritative Bash engine and gateway daemon:
- Localhost-bound operational controls and allowlisted subprocesses.
- Background asynchronous process runner with collision locks.
- Defense-in-depth security headers and regex input validation.
- Consistent JSON API schemas: {success, data, error, message}.
"""

import argparse
import os
import secrets
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple

# Ensure dashboard module directory is on sys.path
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SCRIPT_DIR)

from flask import (
    Flask,
    Response,
    abort,
    jsonify,
    render_template,
    request,
    send_file,
    session as flask_session,
)
from jobs import (
    ALLOWED_ARMS,
    ALLOWED_PERSONAS,
    JobManager,
    validate_id,
)
from queries import (
    create_session,
    end_session,
    export_experiment_file,
    get_all_decoys_activity,
    get_all_policy_decisions,
    get_analytics_summary,
    get_attackers_summary,
    get_experiment_detail,
    get_experiment_verdicts,
    get_experiments,
    get_gateway_events,
    get_gateway_sessions,
    get_gateway_status,
    get_health_status,
    get_local_host_ip,
    get_mirage_home,
    get_platform_overview,
    get_readonly_configs,
    get_session_decisions,
    get_session_decoys,
    get_session_detail,
    get_session_events,
    get_sessions,
    get_sessions_summary_stats,
    get_settings,
)

app = Flask(
    __name__,
    template_folder=os.path.join(SCRIPT_DIR, "templates"),
    static_folder=os.path.join(SCRIPT_DIR, "static"),
)

app.config["SECRET_KEY"] = os.environ.get("MIRAGE_SECRET_KEY", "mirage-v3-cyber-deception-key-2026")
app.config["JSON_SORT_KEYS"] = False

# Initialize JobManager
job_manager = JobManager(get_mirage_home())


# ---------------------------------------------------------------------------
# Helper: Run Authoritative CLI Commands Safely
# ---------------------------------------------------------------------------
def run_cli_script(cmd_args: List[str], timeout: int = 15) -> Tuple[bool, str, int]:
    """Execute authoritative Bash management script from MIRAGE_HOME."""
    home = get_mirage_home()
    try:
        res = subprocess.run(
            cmd_args,
            cwd=home,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        output = (res.stdout or "") + ("\n" + res.stderr if res.stderr else "")
        return res.returncode == 0, output.strip(), res.returncode
    except subprocess.TimeoutExpired:
        return False, "Command execution timed out.", -1
    except Exception as e:
        return False, f"Execution failed: {str(e)}", -1


# ---------------------------------------------------------------------------
# Security Headers & Session Security Middleware
# ---------------------------------------------------------------------------
@app.before_request
def csrf_setup_and_local_guard():
    """Ensure CSRF token exists and enforce localhost-only control boundaries on POST requests."""
    if "csrf_token" not in flask_session:
        flask_session["csrf_token"] = secrets.token_hex(24)

    if request.method in ("POST", "PUT", "DELETE", "PATCH"):
        remote = request.remote_addr
        if remote not in ("127.0.0.1", "::1", "localhost", None):
            return jsonify({
                "success": False,
                "data": None,
                "message": "Operational controls are bound to localhost only.",
                "error": "Forbidden from non-localhost address",
            }), 403

        if not app.config.get("TESTING"):
            expected = flask_session.get("csrf_token")
            provided = request.headers.get("X-CSRFToken")
            if expected and provided != expected:
                return jsonify({
                    "success": False,
                    "data": None,
                    "message": "Invalid or missing CSRF token.",
                    "error": "CSRF validation failed",
                }), 403


@app.after_request
def set_security_headers(response):
    """Enforce defense-in-depth HTTP security headers."""
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "SAMEORIGIN"
    response.headers["X-XSS-Protection"] = "1; mode=block"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; "
        "script-src 'self' 'unsafe-inline'; "
        "style-src 'self' 'unsafe-inline'; "
        "font-src 'self'; "
        "img-src 'self' data:; "
        "connect-src 'self'"
    )
    return response


# ---------------------------------------------------------------------------
# Template Context Processor
# ---------------------------------------------------------------------------
@app.context_processor
def inject_global_context():
    """Inject global platform status and badge counts into all templates."""
    stats = get_sessions_summary_stats()
    experiments = get_experiments()
    gw_status = get_gateway_status()

    csrf_token = flask_session.get("csrf_token", "")

    return {
        "platform_version": "v3.0.0",
        "active_sessions_count": stats.get("active_sessions", 0),
        "total_sessions_count": stats.get("total_sessions", 0),
        "total_experiments_count": len(experiments),
        "gateway_active": gw_status.get("running", False),
        "gateway_port": gw_status.get("port", 2222),
        "csrf_token": csrf_token,
    }


# ===========================================================================
# HTML Navigation Views (7 Clean Pages)
# ===========================================================================

@app.route("/")
@app.route("/overview")
def platform_overview():
    """Page 1: Overview — 4 KPI cards, live activity feed, latest MIRAGE action."""
    overview_data = get_platform_overview()
    return render_template(
        "overview.html",
        active_tab="overview",
        overview=overview_data,
    )


@app.route("/sessions")
def sessions_view():
    """Page 2: Sessions — Unified session directory with source & threat filters."""
    all_sessions = get_sessions()
    stats = get_sessions_summary_stats()
    return render_template(
        "sessions.html",
        active_tab="sessions",
        sessions=all_sessions,
        stats=stats,
    )


@app.route("/session/<session_id>")
def session_detail(session_id):
    """Page 3: Session detail — summary, combined timeline, interest, why-acted, decoys, MITRE, exports."""
    if not validate_id(session_id):
        abort(400, description="Invalid session identifier format.")

    detail = get_session_detail(session_id)
    if not detail or not detail.get("session_id"):
        abort(404, description=f"Session '{session_id}' not found.")

    timeline = []
    for ev in detail.get("events", []):
        timeline.append({
            "timestamp": ev.get("timestamp", ""),
            "kind": "event",
            "title": ev.get("event_type", "event"),
            "category": ev.get("category") or "general",
            "detail": ev.get("command") or ev.get("resource") or "",
            "canary": ev.get("canary_id"),
            "decoy_id": ev.get("decoy_id"),
            "mitre": ev.get("mitre"),
        })
    for dec in detail.get("adaptations", []):
        timeline.append({
            "timestamp": dec.get("event_ts") or dec.get("timestamp") or "",
            "kind": "adaptation",
            "title": f"{dec.get('level', 'L1')} {dec.get('status', '')}",
            "category": dec.get("category") or "",
            "detail": f"Trigger: {dec.get('trigger', '')} — {dec.get('reason', '')}",
            "status": dec.get("status", ""),
        })
    timeline.sort(key=lambda x: x.get("timestamp", ""))

    return render_template(
        "session.html",
        active_tab="sessions",
        s=detail,
        timeline=timeline,
    )


@app.route("/attackers")
def attackers_view():
    """Page 4: Attackers — grouped profiles and remote source IP summary."""
    summary = get_attackers_summary()
    return render_template(
        "attackers.html",
        active_tab="attackers",
        attackers=summary,
    )


@app.route("/operate")
def operate_view():
    """Page 5: Operate — local-only SSH gateway controls and simulation launcher."""
    gw_status = get_gateway_status()
    host_ip = get_local_host_ip()
    ssh_port = gw_status.get("port", 2222)
    jobs = job_manager.list_jobs(limit=10)
    return render_template(
        "operate.html",
        active_tab="operate",
        gateway=gw_status,
        host_ip=host_ip,
        ssh_command=f"ssh -p {ssh_port} admin@{host_ip}",
        allowed_personas=sorted(ALLOWED_PERSONAS),
        allowed_arms=sorted(ALLOWED_ARMS),
        recent_jobs=jobs,
    )


@app.route("/research")
@app.route("/experiments")
@app.route("/experiment/<exp_id>")
def research_center(exp_id=None):
    """Page 6: Research — experiment list, arm results, chart, hypothesis verdicts, exports."""
    if exp_id is not None and not validate_id(exp_id):
        abort(400, description="Invalid experiment identifier format.")

    experiments = get_experiments()
    analytics = get_analytics_summary()

    selected_id = exp_id or request.args.get("exp")
    if selected_id and not validate_id(selected_id):
        abort(400, description="Invalid experiment identifier format.")

    if not selected_id and experiments:
        selected_id = experiments[0].get("experiment_id")

    selected_detail = None
    verdicts = []
    if selected_id:
        selected_detail = get_experiment_detail(selected_id)
        if exp_id is not None and (not selected_detail or not selected_detail.get("experiment_id")):
            abort(404, description=f"Experiment '{exp_id}' not found.")
        verdicts = get_experiment_verdicts(selected_detail)

    return render_template(
        "research.html",
        active_tab="research",
        experiments=experiments,
        analytics=analytics,
        selected_id=selected_id,
        selected_detail=selected_detail,
        verdicts=verdicts,
    )


@app.route("/system")
def system_view():
    """Page 7: System — health status, read-only configuration, and Help/Glossary."""
    health = get_health_status()
    configs = get_readonly_configs()
    return render_template(
        "system.html",
        active_tab="system",
        health=health,
        configs=configs,
    )


# ===========================================================================
# REST API Endpoints (Consistent Schema: {success, data, error, message})
# ===========================================================================

# --- Platform & Core Telemetry APIs ---

@app.route("/api/health", methods=["GET"])
def api_health():
    """Health status endpoint."""
    health = get_health_status()
    return jsonify({
        "success": True,
        "data": health,
        "message": f"Platform health status: {health.get('status', 'OK')}",
        "error": None,
    }), 200


@app.route("/api/overview", methods=["GET"])
def api_overview():
    """Platform executive overview KPIs and recent activity."""
    overview = get_platform_overview()
    return jsonify({
        "success": True,
        "data": overview,
        "message": "Platform overview retrieved successfully.",
        "error": None,
    }), 200


@app.route("/api/sessions", methods=["GET"])
def api_sessions():
    """List all sessions (simulations and remote)."""
    sessions = get_sessions()
    stats = get_sessions_summary_stats()
    return jsonify({
        "success": True,
        "data": {
            "sessions": sessions,
            "stats": stats,
            "total": len(sessions),
        },
        "message": f"Retrieved {len(sessions)} sessions",
        "error": None,
    }), 200


@app.route("/api/session/create", methods=["POST"])
@app.route("/api/session/new", methods=["POST"])
def api_session_new():
    """Create a new session through authoritative core/session.sh."""
    payload = request.get_json(silent=True) or {}
    arm = payload.get("arm", "adaptive")
    session_id = payload.get("session_id") or None

    if arm not in ALLOWED_ARMS:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Invalid experimental arm '{arm}'.",
            "error": f"Allowed arms: {sorted(ALLOWED_ARMS)}",
        }), 400

    if session_id and not validate_id(session_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid session identifier format.",
            "error": "Session ID must be alphanumeric with dashes/underscores.",
        }), 400

    ok, created_id, err = create_session(arm=arm, session_id=session_id)
    if not ok:
        return jsonify({
            "success": False,
            "data": None,
            "message": "Failed to create session.",
            "error": err,
        }), 500

    detail = get_session_detail(created_id)
    return jsonify({
        "success": True,
        "data": detail or {"session_id": created_id, "arm": arm, "status": "active"},
        "message": f"Session '{created_id}' initialized successfully.",
        "error": None,
    }), 201


@app.route("/api/session/<session_id>/end", methods=["POST"])
@app.route("/api/session/end", methods=["POST"])
def api_session_end(session_id=None):
    """Safely terminate an active session through core/session.sh."""
    payload = request.get_json(silent=True) or {}
    target_id = session_id or payload.get("session_id")

    if not target_id or not validate_id(target_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Valid session_id is required.",
            "error": "Invalid session identifier",
        }), 400

    ok, err = end_session(target_id)
    if not ok:
        status_code = 404 if "does not exist" in (err or "") else 500
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Failed to end session '{target_id}'.",
            "error": err,
        }), status_code

    return jsonify({
        "success": True,
        "data": {"session_id": target_id, "status": "ended"},
        "message": f"Session '{target_id}' terminated successfully.",
        "error": None,
    }), 200


@app.route("/api/session/<session_id>", methods=["GET"])
def api_session_detail(session_id):
    """Retrieve full session information."""
    if not validate_id(session_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid session identifier format.",
            "error": "Validation failed",
        }), 400

    detail = get_session_detail(session_id)
    if not detail:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Session '{session_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": detail,
        "message": f"Retrieved telemetry for session '{session_id}'",
        "error": None,
    }), 200


@app.route("/api/session/<session_id>/events", methods=["GET"])
def api_session_events(session_id):
    """Retrieve session events with pagination and filtering."""
    if not validate_id(session_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid session identifier format.",
            "error": "Validation failed",
        }), 400

    limit = request.args.get("limit", 100, type=int)
    offset = request.args.get("offset", 0, type=int)
    category = request.args.get("category", None)

    limit = max(1, min(limit, 500))
    offset = max(0, offset)

    events_data = get_session_events(session_id, limit=limit, offset=offset, category=category)
    if events_data is None:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Session '{session_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": events_data,
        "message": f"Retrieved {len(events_data['events'])} events for session '{session_id}'",
        "error": None,
    }), 200


@app.route("/api/session/<session_id>/decisions", methods=["GET"])
def api_session_decisions(session_id):
    """Retrieve session adaptation decisions and AI advisor attribution."""
    if not validate_id(session_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid session identifier format.",
            "error": "Validation failed",
        }), 400

    decisions_data = get_session_decisions(session_id)
    if decisions_data is None:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Session '{session_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": decisions_data,
        "message": f"Retrieved {decisions_data['total_decisions']} decisions for session '{session_id}'",
        "error": None,
    }), 200


@app.route("/api/session/<session_id>/decoys", methods=["GET"])
def api_session_decoys(session_id):
    """Retrieve decoy inventory for a session."""
    if not validate_id(session_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid session identifier format.",
            "error": "Validation failed",
        }), 400

    decoys_data = get_session_decoys(session_id)
    if decoys_data is None:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Session '{session_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": decoys_data,
        "message": f"Retrieved {decoys_data['total_decoys']} decoys for session '{session_id}'",
        "error": None,
    }), 200


# --- Simulation & Experiment APIs ---

@app.route("/api/simulate", methods=["POST"])
@app.route("/api/simulation/launch", methods=["POST"])
def api_simulation_launch():
    """Launch synthetic attacker simulation asynchronously with job tracking."""
    payload = request.get_json(silent=True) or {}
    persona = payload.get("persona")
    session_id = payload.get("session_id")
    arm = payload.get("arm", "adaptive")
    seed = payload.get("seed", 1001)
    steps = payload.get("steps", 10)
    delay = payload.get("delay", 5)

    if not persona:
        return jsonify({
            "success": False,
            "data": None,
            "message": "Missing mandatory parameter 'persona'.",
            "error": f"Allowed personas: {sorted(ALLOWED_PERSONAS)}",
        }), 400

    if not session_id:
        return jsonify({
            "success": False,
            "data": None,
            "message": "Missing mandatory parameter 'session_id'.",
            "error": "Session ID required",
        }), 400

    ok, msg, job_record = job_manager.launch_simulation(
        persona=persona,
        session_id=session_id,
        seed=seed,
        steps=steps,
        delay=delay,
        arm=arm,
    )

    if not ok:
        status_code = 409 if "already running" in msg else 400
        return jsonify({
            "success": False,
            "data": None,
            "message": "Failed to launch simulation.",
            "error": msg,
        }), status_code

    return jsonify({
        "success": True,
        "data": job_record,
        "message": msg,
        "error": None,
    }), 201


@app.route("/api/experiment", methods=["POST"])
@app.route("/api/experiment/launch", methods=["POST"])
def api_experiment_launch():
    """Launch four-arm experiment matrix asynchronously with job tracking."""
    payload = request.get_json(silent=True) or {}
    exp_id = payload.get("exp_id")
    arms = payload.get("arms")
    personas = payload.get("personas")
    seeds = payload.get("seeds")
    repetitions = payload.get("repetitions", 1)
    steps = payload.get("steps", 10)
    delay = payload.get("delay", 5)

    if not exp_id:
        return jsonify({
            "success": False,
            "data": None,
            "message": "Missing mandatory parameter 'exp_id'.",
            "error": "Experiment ID required",
        }), 400

    ok, msg, job_record = job_manager.launch_experiment(
        exp_id=exp_id,
        arms=arms,
        personas=personas,
        seeds=seeds,
        repetitions=repetitions,
        steps=steps,
        delay=delay,
    )

    if not ok:
        status_code = 409 if ("already running" in msg or "already exists" in msg) else 400
        return jsonify({
            "success": False,
            "data": None,
            "message": "Failed to launch experiment matrix.",
            "error": msg,
        }), status_code

    return jsonify({
        "success": True,
        "data": job_record,
        "message": msg,
        "error": None,
    }), 201


@app.route("/api/experiments", methods=["GET"])
def api_experiments():
    """List all completed experiment studies."""
    experiments = get_experiments()
    return jsonify({
        "success": True,
        "data": {
            "experiments": experiments,
            "total": len(experiments),
        },
        "message": f"Retrieved {len(experiments)} experiment studies",
        "error": None,
    }), 200


@app.route("/api/experiment/<exp_id>", methods=["GET"])
def api_experiment_detail(exp_id):
    """Retrieve full metrics and run records for an experiment."""
    if not validate_id(exp_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid experiment identifier format.",
            "error": "Validation failed",
        }), 400

    detail = get_experiment_detail(exp_id)
    if not detail:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Experiment '{exp_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": detail,
        "message": f"Retrieved study data for experiment '{exp_id}'",
        "error": None,
    }), 200


@app.route("/api/experiment/<exp_id>/summary", methods=["GET"])
def api_experiment_summary(exp_id):
    """Retrieve summarized cross-arm metrics for an experiment."""
    if not validate_id(exp_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid experiment identifier format.",
            "error": "Validation failed",
        }), 400

    detail = get_experiment_detail(exp_id)
    if not detail:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Experiment '{exp_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": detail.get("summary"),
        "message": f"Retrieved summary metrics for experiment '{exp_id}'",
        "error": None,
    }), 200


@app.route("/api/experiment/<exp_id>/export/<file_format>", methods=["GET"])
def api_experiment_export(exp_id, file_format):
    """Export experiment results as downloadable CSV or JSON."""
    if not validate_id(exp_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid experiment identifier format.",
            "error": "Validation failed",
        }), 400

    if file_format.lower() not in ("csv", "json"):
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Unsupported export format '{file_format}'.",
            "error": "Supported formats: csv, json",
        }), 400

    file_info = export_experiment_file(exp_id, file_format)
    if not file_info:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Export artifact for experiment '{exp_id}' in format '{file_format}' not found.",
            "error": "Artifact missing",
        }), 404

    filepath, mimetype, filename = file_info
    return send_file(
        filepath,
        mimetype=mimetype,
        as_attachment=True,
        download_name=filename,
    )


@app.route("/api/jobs", methods=["GET"])
def api_jobs():
    """Retrieve all recent background execution jobs."""
    jobs = job_manager.list_jobs(limit=50)
    return jsonify({
        "success": True,
        "data": {"jobs": jobs, "total": len(jobs)},
        "message": f"Retrieved {len(jobs)} jobs",
        "error": None,
    }), 200


@app.route("/api/jobs/<job_id>", methods=["GET"])
def api_job_status(job_id):
    """Retrieve live status and logs of a background simulation or experiment."""
    if not validate_id(job_id):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Invalid job identifier format.",
            "error": "Validation failed",
        }), 400

    job = job_manager.get_job(job_id)
    if not job:
        return jsonify({
            "success": False,
            "data": None,
            "message": f"Job '{job_id}' not found.",
            "error": "Not found",
        }), 404

    return jsonify({
        "success": True,
        "data": job,
        "message": f"Job '{job_id}' status: {job['status']}",
        "error": None,
    }), 200


# --- Mode A: Remote Gateway REST APIs ---

@app.route("/api/gateway/status", methods=["GET"])
def api_gateway_status():
    """Query live status of the Remote Cyber-Deception Gateway."""
    status = get_gateway_status()
    return jsonify({
        "success": True,
        "data": status,
        "message": f"Gateway is currently {'RUNNING' if status.get('running') else 'STOPPED'}.",
        "error": None,
    }), 200


@app.route("/api/gateway/start", methods=["POST"])
def api_gateway_start():
    """Start the Remote Cyber-Deception Gateway daemon."""
    ok, output, rc = run_cli_script(["bash", "gateway/manage.sh", "start"])
    status = get_gateway_status()
    if not ok and not status.get("running"):
        return jsonify({
            "success": False,
            "data": status,
            "message": "Failed to start deception gateway.",
            "error": output,
        }), 500

    return jsonify({
        "success": True,
        "data": status,
        "message": "Remote Cyber-Deception Gateway started successfully on port 2222.",
        "error": None,
    }), 200


@app.route("/api/gateway/stop", methods=["POST"])
def api_gateway_stop():
    """Stop the Remote Cyber-Deception Gateway daemon."""
    ok, output, rc = run_cli_script(["bash", "gateway/manage.sh", "stop"])
    status = get_gateway_status()
    return jsonify({
        "success": True,
        "data": status,
        "message": "Remote Cyber-Deception Gateway stopped.",
        "error": None,
    }), 200


@app.route("/api/gateway/restart", methods=["POST"])
def api_gateway_restart():
    """Restart the Remote Cyber-Deception Gateway daemon."""
    ok, output, rc = run_cli_script(["bash", "gateway/manage.sh", "restart"])
    status = get_gateway_status()
    return jsonify({
        "success": status.get("running", False),
        "data": status,
        "message": "Remote Cyber-Deception Gateway restarted.",
        "error": output if not status.get("running") else None,
    }), 200


@app.route("/api/gateway/sessions", methods=["GET"])
def api_gateway_sessions():
    """List all remote deception SSH sessions."""
    sessions = get_gateway_sessions()
    return jsonify({
        "success": True,
        "data": {
            "sessions": sessions,
            "total": len(sessions),
        },
        "message": f"Retrieved {len(sessions)} remote deception sessions.",
        "error": None,
    }), 200


@app.route("/api/gateway/events", methods=["GET"])
def api_gateway_events():
    """List recent remote deception command and canary events."""
    limit = request.args.get("limit", 50, type=int)
    events = get_gateway_events(limit=limit)
    return jsonify({
        "success": True,
        "data": {
            "events": events,
            "total": len(events),
        },
        "message": f"Retrieved {len(events)} remote gateway events.",
        "error": None,
    }), 200


# --- Decoys, Decisions, Analytics & Settings APIs ---

@app.route("/api/decoys", methods=["GET"])
def api_decoys():
    """List all deployed decoys across active and past sessions."""
    decoys = get_all_decoys_activity()
    return jsonify({
        "success": True,
        "data": {"decoys": decoys, "total": len(decoys)},
        "message": f"Retrieved {len(decoys)} decoys.",
        "error": None,
    }), 200


@app.route("/api/decisions", methods=["GET"])
def api_decisions():
    """List policy adaptation decisions across the platform."""
    limit = request.args.get("limit", 100, type=int)
    decisions = get_all_policy_decisions(limit=limit)
    return jsonify({
        "success": True,
        "data": {"decisions": decisions, "total": len(decisions)},
        "message": f"Retrieved {len(decisions)} policy decisions.",
        "error": None,
    }), 200


@app.route("/api/analytics", methods=["GET"])
def api_analytics():
    """Retrieve summarized cross-arm metrics and comparative statistics."""
    analytics = get_analytics_summary()
    return jsonify({
        "success": True,
        "data": analytics,
        "message": "Analytics summary retrieved successfully.",
        "error": None,
    }), 200


@app.route("/api/settings", methods=["GET"])
def api_settings():
    """Read-only configuration summary endpoint (no secrets exposed)."""
    settings = get_settings()
    return jsonify({
        "success": True,
        "data": settings,
        "message": "Read-only configuration settings retrieved.",
        "error": None,
    }), 200


@app.route("/api/demo", methods=["POST"])
def api_run_demo():
    """Localhost-only shortcut to replay examples/demo_session.jsonl via core/replay.sh."""
    ok, output, _rc = run_cli_script(["bash", "core/replay.sh", "examples/demo_session.jsonl"], timeout=30)
    if not ok:
        return jsonify({
            "success": False,
            "data": None,
            "message": "Demo replay failed.",
            "error": output,
        }), 500
    sessions = get_sessions()
    latest_id = sessions[0]["session_id"] if sessions else None
    return jsonify({
        "success": True,
        "data": {"session_id": latest_id, "output": output},
        "message": f"Demo replay completed ({latest_id or 'ready'}).",
        "error": None,
    }), 201


@app.route("/api/session/<session_id>/report", methods=["GET"])
def api_session_report(session_id):
    """Generate and download a session incident report (md or html) using core/report.sh."""
    if not validate_id(session_id):
        return jsonify({"success": False, "data": None, "message": "Invalid session ID.", "error": "Validation failed"}), 400
    fmt = (request.args.get("format") or "md").lower()
    if fmt not in ("md", "html"):
        return jsonify({"success": False, "data": None, "message": "Invalid format.", "error": "Allowed: md, html"}), 400
    home = get_mirage_home()
    s_dir = os.path.join(home, "runtime", "sessions", session_id)
    if not os.path.isdir(s_dir):
        return jsonify({"success": False, "data": None, "message": f"Session '{session_id}' not found.", "error": "Not found"}), 404

    ok, output, _rc = run_cli_script(["bash", "core/report.sh", session_id, "--format", fmt], timeout=20)
    target_path = os.path.join(s_dir, f"report.{fmt}")
    if not ok or not os.path.isfile(target_path):
        return jsonify({"success": False, "data": None, "message": "Report generation failed.", "error": output}), 500

    mime = "text/markdown" if fmt == "md" else "text/html"
    return send_file(target_path, mimetype=mime, as_attachment=True, download_name=f"{session_id}_report.{fmt}")


@app.route("/api/session/<session_id>/iocs", methods=["GET"])
def api_session_iocs(session_id):
    """Export session IOCs (json or csv) using core/iocs.sh."""
    if not validate_id(session_id):
        return jsonify({"success": False, "data": None, "message": "Invalid session ID.", "error": "Validation failed"}), 400
    fmt = (request.args.get("format") or "json").lower()
    if fmt not in ("json", "csv"):
        return jsonify({"success": False, "data": None, "message": "Invalid format.", "error": "Allowed: json, csv"}), 400
    home = get_mirage_home()
    s_dir = os.path.join(home, "runtime", "sessions", session_id)
    if not os.path.isdir(s_dir):
        return jsonify({"success": False, "data": None, "message": f"Session '{session_id}' not found.", "error": "Not found"}), 404

    ok, output, _rc = run_cli_script(["bash", "core/iocs.sh", session_id, "--format", fmt], timeout=20)
    if not ok:
        return jsonify({"success": False, "data": None, "message": "IOC export failed.", "error": output}), 500

    mime = "application/json" if fmt == "json" else "text/csv"
    return Response(
        output + ("\n" if output and not output.endswith("\n") else ""),
        mimetype=mime,
        headers={"Content-Disposition": f'attachment; filename="{session_id}_iocs.{fmt}"'},
    )


# ---------------------------------------------------------------------------
# Error Handlers
# ---------------------------------------------------------------------------
@app.errorhandler(400)
def bad_request(error):
    if request.path.startswith("/api/"):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Bad Request",
            "error": str(error),
        }), 400
    return render_template("errors/400.html", error=error), 400


@app.errorhandler(404)
def not_found(error):
    if request.path.startswith("/api/"):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Target artifact not found",
            "error": str(error),
        }), 404
    return render_template("errors/404.html", error=error), 404


@app.errorhandler(500)
def server_error(error):
    if request.path.startswith("/api/"):
        return jsonify({
            "success": False,
            "data": None,
            "message": "Internal server error occurred",
            "error": str(error),
        }), 500
    return render_template("errors/500.html", error=error), 500


# ---------------------------------------------------------------------------
# Main Execution Entry Point
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="MIRAGE v3 Cyber-Deception Web Dashboard")
    parser.add_argument(
        "--host",
        default=os.environ.get("MIRAGE_HOST", "127.0.0.1"),
        help="Host to bind (default: 127.0.0.1)",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=int(os.environ.get("MIRAGE_PORT", 5000)),
        help="Port to listen on (default: 5000)",
    )
    parser.add_argument(
        "--debug",
        action="store_true",
        default=False,
        help="Run Flask in debug mode (development only)",
    )
    args = parser.parse_args()

    if args.host not in ("127.0.0.1", "localhost"):
        print(f"[!] WARNING: Binding to external host '{args.host}'. Localhost (127.0.0.1) is recommended.")

    print("=================================================================")
    print("         MIRAGE Cyber-Deception & Attacker Intelligence          ")
    print("=================================================================")
    print("[*] Authoritative Pipeline: Bash/POSIX (events -> engine -> policy -> deception)")
    print(f"[*] Dashboard Interface: http://{args.host}:{args.port}")
    print("[*] Remote SSH Gateway: Port 2222 (In-Memory Synthetic Filesystem)")
    print("=================================================================")

    app.run(host=args.host, port=args.port, debug=args.debug)


if __name__ == "__main__":
    main()
