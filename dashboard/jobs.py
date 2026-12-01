"""dashboard/jobs.py — Thread-safe background execution manager for MIRAGE dashboard.

Manages long-running Bash engine processes (attacker simulations, multi-arm experiments)
with strict security controls:
- Argument arrays only (shell=False).
- Pre-execution validation of all parameters.
- Execution timeouts and process containment.
- Race-condition and collision protection.
- Isolated output logging.
"""

import datetime
import os
import re
import subprocess
import threading
import uuid
from typing import Any, Dict, List, Optional, Tuple

ID_REGEX = re.compile(r"^[a-zA-Z0-9_\-\.]+$")
ALLOWED_PERSONAS = {
    "credential_hunter",
    "data_thief",
    "recon_privilege",
    "fingerprinter",
    "custom_attacker",
}
ALLOWED_ARMS = {"static_minimal", "static_full", "adaptive"}


def validate_id(identifier: Optional[str]) -> bool:
    """Validate identifier to prevent path traversal and shell injection."""
    if not identifier or not isinstance(identifier, str):
        return False
    if ".." in identifier or "/" in identifier or "\\" in identifier:
        return False
    return bool(ID_REGEX.match(identifier))


class JobManager:
    """Thread-safe background process manager for simulations and experiments."""

    def __init__(self, mirage_home: str):
        self.mirage_home = os.path.abspath(mirage_home)
        self.jobs_dir = os.path.join(self.mirage_home, "runtime", "jobs")
        os.makedirs(self.jobs_dir, exist_ok=True)
        self._jobs: Dict[str, Dict[str, Any]] = {}
        self._lock = threading.Lock()

    def get_job(self, job_id: str) -> Optional[Dict[str, Any]]:
        """Retrieve job status object."""
        with self._lock:
            job = self._jobs.get(job_id)
            if not job:
                return None
            return dict(job)

    def list_jobs(self, limit: int = 50) -> List[Dict[str, Any]]:
        """List recent jobs ordered by launch time descending."""
        with self._lock:
            sorted_jobs = sorted(
                self._jobs.values(),
                key=lambda x: x.get("created_at", ""),
                reverse=True,
            )
            return [dict(j) for j in sorted_jobs[:limit]]

    def is_target_busy(self, target_id: str) -> bool:
        """Check if an active job is already operating on the target session/experiment."""
        with self._lock:
            for job in self._jobs.values():
                if job.get("target_id") == target_id and job.get("status") in ("queued", "running"):
                    return True
            return False

    def launch_simulation(
        self,
        persona: str,
        session_id: str,
        seed: int = 1001,
        steps: int = 10,
        delay: int = 5,
        arm: str = "adaptive",
    ) -> Tuple[bool, str, Dict[str, Any]]:
        """Validate parameters and launch an asynchronous synthetic attacker simulation."""
        # 1. Validation
        if persona not in ALLOWED_PERSONAS:
            return False, f"Invalid persona '{persona}'. Allowed: {sorted(ALLOWED_PERSONAS)}", {}

        if not validate_id(session_id):
            return False, f"Invalid session identifier '{session_id}'", {}

        if arm not in ALLOWED_ARMS:
            return False, f"Invalid arm '{arm}'. Allowed: {sorted(ALLOWED_ARMS)}", {}

        try:
            seed = int(seed)
            steps = int(steps)
            delay = int(delay)
        except (ValueError, TypeError):
            return False, "Seed, steps, and delay must be valid integers", {}

        if not (1 <= seed <= 2147483647):
            return False, "Seed must be between 1 and 2147483647 (31-bit LCG)", {}

        if not (1 <= steps <= 100):
            return False, "Steps must be between 1 and 100", {}

        if not (0 <= delay <= 60):
            return False, "Delay must be between 0 and 60 seconds", {}

        # Check collision
        if self.is_target_busy(session_id):
            return False, f"An active job is already running on session '{session_id}'", {}

        # 2. Prepare Session if not already present
        s_dir = os.path.join(self.mirage_home, "runtime", "sessions", session_id)
        if not os.path.isdir(s_dir):
            sess_script = os.path.join(self.mirage_home, "core", "session.sh")
            try:
                res = subprocess.run(
                    [sess_script, "new", arm, session_id],
                    check=False,
                    capture_output=True,
                    text=True,
                    timeout=10,
                )
                if res.returncode != 0:
                    return False, f"Failed to initialize session: {res.stderr.strip()}", {}
            except Exception as e:
                return False, f"Session initialization exception: {str(e)}", {}

        # 3. Create Job Record
        job_id = f"job-sim-{uuid.uuid4().hex[:8]}"
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        job_record = {
            "job_id": job_id,
            "type": "simulation",
            "target_id": session_id,
            "persona": persona,
            "arm": arm,
            "seed": seed,
            "steps": steps,
            "delay": delay,
            "status": "queued",
            "created_at": now,
            "started_at": None,
            "completed_at": None,
            "exit_code": None,
            "error": None,
            "logs": [],
        }

        with self._lock:
            self._jobs[job_id] = job_record

        # 4. Spawn Background Worker Thread
        runner_script = os.path.join(self.mirage_home, "attacker_sim", "runner.sh")
        cmd = [
            runner_script,
            persona,
            session_id,
            "--seed",
            str(seed),
            "--steps",
            str(steps),
            "--delay",
            str(delay),
        ]

        worker = threading.Thread(
            target=self._run_job_process,
            args=(job_id, cmd, 120),  # 120s timeout
            daemon=True,
        )
        worker.start()

        return True, "Simulation job successfully dispatched", job_record

    def launch_experiment(
        self,
        exp_id: str,
        arms: Optional[List[str]] = None,
        personas: Optional[List[str]] = None,
        seeds: Optional[List[int]] = None,
        repetitions: int = 1,
        steps: int = 10,
        delay: int = 5,
    ) -> Tuple[bool, str, Dict[str, Any]]:
        """Validate parameters and launch an asynchronous multi-arm experiment matrix."""
        # 1. Validation
        if not validate_id(exp_id):
            return False, f"Invalid experiment identifier '{exp_id}'", {}

        # Verify exp_id directory doesn't already exist to prevent collision
        exp_dir = os.path.join(self.mirage_home, "results", "experiments", exp_id)
        if os.path.exists(exp_dir):
            return False, f"Experiment run directory for '{exp_id}' already exists. Use a unique experiment ID.", {}

        if self.is_target_busy(exp_id):
            return False, f"An active job is already running for experiment '{exp_id}'", {}

        # Default arms if not supplied
        if not arms:
            arms = ["static_minimal", "static_full", "adaptive", "ai_adaptive"]
        else:
            invalid_arms = [a for a in arms if a not in ALLOWED_ARMS]
            if invalid_arms:
                return False, f"Invalid arms {invalid_arms}. Allowed: {sorted(ALLOWED_ARMS)}", {}

        # Default personas if not supplied
        if not personas:
            personas = ["credential_hunter"]
        else:
            invalid_personas = [p for p in personas if p not in ALLOWED_PERSONAS]
            if invalid_personas:
                return False, f"Invalid personas {invalid_personas}. Allowed: {sorted(ALLOWED_PERSONAS)}", {}

        # Default seeds
        if not seeds:
            seeds = [1001]
        else:
            for s in seeds:
                try:
                    s_int = int(s)
                    if not (1 <= s_int <= 2147483647):
                        return False, f"Seed {s} must be between 1 and 2147483647", {}
                except (ValueError, TypeError):
                    return False, f"Invalid seed value '{s}'", {}

        try:
            repetitions = int(repetitions)
            steps = int(steps)
            delay = int(delay)
        except (ValueError, TypeError):
            return False, "Repetitions, steps, and delay must be valid integers", {}

        if not (1 <= repetitions <= 10):
            return False, "Repetitions must be between 1 and 10", {}

        if not (1 <= steps <= 50):
            return False, "Steps must be between 1 and 50", {}

        if not (0 <= delay <= 60):
            return False, "Delay must be between 0 and 60 seconds", {}

        # 2. Create Job Record
        job_id = f"job-exp-{uuid.uuid4().hex[:8]}"
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        job_record = {
            "job_id": job_id,
            "type": "experiment",
            "target_id": exp_id,
            "arms": arms,
            "personas": personas,
            "seeds": seeds,
            "repetitions": repetitions,
            "steps": steps,
            "delay": delay,
            "status": "queued",
            "created_at": now,
            "started_at": None,
            "completed_at": None,
            "exit_code": None,
            "error": None,
            "logs": [],
        }

        with self._lock:
            self._jobs[job_id] = job_record

        # 3. Assemble Command
        runner_script = os.path.join(self.mirage_home, "experiments", "runner.sh")
        cmd = [
            runner_script,
            "--exp-id",
            exp_id,
            "--arms",
            ",".join(arms),
            "--personas",
            ",".join(personas),
            "--seeds",
            ",".join(str(s) for s in seeds),
            "--repetitions",
            str(repetitions),
            "--steps",
            str(steps),
            "--delay",
            str(delay),
        ]

        worker = threading.Thread(
            target=self._run_job_process,
            args=(job_id, cmd, 300),  # 300s timeout for experiments
            daemon=True,
        )
        worker.start()

        return True, "Experiment matrix successfully dispatched", job_record

    def _run_job_process(self, job_id: str, cmd: List[str], timeout: int):
        """Worker thread executing the subprocess securely."""
        log_file_path = os.path.join(self.jobs_dir, f"{job_id}.log")
        start_time = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with self._lock:
            if job_id in self._jobs:
                self._jobs[job_id]["status"] = "running"
                self._jobs[job_id]["started_at"] = start_time

        env = os.environ.copy()
        env["MIRAGE_HOME"] = self.mirage_home

        try:
            with open(log_file_path, "w", encoding="utf-8") as log_f:
                proc = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    env=env,
                    cwd=self.mirage_home,
                )

                output_lines: List[str] = []
                for line in proc.stdout:
                    log_f.write(line)
                    log_f.flush()
                    output_lines.append(line.rstrip())
                    # Keep memory footprint bounded
                    if len(output_lines) > 200:
                        output_lines = output_lines[-100:]

                if proc.stdout:
                    proc.stdout.close()
                proc.wait(timeout=timeout)
                exit_code = proc.returncode

            completed_time = datetime.datetime.now(datetime.timezone.utc).isoformat()
            with self._lock:
                if job_id in self._jobs:
                    self._jobs[job_id]["status"] = "completed" if exit_code == 0 else "failed"
                    self._jobs[job_id]["completed_at"] = completed_time
                    self._jobs[job_id]["exit_code"] = exit_code
                    self._jobs[job_id]["logs"] = output_lines[-50:]
                    if exit_code != 0:
                        self._jobs[job_id]["error"] = f"Process exited with non-zero code {exit_code}"

        except subprocess.TimeoutExpired:
            proc.kill()
            completed_time = datetime.datetime.now(datetime.timezone.utc).isoformat()
            with self._lock:
                if job_id in self._jobs:
                    self._jobs[job_id]["status"] = "failed"
                    self._jobs[job_id]["completed_at"] = completed_time
                    self._jobs[job_id]["error"] = f"Execution timed out after {timeout} seconds"
        except Exception as e:
            completed_time = datetime.datetime.now(datetime.timezone.utc).isoformat()
            with self._lock:
                if job_id in self._jobs:
                    self._jobs[job_id]["status"] = "failed"
                    self._jobs[job_id]["completed_at"] = completed_time
                    self._jobs[job_id]["error"] = f"Execution exception: {str(e)}"
