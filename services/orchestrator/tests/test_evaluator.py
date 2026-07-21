"""Evaluator tests — M3-05."""

from __future__ import annotations

from pathlib import Path

import pytest

from src import workspace
from src.evaluator import run_checks


@pytest.fixture(autouse=True)
def reset_workspace(tmp_path: Path) -> None:
    workspace.clear_workspace_for_tests()
    workspace.set_workspace(str(tmp_path))


def test_file_exists_check_passes(tmp_path: Path) -> None:
    target = tmp_path / "docs" / "verify.md"
    target.parent.mkdir()
    target.write_text("ok", encoding="utf-8")

    result, logs = run_checks([{"type": "file_exists", "path": "docs/verify.md"}])
    assert result == "passed"
    assert any("OK" in line for line in logs)


def test_file_exists_check_fails_when_missing() -> None:
    result, logs = run_checks([{"type": "file_exists", "path": "docs/missing.md"}])
    assert result == "failed"
    assert any("FAILED" in line for line in logs)


def test_shell_check_string_is_split_without_shell(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: dict[str, object] = {}

    def fake_run_cli(command, *, cwd=None, timeout=0):
        seen["command"] = command
        seen["cwd"] = cwd
        seen["timeout"] = timeout
        from src.adapters.cli_adapter import CliResult

        return CliResult(command=list(command), exit_code=0, stdout="ok", stderr="")

    monkeypatch.setattr("src.evaluator.run_cli", fake_run_cli)

    result, logs = run_checks([{"type": "shell", "command": "python -m pytest"}])

    assert result == "passed"
    assert seen["command"] == ["python", "-m", "pytest"]
    assert any("ok" in line for line in logs)


def test_shell_check_rejects_invalid_command_string() -> None:
    result, logs = run_checks([{"type": "shell", "command": "python 'unterminated"}])

    assert result == "failed"
    assert any("invalid shell command" in line for line in logs)
