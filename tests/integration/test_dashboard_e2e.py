#!/usr/bin/env python3
"""
tests/integration/test_dashboard_e2e.py — End-to-End Integration and Security Tests.
Validates complete asynchronous workflows via the REST API:
1. End-to-end synthetic attacker simulation and session lifecycle
2. End-to-end 4-arm experiment execution, metric summarization, and data export
3. Security boundary enforcement (injection attacks, path traversal, ID bounds)
4. Full HTML dashboard views rendering
"""

import json
import os
import shutil
import sys
import time
import unittest

# Ensure dashboard modules are importable
TEST_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(TEST_DIR, "../.."))
DASHBOARD_DIR = os.path.join(MIRAGE_HOME, "dashboard")
sys.path.insert(0, DASHBOARD_DIR)

from app import app, job_manager


class TestDashboardE2E(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mirage_home = MIRAGE_HOME
        cls.sim_session_id = "sess_e2e_sim_test"
        cls.exp_id = "exp_e2e_run_test"
        cls._cleanup()

    @classmethod
    def tearDownClass(cls):
        cls._cleanup()

    @classmethod
    def _cleanup(cls):
        # Remove test session directory if it exists
        sess_dir = os.path.join(cls.mirage_home, "runtime", "sessions", cls.sim_session_id)
        if os.path.exists(sess_dir):
            shutil.rmtree(sess_dir, ignore_errors=True)

        # Remove any session matching s-run-<exp_id>-*
        sessions_root = os.path.join(cls.mirage_home, "runtime", "sessions")
        if os.path.exists(sessions_root):
            for d in os.listdir(sessions_root):
                if d.startswith(f"s-run-{cls.exp_id}-"):
                    shutil.rmtree(os.path.join(sessions_root, d), ignore_errors=True)

        # Remove test experiment directory if it exists
        exp_dir = os.path.join(cls.mirage_home, "results", "experiments", cls.exp_id)
        if os.path.exists(exp_dir):
            shutil.rmtree(exp_dir, ignore_errors=True)

    def setUp(self):
        self.app = app
        self.app.config["TESTING"] = True
        self.client = self.app.test_client()

    def _poll_job(self, job_id, timeout_sec=30, interval_sec=0.5):
        """Poll job until completed or failed."""
        start_time = time.time()
        while time.time() - start_time < timeout_sec:
            resp = self.client.get(f"/api/jobs/{job_id}")
            self.assertEqual(resp.status_code, 200)
            data = resp.get_json()
            self.assertTrue(data["success"])
            job_record = data["data"]
            if job_record["status"] in ("completed", "failed", "timed_out"):
                return job_record
            time.sleep(interval_sec)
        self.fail(f"Job {job_id} did not finish within {timeout_sec} seconds")

    # -------------------------------------------------------------------------
    # 1. Complete Simulation End-to-End Lifecycle
    # -------------------------------------------------------------------------
    def test_01_simulation_e2e_lifecycle(self):
        """Test launching simulation, async execution, event generation, and termination."""
        # 1. Launch simulation via API
        payload = {
            "session_id": self.sim_session_id,
            "persona": "credential_hunter",
            "arm": "adaptive",
            "steps": 4,
            "seed": 1001,
            "delay": 0,
        }
        resp = self.client.post("/api/simulate", json=payload)
        self.assertEqual(resp.status_code, 201)
        res_json = resp.get_json()
        self.assertTrue(res_json["success"])
        job_id = res_json["data"]["job_id"]
        self.assertTrue(job_id.startswith("job-sim-"))

        # 2. Wait for completion
        job = self._poll_job(job_id, timeout_sec=25)
        self.assertEqual(job["status"], "completed", f"Job failed with output: {job.get('recent_output')}")
        self.assertEqual(job["exit_code"], 0)

        # 3. Verify session was created and listed
        list_resp = self.client.get("/api/sessions")
        self.assertEqual(list_resp.status_code, 200)
        list_data = list_resp.get_json()["data"]
        sess_ids = [s["session_id"] for s in list_data["sessions"]]
        self.assertIn(self.sim_session_id, sess_ids)

        # 4. Verify session details and state
        detail_resp = self.client.get(f"/api/session/{self.sim_session_id}")
        self.assertEqual(detail_resp.status_code, 200)
        detail_data = detail_resp.get_json()["data"]
        self.assertEqual(detail_data["session_id"], self.sim_session_id)
        self.assertIn("state", detail_data)
        self.assertIn("risk_score", detail_data["state"])

        # 5. Verify events were recorded
        events_resp = self.client.get(f"/api/session/{self.sim_session_id}/events")
        self.assertEqual(events_resp.status_code, 200)
        ev_data = events_resp.get_json()["data"]
        self.assertGreaterEqual(ev_data["total"], 4)
        for ev in ev_data["events"]:
            self.assertIn("category", ev)
            self.assertIn("event_type", ev)

        # 6. Verify decoys inventory
        decoys_resp = self.client.get(f"/api/session/{self.sim_session_id}/decoys")
        self.assertEqual(decoys_resp.status_code, 200)
        decoys_data = decoys_resp.get_json()["data"]
        self.assertGreaterEqual(decoys_data["total_decoys"], 1)
        self.assertIn("seed_decoys", decoys_data)
        self.assertIn("adaptive_decoys", decoys_data)

        # 7. End session via API
        end_resp = self.client.post(f"/api/session/{self.sim_session_id}/end")
        self.assertEqual(end_resp.status_code, 200)
        end_data = end_resp.get_json()
        self.assertTrue(end_data["success"])
        self.assertEqual(end_data["data"]["status"], "ended")

    # -------------------------------------------------------------------------
    # 2. Complete Experiment End-to-End Lifecycle & Exports
    # -------------------------------------------------------------------------
    def test_02_experiment_e2e_lifecycle(self):
        """Test launching experiment, polling, metrics summary, and CSV/JSON exports."""
        payload = {
            "exp_id": self.exp_id,
            "arms": ["static_minimal"],
            "personas": ["credential_hunter"],
            "repetitions": 1,
            "steps": 3,
            "delay": 0,
            "seeds": [1001],
        }
        # 1. Launch experiment via API
        resp = self.client.post("/api/experiment", json=payload)
        self.assertEqual(resp.status_code, 201)
        res_json = resp.get_json()
        self.assertTrue(res_json["success"])
        job_id = res_json["data"]["job_id"]
        self.assertTrue(job_id.startswith("job-exp-"))

        # 2. Wait for completion
        job = self._poll_job(job_id, timeout_sec=30)
        self.assertEqual(job["status"], "completed", f"Experiment job failed: {job.get('recent_output')}")
        self.assertEqual(job["exit_code"], 0)

        # 3. Verify experiment appears in list
        exps_resp = self.client.get("/api/experiments")
        self.assertEqual(exps_resp.status_code, 200)
        exps_data = exps_resp.get_json()["data"]
        experiments_list = exps_data.get("experiments", exps_data) if isinstance(exps_data, dict) else exps_data
        found = any(e["experiment_id"] == self.exp_id for e in experiments_list)
        self.assertTrue(found, f"Experiment {self.exp_id} not found in experiments list")

        # 4. Verify summary endpoint
        summary_resp = self.client.get(f"/api/experiment/{self.exp_id}/summary")
        self.assertEqual(summary_resp.status_code, 200)
        summary_data = summary_resp.get_json()["data"]
        self.assertEqual(summary_data["experiment_id"], self.exp_id)
        self.assertEqual(summary_data["total_runs"], 1)
        self.assertIn("arms_summary", summary_data)
        self.assertEqual(len(summary_data["arms_summary"]), 1)
        self.assertEqual(summary_data["arms_summary"][0]["arm"], "static_minimal")

        # 5. Verify CSV export download
        csv_resp = self.client.get(f"/api/experiment/{self.exp_id}/export/csv")
        self.assertEqual(csv_resp.status_code, 200)
        self.assertEqual(csv_resp.mimetype, "text/csv")
        csv_text = csv_resp.data.decode("utf-8")
        self.assertIn("experiment_id", csv_text)
        self.assertIn(self.exp_id, csv_text)

        # 6. Verify JSON export download
        json_resp = self.client.get(f"/api/experiment/{self.exp_id}/export/json")
        self.assertEqual(json_resp.status_code, 200)
        self.assertEqual(json_resp.mimetype, "application/json")
        json_obj = json.loads(json_resp.data)
        self.assertEqual(json_obj["experiment_id"], self.exp_id)

    # -------------------------------------------------------------------------
    # 3. Security Boundary & Collision Controls
    # -------------------------------------------------------------------------
    def test_03_security_and_collision_controls(self):
        """Test path traversal rejection, injection attempts, bounds checking, and duplicate prevention."""
        # 1. Attempt duplicate experiment launch with existing exp_id -> must return 409 Conflict
        dup_payload = {
            "exp_id": self.exp_id,
            "arms": ["static_minimal"],
            "personas": ["credential_hunter"],
            "repetitions": 1,
            "steps": 2,
            "seeds": [1001],
        }
        dup_resp = self.client.post("/api/experiment", json=dup_payload)
        self.assertEqual(dup_resp.status_code, 409)
        self.assertFalse(dup_resp.get_json()["success"])

        # 2. Path traversal attack patterns in session routes
        traversals = [
            "../../../etc/passwd",
            "..\\..\\windows\\system32",
            "../runtime",
            "sess_test/../../etc",
        ]
        for trav in traversals:
            r = self.client.get(f"/api/session/{trav}")
            self.assertIn(r.status_code, (400, 404))

        # 3. Command injection attack patterns in session IDs
        injections = [
            "sess;rm -rf /",
            "sess`id`",
            "sess$(whoami)",
            "sess|ls",
            "sess&&echo 1",
            "sess\ncat",
        ]
        for inj in injections:
            r = self.client.get(f"/api/session/{inj}")
            self.assertIn(r.status_code, (400, 404))

            # Also verify launch rejection with injection
            bad_sim = {
                "session_id": inj,
                "persona": "credential_hunter",
                "steps": 5,
            }
            r_post = self.client.post("/api/simulate", json=bad_sim)
            self.assertEqual(r_post.status_code, 400)

        # 4. Out-of-bounds numerical parameters
        invalid_numeric_sims = [
            {"session_id": "s-test-oob", "persona": "credential_hunter", "steps": -1},
            {"session_id": "s-test-oob", "persona": "credential_hunter", "steps": 500},
            {"session_id": "s-test-oob", "persona": "credential_hunter", "seed": -5},
            {"session_id": "s-test-oob", "persona": "credential_hunter", "seed": 9999999999999},
            {"session_id": "s-test-oob", "persona": "credential_hunter", "delay": -1},
        ]
        for bad_req in invalid_numeric_sims:
            r = self.client.post("/api/simulate", json=bad_req)
            self.assertEqual(r.status_code, 400)

    # -------------------------------------------------------------------------
    # 4. HTML Dashboard Views Rendering Integrity
    # -------------------------------------------------------------------------
    def test_04_html_views_rendering(self):
        """Test rendering of all 7 web interface views with live platform data."""
        views = [
            ("/", 200, "MIRAGE"),
            ("/overview", 200, "What MIRAGE Just Did"),
            ("/sessions", 200, "Recorded Sessions"),
            (f"/session/{self.sim_session_id}", 200, self.sim_session_id),
            ("/attackers", 200, "Session Profiles"),
            ("/operate", 200, "Remote SSH Deception Gateway"),
            ("/research", 200, "Experiment Runs"),
            (f"/experiment/{self.exp_id}", 200, self.exp_id),
            ("/system", 200, "Help &amp; Glossary"),
        ]

        for path, expected_status, text_needle in views:
            resp = self.client.get(path)
            self.assertEqual(
                resp.status_code,
                expected_status,
                f"View '{path}' returned status {resp.status_code}",
            )
            html_content = resp.data.decode("utf-8")
            self.assertIn(
                text_needle,
                html_content,
                f"Expected '{text_needle}' in response from '{path}'",
            )
            # Verify security headers are set
            self.assertEqual(resp.headers.get("X-Content-Type-Options"), "nosniff")
            self.assertEqual(resp.headers.get("X-Frame-Options"), "SAMEORIGIN")


if __name__ == "__main__":
    unittest.main()
