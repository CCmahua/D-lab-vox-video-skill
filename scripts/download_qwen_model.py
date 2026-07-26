#!/usr/bin/env python3
"""Download the optional Qwen3-TTS model into the skill-local runtime folder."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys


DEFAULT_MODEL_ID = "Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice"


def is_complete(path: Path) -> bool:
    return (path / "config.json").is_file() and any(path.rglob("*.safetensors"))


def download_modelscope(model_id: str, output: Path) -> None:
    from modelscope import snapshot_download

    snapshot_download(model_id, local_dir=str(output))


def download_huggingface(model_id: str, output: Path) -> None:
    from huggingface_hub import snapshot_download

    snapshot_download(repo_id=model_id, local_dir=str(output))


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Download Qwen3-TTS locally (ModelScope first, Hugging Face fallback)."
    )
    parser.add_argument("--model-id", default=DEFAULT_MODEL_ID)
    parser.add_argument("--output", required=True)
    parser.add_argument(
        "--source",
        choices=("auto", "modelscope", "huggingface"),
        default="auto",
    )
    args = parser.parse_args()
    output = Path(args.output).expanduser().resolve()
    output.mkdir(parents=True, exist_ok=True)

    if is_complete(output):
        print(f"Qwen3-TTS model already exists: {output}")
        return 0

    sources = (
        ("ModelScope", download_modelscope),
        ("Hugging Face", download_huggingface),
    )
    if args.source == "modelscope":
        sources = sources[:1]
    elif args.source == "huggingface":
        sources = sources[1:]

    errors: list[str] = []
    for label, downloader in sources:
        print(f"Downloading {args.model_id} from {label} into {output}...")
        try:
            downloader(args.model_id, output)
            if is_complete(output):
                print(f"Model download complete via {label}.")
                return 0
            errors.append(f"{label}: download returned without required model files")
        except Exception as exc:
            errors.append(f"{label}: {exc}")
            print(f"WARNING: {label} download failed: {exc}", file=sys.stderr)

    print(
        "ERROR: Qwen3-TTS model download failed. Partial files were kept for "
        "safe resume on the next setup run.",
        file=sys.stderr,
    )
    for error in errors:
        print(f"  - {error}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
