#!/usr/bin/env bash
# Two-step ModelCar build for linux/amd64 (OpenShift AI on x86_64).
#   1. Download weights into ./models (skipped when they are already there)
#   2. Build an OCI image that only copies those files, then push it
set -euo pipefail

IMAGE="${IMAGE:-quay.io/rh-demos/modelcar-qwen2-5-1-5b-instruct:1.0}"
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

if [[ -f models/config.json ]] && compgen -G "models/*.safetensors" >/dev/null; then
  echo "==> ./models already has weights, skipping download"
else
  echo "==> Downloading model to ./models"
  PY="${PY:-}"
  if [[ -z "$PY" ]]; then
    if [[ -x /usr/local/bin/python3.13 ]]; then
      PY=/usr/local/bin/python3.13
    else
      PY=python3
    fi
  fi
  if [[ ! -x .venv/bin/python ]]; then
    "$PY" -m venv .venv
    .venv/bin/pip install -q huggingface_hub
  fi
  .venv/bin/python download.py
fi

echo "==> Building ${IMAGE} (linux/amd64, oci)"
podman build \
  --platform linux/amd64 \
  --format=oci \
  -t "$IMAGE" \
  "$DIR"

echo "==> Pushing ${IMAGE}"
podman push "$IMAGE"
echo "==> Pushed ${IMAGE}"
