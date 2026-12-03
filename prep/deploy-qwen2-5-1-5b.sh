#!/usr/bin/env bash
# Deploy Qwen2.5-1.5B-Instruct as a standard OpenShift AI vLLM InferenceService.
# The cluster GPU node advertises nvidia.com/gpu (device plugin) and is tainted
# nvidia.com/gpu=true:NoSchedule. ServingRuntime/vllm-qwen is already installed
# in the namespace and supplies the vLLM command line.
set -euo pipefail

NS=ws-model-onboarding
NAME=qwen2-5-1-5b-instruct
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)/deploy-qwen2-5-1-5b"

echo "==> Applying manifests into ${NS}"
oc apply -f "$DEPLOY_DIR/01-namespace.yaml"
oc apply -f "$DEPLOY_DIR/03-inference-service.yaml"

echo "==> Waiting for InferenceService/${NAME} to become Ready"
if ! oc wait --for=condition=Ready "inferenceservice/${NAME}" -n "$NS" --timeout=2400s; then
  echo "InferenceService did not become Ready. Current objects:"
  oc get inferenceservice,pods -n "$NS" -o wide || true
  oc describe "inferenceservice/${NAME}" -n "$NS" || true
  oc get pods -n "$NS" -o name | while read -r pod; do
    echo "----- ${pod} -----"
    oc describe -n "$NS" "$pod" || true
    oc logs -n "$NS" "$pod" --all-containers --tail=80 || true
  done
  exit 1
fi

echo "==> InferenceService status"
oc get inferenceservice "$NAME" -n "$NS"
oc get pods -n "$NS" -o wide

POD="$(oc get pods -n "$NS" -l "serving.kserve.io/inferenceservice=${NAME}" -o jsonpath='{.items[0].metadata.name}')"
echo "==> Probing ${POD}"
oc exec -n "$NS" "$POD" -c kserve-container -- python3 -c '
import json, urllib.request
base = "http://127.0.0.1:8080"
models = json.load(urllib.request.urlopen(base + "/v1/models"))
print(json.dumps(models, indent=2))
name = models["data"][0]["id"]
body = json.dumps({
    "model": name,
    "messages": [{"role": "user", "content": "Reply with the single word pong."}],
    "max_tokens": 16,
    "temperature": 0,
}).encode()
req = urllib.request.Request(base + "/v1/chat/completions", data=body, headers={"Content-Type": "application/json"})
print(json.dumps(json.load(urllib.request.urlopen(req)), indent=2))
'

echo "==> ${NAME} is serving"
