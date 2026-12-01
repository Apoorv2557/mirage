"""
gateway/daemon.py — Process lifecycle manager for MIRAGE Remote Gateway.

Supports:
  python3 -m gateway.daemon start [--host IP] [--port PORT] [--foreground]
  python3 -m gateway.daemon stop
  python3 -m gateway.daemon status
  python3 -m gateway.daemon diagnose
"""

import argparse
import os
import signal
import sys
import time
from typing import Optional

# Ensure package root on sys.path
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
MIRAGE_HOME = os.path.abspath(os.path.join(SCRIPT_DIR, ".."))
if MIRAGE_HOME not in sys.path:
    sys.path.insert(0, MIRAGE_HOME)

from gateway.server import GatewayServer

PID_FILE = os.path.join(MIRAGE_HOME, "runtime", "gateway", "gateway.pid")
LOG_FILE = os.path.join(MIRAGE_HOME, "runtime", "gateway", "gateway.log")


def get_pid() -> Optional[int]:
    """Read running gateway PID if active."""
    if os.path.exists(PID_FILE):
        try:
            with open(PID_FILE, "r", encoding="utf-8") as f:
                pid = int(f.read().strip())
            # Check if process is alive
            os.kill(pid, 0)
            return pid
        except (ProcessLookupError, ValueError):
            # Stale PID file
            try:
                os.remove(PID_FILE)
            except Exception:
                pass
        except PermissionError:
            return pid
    return None


def cmd_start(host: Optional[str], port: Optional[int], foreground: bool):
    """Start the gateway server in background or foreground."""
    existing_pid = get_pid()
    if existing_pid:
        print(f"[!] Gateway is already running with PID {existing_pid}")
        return 0

    os.makedirs(os.path.dirname(PID_FILE), exist_ok=True)

    if foreground:
        server = GatewayServer(mirage_home=MIRAGE_HOME, host=host, port=port)
        # Write PID
        with open(PID_FILE, "w", encoding="utf-8") as f:
            f.write(str(os.getpid()))

        def handle_signal(sig, frame):
            print("\n[*] Received shutdown signal.")
            server.stop()
            if os.path.exists(PID_FILE):
                os.remove(PID_FILE)
            sys.exit(0)

        signal.signal(signal.SIGINT, handle_signal)
        signal.signal(signal.SIGTERM, handle_signal)

        try:
            server.start()
        finally:
            if os.path.exists(PID_FILE):
                os.remove(PID_FILE)
        return 0

    # Daemonize (double-fork)
    pid = os.fork()
    if pid > 0:
        # Parent exits immediately
        print(f"[+] Launching MIRAGE Remote Deception Gateway in background...")
        # Wait up to 2 seconds for child to write PID
        for _ in range(20):
            time.sleep(0.1)
            child_pid = get_pid()
            if child_pid:
                print(f"[+] Gateway running (PID: {child_pid})")
                return 0
        return 0

    # First child
    os.setsid()
    pid2 = os.fork()
    if pid2 > 0:
        sys.exit(0)

    # Second child: redirect standard streams to log file
    sys.stdout.flush()
    sys.stderr.flush()
    with open(LOG_FILE, "a+", encoding="utf-8") as log_f:
        os.dup2(log_f.fileno(), sys.stdin.fileno())
        os.dup2(log_f.fileno(), sys.stdout.fileno())
        os.dup2(log_f.fileno(), sys.stderr.fileno())

    server = GatewayServer(mirage_home=MIRAGE_HOME, host=host, port=port)
    with open(PID_FILE, "w", encoding="utf-8") as f:
        f.write(str(os.getpid()))

    def handle_signal(sig, frame):
        server.stop()
        if os.path.exists(PID_FILE):
            os.remove(PID_FILE)
        sys.exit(0)

    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)

    try:
        server.start()
    finally:
        if os.path.exists(PID_FILE):
            os.remove(PID_FILE)
    return 0


