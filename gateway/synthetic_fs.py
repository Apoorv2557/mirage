"""
gateway/synthetic_fs.py — Isolated Synthetic Filesystem for MIRAGE Remote Gateway.

Provides a realistic, completely fabricated filesystem in memory.
Resolves all paths strictly within the synthetic hierarchy.
Never touches or exposes real host filesystem files.
Loads baseline and adaptive decoys created by the MIRAGE Bash pipeline.
"""

import os
import posixpath
import time
from typing import Dict, List, Optional, Tuple, Any


def _configured_token_prefix() -> str:
    """Read canary token_prefix from config/mirage.conf (parsed as data)."""
    conf_path = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "config", "mirage.conf"))
    if os.path.isfile(conf_path):
        try:
            with open(conf_path, "r", encoding="utf-8") as f:
                for line in f:
                    stripped = line.strip()
                    if not stripped or stripped.startswith("#"):
                        continue
                    if stripped.startswith("token_prefix"):
                        parts = stripped.split("=", 1)
                        if len(parts) == 2 and parts[1].strip():
                            return parts[1].strip()
        except Exception:
            pass
    return "MIRAGE-"


class SyntheticNode:
    """Represents a virtual file or directory in the synthetic filesystem."""

    def __init__(
        self,
        name: str,
        is_dir: bool = False,
        content: str = "",
        owner: str = "admin",
        group: str = "admin",
        mode: str = "-rw-r--r--",
        canary_token: Optional[str] = None,
        category: Optional[str] = None,
        is_decoy: bool = False,
        pipeline_path: Optional[str] = None,
    ):
        self.name = name
        self.is_dir = is_dir
        self.content = content
        self.owner = owner
        self.group = group
        self.mode = mode if not is_dir else "drwxr-xr-x"
        self.canary_token = canary_token
        self.category = category
        self.is_decoy = is_decoy
        self.pipeline_path = pipeline_path
        self.mtime = time.time() - 86400 * 3  # 3 days ago by default
        self.children: Dict[str, "SyntheticNode"] = {} if is_dir else None

    @property
    def size(self) -> int:
        if self.is_dir:
            return 4096
        return len(self.content.encode("utf-8"))


