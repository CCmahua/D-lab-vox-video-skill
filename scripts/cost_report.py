#!/usr/bin/env python3
"""Build human-readable Gemini Omni Flash token and cost estimates."""

from __future__ import annotations

import json
from pathlib import Path
import subprocess
from typing import Any, Iterable


DEFAULT_PRICING_FILE = Path(__file__).resolve().parent.parent / "pricing.json"


def load_pricing(path: str | Path | None = None) -> dict[str, Any]:
    pricing_path = Path(path) if path else DEFAULT_PRICING_FILE
    try:
        pricing = json.loads(pricing_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Unable to read pricing snapshot {pricing_path}: {exc}") from exc
    required = pricing.get("standard_paid_tier", {})
    for key in (
        "input_usd_per_million_tokens",
        "video_output_usd_per_million_tokens",
        "video_output_tokens_per_second_720p",
    ):
        if not isinstance(required.get(key), (int, float)):
            raise RuntimeError(f"Pricing snapshot is missing numeric field: {key}")
    return pricing


def _usage_number(usage: Any, name: str) -> int | None:
    if usage is None:
        return None
    if isinstance(usage, dict):
        value = usage.get(name)
    else:
        value = getattr(usage, name, None)
    if isinstance(value, (int, float)) and value >= 0:
        return int(value)
    return None


def probe_duration_seconds(video_path: str | Path) -> float | None:
    try:
        completed = subprocess.run(
            [
                "ffprobe",
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "default=noprint_wrappers=1:nokey=1",
                str(video_path),
            ],
            capture_output=True,
            text=True,
            check=False,
            timeout=30,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if completed.returncode != 0:
        return None
    try:
        duration = float(completed.stdout.strip())
    except ValueError:
        return None
    return duration if duration > 0 else None


def build_cost_record(
    *,
    interaction: Any,
    model: str,
    output_path: str | Path,
    requested_duration_seconds: float | None,
) -> dict[str, Any]:
    pricing = load_pricing()
    rates = pricing["standard_paid_tier"]
    usage = getattr(interaction, "usage", None)
    input_tokens = _usage_number(usage, "total_input_tokens")
    api_output_tokens = _usage_number(usage, "total_output_tokens")
    total_tokens_from_api = _usage_number(usage, "total_tokens")
    actual_duration = probe_duration_seconds(output_path)
    duration = actual_duration or requested_duration_seconds

    if api_output_tokens is not None and api_output_tokens > 0:
        output_tokens = api_output_tokens
        output_token_source = "api_usage"
    elif duration is not None:
        output_tokens = round(
            duration * rates["video_output_tokens_per_second_720p"]
        )
        output_token_source = "duration_estimate"
    else:
        output_tokens = None
        output_token_source = "unavailable"

    input_cost = (
        input_tokens * rates["input_usd_per_million_tokens"] / 1_000_000
        if input_tokens is not None
        else None
    )
    output_cost = (
        output_tokens
        * rates["video_output_usd_per_million_tokens"]
        / 1_000_000
        if output_tokens is not None
        else None
    )
    known_cost = sum(value for value in (input_cost, output_cost) if value is not None)
    combined_tokens = (
        total_tokens_from_api
        if total_tokens_from_api is not None
        else (
            input_tokens + output_tokens
            if input_tokens is not None and output_tokens is not None
            else output_tokens
        )
    )

    return {
        "model": model,
        "output_path": str(Path(output_path)),
        "duration_seconds": round(duration, 3) if duration is not None else None,
        "input_tokens": input_tokens,
        "video_output_tokens": output_tokens,
        "combined_tokens": combined_tokens,
        "output_token_source": output_token_source,
        "input_cost_usd": round(input_cost, 6) if input_cost is not None else None,
        "video_output_cost_usd": (
            round(output_cost, 6) if output_cost is not None else None
        ),
        "known_estimated_cost_usd": round(known_cost, 6),
        "input_cost_included": input_cost is not None,
        "pricing_as_of": pricing["as_of"],
        "pricing_source": pricing["source"],
        "note": pricing["disclaimer"],
    }


def write_cost_report(
    records: Iterable[dict[str, Any]],
    json_path: str | Path,
) -> tuple[Path, Path]:
    records_list = list(records)
    pricing = load_pricing()
    json_output = Path(json_path)
    json_output.parent.mkdir(parents=True, exist_ok=True)
    markdown_output = json_output.with_suffix(".md")
    total_known_cost = sum(
        float(record.get("known_estimated_cost_usd") or 0)
        for record in records_list
    )
    total_known_tokens = sum(
        int(record.get("combined_tokens") or 0) for record in records_list
    )
    all_input_known = all(
        record.get("input_cost_included", False) for record in records_list
    )
    report = {
        "pricing": pricing,
        "summary": {
            "successful_videos": len(records_list),
            "combined_tokens_or_known_output_tokens": total_known_tokens,
            "known_estimated_cost_usd": round(total_known_cost, 6),
            "all_input_costs_included": all_input_known,
        },
        "items": records_list,
    }
    json_output.write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    lines = [
        "# Gemini Omni Flash 费用估算",
        "",
        f"- 成功视频：{len(records_list)}",
        f"- 已知/估算 token 合计：{total_known_tokens:,}",
        f"- 已知费用合计：约 ${total_known_cost:.4f} USD",
        f"- 输入费用是否全部计入：{'是' if all_input_known else '否'}",
        f"- 价格快照：{pricing['as_of']}",
        f"- 官方价格页：{pricing['source']}",
        "",
        "| 视频 | 时长 | 输入 token | 视频输出 token | 估算费用 |",
        "|---|---:|---:|---:|---:|",
    ]
    for record in records_list:
        input_label = (
            f"{record['input_tokens']:,}"
            if record.get("input_tokens") is not None
            else "API 未返回"
        )
        output_label = (
            f"{record['video_output_tokens']:,}"
            if record.get("video_output_tokens") is not None
            else "未知"
        )
        duration_label = (
            f"{record['duration_seconds']:.2f}s"
            if record.get("duration_seconds") is not None
            else "未知"
        )
        item_label = str(
            record.get("id") or Path(record["output_path"]).name
        ).replace("|", "\\|")
        lines.append(
            f"| {item_label} | {duration_label} | "
            f"{input_label} | {output_label} | "
            f"${record['known_estimated_cost_usd']:.4f} |"
        )
    lines.extend(
        [
            "",
            "> 这是估算，不是账单。API 未返回输入 token 时，合计只包含视频输出费用；"
            "Google 实际账单和最新价格优先。",
            "> 报告只覆盖 Gemini Omni Flash 视频请求，不包含 Codex imagegen、"
            "网络、电费或本地 Qwen3-TTS 计算成本。",
            "",
        ]
    )
    markdown_output.write_text("\n".join(lines), encoding="utf-8")
    return json_output, markdown_output