def cmd_stop():
    """Stop the running gateway server."""
    pid = get_pid()
    if not pid:
        print("[-] Gateway is not running.")
        return 0

    print(f"[*] Stopping gateway server (PID: {pid})...")
    try:
        os.kill(pid, signal.SIGTERM)
        for _ in range(30):
            time.sleep(0.1)
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
        print("[+] Gateway stopped successfully.")
    except Exception as e:
        print(f"[-] Error stopping gateway: {e}")
    finally:
        if os.path.exists(PID_FILE):
            try:
                os.remove(PID_FILE)
            except Exception:
                pass
    return 0


def cmd_status():
    """Report status of the gateway server."""
    pid = get_pid()
    cfg_file = os.path.join(MIRAGE_HOME, "config", "gateway.json")
    port = 2222
    host = "0.0.0.0"
    if os.path.exists(cfg_file):
        try:
            import json
            with open(cfg_file, "r") as f:
                c = json.load(f)
                port = c.get("server", {}).get("port", 2222)
                host = c.get("server", {}).get("bind_address", "0.0.0.0")
        except Exception:
            pass

    if pid:
        print(f"STATUS: RUNNING")
        print(f"PID: {pid}")
        print(f"Listening Address: {host}:{port}")
        print(f"Synthetic Root: / (Virtual Isolated Memory)")
        print(f"Demonstration Accounts: admin, jmartin, developer, guest")
        return 0
    else:
        print("STATUS: STOPPED")
        print(f"Configured Address: {host}:{port}")
        return 3


def cmd_diagnose():
    """Perform diagnostic health checks on the gateway service."""
    print("==================================================")
    print("      MIRAGE Remote Deception Gateway Diagnosis    ")
    print("==================================================")
    pid = get_pid()
    print(f"Service State:       {'ACTIVE (PID ' + str(pid) + ')' if pid else 'INACTIVE'}")
    
    # Check port availability
    import socket
    s = socket.socket()
    s.settimeout(1.0)
    port_in_use = s.connect_ex(("127.0.0.1", 2222)) == 0
    s.close()
    print(f"Port 2222 Check:     {'IN USE' if port_in_use else 'FREE'}")

    # Check host key
    host_key_path = os.path.join(MIRAGE_HOME, "runtime", "gateway", "host_key")
    print(f"SSH Host Key:        {'PRESENT' if os.path.exists(host_key_path) else 'NOT YET GENERATED (auto on start)'}")

    # Check event log directory
    log_dir = os.path.join(MIRAGE_HOME, "runtime", "gateway")
    print(f"Runtime Directory:   {'EXISTS (' + log_dir + ')' if os.path.isdir(log_dir) else 'READY TO CREATE'}")

    # Test synthetic filesystem
    try:
        from gateway.synthetic_fs import SyntheticFilesystem
        fs = SyntheticFilesystem("test-diag")
        files = fs.list_dir("/home/admin")
        print(f"Synthetic Filesystem: OK ({len(files or [])} items in /home/admin)")
    except Exception as e:
        print(f"Synthetic Filesystem: FAILED ({e})")

    print("==================================================")
    return 0


def main():
    parser = argparse.ArgumentParser(description="MIRAGE Remote Deception Gateway Daemon")
    parser.add_argument("action", choices=["start", "stop", "restart", "status", "diagnose"])
    parser.add_argument("--host", default=None, help="Bind address (default: 0.0.0.0)")
    parser.add_argument("--port", type=int, default=None, help="SSH port (default: 2222)")
    parser.add_argument("--foreground", "-f", action="store_true", help="Run in foreground")

    args = parser.parse_args()

    if args.action == "start":
        sys.exit(cmd_start(args.host, args.port, args.foreground))
    elif args.action == "stop":
        sys.exit(cmd_stop())
    elif args.action == "restart":
        cmd_stop()
        time.sleep(0.5)
        sys.exit(cmd_start(args.host, args.port, args.foreground))
    elif args.action == "status":
        sys.exit(cmd_status())
    elif args.action == "diagnose":
        sys.exit(cmd_diagnose())


if __name__ == "__main__":
    main()
