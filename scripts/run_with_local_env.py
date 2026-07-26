#!/usr/bin/env python3
"""Run generate_video.py with the project-local GEMINI_API_KEY."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys

from local_secrets import API_KEY_NAME, SecretConfigError, load_api_key


def main() -> int:
    skill_root = Path(__file__).resolve().parent.parent
    generator = skill_root / "scripts" / "generate_video.py"
    arguments = sys.argv[1:]

    # Help/import validation does not contact Gemini and needs no secret.
    help_only = any(argument in {"-h", "--help"} for argument in arguments)
    child_environment = os.environ.copy()

    if not help_only:
        try:
            api_key, source = load_api_key(skill_root)
        except SecretConfigError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 2

        if not api_key:
            print(
                "ERROR: 尚未在本 skill 根目录的 .env 中配置 GEMINI_API_KEY。\n"
                "请运行 scripts/configure-api-key.ps1（Windows）或 "
                "scripts/configure-api-key.sh（macOS）。",
                file=sys.stderr,
            )
            return 2

        if source != "project-local .env":
            print(
                "WARN: 正在兼容使用旧的进程/系统 GEMINI_API_KEY；"
                "建议迁移到本 skill 根目录的 .env。",
                file=sys.stderr,
            )
        child_environment[API_KEY_NAME] = api_key

    completed = subprocess.run(
        [sys.executable, str(generator), *arguments],
        env=child_environment,
        check=False,
    )
    return completed.returncode


if __name__ == "__main__":
    raise SystemExit(main())
