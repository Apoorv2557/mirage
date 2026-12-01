"""
gateway/server.py — MIRAGE Remote Deception Gateway SSH Server.

High-security, non-root SSH deception listener.
Implements Paramiko ServerInterface to serve synthetic terminal sessions.
Features:
- Salted password hash authentication (never logs passwords).
- IP-based authentication rate limiting.
- Automatic host key generation & verification.
- Explicit disabling of port forwarding, tunneling, X11, agent forwarding, SFTP.
- Interactive terminal PTY with restricted synthetic shell.
- Zero host command execution.
"""

import hashlib
import hmac
import json
import os
import socket
import sys
import threading
import time
from typing import Dict, Optional, Tuple, Any

import paramiko

from gateway.events import RemoteEventLogger, now_iso
from gateway.shell import SyntheticShell
from gateway.synthetic_fs import SyntheticFilesystem


def verify_password(stored_hash: str, candidate_pwd: str) -> bool:
    """Safely verify candidate password against salted sha256 hash using constant-time comparison."""
    if not stored_hash or not candidate_pwd:
        return False
    parts = stored_hash.split("$")
    if len(parts) != 3 or parts[0] != "sha256":
        return False
    salt, expected = parts[1], parts[2]
    calc = hashlib.sha256((salt + candidate_pwd).encode("utf-8")).hexdigest()
    return hmac.compare_digest(calc, expected)


class RateLimiter:
    """In-memory rate limiter tracking failed authentication attempts per IP."""

    def __init__(self, max_attempts: int = 5, window_seconds: int = 60, lockout_seconds: int = 180):
        self.max_attempts = max_attempts
        self.window_seconds = window_seconds
        self.lockout_seconds = lockout_seconds
        self.failed_attempts: Dict[str, list] = {}
        self.lockouts: Dict[str, float] = {}
        self._lock = threading.Lock()

    def is_blocked(self, ip: str) -> Tuple[bool, int]:
        """Check if an IP address is currently locked out."""
        with self._lock:
            now = time.time()
            if ip in self.lockouts:
                remaining = int(self.lockouts[ip] - now)
                if remaining > 0:
                    return True, remaining
                del self.lockouts[ip]
            return False, 0

    def record_failure(self, ip: str) -> bool:
        """Record an auth failure. Returns True if lockout triggered."""
        with self._lock:
            now = time.time()
            attempts = self.failed_attempts.setdefault(ip, [])
            # Prune attempts outside window
            self.failed_attempts[ip] = [t for t in attempts if now - t < self.window_seconds]
            self.failed_attempts[ip].append(now)

            if len(self.failed_attempts[ip]) >= self.max_attempts:
                self.lockouts[ip] = now + self.lockout_seconds
                self.failed_attempts[ip] = []
                return True
            return False

    def record_success(self, ip: str):
        """Reset failures on successful authentication."""
        with self._lock:
            self.failed_attempts.pop(ip, None)
            self.lockouts.pop(ip, None)


class DeceptionSSHInterface(paramiko.ServerInterface):
    """
    Paramiko server interface enforcing deception security policy.
    """

    def __init__(
        self,
        config: Dict[str, Any],
        client_ip: str,
        rate_limiter: RateLimiter,
        session_id: str,
        logger: RemoteEventLogger,
    ):
        self.config = config
        self.client_ip = client_ip
        self.rate_limiter = rate_limiter
        self.session_id = session_id
        self.logger = logger
        self.authenticated_user: Optional[str] = None
        self.event = threading.Event()
        self.is_pty = False
        self.exec_command: Optional[str] = None

    def check_channel_request(self, kind: str, chanid: int) -> int:
        if kind == "session":
            return paramiko.OPEN_SUCCEEDED
        return paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_auth_password(self, username: str, password: str) -> int:
        """Authenticate user against gateway demonstration accounts."""
        # 1. Rate limiting check
        blocked, remaining = self.rate_limiter.is_blocked(self.client_ip)
        if blocked:
            self.logger.log_event(
                "auth_failure",
                resource=None,
                outcome="rate_limited",
                metadata={"username": username, "lockout_remaining_seconds": remaining},
            )
            return paramiko.AUTH_FAILED

        # 2. Check credentials
        accounts = self.config.get("accounts", {})
        user_info = accounts.get(username)

        if not user_info:
            locked = self.rate_limiter.record_failure(self.client_ip)
            self.logger.log_event(
                "auth_failure",
                resource=None,
                outcome="unknown_user",
                metadata={"username": username, "rate_limited": locked},
            )
            return paramiko.AUTH_FAILED

        stored_hash = user_info.get("password_hash", "")
        if verify_password(stored_hash, password):
            self.authenticated_user = username
            self.rate_limiter.record_success(self.client_ip)
            self.logger.log_event(
                "auth_success",
                resource=None,
                outcome="authenticated",
                metadata={"username": username, "role": user_info.get("role")},
            )
            return paramiko.AUTH_SUCCESSFUL
        else:
            locked = self.rate_limiter.record_failure(self.client_ip)
            self.logger.log_event(
                "auth_failure",
                resource=None,
                outcome="invalid_password",
                metadata={"username": username, "rate_limited": locked},
            )
            return paramiko.AUTH_FAILED

    def check_channel_pty_request(
        self, channel, term, width, height, pixelwidth, pixelheight, modes
    ) -> bool:
        self.is_pty = True
        return True

    def check_channel_shell_request(self, channel) -> bool:
        self.event.set()
        return True

    def check_channel_exec_request(self, channel, command) -> bool:
        self.exec_command = command.decode("utf-8", errors="ignore") if isinstance(command, bytes) else str(command)
        self.event.set()
        return True

    # Disable all forwarding, tunneling, and SFTP
    def check_channel_forward_agent_request(self, channel) -> bool:
        return False

    def check_channel_x11_request(self, channel, single_connection, auth_proto, auth_cookie, screen_number) -> bool:
        return False

    def check_port_forward_request(self, address_port: tuple) -> int:
        return 0

    def check_channel_direct_tcpip_request(self, chanid, origin, destination) -> int:
        return paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED


