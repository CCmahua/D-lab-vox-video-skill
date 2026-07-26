#!/usr/bin/env python3
"""Create stable with-audio, without-audio, and audio delivery folders."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import Any


def safe_name(value: str, fallback: str) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*\x00-\x1f]+', "-", value).strip(" .-")
    return cleaned[:80] or fallback


def run_ffmpeg(arguments: list[str]) -> None:
    completed = subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *arguments],
        text=True,
        capture_output=True,
        check=False,
    )
    if completed.returncode != 0:
        raise RuntimeError(completed.stderr.strip() or "ffmpeg failed")


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Unable to read {path}: {exc}") from exc


def infer_item_id(job: dict[str, Any], index: int, video: Path) -> str:
    explicit = job.get("id") or job.get("name")
    if explicit:
        return safe_name(str(explicit), f"{index:02d}")
    parents = video.parents
    inferred = parents[2].name if len(parents) >= 3 else video.stem
    return safe_name(inferred, f"{index:02d}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Organize generated videos and optional narration."
    )
    parser.add_argument("--project", required=True)
    parser.add_argument("--video-jobs", required=True)
    parser.add_argument(
        "--tts-results",
        help="Optional tts-results.json produced by generate_tts.py",
    )
    args = parser.parse_args()

    project = Path(args.project).expanduser().resolve()
    deliverables = project / "deliverables"
    with_audio = deliverables / "with-audio"
    without_audio = deliverables / "without-audio"
    audio_dir = deliverables / "audio"
    with_audio.mkdir(parents=True, exist_ok=True)
    without_audio.mkdir(parents=True, exist_ok=True)

    jobs = load_json(Path(args.video_jobs).expanduser().resolve())
    if not isinstance(jobs, list):
        print("ERROR: Video jobs file must contain a JSON array.", file=sys.stderr)
        return 1

    audio_by_id: dict[str, Path] = {}
    if args.tts_results:
        tts_results = load_json(Path(args.tts_results).expanduser().resolve())
        if not isinstance(tts_results, list):
            print("ERROR: TTS results must contain a JSON array.", file=sys.stderr)
            return 1
        audio_dir.mkdir(parents=True, exist_ok=True)
        for result in tts_results:
            if (
                isinstance(result, dict)
                and result.get("status") == "SUCCESS"
                and result.get("id")
                and result.get("audio_path")
            ):
                audio_by_id[str(result["id"])] = Path(result["audio_path"]).resolve()

    manifest: list[dict[str, Any]] = []
    failures = 0
    for index, job in enumerate(jobs, start=1):
        if not isinstance(job, dict) or not job.get("output"):
            failures += 1
            manifest.append(
                {"index": index, "status": "SKIPPED", "error": "Missing output path"}
            )
            continue
        source_video = Path(str(job["output"])).expanduser().resolve()
        item_id = infer_item_id(job, index, source_video)
        item: dict[str, Any] = {"id": item_id, "source_video": str(source_video)}
        if not source_video.is_file():
            failures += 1
            item.update(status="FAILED", error="Generated video is missing")
            manifest.append(item)
            continue

        silent_output = without_audio / f"{item_id}.mp4"
        try:
            run_ffmpeg(
                [
                    "-i",
                    str(source_video),
                    "-map",
                    "0:v:0",
                    "-c:v",
                    "copy",
                    "-an",
                    str(silent_output),
                ]
            )
            item["without_audio"] = str(silent_output)
            audio_source = audio_by_id.get(item_id)
            if audio_source and audio_source.is_file():
                copied_audio = audio_dir / f"{item_id}.wav"
                if audio_source != copied_audio:
                    shutil.copy2(audio_source, copied_audio)
                voiced_output = with_audio / f"{item_id}.mp4"
                run_ffmpeg(
                    [
                        "-i",
                        str(silent_output),
                        "-i",
                        str(copied_audio),
                        "-map",
                        "0:v:0",
                        "-map",
                        "1:a:0",
                        "-c:v",
                        "copy",
                        "-c:a",
                        "aac",
                        "-b:a",
                        "192k",
                        "-af",
                        "apad",
                        "-shortest",
                        str(voiced_output),
                    ]
                )
                item["audio"] = str(copied_audio)
                item["with_audio"] = str(voiced_output)
            item["status"] = "SUCCESS"
        except Exception as exc:
            failures += 1
            item.update(status="FAILED", error=str(exc))
        manifest.append(item)

    manifest_path = deliverables / "delivery-manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Without audio: {without_audio}")
    print(f"With audio: {with_audio}")
    if audio_by_id:
        print(f"Audio: {audio_dir}")
    print(f"Delivery manifest: {manifest_path}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
