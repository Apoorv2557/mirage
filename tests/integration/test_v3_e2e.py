#!/usr/bin/env python3
"""
tests/integration/test_v3_e2e.py — End-to-End Integration Tests for MIRAGE
Validates:
1. Remote Deception Gateway lifecycle, SSH client interaction, Bash pipeline integration & stop.
2. Dashboard REST APIs and navigation system.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

# Ensure mirage root and dashboard are on sys.path
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(SCRIPT_DIR, "../.."))
sys.path.insert(0, MIRAGE_HOME)
sys.path.insert(0, os.path.join(MIRAGE_HOME, "dashboard"))

import paramiko
from app import app


class TestMirageV3E2E(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = app.test_client()
        cls.mirage_home = MIRAGE_HOME

    def setUp(self):
        self.temp_dir = tempfile.mkdtemp(prefix="mirage_v3_e2e_")

    def tearDown(self):
        shutil.rmtree(self.temp_dir, ignore_errors=True)

    def test_01_gateway_ssh_e2e_lifecycle(self):
        """Test Gateway start, Paramiko SSH auth, Bash pipeline adaptation, and stop."""
        sessions_root = os.path.join(self.mirage_home, "runtime", "sessions")
        os.makedirs(sessions_root, exist_ok=True)
        before_sessions = set(os.listdir(sessions_root))

        # 1. Start gateway daemon
        start_res = subprocess.run(
            ["bash", "gateway/manage.sh", "start"],
            cwd=self.mirage_home,
            capture_output=True,
            text=True
        )
        self.assertEqual(start_res.returncode, 0, f"Gateway start failed: {start_res.stderr}")
        time.sleep(1)

        try:
            # 2. Connect via SSH client to 127.0.0.1:2222
            ssh = paramiko.SSHClient()
            ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
            ssh.connect("127.0.0.1", port=2222, username="admin", password="PinnacleAdmin2026!", timeout=5)

            # 3. Execute command 'whoami'
            stdin, stdout, stderr = ssh.exec_command("whoami")
            out = stdout.read().decode("utf-8").strip()
            self.assertEqual(out, "admin")

            # 4. Execute command 'pwd'
            stdin, stdout, stderr = ssh.exec_command("pwd")
            out = stdout.read().decode("utf-8").strip()
            self.assertEqual(out, "/home/admin")

            # 5. Execute command 'cat notes.txt'
            stdin, stdout, stderr = ssh.exec_command("cat notes.txt")
            out = stdout.read().decode("utf-8").strip()
            self.assertIn("Pinnacle", out)

            # 6. Test path traversal containment
            stdin, stdout, stderr = ssh.exec_command("cat ../../etc/passwd")
            out = stdout.read().decode("utf-8").strip()
            self.assertIn("No such file", out)

            # 7. Trigger credential interest and verify pipeline generates adaptive decoy visible via ls
            stdin, stdout, stderr = ssh.exec_command("cat /home/admin/Credentials/credentials.txt")
            _ = stdout.read().decode("utf-8")

            new_sessions = [s for s in os.listdir(sessions_root) if s not in before_sessions and s.startswith("s-rem-")]
            self.assertGreaterEqual(len(new_sessions), 1, "Expected new s-rem-* session directory")
            sid = sorted(new_sessions)[-1]

            sdir = os.path.join(sessions_root, sid)
            self.assertTrue(os.path.isfile(os.path.join(sdir, "events.jsonl")))
            self.assertTrue(os.path.isfile(os.path.join(sdir, "state.json")))
            self.assertTrue(os.path.isfile(os.path.join(sdir, "decisions.jsonl")))

            with open(os.path.join(sdir, "decisions.jsonl"), "r", encoding="utf-8") as df:
                decs = [json.loads(line) for line in df if line.strip()]
            approved = [d for d in decs if d.get("status") == "approved"]
            self.assertGreaterEqual(len(approved), 1, "Expected at least one approved pipeline decision")
            created_name = os.path.basename(approved[0]["result"]["created"][0]["path"])

            stdin, stdout, stderr = ssh.exec_command("ls /home/admin/Credentials")
            ls_out = stdout.read().decode("utf-8").strip()
            self.assertIn(created_name, ls_out)

            ssh.close()
        finally:
            # 8. Stop gateway daemon
            stop_res = subprocess.run(
                ["bash", "gateway/manage.sh", "stop"],
                cwd=self.mirage_home,
                capture_output=True,
                text=True
            )
            self.assertEqual(stop_res.returncode, 0)

    def test_02_dashboard_rest_apis(self):
        """Test core REST APIs return 200 OK and expected JSON envelope."""
        api_endpoints = [
            "/api/health",
            "/api/overview",
            "/api/sessions",
            "/api/gateway/status",
            "/api/gateway/sessions",
            "/api/gateway/events",
            "/api/decoys",
            "/api/decisions",
            "/api/analytics",
            "/api/settings",
            "/api/jobs",
        ]

        for endpoint in api_endpoints:
            resp = self.client.get(endpoint)
            self.assertEqual(resp.status_code, 200, f"API '{endpoint}' returned status {resp.status_code}")
            data = json.loads(resp.data)
            self.assertTrue(data.get("success"), f"API '{endpoint}' success flag was not True")
            self.assertIn("data", data)

    def test_03_dashboard_navigation_views(self):
        """Test all 7 dashboard HTML navigation views render with 200 OK."""
        views = [
            ("/", "MIRAGE"),
            ("/overview", "Active Sessions"),
            ("/sessions", "Recorded Sessions"),
            ("/attackers", "Remote Gateway Source IPs"),
            ("/operate", "Remote SSH Deception Gateway"),
            ("/research", "Research"),
            ("/system", "System Health"),
        ]

        for path, needle in views:
            resp = self.client.get(path)
            self.assertEqual(resp.status_code, 200, f"View '{path}' returned status {resp.status_code}")
            content = resp.data.decode("utf-8")
            self.assertIn(needle, content, f"View '{path}' did not contain expected text '{needle}'")
            # Verify security headers
            self.assertEqual(resp.headers.get("X-Content-Type-Options"), "nosniff")
            self.assertEqual(resp.headers.get("X-Frame-Options"), "SAMEORIGIN")


if __name__ == "__main__":
    unittest.main()