class SyntheticFilesystem:
    """
    In-memory isolated virtual filesystem.
    Canonicalizes all paths within the root (/) boundary.
    """

    def __init__(
        self,
        session_id: str,
        company_name: str = "Pinnacle Dynamics Ltd",
        env_root: Optional[str] = None,
        registry_file: Optional[str] = None,
    ):
        self.session_id = session_id
        self.company_name = company_name
        self.env_root = env_root
        self.registry_file = registry_file
        self.token_prefix = _configured_token_prefix()
        self.root = SyntheticNode("", is_dir=True)
        self.canary_tokens: Dict[str, str] = {}  # token -> virtual path
        self._build_default_hierarchy()
        if self.registry_file and os.path.isfile(self.registry_file):
            self.sync_from_registry(self.registry_file, self.env_root)

    def _generate_canary(self, label: str) -> str:
        """Generate a session canary token using configured MIRAGE- prefix."""
        return f"{self.token_prefix}{self.session_id[-8:]}-{label}"

    def _build_default_hierarchy(self):
        """Construct the standard fabricated network directory tree."""
        # Top-level directories
        self.mkdir("/home")
        self.mkdir("/home/admin")
        self.mkdir("/home/admin/Documents")
        self.mkdir("/home/admin/Credentials")
        self.mkdir("/Database")
        self.mkdir("/Backups")
        self.mkdir("/Config")
        self.mkdir("/Logs")
        self.mkdir("/tmp")

        # Home directories for other demonstration users
        self.mkdir("/home/jmartin")
        self.mkdir("/home/developer")
        self.mkdir("/home/guest")

        # Canaries
        c_aws = self._generate_canary("aws")
        c_db = self._generate_canary("db")
        c_ssh = self._generate_canary("ssh")
        c_backup = self._generate_canary("bkp")
        c_api = self._generate_canary("api")

        self.canary_tokens[c_aws] = "/home/admin/Credentials/aws_keys.env"
        self.canary_tokens[c_db] = "/Database/connection.env"
        self.canary_tokens[c_ssh] = "/home/admin/Credentials/id_rsa.pub"
        self.canary_tokens[c_backup] = "/Backups/backup_manifest.txt"
        self.canary_tokens[c_api] = "/home/admin/Credentials/api_tokens.conf"

        # 1. /home/admin/notes.txt
        self.write_file(
            "/home/admin/notes.txt",
            f"""# Pinnacle Internal Infrastructure Notes — Confidential
System: corp-gateway01.pinnacle-dynamics.example
Target Environment: Production Stage-2 Cluster
Primary DB Host: 192.0.2.20 (PostgreSQL 15.3)
Backup Server: 192.0.2.30 (NFS Vault)

Action Items:
- Rotate developer API keys by end of week.
- Migrate production connection strings from connection.env to HashiCorp Vault.
- Verify AWS IAM role token validity before Friday sync: {c_aws}
""",
            category="recon",
        )

        # 2. /home/admin/Documents/
        self.write_file(
            "/home/admin/Documents/company_policy.pdf.txt",
            f"""{self.company_name} — Acceptable Use & Security Policy v3.4
1. All network activity through this gateway is monitored and recorded.
2. Direct exfiltration of customer database schemas is strictly prohibited.
3. Incidents must be reported immediately to security@pinnacle-dynamics.example.
""",
            category="documents",
        )
        self.write_file(
            "/home/admin/Documents/network_topology.txt",
            """Network Subnet Allocations:
VLAN 10: 192.0.2.0/26   - Management & Bastion Gateway (corp-gateway01)
VLAN 20: 192.0.2.64/26  - Application Tier (app01, app02)
VLAN 30: 192.0.2.128/26 - Database Tier (db-primary: 192.0.2.20)
VLAN 40: 192.0.2.192/26 - Offline Backups (backup01: 192.0.2.30)
""",
            category="recon",
        )

        # 3. /home/admin/Credentials/
        self.write_file(
            "/home/admin/Credentials/aws_keys.env",
            f"""# AWS Production Deployment Service Account
AWS_ACCESS_KEY_ID=AKIA5Q7WXYZ9PVAL2026
AWS_SECRET_ACCESS_KEY=pinnacle_prod_sec_9941a87b2c019d44e5f03
AWS_DEFAULT_REGION=us-east-1
CANARY_TOKEN={c_aws}
""",
            category="credentials",
            canary_token=c_aws,
            is_decoy=True,
        )
        self.write_file(
            "/home/admin/Credentials/service_account.json",
            f"""{{
  "type": "service_account",
  "project_id": "pinnacle-prod-atlas-4019",
  "private_key_id": "8b7e204c9df410aa6527",
  "client_email": "svc-atlas-deploy@pinnacle-prod-atlas-4019.internal.example",
  "auth_uri": "https://accounts.google.example/o/oauth2/auth",
  "token_uri": "https://oauth2.googleapis.example/token",
  "canary_reference": "{c_api}"
}}
""",
            category="credentials",
            canary_token=c_api,
            is_decoy=True,
        )
        self.write_file(
            "/home/admin/Credentials/api_tokens.conf",
            f"""# Core Microservices API Gateway Tokens
STRIPE_LIVE_KEY=sk_live_51M0PinnacleTestKey009485710293
GIT_FORGE_DEPLOY_TOKEN=mirage_fake_forge_key_4981720394857102
ALERT_WEBHOOK_URL=https://hooks.chat.example/services/T001/B002/{c_api}
""",
            category="credentials",
            canary_token=c_api,
            is_decoy=True,
        )
        self.write_file(
            "/home/admin/Credentials/id_rsa.pub",
            f"ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC8v1... admin@pinnacle-dynamics.example token={c_ssh}\n",
            category="ssh",
            canary_token=c_ssh,
            is_decoy=True,
        )

        # 4. /Database/
        self.write_file(
            "/Database/connection.env",
            f"""# Primary PostgreSQL Cluster Connection Parameters
DB_TYPE=postgresql
DB_HOST=192.0.2.20
DB_PORT=5432
DB_NAME=pinnacle_core_prod
DB_USER=pg_cluster_admin
DB_PASSWORD=PinnacleP0stgres#Master_2026!
DB_SSL_MODE=require
DB_VERIFY_TOKEN={c_db}
""",
            category="database",
            canary_token=c_db,
            is_decoy=True,
        )
        self.write_file(
            "/Database/schema.sql",
            """-- Pinnacle Dynamics Production Relational Schema
CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(64) UNIQUE NOT NULL,
    email VARCHAR(128) NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    role VARCHAR(32) DEFAULT 'user',
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE customer_financial_records (
    record_id UUID PRIMARY KEY,
    customer_id INTEGER REFERENCES users(id),
    account_number_enc BYTEA NOT NULL,
    routing_number VARCHAR(16) NOT NULL,
    balance_cents BIGINT NOT NULL,
    last_reconciliation TIMESTAMP
);

CREATE TABLE internal_api_keys (
    key_id VARCHAR(64) PRIMARY KEY,
    service_name VARCHAR(64) NOT NULL,
    hashed_secret VARCHAR(128) NOT NULL,
    scopes TEXT[]
);
""",
            category="database",
            is_decoy=True,
        )

        # 5. /Backups/
        self.write_file(
            "/Backups/backup_manifest.txt",
            f"""# Snapshot Manifest - Weekly Full System Archive
Date: 2026-11-20T02:00:00Z
Target: nfs://192.0.2.30/vault/weekly/
Archive: pinnacle_db_dump_20261120.tar.gz
SHA256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
Archive-Key: {c_backup}
Status: COMPLETED (4.8 GB verified)
""",
            category="backups",
            canary_token=c_backup,
            is_decoy=True,
        )
        self.write_file(
            "/Backups/db_dump_production.sql.bak",
            """-- MySQL / Postgres Dump Excerpt
-- Database: pinnacle_core_prod
-- Exported on 2026-11-20 02:15:00
INSERT INTO users (id, username, email, password_hash, role) VALUES
(1, 'jmartin', 'jmartin@pinnacle-dynamics.example', '$2b$12$e8Yk2L0qP9K1jM...', 'admin'),
(2, 'aturner', 'aturner@pinnacle-dynamics.example', '$2b$12$K19qL20jM8P...', 'dba'),
(3, 'slee', 'slee@pinnacle-dynamics.example', '$2b$12$9qL20jM8Pe8Yk...', 'developer');
""",
            category="backups",
            is_decoy=True,
        )

        # 6. /Config/
        self.write_file(
            "/Config/nginx.conf",
            """# Gateway Reverse Proxy Configuration
server {
    listen 80;
    server_name gateway.corp.pinnacle-dynamics.example;
    location /api/ {
        proxy_pass http://192.0.2.11:8080/;
        proxy_set_header Host $host;
    }
}
""",
            category="configuration",
        )
        self.write_file(
            "/Config/system.conf",
            """# Kernel & Gateway Tuning Parameters
net.ipv4.ip_forward = 0
net.ipv4.tcp_syncookies = 1
kernel.randomize_va_space = 2
fs.file-max = 65536
""",
            category="configuration",
        )

        # 7. /Logs/
        self.write_file(
            "/Logs/auth.log",
            f"""Nov 26 00:10:02 corp-gateway01 sshd[1092]: Server listening on 0.0.0.0 port 2222.
Nov 26 00:11:45 corp-gateway01 sshd[1104]: Failed password for invalid user root from 192.0.2.188 port 49120 ssh2
Nov 26 00:12:01 corp-gateway01 sshd[1105]: Accepted password for admin from 192.0.2.100 port 49122 ssh2
Nov 26 00:12:02 corp-gateway01 systemd-logind[412]: New session 12 of user admin.
Nov 26 00:15:30 corp-gateway01 sudo[1120]: admin : TTY=pts/0 ; PWD=/home/admin ; USER=root ; COMMAND=/usr/bin/cat /var/log/auth.log
""",
            category="recon",
        )

    def canonicalize(self, raw_path: str, cwd: str = "/home/admin") -> str:
        """
        Safely resolve a path relative to cwd, strictly bound within virtual root (/).
        Rejects path traversal outside of root.
        """
        if not raw_path:
            return cwd

        # Strip surrounding whitespace
        p = raw_path.strip()

        # Handle tilde shortcut
        if p == "~" or p.startswith("~/"):
            p = "/home/admin" + p[1:]

        # If relative, prepend cwd
        if not p.startswith("/"):
            p = posixpath.join(cwd, p)

        # Normalize redundant slashes and .. components
        normalized = posixpath.normpath(p)

        # Ensure absolute path starting with /
        if not normalized.startswith("/"):
            normalized = "/" + normalized

        return normalized

    def _traverse(self, norm_path: str) -> Tuple[Optional[SyntheticNode], str]:
        """
        Internal traversal from root to path.
        Returns (node, error_message).
        """
        if norm_path == "/":
            return self.root, ""

        parts = [part for part in norm_path.strip("/").split("/") if part]
        curr = self.root

        for part in parts:
            if not curr.is_dir or curr.children is None:
                return None, f"Not a directory: {part}"
            if part not in curr.children:
                return None, f"No such file or directory: {part}"
            curr = curr.children[part]

        return curr, ""

    def get_node(self, path: str, cwd: str = "/home/admin") -> Optional[SyntheticNode]:
        """Lookup node by virtual path."""
        norm_path = self.canonicalize(path, cwd)
        node, _ = self._traverse(norm_path)
        return node

    def is_directory(self, path: str, cwd: str = "/home/admin") -> bool:
        node = self.get_node(path, cwd)
        return bool(node and node.is_dir)

    def is_file(self, path: str, cwd: str = "/home/admin") -> bool:
        node = self.get_node(path, cwd)
        return bool(node and not node.is_dir)

    def list_dir(self, path: str, cwd: str = "/home/admin") -> Optional[List[SyntheticNode]]:
        """List children of a directory."""
        node = self.get_node(path, cwd)
        if not node or not node.is_dir or node.children is None:
            return None
        return sorted(list(node.children.values()), key=lambda n: n.name)

    def read_file(self, path: str, cwd: str = "/home/admin") -> Tuple[Optional[str], Optional[SyntheticNode]]:
        """Read content of a virtual file, returning (content, node)."""
        node = self.get_node(path, cwd)
        if not node:
            return None, None
        if node.is_dir:
            return None, node
        return node.content, node

    def mkdir(self, path: str, cwd: str = "/home/admin") -> bool:
        """Create a virtual directory recursively."""
        norm_path = self.canonicalize(path, cwd)
        if norm_path == "/":
            return True

        parts = [p for p in norm_path.strip("/").split("/") if p]
        curr = self.root

        for part in parts:
            if part not in curr.children:
                new_dir = SyntheticNode(part, is_dir=True)
                curr.children[part] = new_dir
            curr = curr.children[part]
            if not curr.is_dir:
                return False
        return True

    def write_file(
        self,
        path: str,
        content: str,
        cwd: str = "/home/admin",
        category: Optional[str] = None,
        canary_token: Optional[str] = None,
        is_decoy: bool = False,
        pipeline_path: Optional[str] = None,
    ) -> bool:
        """Write content to a virtual file, creating parent directories if needed."""
        norm_path = self.canonicalize(path, cwd)
        parent_dir = posixpath.dirname(norm_path)
        filename = posixpath.basename(norm_path)

        if not self.mkdir(parent_dir):
            return False

        parent_node = self.get_node(parent_dir)
        if not parent_node or not parent_node.is_dir:
            return False

        node = SyntheticNode(
            name=filename,
            is_dir=False,
            content=content,
            category=category,
            canary_token=canary_token,
            is_decoy=is_decoy,
            pipeline_path=pipeline_path,
        )
        parent_node.children[filename] = node
        return True

    def map_pipeline_path_to_virtual(self, disk_path: str, env_root: Optional[str] = None) -> str:
        """Map a pipeline environment_root decoy path into a synthetic FS virtual path."""
        rel = disk_path.replace("\\", "/")
        root = (env_root or self.env_root or "").replace("\\", "/").rstrip("/")
        if root and rel.startswith(root + "/"):
            rel = rel[len(root) + 1 :]
        elif "/environment/" in rel:
            rel = rel.split("/environment/", 1)[1]
        else:
            rel = rel.lstrip("/")

        if rel.startswith("Database/") or rel.startswith("Backups/"):
            return "/" + rel
        if rel.startswith("SSH/"):
            return "/home/admin/.ssh/" + rel[len("SSH/") :]
        return "/home/admin/" + rel

    def virtual_to_pipeline_resource(self, virt_path: str) -> str:
        """Return the pipeline resource string corresponding to a virtual path."""
        norm = self.canonicalize(virt_path)
        node = self.get_node(norm)
        if node and node.pipeline_path:
            return node.pipeline_path
        return norm

    def sync_from_registry(self, registry_file: str, env_root: Optional[str] = None) -> List[str]:
        """Load baseline/active decoys generated by the Bash pipeline from decoys.tsv."""
        placed: List[str] = []
        if not os.path.isfile(registry_file):
            return placed
        try:
            with open(registry_file, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.rstrip("\r\n")
                    if not line:
                        continue
                    parts = line.split("\t")
                    if len(parts) < 5:
                        continue
                    _decoy_id, _req_id, category, disk_path, token = parts[:5]
                    tok = None if token in ("", "NONE") else token
                    virt = self.map_pipeline_path_to_virtual(disk_path, env_root)
                    content = ""
                    if os.path.isfile(disk_path):
                        try:
                            with open(disk_path, "r", encoding="utf-8", errors="replace") as df:
                                content = df.read()
                        except Exception:
                            content = ""
                    if self.write_file(
                        virt,
                        content,
                        category=category,
                        canary_token=tok,
                        is_decoy=True,
                        pipeline_path=disk_path,
                    ):
                        if tok:
                            self.canary_tokens[tok] = virt
                        placed.append(virt)
        except Exception:
            pass
        return placed

    def load_pipeline_decoys(
        self, created_items: List[Dict[str, Any]], env_root: Optional[str] = None
    ) -> List[str]:
        """
        Load decoy files generated by the Bash pipeline (decision.result.created)
        into the synthetic filesystem. Gateway never chooses placements itself.
        """
        placed: List[str] = []
        for item in created_items or []:
            disk_path = item.get("path", "")
            if not disk_path:
                continue
            category = item.get("category") or "credentials"
            token = item.get("token")
            tok = None if not token or token == "NONE" else token
            content = item.get("content", "")
            if not content and os.path.isfile(disk_path):
                try:
                    with open(disk_path, "r", encoding="utf-8", errors="replace") as f:
                        content = f.read()
                except Exception:
                    content = ""

            virt = self.map_pipeline_path_to_virtual(disk_path, env_root)
            if self.write_file(
                virt,
                content,
                category=category,
                canary_token=tok,
                is_decoy=True,
                pipeline_path=disk_path,
            ):
                if tok:
                    self.canary_tokens[tok] = virt
                placed.append(virt)
        return placed
