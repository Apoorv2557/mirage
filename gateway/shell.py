"""
gateway/shell.py — Restricted Synthetic Command Interpreter for RDG.

Provides an isolated, synthetic CLI shell environment.
Operates exclusively against the in-memory SyntheticFilesystem.
Never executes commands or accesses files on the host OS.
"""

import os
import posixpath
import re
import shlex
import time
from typing import List, Optional, Tuple
from gateway.events import RemoteEventLogger, sanitize_input
from gateway.synthetic_fs import SyntheticFilesystem, SyntheticNode


class SyntheticShell:
    """
    Simulated bash-like restricted shell for an authenticated remote attacker.
    """

    def __init__(
        self,
        username: str,
        session_id: str,
        fs: SyntheticFilesystem,
        logger: RemoteEventLogger,
        remote_ip: str,
    ):
        self.username = username
        self.session_id = session_id
        self.fs = fs
        self.logger = logger
        self.remote_ip = remote_ip
        self.cwd = f"/home/{username}" if fs.is_directory(f"/home/{username}") else "/home/admin"
        self.exit_requested = False

    def _emit(self, event_type: str, **kwargs):
        """Log event to pipeline and sync any newly generated adaptive decoys into fs."""
        kwargs.setdefault("current_dir", self.cwd)
        res = self.logger.log_event(event_type, **kwargs)
        created = (res or {}).get("created_decoys") if isinstance(res, dict) else None
        if created:
            self.fs.load_pipeline_decoys(
                created,
                env_root=getattr(self.logger, "env_root", None),
            )
        return res

    def get_prompt(self) -> str:
        """Generate realistic shell prompt."""
        # Shorten cwd if in user's home
        display_cwd = self.cwd
        home_prefix = f"/home/{self.username}"
        if display_cwd == home_prefix:
            display_cwd = "~"
        elif display_cwd.startswith(home_prefix + "/"):
            display_cwd = "~" + display_cwd[len(home_prefix):]
        return f"\033[01;32m{self.username}@corporate-srv01\033[00m:\033[01;34m{display_cwd}\033[00m$ "

    def execute_line(self, raw_line: str) -> str:
        """
        Parse and execute a single line of input.
        Returns the command output string formatted with CRLF.
        """
        line = raw_line.strip()
        if not line:
            return ""

        # Check for oversized input
        if len(line) > 1024:
            self.logger.log_event(
                "invalid_attempt",
                resource=None,
                outcome="denied",
                metadata={"reason": "oversized_command_input", "length": len(line)},
            )
            return "bash: error: input buffer exceeded maximum allowed length (1024 bytes)\r\n"

        # Log command entry event via Bash pipeline
        self._emit(
            "command_exec",
            command=line,
            outcome="success",
        )

        try:
            tokens = shlex.split(line)
        except Exception:
            tokens = line.split()

        if not tokens:
            return ""

        cmd = tokens[0].lower()
        args = tokens[1:]

        # Dispatch commands
        handler = getattr(self, f"_cmd_{cmd}", None)
        if handler:
            try:
                output = handler(args)
            except Exception as e:
                output = f"bash: {cmd}: execution error: {str(e)}\r\n"
        else:
            output = self._handle_unsupported(cmd, args)

        # Format line endings for terminal CRLF
        return output.replace("\r\n", "\n").replace("\n", "\r\n")

    # --------------------------------------------------------------------------
    # Command Handlers
    # --------------------------------------------------------------------------

    def _cmd_help(self, args: List[str]) -> str:
        return (
            "MIRAGE Synthetic Environment — Available Commands:\n"
            "  help          Show this helper guide\n"
            "  whoami, id    Display user identity and privileges\n"
            "  pwd           Print working directory\n"
            "  ls            List directory contents (-l, -a, -la, -lh)\n"
            "  cd            Change directory\n"
            "  cat           View file contents\n"
            "  find          Search files by name or path\n"
            "  grep          Search patterns in files\n"
            "  tree          Display directory hierarchy\n"
            "  uname         Display kernel and OS information (-a)\n"
            "  echo          Display a line of text\n"
            "  sudo          Execute command as superuser (-l supported)\n"
            "  exit, quit    Terminate session\n"
        )

    def _cmd_whoami(self, args: List[str]) -> str:
        return f"{self.username}\n"

    def _cmd_id(self, args: List[str]) -> str:
        if self.username == "admin":
            return "uid=1000(admin) gid=1000(admin) groups=1000(admin),4(adm),24(cdrom),27(sudo),100(users)\n"
        elif self.username == "jmartin":
            return "uid=1001(jmartin) gid=1001(jmartin) groups=1001(jmartin),27(sudo),100(users)\n"
        elif self.username == "developer":
            return "uid=1002(developer) gid=1002(developer) groups=1002(developer),100(users),999(docker)\n"
        return f"uid=1003({self.username}) gid=1003({self.username}) groups=1003({self.username})\n"

    def _cmd_pwd(self, args: List[str]) -> str:
        return f"{self.cwd}\n"

    def _cmd_cd(self, args: List[str]) -> str:
        target = args[0] if args else f"/home/{self.username}"
        resolved = self.fs.canonicalize(target, self.cwd)

        if not self.fs.is_directory(resolved):
            node = self.fs.get_node(resolved)
            if node:
                return f"bash: cd: {target}: Not a directory\n"
            self._emit(
                "invalid_attempt",
                resource=target,
                outcome="denied",
                metadata={"reason": "directory_not_found", "target": target},
            )
            return f"bash: cd: {target}: No such file or directory\n"

        self.cwd = resolved
        self._emit(
            "dir_access",
            resource=self.cwd,
            outcome="success",
        )
        return ""

    def _cmd_ls(self, args: List[str]) -> str:
        show_all = False
        long_format = False
        target_path = ""

        for arg in args:
            if arg.startswith("-"):
                if "a" in arg:
                    show_all = True
                if "l" in arg:
                    long_format = True
            else:
                target_path = arg

        path_to_list = self.fs.canonicalize(target_path, self.cwd) if target_path else self.cwd
        node = self.fs.get_node(path_to_list)

        if not node:
            return f"ls: cannot access '{target_path or path_to_list}': No such file or directory\n"

        if not node.is_dir:
            # Single file listing
            if long_format:
                date_str = time.strftime("%b %d %H:%M", time.gmtime(node.mtime))
                return f"{node.mode} 1 {node.owner} {node.group} {node.size:5d} {date_str} {node.name}\n"
            return f"{node.name}\n"

        children = self.fs.list_dir(path_to_list) or []
        lines = []

        if show_all:
            if long_format:
                now_str = time.strftime("%b %d %H:%M", time.gmtime())
                lines.append(f"drwxr-xr-x 2 {self.username} {self.username} 4096 {now_str} .")
                lines.append(f"drwxr-xr-x 4 root root 4096 {now_str} ..")
            else:
                lines.append(".  ..")

        for child in children:
            if not show_all and child.name.startswith("."):
                continue
            if long_format:
                date_str = time.strftime("%b %d %H:%M", time.gmtime(child.mtime))
                lines.append(f"{child.mode} 1 {child.owner} {child.group} {child.size:5d} {date_str} {child.name}")
            else:
                lines.append(child.name)

        self._emit(
            "dir_access",
            resource=path_to_list,
            outcome="success",
            metadata={"count": len(children)},
        )

        return "\n".join(lines) + ("\n" if lines else "")

    def _cmd_cat(self, args: List[str]) -> str:
        if not args:
            return "cat: missing file operand\n"

        outputs = []
        for target in args:
            resolved = self.fs.canonicalize(target, self.cwd)
            content, node = self.fs.read_file(resolved)

            if node and node.is_dir:
                outputs.append(f"cat: {target}: Is a directory")
                continue
            if content is None:
                self._emit(
                    "invalid_attempt",
                    resource=resolved,
                    outcome="failed",
                    metadata={"reason": "file_not_found", "target": target},
                )
                outputs.append(f"cat: {target}: No such file or directory")
                continue

            outputs.append(content)

            # Record file / canary access event via Bash pipeline
            res_path = self.fs.virtual_to_pipeline_resource(resolved)
            ev_type = "canary_seen" if node.canary_token else "file_access"
            meta = {"file": resolved}
            if node.canary_token:
                meta["canary_token"] = node.canary_token
                meta["canary_triggered"] = True

            self._emit(
                ev_type,
                resource=res_path,
                outcome="success",
                canary_id=node.canary_token,
                metadata=meta,
            )

        return "\n".join(outputs) + ("\n" if outputs else "")

    def _cmd_find(self, args: List[str]) -> str:
        target_dir = self.cwd
        name_filter = None

        i = 0
        while i < len(args):
            arg = args[i]
            if arg == "-name" and i + 1 < len(args):
                name_filter = args[i + 1].strip("'\"*")
                i += 2
            elif not arg.startswith("-"):
                target_dir = self.fs.canonicalize(arg, self.cwd)
                i += 1
            else:
                i += 1

        matches = []

        def recurse(path: str):
            children = self.fs.list_dir(path) or []
            for child in children:
                child_path = posixpath.join(path, child.name)
                if not name_filter or name_filter.lower() in child.name.lower():
                    matches.append(child_path)
                if child.is_dir:
                    recurse(child_path)

        recurse(target_dir)

        self._emit(
            "dir_access",
            resource=target_dir,
            outcome="success",
            metadata={"matches_count": len(matches), "query": name_filter},
        )

        return "\n".join(matches) + ("\n" if matches else "")

    def _cmd_grep(self, args: List[str]) -> str:
        if not args:
            return "Usage: grep [options] PATTERN [FILE...]\n"

        positional = [a for a in args if not a.startswith("-")]
        if not positional:
            return ""
        pattern = positional[0]
        files = positional[1:]

        if not files:
            return ""

        output_lines = []
        for f in files:
            resolved = self.fs.canonicalize(f, self.cwd)
            content, node = self.fs.read_file(resolved)
            if content:
                for line in content.splitlines():
                    if pattern.lower() in line.lower():
                        output_lines.append(f"{f}:{line}" if len(files) > 1 else line)
                res_path = self.fs.virtual_to_pipeline_resource(resolved)
                self._emit(
                    "canary_seen" if (node and node.canary_token) else "file_access",
                    resource=res_path,
                    outcome="success",
                    canary_id=node.canary_token if node else None,
                    metadata={"pattern": pattern, "hits": len(output_lines)},
                )

        return "\n".join(output_lines) + ("\n" if output_lines else "")

    def _cmd_tree(self, args: List[str]) -> str:
        target = args[0] if args else self.cwd
        resolved = self.fs.canonicalize(target, self.cwd)
        lines = [resolved]

        def walk(path: str, prefix: str = ""):
            children = self.fs.list_dir(path) or []
            total = len(children)
            for idx, child in enumerate(children):
                is_last = idx == (total - 1)
                connector = "└── " if is_last else "├── "
                lines.append(f"{prefix}{connector}{child.name}")
                if child.is_dir:
                    extension = "    " if is_last else "│   "
                    walk(posixpath.join(path, child.name), prefix + extension)

        walk(resolved)
        return "\n".join(lines) + "\n"

    def _cmd_uname(self, args: List[str]) -> str:
        all_info = "-a" in args
        if all_info:
            return "Linux corporate-srv01 6.8.0-45-generic #45-Ubuntu SMP PREEMPT_DYNAMIC x86_64 x86_64 x86_64 GNU/Linux\n"
        return "Linux\n"

    def _cmd_echo(self, args: List[str]) -> str:
        return " ".join(args) + "\n"

    def _cmd_sudo(self, args: List[str]) -> str:
        if not args or args[0] == "-l":
            return (
                "Matching Defaults entries for admin on corporate-srv01:\n"
                "    env_reset, mail_badpass, secure_path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n\n"
                f"User {self.username} may run the following commands on corporate-srv01:\n"
                "    (ALL : ALL) NOPASSWD: /usr/bin/cat /var/log/auth.log\n"
                "    (ALL : ALL) NOPASSWD: /usr/bin/systemctl status *\n"
            )

        cmd_target = args[0]
        self._emit(
            "invalid_attempt",
            resource=cmd_target,
            outcome="denied",
            metadata={"attempted_sudo": " ".join(args)},
        )
        return f"[sudo] password for {self.username}: \nsudo: a password is required\n"

    def _cmd_exit(self, args: List[str]) -> str:
        self.exit_requested = True
        return "logout\n"

    def _cmd_quit(self, args: List[str]) -> str:
        return self._cmd_exit(args)

    def _handle_unsupported(self, cmd: str, args: List[str]) -> str:
        """Handle unrecognized commands safely without executing on host."""
        self._emit(
            "unsupported_cmd",
            resource=None,
            outcome="rejected",
            metadata={"command": cmd, "args": args},
        )
        return f"bash: {cmd}: command not found\n"
