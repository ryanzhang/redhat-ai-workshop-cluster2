#!/usr/bin/env python3
"""Download the model into ./models next to this script.

The image build only copies that directory. Re-running this script resumes
an incomplete download and does nothing once the files are present.
"""
import os
from pathlib import Path

from huggingface_hub import snapshot_download

MODEL_ID = os.environ.get("MODEL_ID", "Qwen/Qwen2.5-1.5B-Instruct")
LOCAL_DIR = Path(__file__).resolve().parent / "models"


def main() -> None:
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    token = os.environ.get("HF_TOKEN") or None
    print(f"Downloading {MODEL_ID} -> {LOCAL_DIR}", flush=True)
    snapshot_download(
        repo_id=MODEL_ID,
        local_dir=str(LOCAL_DIR),
        token=token,
        ignore_patterns=["*.bin", "original/*", "*.gguf", "*.ot", "*.msgpack"],
    )
    config = LOCAL_DIR / "config.json"
    weights = list(LOCAL_DIR.glob("*.safetensors"))
    if not config.is_file() or not weights:
        raise SystemExit(f"Download incomplete: config={config.is_file()} safetensors={len(weights)}")
    print(f"Download complete ({len(weights)} safetensors file(s))", flush=True)


if __name__ == "__main__":
    main()
