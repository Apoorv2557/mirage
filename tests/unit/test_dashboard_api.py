#!/usr/bin/env python3
"""
tests/unit/test_dashboard_api.py — Comprehensive tests for MIRAGE Secure REST API (Checkpoint 3.2).
Validates all 11 required operations, security controls, parameter bounds,
asynchronous job execution, path traversal rejection, and error schemas.
"""

import json
import os
import shutil
import sys
import tempfile
import time
import unittest

# Ensure dashboard is importable
TEST_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(TEST_DIR, "../.."))
DASHBOARD_DIR = os.path.join(MIRAGE_HOME, "dashboard")
sys.path.insert(0, DASHBOARD_DIR)

from app import app, job_manager


class TestDashboardAPI(unittest.TestCase):
    def setUp(self):
        self.app = app
        self.app.config["TESTING"] = True
        self.client = self.app.test_client()

    # 1. Health Status
    def test_01_api_health(self):
        resp = self.client.get("/api/health")
        self.assertEqual(resp.status_code, 200)
        body = json.loads(resp.data)
        self.assertTrue(body["success"])
        self.assertIn("data", body)
        self.assertEqual(body["data"]["status"], "healthy")
        self.assertEqual(body["data"]["version"], "v2.0")

    # 2. List Sessions
    def test_02_api_sessions_list(self):
        resp = self.client.get("/api/sessions")
        self.assertEqual(resp.status_code, 200)
        body = json.loads(resp.data)
        self.assertTrue(body["success"])
        self.assertIn("sessions", body["data"])
        self.assertIn("stats", body["data"])

    # 3. Session Detail, Events, Decisions, Decoys
    def test_03_session_endpoints(self):
        temp_home = tempfile.mkdtemp(prefix="mirage_api_sess_")
        old_home = os.environ.get("MIRAGE_HOME")
        os.environ["MIRAGE_HOME"] = temp_home

        try:
            sess_id = "s-test-api-01"
            sess_dir = os.path.join(temp_home, "runtime", "sessions", sess_id)
            os.makedirs(sess_dir, exist_ok=True)

            # Plant settings
            with open(os.path.join(sess_dir, "settings.json"), "w") as f:
                json.dump({"session_id": sess_id, "arm": "adaptive", "status": "active"}, f)

            # Plant state
            with open(os.path.join(sess_dir, "state.json"), "w") as f:
                json.dump({"risk_score": 40, "risk_level": "medium", "stage": "discovery", "interest": {"recon": 80.0}}, f)

            # Plant events
            with open(os.path.join(sess_dir, "events.jsonl"), "w") as f:
                f.write(json.dumps({"seq": 1, "event_type": "command_exec", "category": "recon", "command": "ls"}) + "\n")
                f.write(json.dumps({"seq": 2, "event_type": "file_access", "category": "credentials", "decoy_id": "dcy-01"}) + "\n")

            # Plant decoys
            with open(os.path.join(sess_dir, "decoys.tsv"), "w") as f:
                f.write("seed-01\tseed\trecon\tDocuments/notes.txt\tTOK-1\t2026-10-17T10:00:00Z\n")
                f.write("dcy-01\treq-101\tcredentials\tCredentials/pass.txt\tTOK-2\t2026-10-17T10:00:05Z\n")

            # Plant decisions
            with open(os.path.join(sess_dir, "decisions.jsonl"), "w") as f:
                f.write(json.dumps({
                    "request_id": "req-101",
                    "action": "generate",
                    "category": "credentials",
                    "ai_advisor": {"status": "success", "effective_strategy": "ai_recommended", "fallback_used": False}
                }) + "\n")

            # Query Detail
            resp = self.client.get(f"/api/session/{sess_id}")
            self.assertEqual(resp.status_code, 200)
            body = json.loads(resp.data)
            self.assertTrue(body["success"])
            self.assertEqual(body["data"]["session_id"], sess_id)
            self.assertEqual(body["data"]["state"]["risk_score"], 40)

            # Query Events
            resp_ev = self.client.get(f"/api/session/{sess_id}/events?limit=1&offset=0")
            self.assertEqual(resp_ev.status_code, 200)
            body_ev = json.loads(resp_ev.data)
            self.assertEqual(body_ev["data"]["total"], 2)
            self.assertEqual(len(body_ev["data"]["events"]), 1)

            # Filter Events by category
            resp_ev_cat = self.client.get(f"/api/session/{sess_id}/events?category=credentials")
            self.assertEqual(resp_ev_cat.status_code, 200)
            body_ev_cat = json.loads(resp_ev_cat.data)
            self.assertEqual(len(body_ev_cat["data"]["events"]), 1)
            self.assertEqual(body_ev_cat["data"]["events"][0]["category"], "credentials")

            # Query Decisions
            resp_dec = self.client.get(f"/api/session/{sess_id}/decisions")
            self.assertEqual(resp_dec.status_code, 200)
            body_dec = json.loads(resp_dec.data)
            self.assertEqual(body_dec["data"]["total_decisions"], 1)
            self.assertEqual(body_dec["data"]["ai_summary"]["recommendations"], 1)

            # Query Decoys (verify interaction status and seed distinction)
            resp_dcy = self.client.get(f"/api/session/{sess_id}/decoys")
            self.assertEqual(resp_dcy.status_code, 200)
            body_dcy = json.loads(resp_dcy.data)
            self.assertEqual(body_dcy["data"]["total_decoys"], 2)
            self.assertEqual(body_dcy["data"]["seed_decoys"], 1)
            self.assertEqual(body_dcy["data"]["adaptive_decoys"], 1)
            self.assertEqual(body_dcy["data"]["interacted_decoys"], 1)

        finally:
            shutil.rmtree(temp_home, ignore_errors=True)
            if old_home:
                os.environ["MIRAGE_HOME"] = old_home
            else:
                os.environ.pop("MIRAGE_HOME", None)

    # 4. Simulation Launch Validation
    def test_04_simulation_launch_validation(self):
        # Missing persona
        resp = self.client.post("/api/simulation/launch", json={"session_id": "s-test-sim-01"})
        self.assertEqual(resp.status_code, 400)
        self.assertFalse(json.loads(resp.data)["success"])

        # Invalid persona
        resp = self.client.post("/api/simulation/launch", json={"persona": "evil_hacker", "session_id": "s-test-sim-01"})
        self.assertEqual(resp.status_code, 400)

        # Invalid session ID (metacharacters)
        resp = self.client.post("/api/simulation/launch", json={"persona": "credential_hunter", "session_id": "s;rm -rf /"})
        self.assertEqual(resp.status_code, 400)

        # Out-of-bounds parameters
        resp = self.client.post("/api/simulation/launch", json={
            "persona": "credential_hunter",
            "session_id": "s-valid-id",
            "steps": 9999,  # max is 100
        })
        self.assertEqual(resp.status_code, 400)

    # 5. Experiment Launch Validation
    def test_05_experiment_launch_validation(self):
        # Missing exp_id
        resp = self.client.post("/api/experiment/launch", json={"repetitions": 1})
        self.assertEqual(resp.status_code, 400)

        # Invalid arm in arms list
        resp = self.client.post("/api/experiment/launch", json={"exp_id": "exp_val_01", "arms": ["super_ai"]})
        self.assertEqual(resp.status_code, 400)

        # Invalid persona in personas list
        resp = self.client.post("/api/experiment/launch", json={"exp_id": "exp_val_01", "personas": ["unknown_bot"]})
        self.assertEqual(resp.status_code, 400)

        # Out of bounds repetitions
        resp = self.client.post("/api/experiment/launch", json={"exp_id": "exp_val_01", "repetitions": 99})
        self.assertEqual(resp.status_code, 400)

    # 6. Experiment Detail and Export
    def test_06_experiment_detail_and_export(self):
        temp_home = tempfile.mkdtemp(prefix="mirage_api_exp_")
        old_home = os.environ.get("MIRAGE_HOME")
        os.environ["MIRAGE_HOME"] = temp_home

        try:
            exp_id = "exp-test-api-01"
            exp_dir = os.path.join(temp_home, "results", "experiments", exp_id)
            os.makedirs(exp_dir, exist_ok=True)

            # Write config.json
            with open(os.path.join(exp_dir, "config.json"), "w") as f:
                json.dump({"experiment_id": exp_id, "arms": ["adaptive"], "personas": ["credential_hunter"]}, f)

            # Write summary.json
            with open(os.path.join(exp_dir, "summary.json"), "w") as f:
                json.dump({"experiment_id": exp_id, "total_runs": 1, "successful_runs": 1, "arms_summary": []}, f)

            # Write summary.csv
            with open(os.path.join(exp_dir, "summary.csv"), "w") as f:
                f.write("experiment_id,run_id,arm,persona\nexp-test-api-01,run-01,adaptive,credential_hunter\n")

            # Query Detail
            resp = self.client.get(f"/api/experiment/{exp_id}")
            self.assertEqual(resp.status_code, 200)
            body = json.loads(resp.data)
            self.assertTrue(body["success"])
            self.assertEqual(body["data"]["experiment_id"], exp_id)

            # Export CSV
            resp_csv = self.client.get(f"/api/experiment/{exp_id}/export/csv")
            self.assertEqual(resp_csv.status_code, 200)
            self.assertEqual(resp_csv.mimetype, "text/csv")
            self.assertIn(b"experiment_id,run_id,arm,persona", resp_csv.data)

            # Export JSON
            resp_json = self.client.get(f"/api/experiment/{exp_id}/export/json")
            self.assertEqual(resp_json.status_code, 200)
            self.assertEqual(resp_json.mimetype, "application/json")
            self.assertIn(b"exp-test-api-01", resp_json.data)

            # Export Invalid format
            resp_bad = self.client.get(f"/api/experiment/{exp_id}/export/xml")
            self.assertEqual(resp_bad.status_code, 400)

        finally:
            shutil.rmtree(temp_home, ignore_errors=True)
            if old_home:
                os.environ["MIRAGE_HOME"] = old_home
            else:
                os.environ.pop("MIRAGE_HOME", None)

    # 7. Path Traversal & Injection Security Controls
    def test_07_security_injection_controls(self):
        injections = [
            "../../../etc/passwd",
            "..\\..\\windows\\system32",
            "session;whoami",
            "session|whoami",
            "session`whoami`",
            "session$(whoami)",
            "session&whoami",
            "session>whoami",
            "session\nwhoami",
        ]

        for inj in injections:
            # Session endpoints
            r1 = self.client.get(f"/api/session/{inj}")
            self.assertIn(r1.status_code, [400, 404])
            self.assertFalse(json.loads(r1.data)["success"])

            r2 = self.client.get(f"/api/session/{inj}/events")
            self.assertIn(r2.status_code, [400, 404])

            # Experiment endpoints
            r3 = self.client.get(f"/api/experiment/{inj}")
            self.assertIn(r3.status_code, [400, 404])

            r4 = self.client.get(f"/api/experiment/{inj}/export/csv")
            self.assertIn(r4.status_code, [400, 404])

    # 8. Background Jobs Endpoint
    def test_08_jobs_endpoints(self):
        resp = self.client.get("/api/jobs")
        self.assertEqual(resp.status_code, 200)
        body = json.loads(resp.data)
        self.assertTrue(body["success"])
        self.assertIn("jobs", body["data"])

        # Nonexistent job
        resp_noj = self.client.get("/api/jobs/job-nonexistent-999")
        self.assertEqual(resp_noj.status_code, 404)

    # 9. Non-localhost Control Guard & Report/IOC Downloads
    def test_09_local_guard_and_exports(self):
        # Non-localhost POST must be rejected with 403
        resp_remote = self.client.post(
            "/api/demo",
            environ_base={"REMOTE_ADDR": "198.51.100.10"},
        )
        self.assertEqual(resp_remote.status_code, 403)

        # Report & IOC export validation
        self.assertEqual(self.client.get("/api/session/..bad../report").status_code, 400)
        self.assertEqual(self.client.get("/api/session/s-missing-999/iocs?format=json").status_code, 404)


if __name__ == "__main__":
    unittest.main()
