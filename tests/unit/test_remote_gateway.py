#!/usr/bin/env python3
"""
tests/unit/test_remote_gateway.py — Unit Tests for MIRAGE v3 Remote Cyber-Deception Gateway
"""

import json
import os
import shutil
import sys
import tempfile
import unittest

# Ensure mirage root is on sys.path
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(SCRIPT_DIR, "../.."))
sys.path.insert(0, MIRAGE_HOME)

from gateway.events import RemoteEventLogger
from gateway.synthetic_fs import SyntheticFilesystem
from gateway.shell import SyntheticShell


class TestRemoteGatewayUnit(unittest.TestCase):
    def setUp(self):
        self.test_dir = tempfile.mkdtemp(prefix="mirage_test_gw_")
        self.logger = RemoteEventLogger("s-rem-test-01", "127.0.0.1", mirage_home=self.test_dir)
        self.fs = SyntheticFilesystem(
            session_id="s-rem-test-01",
            env_root=self.logger.env_root,
            registry_file=self.logger.registry_file,
        )
        self.shell = SyntheticShell(
            username="admin",
            session_id="s-rem-test-01",
            fs=self.fs,
            logger=self.logger,
            remote_ip="127.0.0.1"
        )

    def tearDown(self):
        shutil.rmtree(self.test_dir, ignore_errors=True)

    def test_01_synthetic_fs_initialization(self):
        """Verify in-memory virtual filesystem contains required folders and files."""
        self.assertTrue(self.fs.is_directory("/home/admin"))
        content, node = self.fs.read_file("/home/admin/notes.txt")
        self.assertIsNotNone(node)
        self.assertIn("Pinnacle", content)
        self.assertTrue(self.fs.is_directory("/Database"))
        self.assertTrue(self.fs.is_directory("/Backups"))
        self.assertTrue(self.fs.is_directory("/Config"))
        self.assertTrue(self.fs.is_directory("/Logs"))

    def test_02_path_traversal_containment(self):
        """Verify canonicalization prevents path traversal attacks."""
        resolved = self.fs.canonicalize("../../etc/shadow")
        self.assertEqual(resolved, "/etc/shadow")
        content, node = self.fs.read_file("../../etc/passwd")
        self.assertIsNone(node)
        self.assertIsNone(content)

    def test_03_canary_tokens_generation(self):
        """Verify canary tokens use MIRAGE- prefix and are recorded."""
        self.assertGreater(len(self.fs.canary_tokens), 0)
        canary_token, canary_path = next(iter(self.fs.canary_tokens.items()))
        self.assertTrue(canary_token.startswith("MIRAGE-"))
        self.assertNotIn("cnry-rem-", canary_token)
        content, node = self.fs.read_file(canary_path)
        self.assertIsNotNone(node)
        self.assertIsNotNone(node.canary_token)

    def test_04_synthetic_shell_commands(self):
        """Verify synthetic shell commands execute as expected in virtual memory."""
        out = self.shell.execute_line("whoami")
        self.assertIn("admin", out)

        out = self.shell.execute_line("pwd")
        self.assertIn("/home/admin", out)

        out = self.shell.execute_line("ls")
        self.assertIn("notes.txt", out)

        out = self.shell.execute_line("cat notes.txt")
        self.assertIn("Pinnacle", out)

        out = self.shell.execute_line("sudo -l")
        self.assertIn("(ALL : ALL)", out)

    def test_05_pipeline_decoy_loading_and_adaptation(self):
        """Verify gateway receives adaptive decoys from Bash pipeline controller."""
        # Trigger credential interest through normal shell exploration
        self.shell.execute_line("grep -ril password /home/admin/Credentials/credentials.txt")
        self.shell.execute_line("cat /home/admin/Credentials/credentials.txt")

        decisions_file = os.path.join(self.test_dir, "runtime", "sessions", "s-rem-test-01", "decisions.jsonl")
        self.assertTrue(os.path.isfile(decisions_file))
        with open(decisions_file, "r", encoding="utf-8") as f:
            decisions = [json.loads(line) for line in f if line.strip()]
        approved = [d for d in decisions if d.get("status") == "approved"]
        self.assertGreaterEqual(len(approved), 1)
        created = approved[0].get("result", {}).get("created", [])
        self.assertGreaterEqual(len(created), 1)

        # Verify subsequent ls inside synthetic shell sees pipeline-generated decoy
        ls_out = self.shell.execute_line("ls /home/admin/Credentials")
        decoy_name = os.path.basename(created[0]["path"])
        self.assertIn(decoy_name, ls_out)

    def test_06_structured_events_logging(self):
        """Verify Schema v1 JSONL events and engine state.json are produced by pipeline."""
        self.shell.execute_line("ls /Database")
        events_file = os.path.join(self.test_dir, "runtime", "sessions", "s-rem-test-01", "events.jsonl")
        state_file = os.path.join(self.test_dir, "runtime", "sessions", "s-rem-test-01", "state.json")
        self.assertTrue(os.path.isfile(events_file))
        self.assertTrue(os.path.isfile(state_file))
        with open(events_file, "r", encoding="utf-8") as f:
            lines = [json.loads(line) for line in f if line.strip()]
        gw_lines = [e for e in lines if e.get("source") == "remote_gateway"]
        self.assertGreater(len(gw_lines), 0)
        for ev in lines:
            self.assertEqual(ev.get("schema_version"), 1)
            self.assertEqual(ev.get("session_id"), "s-rem-test-01")
        with open(state_file, "r", encoding="utf-8") as sf:
            state = json.load(sf)
        self.assertIn("risk_score", state)


if __name__ == "__main__":
    unittest.main()
