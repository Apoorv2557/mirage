"""
gateway/events.py — Thin Event Bridge from SSH Gateway to MIRAGE Bash Pipeline.

Routes all remote attacker activity through core/session.sh and core/ingest.sh:
  events -> intelligence/engine.sh -> policy/controller.sh -> deception/generator.sh
Maps gateway activity onto Schema v1 event types without duplicating scoring,
rules, canary generation, or decoy placement inside Python.
Never logs plaintext passwords or sensitive credential inputs.
"""

import json
import os
import re
import subprocess
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional


PIPELINE_HOME = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

SCHEMA_V1_EVENT_TYPES = {
    "session_start",
    "file_access",
    "file_create",
    "file_modify",
    "file_delete",
    "command_exec",
    "decoy_generated",
    "canary_seen",
    "session_end",
}


def now_iso() -> str:
    """Return current UTC timestamp in strict ISO 8601 format."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sanitize_input(value: Any, max_len: int = 500) -> str:
    """Sanitize and bound user-controlled input strings."""
    if value is None:
        return ""
    s = str(value)
    clean = re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]", "", s)
    return clean[:max_len]


def _sanitize_metadata(metadata: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """Copy metadata and redact any password/secret fields."""
    if not metadata:
        return {}
    meta: Dict[str, Any] = {}
    for k, v in metadata.items():
        if k.lower() in {"password", "passwd", "secret", "auth_token"}:
            meta[k] = "[PROTECTED]"
        else:
            meta[k] = v
    return meta


def _map_to_schema_event(
    raw_event_type: str,
    resource: Optional[str],
    meta: Dict[str, Any],
    command: Optional[str],
    canary_id: Optional[str],
) -> Dict[str, Optional[str]]:
    """
    Map gateway activity onto the existing 9 Schema v1 event_type values.
    Returns dict with schema_type, command, resource, canary_id, gateway_event.
    """
    gw_event = raw_event_type
    cmd = sanitize_input(command, 500) if command else None
    res = sanitize_input(resource, 255) if resource else None
    cid = sanitize_input(canary_id, 64) if canary_id else sanitize_input(meta.get("canary_token"), 64) or None

    if raw_event_type == "remote_connect":
        schema_type = "session_start"
    elif raw_event_type == "remote_disconnect":
        schema_type = "session_end"
    elif raw_event_type == "auth_failure":
        schema_type = "command_exec"
        user = sanitize_input(meta.get("username") or "unknown", 64)
        cmd = cmd or f"ssh-auth-failed user={user}"
    elif raw_event_type == "auth_success":
        schema_type = "command_exec"
        user = sanitize_input(meta.get("username") or "guest", 64)
        cmd = cmd or f"ssh-auth-success user={user}"
    elif raw_event_type == "dir_access":
        schema_type = "file_access"
        if res and not res.endswith("/"):
            res = res + "/"
    elif raw_event_type == "credential_discovered":
        schema_type = "canary_seen" if cid else "file_access"
    elif raw_event_type in ("invalid_attempt", "unsupported_cmd"):
        schema_type = "command_exec"
        if not cmd:
            if raw_event_type == "unsupported_cmd":
                u_cmd = sanitize_input(meta.get("command") or "", 128)
                args = " ".join(str(a) for a in (meta.get("args") or []))
                cmd = sanitize_input(f"{u_cmd} {args}".strip(), 500) or None
            else:
                cmd = sanitize_input(meta.get("attempted_sudo") or res or raw_event_type, 500)
    elif raw_event_type in SCHEMA_V1_EVENT_TYPES:
        schema_type = raw_event_type
    else:
        schema_type = "command_exec"

    return {
        "schema_type": schema_type,
        "command": cmd,
        "resource": res,
        "canary_id": cid,
        "gateway_event": gw_event,
    }


class RemoteEventLogger:
    """
    Records remote SSH gateway events via MIRAGE core/ingest.sh and returns
    adaptive decoy creations returned by policy/controller.sh.
    """

    def __init__(self, session_id: str, remote_ip: str, mirage_home: Optional[str] = None):
        self.session_id = sanitize_input(session_id, 64)
        self.remote_ip = sanitize_input(remote_ip, 64)
        self.username: Optional[str] = None
        self.mirage_home = mirage_home or os.environ.get("MIRAGE_HOME", PIPELINE_HOME)
        self.runtime_root = os.path.join(self.mirage_home, "runtime")
        self.env_root = os.path.join(self.runtime_root, "environment")

        self.session_dir = os.path.join(self.runtime_root, "sessions", self.session_id)
        self.events_file = os.path.join(self.session_dir, "events.jsonl")
        self.registry_file = os.path.join(self.session_dir, "decoys.tsv")

        self.gateway_log_dir = os.path.join(self.runtime_root, "gateway")
        os.makedirs(self.gateway_log_dir, exist_ok=True)
        self.global_events_file = os.path.join(self.gateway_log_dir, "gateway_events.jsonl")

        self._init_session_files()

    def _subprocess_env(self) -> Dict[str, str]:
        """Build environment isolating runtime state under self.mirage_home."""
        env = os.environ.copy()
        env["MIRAGE_HOME"] = PIPELINE_HOME
        env["MIRAGE_RUNTIME"] = self.runtime_root
        env["MIRAGE_ENV_ROOT"] = self.env_root
        return env

    def _init_session_files(self):
        """Initialize the session through core/session.sh new adaptive."""
        os.makedirs(self.env_root, exist_ok=True)
        settings_file = os.path.join(self.session_dir, "settings.json")
        if not os.path.isfile(settings_file):
            session_script = os.path.join(PIPELINE_HOME, "core", "session.sh")
            if os.path.isfile(session_script):
                subprocess.run(
                    ["bash", session_script, "new", "adaptive", self.session_id],
                    env=self._subprocess_env(),
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                    check=False,
                )

        os.makedirs(self.session_dir, exist_ok=True)
        self._update_session_metadata({"source": "remote_gateway", "remote_ip": self.remote_ip, "status": "active"})

    def _update_session_metadata(self, patch: Dict[str, Any]):
        """Patch gateway context into session.json and settings.json."""
        for fname in ("settings.json", "session.json"):
            fpath = os.path.join(self.session_dir, fname)
            data: Dict[str, Any] = {
                "session_id": self.session_id,
                "arm": "adaptive",
                "status": "active",
                "created_at": now_iso(),
            }
            if os.path.isfile(fpath):
                try:
                    with open(fpath, "r", encoding="utf-8") as f:
                        loaded = json.load(f)
                        if isinstance(loaded, dict):
                            data.update(loaded)
                except Exception:
                    pass
            data.update(patch)
            try:
                with open(fpath, "w", encoding="utf-8") as f:
                    json.dump(data, f, indent=2)
            except Exception:
                pass

    def set_authenticated_user(self, username: str):
        """Record authenticated username in session metadata."""
        self.username = sanitize_input(username, 64)
        self._update_session_metadata({"user": self.username, "remote_ip": self.remote_ip, "source": "remote_gateway"})

    def _last_session_event(self) -> Optional[Dict[str, Any]]:
        """Read the latest normalized Schema v1 event written by ingest.sh."""
        if not os.path.isfile(self.events_file):
            return None
        try:
            with open(self.events_file, "r", encoding="utf-8") as f:
                last = None
                for line in f:
                    s = line.strip()
                    if s:
                        last = s
                if last:
                    return json.loads(last)
        except Exception:
            return None
        return None

    def _append_gateway_log(self, record: Dict[str, Any]):
        """Append normalized event snapshot to runtime/gateway/gateway_events.jsonl."""
        try:
            out = dict(record)
            out.setdefault("remote_address", self.remote_ip)
            with open(self.global_events_file, "a", encoding="utf-8") as f:
                f.write(json.dumps(out) + "\n")
        except Exception:
            pass

    def log_event(
        self,
        event_type: str,
        resource: Optional[str] = None,
        command_category: Optional[str] = None,
        outcome: str = "success",
        metadata: Optional[Dict[str, Any]] = None,
        command: Optional[str] = None,
        current_dir: Optional[str] = None,
        canary_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        """
        Forward raw gateway telemetry into core/ingest.sh and return any decoys
        created by policy/controller.sh.
        """
        meta = _sanitize_metadata(metadata)
        mapped = _map_to_schema_event(event_type, resource, meta, command, canary_id)

        user = sanitize_input(meta.get("username") or self.username or "", 64) or None
        detail: Dict[str, Any] = {
            "gateway_event": mapped["gateway_event"],
            "outcome": sanitize_input(outcome, 32),
            "remote_ip": self.remote_ip,
        }
        if meta:
            detail["metadata"] = meta

        raw_event: Dict[str, Any] = {
            "timestamp": now_iso(),
            "source": "remote_gateway",
            "type": mapped["schema_type"],
            "event_type": mapped["schema_type"],
            "detail": detail,
        }
        if mapped["command"]:
            raw_event["command"] = mapped["command"]
        if mapped["resource"]:
            raw_event["resource"] = mapped["resource"]
        if current_dir:
            raw_event["dir"] = sanitize_input(current_dir, 255)
        if user:
            raw_event["user"] = user
        if mapped["canary_id"]:
            raw_event["canary_id"] = mapped["canary_id"]

        decisions: List[Dict[str, Any]] = []
        created_decoys: List[Dict[str, Any]] = []

        ingest_script = os.path.join(PIPELINE_HOME, "core", "ingest.sh")
        if os.path.isfile(ingest_script):
            try:
                proc = subprocess.run(
                    ["bash", ingest_script, self.session_id],
                    input=json.dumps(raw_event) + "\n",
                    text=True,
                    capture_output=True,
                    env=self._subprocess_env(),
                    timeout=10,
                    check=False,
                )
                for line in (proc.stdout or "").splitlines():
                    s = line.strip()
                    if not s.startswith("{"):
                        continue
                    try:
                        dec = json.loads(s)
                        decisions.append(dec)
                        created = (dec.get("result") or {}).get("created") or []
                        if isinstance(created, list):
                            created_decoys.extend(created)
                    except Exception:
                        pass
            except Exception:
                pass

        norm_record = self._last_session_event() or raw_event
        self._append_gateway_log(norm_record)

        return {
            "event": norm_record,
            "decisions": decisions,
            "created_decoys": created_decoys,
        }

    def close_session(self):
        """End session via core/session.sh end and update metadata."""
        session_script = os.path.join(PIPELINE_HOME, "core", "session.sh")
        if os.path.isfile(session_script) and os.path.isdir(self.session_dir):
            try:
                subprocess.run(
                    ["bash", session_script, "end", self.session_id],
                    env=self._subprocess_env(),
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                    check=False,
                )
            except Exception:
                pass

        self._update_session_metadata({"status": "ended", "ended_at": now_iso()})
