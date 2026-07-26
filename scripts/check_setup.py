#!/usr/bin/env python3
"""Cross-platform environment check for D-Lab Vox Video.

This script only uses the Python standard library. Run it through the
d-lab-vox-video Conda environment; it never prints GEMINI_API_KEY.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
from typing import Sequence

from local_secrets import SecretConfigError, load_api_key


ENV_NAME = "d-lab-vox-video"
MIN_PYTHON = (3, 10)
MIN_GOOGLE_GENAI = (2, 10, 0)


class CheckError(RuntimeError):
    """An environment check failed with a user-facing explanation."""


def platform_details() -> tuple[str, str, bool]:
    system = platform.system()
    machine = platform.machine().lower()
    if system == "Darwin":
        supported = machine in {"arm64", "x86_64"}
    elif system == "Windows":
        supported = machine in {"amd64", "x86_64"}
    else:
        supported = False
    return system, machine, supported


def normalize_conda_candidate(path: str | os.PathLike[str]) -> Path | None:
    candidate = Path(path).expanduser()
    if os.name == "nt" and candidate.suffix.lower() in {".bat", ".cmd"}:
        base = candidate.parent.parent
        executable = base / "Scripts" / "conda.exe"
        if executable.is_file():
            candidate = executable
    return candidate.resolve() if candidate.is_file() else None


def conda_candidates(explicit: str | None) -> list[Path]:
    candidates: list[str | os.PathLike[str]] = []
    if explicit:
        candidates.append(explicit)

    command = shutil.which("conda")
    if command:
        candidates.append(command)

    conda_exe = os.environ.get("CONDA_EXE")
    if conda_exe:
        candidates.append(conda_exe)

    home = Path.home()
    if os.name == "nt":
        candidates.extend(
            [
                home / "miniconda3" / "Scripts" / "conda.exe",
                home / "anaconda3" / "Scripts" / "conda.exe",
            ]
        )
    else:
        candidates.extend(
            [
                home / "miniconda3" / "bin" / "conda",
                home / "anaconda3" / "bin" / "conda",
            ]
        )

    found: list[Path] = []
    seen: set[str] = set()
    for raw_candidate in candidates:
        candidate = normalize_conda_candidate(raw_candidate)
        if candidate is None:
            continue
        key = os.path.normcase(str(candidate))
        if key not in seen:
            seen.add(key)
            found.append(candidate)
    return found


def run(
    command: Sequence[str | os.PathLike[str]],
    *,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            [str(part) for part in command],
            check=False,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise CheckError(f"无法执行命令：{command[0]}（{exc}）") from exc


def find_conda(explicit: str | None) -> Path:
    for candidate in conda_candidates(explicit):
        result = run([candidate, "--version"], timeout=30)
        if result.returncode == 0:
            return candidate
    raise CheckError(
        "未找到可用的 Conda。请先运行 macOS 的 scripts/setup-macos.sh，"
        "或 Windows 的 scripts/setup-windows.ps1。"
    )


def parse_json_output(output: str, description: str) -> dict:
    start = output.find("{")
    end = output.rfind("}")
    if start < 0 or end < start:
        raise CheckError(f"{description}没有返回有效 JSON。")
    try:
        return json.loads(output[start : end + 1])
    except json.JSONDecodeError as exc:
        raise CheckError(f"无法解析{description}：{exc}") from exc


def conda_command(conda: Path, *args: str, timeout: int = 120) -> str:
    result = run([conda, *args], timeout=timeout)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise CheckError(
            f"Conda 命令失败：{' '.join(args)}"
            + (f"\n{detail}" if detail else "")
        )
    return result.stdout.strip()


def environment_path(conda: Path) -> Path:
    output = conda_command(conda, "env", "list", "--json")
    data = parse_json_output(output, "Conda 环境列表")
    for raw_path in data.get("envs", []):
        path = Path(raw_path)
        if path.name.lower() == ENV_NAME:
            return path
    raise CheckError(
        f"未找到 {ENV_NAME} 环境。请重新运行对应平台的 setup 脚本。"
    )


def run_in_env(
    conda: Path,
    *args: str,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    return run([conda, "run", "-n", ENV_NAME, *args], timeout=timeout)


def require_env_command(
    conda: Path,
    description: str,
    *args: str,
    timeout: int = 120,
) -> str:
    result = run_in_env(conda, *args, timeout=timeout)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise CheckError(
            f"{description}检查失败。"
            + (f"\n{detail}" if detail else "")
        )
    return result.stdout.strip()


def version_tuple(value: str, width: int = 3) -> tuple[int, ...]:
    parts = [int(item) for item in re.findall(r"\d+", value)[:width]]
    return tuple(parts + [0] * (width - len(parts)))


def first_version_line(output: str, tool: str) -> str:
    for line in output.splitlines():
        match = re.search(rf"\b{re.escape(tool)} version\s+([^\s]+)", line)
        if match:
            return match.group(1)
    first_line = next((line.strip() for line in output.splitlines() if line.strip()), "")
    return first_line or "未知"


def quote_command_part(value: str) -> str:
    if os.name == "nt":
        return f'"{value}"'
    return "'" + value.replace("'", "'\"'\"'") + "'"


def distribution_description(root_prefix: Path) -> tuple[str, str]:
    lowered = root_prefix.name.lower()
    if "miniconda" in lowered:
        return "Miniconda", str(root_prefix)
    if "anaconda" in lowered:
        return "Anaconda", f"未单独安装（复用 Anaconda：{root_prefix}）"
    return "Conda", f"未单独确认（复用 Conda：{root_prefix}）"


def optional_tts_status(conda: Path, skill_root: Path) -> str:
    tts_root = skill_root / ".runtime" / "qwen3-tts"
    prefix = tts_root / "env"
    model = (
        tts_root
        / "models"
        / "Qwen3-TTS-12Hz-0.6B-CustomVoice"
    )
    environment_present = (prefix / "conda-meta").is_dir()
    model_present = (model / "config.json").is_file() and any(
        model.rglob("*.safetensors")
    )
    if not environment_present and not model_present:
        return "未安装（可选；视频仍可正常生成）"
    if not environment_present or not model_present:
        return f"安装不完整；重新运行 setup 可续装（{tts_root}）"
    result = run(
        [
            str(conda),
            "run",
            "-p",
            str(prefix),
            "python",
            "-c",
            (
                "import json, qwen_tts, torch, soundfile; "
                "print(json.dumps({"
                "'torch': torch.__version__, "
                "'cuda_available': torch.cuda.is_available(), "
                "'cuda_runtime': torch.version.cuda, "
                "'gpu': torch.cuda.get_device_name(0) if torch.cuda.is_available() else None"
                "}, ensure_ascii=False))"
            ),
        ],
        timeout=120,
    )
    if result.returncode != 0:
        return f"环境导入失败；重新运行 setup 修复（{prefix}）"
    try:
        details = parse_json_output(result.stdout or "", "Qwen3-TTS 状态")
    except CheckError:
        return f"环境状态无法解析；重新运行 setup 修复（{prefix}）"
    if details.get("cuda_available"):
        return (
            f"已安装（环境：{prefix}；PyTorch：{details.get('torch', '未知')}；"
            f"CUDA：{details.get('cuda_runtime', '未知')}；"
            f"GPU：{details.get('gpu', '未知')}）"
        )
    nvidia_present = shutil.which("nvidia-smi") is not None
    if os.name == "nt" and nvidia_present:
        return (
            f"需要修复：检测到 NVIDIA，但当前是 CPU/不可用的 PyTorch "
            f"{details.get('torch', '未知')}；重新运行 setup 安装 CUDA 版（{prefix}）"
        )
    return (
        f"已安装，CPU 模式（环境：{prefix}；PyTorch："
        f"{details.get('torch', '未知')}；未检测到可用 NVIDIA CUDA）"
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="检查 D-Lab Vox Video 的独立 Conda 环境。"
    )
    parser.add_argument(
        "--conda",
        help="Conda 可执行文件的绝对路径；省略时按 conda、~/miniconda3、~/anaconda3 的顺序检测。",
    )
    args = parser.parse_args()

    system, machine, supported = platform_details()
    if not supported:
        print(
            f"FAIL  不支持的平台：{system or '未知系统'} / {machine or '未知架构'}。\n"
            "当前仅支持 macOS arm64、macOS x86_64、Windows 10/11 x64；"
            "不会猜测或执行其他平台的安装命令。",
            file=sys.stderr,
        )
        return 1

    try:
        conda = find_conda(args.conda)
        conda_version_output = conda_command(conda, "--version", timeout=30)

        info_output = conda_command(conda, "info", "--json")
        info = parse_json_output(info_output, "Conda 信息")
        root_prefix = Path(info.get("root_prefix") or conda.parent.parent)
        env_prefix = environment_path(conda)

        python_version = require_env_command(
            conda,
            "Python",
            "python",
            "-c",
            "import platform; print(platform.python_version())",
        ).splitlines()[-1].strip()
        if version_tuple(python_version, 2) < MIN_PYTHON:
            raise CheckError(
                f"Python 版本过低：{python_version}；需要 >= {'.'.join(map(str, MIN_PYTHON))}。"
            )

        google_genai_version = require_env_command(
            conda,
            "google-genai",
            "python",
            "-c",
            "from google import genai; print(genai.__version__)",
        ).splitlines()[-1].strip()
        if version_tuple(google_genai_version) < MIN_GOOGLE_GENAI:
            raise CheckError(
                "google-genai 版本过低："
                f"{google_genai_version}；需要 >= 2.10.0。"
            )

        httpx_versions = require_env_command(
            conda,
            "httpx[socks]",
            "python",
            "-c",
            (
                "import httpx, socksio; "
                "from importlib.metadata import version; "
                "print(httpx.__version__ + ' / socksio ' + version('socksio'))"
            ),
        ).splitlines()[-1].strip()

        if os.name == "nt":
            ffmpeg_command = ("cmd.exe", "/d", "/s", "/c", "ffmpeg -version")
            ffprobe_command = ("cmd.exe", "/d", "/s", "/c", "ffprobe -version")
        else:
            ffmpeg_command = ("ffmpeg", "-version")
            ffprobe_command = ("ffprobe", "-version")

        ffmpeg_output = require_env_command(
            conda, "ffmpeg", *ffmpeg_command, timeout=60
        )
        ffprobe_output = require_env_command(
            conda, "ffprobe", *ffprobe_command, timeout=60
        )
        ffmpeg_version = first_version_line(ffmpeg_output, "ffmpeg")
        ffprobe_version = first_version_line(ffprobe_output, "ffprobe")

        skill_root = Path(__file__).resolve().parent.parent
        runner = skill_root / "scripts" / "run_with_local_env.py"
        help_result = run_in_env(
            conda, "python", str(runner), "--help", timeout=60
        )
        if help_result.returncode != 0:
            detail = (help_result.stderr or help_result.stdout).strip()
            raise CheckError(
                "视频运行入口无法完成 generate_video.py 帮助信息/基础导入检查。"
                + (f"\n{detail}" if detail else "")
            )

        distribution, miniconda_location = distribution_description(root_prefix)
        tts_status = optional_tts_status(conda, skill_root)
        try:
            api_key, api_key_source = load_api_key(skill_root)
        except SecretConfigError as exc:
            raise CheckError(str(exc)) from exc
        api_key_set = bool(api_key)
        conda_label = conda_version_output.splitlines()[-1].strip()

        print("D-Lab Vox Video 安装后验证")
        print(f"PASS  系统与架构：{system} / {machine}")
        if system == "Darwin" and machine == "x86_64":
            print(
                "WARN  Intel Mac 使用最后仍可获得的兼容 Miniconda 安装器；"
                "后续 Miniconda 新版本支持可能受限。"
            )
        print(f"PASS  Conda：{conda_label}（{distribution}）")
        print(f"PASS  Conda 可执行文件：{conda}")
        print(f"PASS  Miniconda 安装位置：{miniconda_location}")
        print(f"PASS  Conda 环境位置：{env_prefix}")
        print(f"PASS  Python：{python_version}")
        print(f"PASS  ffmpeg：{ffmpeg_version}")
        print(f"PASS  ffprobe：{ffprobe_version}")
        print(f"PASS  google-genai：{google_genai_version}")
        print(f"PASS  httpx / SOCKS：{httpx_versions}")
        print(f"INFO  可选 Qwen3-TTS：{tts_status}")
        print("PASS  generate_video.py：通过本地密钥入口完成帮助信息与基础导入")
        if api_key_set and api_key_source == "project-local .env":
            print("PASS  GEMINI_API_KEY：项目内 .env 已配置（密钥内容未显示）")
        elif api_key_set:
            print(
                "WARN  GEMINI_API_KEY：正在兼容使用进程/系统环境变量；"
                "建议迁移到本 skill 根目录的 .env（密钥内容未显示）"
            )
        else:
            print(
                "WARN  GEMINI_API_KEY：项目内 .env 尚未配置"
                "（密钥内容不会被显示）"
            )

        conda_part = quote_command_part(str(conda))
        runner_part = quote_command_part(str(runner))
        conda_invocation = f"& {conda_part}" if os.name == "nt" else conda_part
        print("\n如何运行 skill：")
        print(
            f"  {conda_invocation} run -n {ENV_NAME} python "
            f"{runner_part} --help"
        )
        print("  实际生成时把 --help 替换为 SKILL.md 中的 --batch 等参数。")
        if not api_key_set:
            configure_script = (
                skill_root / "scripts" / "configure-api-key.ps1"
                if os.name == "nt"
                else skill_root / "scripts" / "configure-api-key.sh"
            )
            print("\n配置项目内 API key：")
            if os.name == "nt":
                print(
                    "  powershell -ExecutionPolicy Bypass -File "
                    f"{quote_command_part(str(configure_script))}"
                )
            else:
                print(f"  bash {quote_command_part(str(configure_script))}")
        print("\n只删除本 skill 的环境：")
        print(f"  {conda_invocation} env remove -n {ENV_NAME} -y")
        print("\n系统配置修改：")
        print("  未修改系统 Python，未永久修改系统级 PATH，未启用 base 自动激活。")
        print(
            "  setup 脚本只会在需要时新增用户目录下的 Miniconda，"
            f"以及独立的 {ENV_NAME} 环境。"
        )
        print(
            "  Conda/PyPI 镜像只在 setup 进程内临时生效，"
            "不会修改用户 .condarc、pip.ini 或全局 pip 配置。"
        )
        print(
            "  GEMINI_API_KEY 默认只保存在本 skill 根目录的 .env，"
            "不会写入系统环境变量或 shell/PowerShell 配置。"
        )
        print(
            "  可选 Qwen3-TTS（若用户确认安装）只位于本 skill 的 "
            ".runtime/qwen3-tts，不注册系统 Python 或全局变量。"
        )

        return 0 if api_key_set else 2
    except CheckError as exc:
        print(f"FAIL  {exc}", file=sys.stderr)
        print(
            "请重新运行对应平台的 setup 脚本；它会保留现有环境并只补齐缺失依赖。",
            file=sys.stderr,
        )
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
