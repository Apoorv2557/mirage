#!/usr/bin/env python3
"""
tests/unit/test_dashboard.py — Unit tests for MIRAGE dashboard foundation (Checkpoint 3.1)
Tests routes, API endpoints, security headers, input validation, and empty states.
"""

import json
import os
import shutil
import sys
import tempfile
import unittest

# Ensure dashboard is importable
TEST_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(TEST_DIR, "../.."))
DASHBOARD_DIR = os.path.join(MIRAGE_HOME, "dashboard")
sys.path.insert(0, DASHBOARD_DIR)

from app import app
from queries import (
    get_experiment_detail,
    get_experiments,
    get_health_status,
    get_session_detail,
    get_sessions,
    validate_id,
)


class TestDashboardFoundation(unittest.TestCase):
    def setUp(self):
        self.app = app
        self.app.config["TESTING"] = True
        self.client = self.app.test_client()

    def test_01_identifier_validation(self):
        """Verify strict regex validation against path traversal and special chars."""
        # Valid identifiers
        self.assertTrue(validate_id("s-20261017-1001-adaptive"))
        self.assertTrue(validate_id("exp_matrix_01"))
        self.assertTrue(validate_id("run-01"))
        self.assertTrue(validate_id("valid.id_123"))

        # Invalid / dangerous identifiers
        self.assertFalse(validate_id("../../../etc/passwd"))
        self.assertFalse(validate_id("session/child"))
        self.assertFalse(validate_id("session\\child"))
        self.assertFalse(validate_id("test;rm -rf /"))
        self.assertFalse(validate_id("test`whoami`"))
        self.assertFalse(validate_id("test$(whoami)"))
        self.assertFalse(validate_id(""))
        self.assertFalse(validate_id(None))

    def test_02_health_api_schema(self):
        """Verify /api/health returns 200 and complies with health schema."""
        resp = self.client.get("/api/health")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.content_type, "application/json")

        body = json.loads(resp.data)
        self.assertTrue(body.get("success", True))
        data = body.get("data", body)
        self.assertIn("status", data)
        self.assertIn("version", data)
        self.assertIn("dependencies", data)
        self.assertIn("directories", data)
        self.assertIn("counts", data)

        # Check required dependencies
        req = data["dependencies"]["required"]
        for tool in ["bash", "jq", "gawk", "sed", "grep"]:
            self.assertIn(tool, req)
            self.assertTrue(req[tool]["present"], f"Tool {tool} must be present")

        # Status must be healthy
        self.assertEqual(data["status"], "healthy")

    def test_03_security_headers(self):
        """Verify HTTP defense-in-depth security response headers."""
        resp = self.client.get("/api/health")
        headers = resp.headers

        self.assertEqual(headers.get("X-Content-Type-Options"), "nosniff")
        self.assertEqual(headers.get("X-Frame-Options"), "SAMEORIGIN")
        self.assertIn("Content-Security-Policy", headers)
        self.assertIn("default-src 'self'", headers["Content-Security-Policy"])

    def test_04_html_navigation_routes(self):
        """Verify all 7 primary navigation views render with 200 OK even with empty data."""
        temp_home = tempfile.mkdtemp(prefix="mirage_empty_dash_")
        old_home = os.environ.get("MIRAGE_HOME")
        os.environ["MIRAGE_HOME"] = temp_home
        try:
            routes = ["/", "/overview", "/sessions", "/attackers", "/operate", "/research", "/system"]
            for r in routes:
                resp = self.client.get(r)
                self.assertEqual(resp.status_code, 200, f"Empty-state route {r} should return 200")
                self.assertIn(b"MIRAGE", resp.data)
                self.assertNotIn(b"fonts.googleapis.com", resp.data)
        finally:
            shutil.rmtree(temp_home, ignore_errors=True)
            if old_home:
                os.environ["MIRAGE_HOME"] = old_home
            else:
                os.environ.pop("MIRAGE_HOME", None)

    def test_05_path_traversal_rejection(self):
        """Verify malicious path traversal requests are safely rejected."""
        # Route parameters with traversal attempts or invalid characters return 400
        resp = self.client.get("/session/..test..passwd")
        self.assertEqual(resp.status_code, 400)

        resp = self.client.get("/session/invalid!id@injection")
        self.assertEqual(resp.status_code, 400)

        resp = self.client.get("/experiment/..test..passwd")
        self.assertEqual(resp.status_code, 400)

        # API routes return 400 with JSON error payload
        resp = self.client.get("/api/session/..test..passwd")
        self.assertEqual(resp.status_code, 400)
        data = json.loads(resp.data)
        self.assertIn("error", data)

        resp = self.client.get("/api/experiment/..test..passwd")
        self.assertEqual(resp.status_code, 400)
        data = json.loads(resp.data)
        self.assertIn("error", data)

        # Path traversal with raw slashes is blocked by routing (404/400) and never leaks files
        resp = self.client.get("/session/../../etc/passwd")
        self.assertIn(resp.status_code, [400, 404])
        self.assertNotIn(b"root:x:0:0", resp.data)

    def test_06_nonexistent_artifact_404(self):
        """Verify valid but nonexistent session or experiment returns clean 404."""
        resp = self.client.get("/session/s-nonexistent-session-9999")
        self.assertEqual(resp.status_code, 404)

        resp = self.client.get("/api/session/s-nonexistent-session-9999")
        self.assertEqual(resp.status_code, 404)

        resp = self.client.get("/experiment/exp-nonexistent-9999")
        self.assertEqual(resp.status_code, 404)

        resp = self.client.get("/api/experiment/exp-nonexistent-9999")
        self.assertEqual(resp.status_code, 404)

    def test_07_empty_state_handling(self):
        """Verify empty state cleanly displays when 0 sessions or experiments exist."""
        for route in ("/overview", "/sessions", "/attackers", "/operate", "/research", "/system"):
            resp = self.client.get(route)
            self.assertEqual(resp.status_code, 200)

    def test_08_mock_session_inspection(self):
        """Create a mock session and verify detailed telemetry parsing and rendering."""
        temp_home = tempfile.mkdtemp(prefix="mirage_test_home_")
        old_home = os.environ.get("MIRAGE_HOME")
        os.environ["MIRAGE_HOME"] = temp_home

        try:
            sess_id = "s-mock-unit-01"
            sess_dir = os.path.join(temp_home, "runtime", "sessions", sess_id)
            os.makedirs(sess_dir, exist_ok=True)

            # Write settings.json
            with open(os.path.join(sess_dir, "settings.json"), "w") as f:
                json.dump({
                    "session_id": sess_id,
                    "arm": "ai_adaptive",
                    "status": "active",
                    "created_at": "2026-11-12T01:00:00Z"
                }, f)

            # Write state.json
            with open(os.path.join(sess_dir, "state.json"), "w") as f:
                json.dump({
                    "risk_score": 65,
                    "risk_level": "high",
                    "stage": "discovery",
                    "stages": ["recon", "discovery"],
                    "interest": {"credentials": 45.0, "recon": 55.0},
                    "top": ["recon", "credentials"]
                }, f)

            # Write decoys.tsv
            with open(os.path.join(sess_dir, "decoys.tsv"), "w") as f:
                f.write("dcy-001\treq-01\tcredentials\tCredentials/pass.txt\tTOKEN-01\t2026-11-12T01:00:05Z\n")

            # Write decisions.jsonl with AI advisor
            with open(os.path.join(sess_dir, "decisions.jsonl"), "w") as f:
                f.write(json.dumps({
                    "request_id": "req-01",
                    "action": "generate",
                    "category": "credentials",
                    "policy_rule": "risk_threshold",
                    "risk_score": 65,
                    "reason": "AI recommendation",
                    "ai_advisor": {
                        "status": "success",
                        "fallback_used": False,
                        "effective_strategy": "ai_recommended",
                        "confidence": 0.88
                    }
                }) + "\n")

            # Test queries
            detail = get_session_detail(sess_id)
            self.assertIsNotNone(detail)
            self.assertEqual(detail["session_id"], sess_id)
            self.assertEqual(detail["state"]["risk_score"], 65)
            self.assertEqual(len(detail["decoys"]), 1)
            self.assertEqual(detail["ai_advisor_summary"]["recommendations"], 1)

            # Test HTML view
            resp = self.client.get(f"/session/{sess_id}")
            self.assertEqual(resp.status_code, 200)
            self.assertIn(sess_id.encode(), resp.data)
            self.assertIn(b"65/100", resp.data)
            self.assertIn(b"Credentials/pass.txt", resp.data)
            self.assertIn(b"risk_threshold", resp.data)

            # Test API view
            api_resp = self.client.get(f"/api/session/{sess_id}")
            self.assertEqual(api_resp.status_code, 200)
            api_data = json.loads(api_resp.data)
            sess_data = api_data.get("data", api_data)
            self.assertEqual(sess_data["session_id"], sess_id)
            self.assertEqual(sess_data["decoys"][0]["decoy_id"], "dcy-001")

        finally:
            shutil.rmtree(temp_home, ignore_errors=True)
            if old_home:
                os.environ["MIRAGE_HOME"] = old_home
            else:
                os.environ.pop("MIRAGE_HOME", None)


if __name__ == "__main__":
    unittest.main()