class GatewayServer:
    """
    Manages the listening TCP socket and dispatches remote attacker sessions.
    """

    def __init__(self, mirage_home: Optional[str] = None, host: Optional[str] = None, port: Optional[int] = None):
        self.mirage_home = mirage_home or os.environ.get(
            "MIRAGE_HOME", os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
        )
        self.config_path = os.path.join(self.mirage_home, "config", "gateway.json")
        self.config = self._load_config()

        # Command-line / environment override
        server_conf = self.config.get("server", {})
        self.host = host or os.environ.get("MIRAGE_GATEWAY_HOST") or server_conf.get("bind_address", "0.0.0.0")
        self.port = int(port or os.environ.get("MIRAGE_GATEWAY_PORT") or server_conf.get("port", 2222))

        rl_conf = self.config.get("security", {}).get("rate_limiting", {})
        self.rate_limiter = RateLimiter(
            max_attempts=rl_conf.get("max_failed_attempts", 5),
            window_seconds=rl_conf.get("window_seconds", 60),
            lockout_seconds=rl_conf.get("lockout_seconds", 180),
        )

        self.running = False
        self.sock: Optional[socket.socket] = None
        self.host_key: Optional[paramiko.RSAKey] = None
        self.active_sessions: Dict[str, dict] = {}
        self._lock = threading.Lock()

        self._ensure_host_key()

    def _load_config(self) -> Dict[str, Any]:
        if os.path.exists(self.config_path):
            try:
                with open(self.config_path, "r", encoding="utf-8") as f:
                    return json.load(f)
            except Exception as e:
                print(f"[WARN] Failed to parse {self.config_path}: {e}")
        return {}

    def _ensure_host_key(self):
        """Ensure an RSA host key exists, or generate a 2048-bit key."""
        key_rel = self.config.get("server", {}).get("host_key_path", "runtime/gateway/host_key")
        key_path = os.path.join(self.mirage_home, key_rel)
        os.makedirs(os.path.dirname(key_path), exist_ok=True)

        if os.path.exists(key_path):
            try:
                self.host_key = paramiko.RSAKey(filename=key_path)
                return
            except Exception:
                pass

        # Generate new RSA host key
        print(f"[*] Generating new 2048-bit RSA host key at {key_path}...")
        self.host_key = paramiko.RSAKey.generate(2048)
        self.host_key.write_private_key_file(key_path)
        os.chmod(key_path, 0o600)

    def start(self):
        """Start listening for incoming SSH deception connections."""
        self.running = True
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)

        try:
            self.sock.bind((self.host, self.port))
            self.sock.listen(100)
            self.sock.settimeout(1.0)
            print(f"[+] MIRAGE Remote Deception Gateway active on {self.host}:{self.port}")
        except Exception as e:
            print(f"[-] Failed to bind gateway socket on {self.host}:{self.port}: {e}")
            self.running = False
            return

        while self.running:
            try:
                client_sock, client_addr = self.sock.accept()
                client_ip, client_port = client_addr
                t = threading.Thread(
                    target=self._handle_client,
                    args=(client_sock, client_ip, client_port),
                    daemon=True,
                )
                t.start()
            except socket.timeout:
                continue
            except Exception as e:
                if self.running:
                    print(f"[WARN] Accept loop error: {e}")
                break

    def stop(self):
        """Shut down the gateway server."""
        print("[*] Stopping MIRAGE Remote Deception Gateway...")
        self.running = False
        if self.sock:
            try:
                self.sock.close()
            except Exception:
                pass

    def _handle_client(self, client_sock: socket.socket, client_ip: str, client_port: int):
        """Handle individual SSH client connection."""
        session_id = f"s-rem-{time.strftime('%Y%m%d-%H%M%S')}-{os.urandom(2).hex()}"
        logger = RemoteEventLogger(session_id, client_ip, self.mirage_home)

        logger.log_event(
            "remote_connect",
            resource=None,
            outcome="connected",
            metadata={"client_ip": client_ip, "client_port": client_port},
        )

        with self._lock:
            self.active_sessions[session_id] = {
                "session_id": session_id,
                "remote_ip": client_ip,
                "start_time": time.time(),
                "user": "authenticating...",
            }

        transport = None
        try:
            transport = paramiko.Transport(client_sock)
            transport.local_version = self.config.get("server", {}).get("banner", "SSH-2.0-OpenSSH_8.9p1")
            transport.add_server_key(self.host_key)

            interface = DeceptionSSHInterface(self.config, client_ip, self.rate_limiter, session_id, logger)
            transport.start_server(server=interface)

            # Wait for authentication and channel request
            chan = transport.accept(20)
            if chan is None:
                transport.close()
                return

            interface.event.wait(10)
            if not interface.event.is_set():
                chan.close()
                transport.close()
                return

            username = interface.authenticated_user or "guest"
            logger.set_authenticated_user(username)
            with self._lock:
                if session_id in self.active_sessions:
                    self.active_sessions[session_id]["user"] = username

            # Initialize synthetic filesystem synced with pipeline baseline decoys
            fs = SyntheticFilesystem(
                session_id,
                env_root=logger.env_root,
                registry_file=logger.registry_file,
            )
            shell = SyntheticShell(username, session_id, fs, logger, client_ip)

            while transport.is_active():
                if chan is None:
                    chan = transport.accept(2.0)
                    if chan is None:
                        continue
                    interface.event.clear()
                    interface.event.wait(5.0)

                if interface.exec_command:
                    cmd_to_run = interface.exec_command
                    interface.exec_command = None
                    output = shell.execute_line(cmd_to_run)
                    try:
                        chan.sendall(output.encode("utf-8"))
                        chan.send_exit_status(0)
                        chan.close()
                    except Exception:
                        pass
                    chan = None
                    continue
                else:
                    self._run_interactive_shell(chan, shell)
                    chan = None
                    break

        except Exception as e:
            logger.log_event(
                "remote_disconnect",
                resource=None,
                outcome="error",
                metadata={"error": str(e)},
            )
        finally:
            logger.log_event(
                "remote_disconnect",
                resource=None,
                outcome="closed",
            )
            logger.close_session()

            with self._lock:
                self.active_sessions.pop(session_id, None)

            if transport:
                try:
                    transport.close()
                except Exception:
                    pass

    def _run_interactive_shell(self, chan: paramiko.Channel, shell: SyntheticShell):
        """Run interactive pseudo-terminal loop with character-by-character handling."""
        # Send MOTD welcome banner
        welcome_banner = (
            "\r\n\033[01;32mWelcome to Ubuntu 22.04.4 LTS (GNU/Linux 6.8.0-45-generic x86_64)\033[00m\r\n\r\n"
            " * Documentation:  https://help.ubuntu.example\r\n"
            " * Management:     https://landscape.canonical.example\r\n"
            " * Support:        https://ubuntu.example/advantage\r\n\r\n"
            "System information as of " + time.strftime("%a %b %d %H:%M:%S UTC %Y") + "\r\n\r\n"
            "  System load:  0.08, 0.03, 0.01\r\n"
            "  Processes:    142\r\n"
            "  Memory usage: 14%\r\n"
            "  Swap usage:   0%\r\n\r\n"
            "Last login: " + time.strftime("%a %b %d %H:%M:%S %Y") + " from 192.0.2.188\r\n\r\n"
        )
        chan.sendall(welcome_banner.encode("utf-8"))
        chan.sendall(shell.get_prompt().encode("utf-8"))

        line_buffer = ""

        while not shell.exit_requested and not chan.closed:
            try:
                data = chan.recv(1024)
                if not data:
                    break

                # Process bytes
                for byte_val in data:
                    char = chr(byte_val)

                    # Return / Enter key
                    if char in ("\r", "\n"):
                        chan.sendall(b"\r\n")
                        output = shell.execute_line(line_buffer)
                        if output:
                            chan.sendall(output.encode("utf-8"))
                        line_buffer = ""
                        if shell.exit_requested:
                            break
                        chan.sendall(shell.get_prompt().encode("utf-8"))

                    # Backspace / Delete
                    elif byte_val in (8, 127):
                        if len(line_buffer) > 0:
                            line_buffer = line_buffer[:-1]
                            chan.sendall(b"\x08 \x08")  # erase on terminal

                    # Ctrl+C
                    elif byte_val == 3:
                        chan.sendall(b"^C\r\n")
                        line_buffer = ""
                        chan.sendall(shell.get_prompt().encode("utf-8"))

                    # Ctrl+D
                    elif byte_val == 4 and not line_buffer:
                        shell.exit_requested = True
                        chan.sendall(b"logout\r\n")
                        break

                    # Printable characters
                    elif 32 <= byte_val <= 126:
                        line_buffer += char
                        chan.sendall(bytes([byte_val]))  # Echo back
            except Exception:
                break

        try:
            chan.send_exit_status(0)
            chan.close()
        except Exception:
            pass
