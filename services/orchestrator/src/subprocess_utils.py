"""Small subprocess helpers shared by runtime adapters and tests."""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path


def normalize_command_executable(command: list[str]) -> list[str]:
    if not command:
        return command
    binary = command[0]
    if os.name == "nt" and binary in {"python", "python3"} and shutil.which(binary) is None:
        return [sys.executable, *command[1:]]
    return command


def clean_git_env(*, ceiling: Path | None = None) -> dict[str, str]:
    env = os.environ.copy()
    for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(key, None)
    if ceiling is not None:
        env["GIT_CEILING_DIRECTORIES"] = str(ceiling)
    return env
