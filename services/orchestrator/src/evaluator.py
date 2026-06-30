"""Workflow check node execution (M3-05 / M3-06)."""

from __future__ import annotations

import subprocess
import shlex
from typing import Any

from src.adapters.cli_adapter import CliAdapterError, run_cli
from src.preferences_storage import tr
from src.terminal_logs import TAG_CHECK, tagged
from src.workspace import WorkspaceError, resolve_allowed_path, require_workspace


def _normalize_command(command: Any) -> list[str] | None:
    if isinstance(command, str):
        try:
            return shlex.split(command)
        except ValueError:
            return None
    if isinstance(command, list):
        argv = [str(part) for part in command]
        return argv if all(part.strip() for part in argv) else None
    return None


def run_checks(checks: list[dict[str, Any]]) -> tuple[str, list[str]]:
    """Run configured checks; return (passed|failed, log lines)."""
    logs: list[str] = []
    require_workspace()
    for index, check in enumerate(checks, start=1):
        check_type = check.get("type", "")
        if check_type == "file_exists":
            rel = str(check.get("path", ""))
            target = resolve_allowed_path(rel)
            if target.is_file():
                logs.append(tagged(TAG_CHECK, f"check {index} file_exists OK: {rel}"))
            else:
                logs.append(tagged(TAG_CHECK, f"check {index} file_exists FAILED: {rel}"))
                return "failed", logs
        elif check_type in {"shell", "lint"}:
            command = check.get("command")
            root = str(require_workspace())
            argv = _normalize_command(command)
            if not argv:
                logs.append(tagged(TAG_CHECK, f"check {index} invalid shell command"))
                return "failed", logs
            try:
                result = run_cli(argv, cwd=root, timeout=20.0)
                logs.append(tagged(TAG_CHECK, f"check {index} shell OK: {' '.join(result.command)}"))
                if result.stdout.strip():
                    logs.append(result.stdout.strip())
            except (CliAdapterError, subprocess.TimeoutExpired, OSError) as exc:
                logs.append(tagged(TAG_CHECK, f"check {index} shell FAILED: {exc}"))
                return "failed", logs
        else:
            logs.append(tagged(TAG_CHECK, f"check {index} unsupported type: {check_type}"))
            return "failed", logs
    return "passed", logs


def evaluate_node_data(data: dict[str, Any]) -> tuple[str, list[str]]:
    checks = data.get("checks", [])
    if not isinstance(checks, list):
        return "failed", [tr(tagged(TAG_CHECK, "checks configuration is invalid"), tagged(TAG_CHECK, "checks 配置无效"))]
    return run_checks(checks)
