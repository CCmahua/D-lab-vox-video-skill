#!/usr/bin/env python3
"""Load project-local secrets without logging their values."""

from __future__ import annotations

import os
from pathlib import Path


API_KEY_NAME = "GEMINI_API_KEY"


class SecretConfigError(RuntimeError):
    """The project-local secret file is present but malformed."""


def default_skill_root() -> Path:
    return Path(__file__).resolve().parent.parent


def _parse_env_value(raw_value: str, line_number: int) -> str:
    value = raw_value.strip()
    if not value:
        return ""
    if value[0] in {"'", '"'}:
        quote = value[0]
        if len(value) < 2 or value[-1] != quote:
            raise SecretConfigError(
                f".env 第 {line_number} 行的引号未闭合。"
            )
        value = value[1:-1]
    return value


def read_project_api_key(
    skill_root: str | os.PathLike[str] | None = None,
) -> tuple[str | None, bool]:
    """Return (key, env_file_exists) from <skill-root>/.env."""
    root = Path(skill_root) if skill_root is not None else default_skill_root()
    env_file = root / ".env"
    if not env_file.is_file():
        return None, False

    try:
        lines = env_file.read_text(encoding="utf-8-sig").splitlines()
    except OSError as exc:
        raise SecretConfigError(f"无法读取项目密钥文件 {env_file}：{exc}") from exc

    found: str | None = None
    for line_number, raw_line in enumerate(lines, start=1):
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        if "=" not in line:
            raise SecretConfigError(
                f".env 第 {line_number} 行格式无效；应使用 名称=值。"
            )
        name, raw_value = line.split("=", 1)
        if name.strip() == API_KEY_NAME:
            found = _parse_env_value(raw_value, line_number)

    return found or None, True


def load_api_key(
    skill_root: str | os.PathLike[str] | None = None,
) -> tuple[str | None, str]:
    """Load the local key first, with a legacy environment fallback."""
    project_key, env_file_exists = read_project_api_key(skill_root)
    if env_file_exists:
        return project_key, "project-local .env"

    legacy_key = os.environ.get(API_KEY_NAME)
    if legacy_key:
        return legacy_key, "legacy process/system environment"
    return None, "not configured"
