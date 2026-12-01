#!/usr/bin/env python3
"""
scripts/capture_v3_screenshots.py — Capture Headless Browser Screenshots for MIRAGE v3 UI
"""

import os
import shutil
import subprocess
import sys
import time

MIRAGE_HOME = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ARTIFACT_DIR = "/home/ayushpyl/.gemini/antigravity/brain/1ed33a72-7529-4ae4-bc0e-e25c76d22313"
DOWNLOADS_DIR = os.path.expanduser("~/Downloads")

PAGES = [
    ("overview", "http://127.0.0.1:5055/overview", "screenshot_v3_overview.png"),
    ("gateway", "http://127.0.0.1:5055/gateway", "screenshot_v3_gateway.png"),
    ("protection", "http://127.0.0.1:5055/protection", "screenshot_v3_protection.png"),
    ("sessions", "http://127.0.0.1:5055/sessions", "screenshot_v3_sessions.png"),
    ("analytics", "http://127.0.0.1:5055/analytics", "screenshot_v3_analytics.png"),
]


def main():
    print("[*] Starting MIRAGE Dashboard test server on port 5055...")
    env = os.environ.copy()
    env["MIRAGE_PORT"] = "5055"
    env["MIRAGE_HOST"] = "127.0.0.1"

    proc = subprocess.Popen(
        [sys.executable, os.path.join(MIRAGE_HOME, "dashboard", "app.py"), "--port", "5055"],
        cwd=MIRAGE_HOME,
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )

    time.sleep(2)

    try:
        profile_dir = os.path.join(DOWNLOADS_DIR, ".ff_v3_profile")
        shutil.rmtree(profile_dir, ignore_errors=True)
        os.makedirs(profile_dir, exist_ok=True)

        for name, url, filename in PAGES:
            dl_path = os.path.join(DOWNLOADS_DIR, filename)
            art_path = os.path.join(ARTIFACT_DIR, filename)
            if os.path.exists(dl_path):
                os.remove(dl_path)

            print(f"[*] Capturing screenshot for '{name}' ({url})...")
            cmd = [
                "firefox",
                "-headless",
                "-profile", profile_dir,
                f"--screenshot={dl_path}",
                "--window-size=1280,850",
                url,
            ]
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
            if os.path.isfile(dl_path):
                shutil.copy2(dl_path, art_path)
                print(f"[+] Saved screenshot to: {art_path}")
            else:
                print(f"[-] Failed to capture screenshot for '{name}': {res.stderr}")

    finally:
        print("[*] Shutting down test server...")
        proc.terminate()
        proc.wait()


if __name__ == "__main__":
    main()
