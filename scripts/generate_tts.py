#!/usr/bin/env python3
"""Generate optional local narration with Qwen3-TTS."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys
from typing import Any


def safe_name(value: str, fallback: str) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*\x00-\x1f]+', "-", value).strip(" .-")
    return cleaned[:80] or fallback


def choose_runtime(torch: Any) -> tuple[str, Any]:
    if torch.cuda.is_available():
        dtype = (
            torch.bfloat16
            if torch.cuda.is_bf16_supported()
            else torch.float16
        )
        return "cuda:0", dtype
    if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
        return "mps", torch.float32
    return "cpu", torch.float32


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Generate a batch of project-local Qwen3-TTS WAV files."
    )
    parser.add_argument("--batch", required=True, help="TTS jobs JSON array")
    parser.add_argument("--output-dir", required=True)
    parser.add_argument(
        "--model-path",
        help="Local Qwen3-TTS model directory; defaults to this skill's .runtime folder",
    )
    parser.add_argument("--speaker", default="Vivian")
    parser.add_argument("--language", default="Chinese")
    args = parser.parse_args()

    skill_root = Path(__file__).resolve().parent.parent
    model_path = (
        Path(args.model_path).expanduser().resolve()
        if args.model_path
        else skill_root
        / ".runtime"
        / "qwen3-tts"
        / "models"
        / "Qwen3-TTS-12Hz-0.6B-CustomVoice"
    )
    if not (model_path / "config.json").is_file():
        print(
            f"ERROR: Local Qwen3-TTS model is missing at {model_path}. "
            "Rerun the platform setup and choose the optional TTS installation.",
            file=sys.stderr,
        )
        return 2

    try:
        jobs = json.loads(Path(args.batch).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"ERROR: Unable to read TTS batch: {exc}", file=sys.stderr)
        return 1
    if not isinstance(jobs, list):
        print("ERROR: TTS batch must be a JSON array.", file=sys.stderr)
        return 1

    try:
        import soundfile as sf
        import torch
        from qwen_tts import Qwen3TTSModel
    except ImportError as exc:
        print(
            f"ERROR: Qwen3-TTS environment is incomplete: {exc}. "
            "Rerun the optional TTS setup.",
            file=sys.stderr,
        )
        return 2

    device, dtype = choose_runtime(torch)
    print(f"Loading local Qwen3-TTS model on {device}; this may take a while...")
    try:
        model = Qwen3TTSModel.from_pretrained(
            str(model_path),
            device_map=device,
            dtype=dtype,
            local_files_only=True,
        )
    except Exception as exc:
        print(
            f"ERROR: Qwen3-TTS could not load on {device}: {exc}. "
            "Windows/macOS and CPU performance depend on the installed PyTorch build.",
            file=sys.stderr,
        )
        return 1

    output_dir = Path(args.output_dir).expanduser().resolve()
    output_dir.mkdir(parents=True, exist_ok=True)
    results: list[dict[str, Any]] = []
    for index, job in enumerate(jobs, start=1):
        if not isinstance(job, dict) or not str(job.get("text", "")).strip():
            results.append(
                {"index": index, "status": "SKIPPED", "error": "Missing text"}
            )
            continue
        item_id = safe_name(
            str(job.get("id") or job.get("name") or f"{index:02d}"),
            f"{index:02d}",
        )
        output = output_dir / f"{item_id}.wav"
        try:
            wavs, sample_rate = model.generate_custom_voice(
                text=str(job["text"]),
                language=str(job.get("language") or args.language),
                speaker=str(job.get("speaker") or args.speaker),
                instruct=str(job.get("instruct") or ""),
            )
            sf.write(str(output), wavs[0], sample_rate)
            results.append(
                {
                    "id": item_id,
                    "status": "SUCCESS",
                    "text": str(job["text"]),
                    "audio_path": str(output),
                    "video_path": job.get("video"),
                    "sample_rate": sample_rate,
                    "duration_seconds": round(len(wavs[0]) / sample_rate, 3),
                }
            )
            print(f"[SUCCESS] {item_id} -> {output}")
        except Exception as exc:
            results.append(
                {
                    "id": item_id,
                    "status": "FAILED",
                    "text": str(job["text"]),
                    "error": str(exc),
                }
            )
            print(f"[FAILED] {item_id}: {exc}", file=sys.stderr)

    results_path = output_dir / "tts-results.json"
    results_path.write_text(
        json.dumps(results, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    failed = sum(result["status"] == "FAILED" for result in results)
    print(f"TTS results: {results_path}")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
