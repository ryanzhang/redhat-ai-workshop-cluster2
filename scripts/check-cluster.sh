#!/usr/bin/env bash
# Runtime cluster health check for the Red Hat AI Workshop.
# Usage: bash scripts/check-cluster.sh
# Requires: oc login with cluster-admin privileges.

set -euo pipefail

PASS=0
FAIL=0

ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
fail() { echo "  🔴 FAIL: $*"; FAIL=$((FAIL+1)); }
warn() { echo "  ⚠️  WARN: $*"; }

echo ""
echo "=== Lab 集群运行时检查 ==="
echo ""

# ---------------------------------------------------------------------------
# 1. GPU Operator (nvidia-gpu-operator)
# ---------------------------------------------------------------------------
echo "1. GPU Operator 组件..."

GPU_NS="nvidia-gpu-operator"
REQUIRED_PODS=(
  "gpu-operator"
  "nvidia-driver-daemonset"
  "nvidia-container-toolkit-daemonset"
  "nvidia-device-plugin-daemonset"
  "nvidia-dcgm-exporter"
  "gpu-feature-discovery"
)

for label in "${REQUIRED_PODS[@]}"; do
  pod=$(oc get pods -n "$GPU_NS" --no-headers 2>/dev/null \
        | grep "^${label}" | grep -v "Completed" | head -1 || true)
  if [[ -z "$pod" ]]; then
    fail "GPU Operator: 未找到 ${label} pod"
  else
    phase=$(echo "$pod" | awk '{print $3}')
    if [[ "$phase" == "Running" ]]; then
      ok "GPU Operator: ${label} Running"
    else
      fail "GPU Operator: ${label} 状态 ${phase}（期望 Running）"
    fi
  fi
done

GPU_NODE=$(oc get nodes -l nvidia.com/gpu.present=true --no-headers 2>/dev/null | awk '{print $1}' | head -1)
if [[ -z "$GPU_NODE" ]]; then
  fail "GPU 节点: 未找到带 nvidia.com/gpu.present=true 标签的节点"
else
  GPU_COUNT=$(oc get node "$GPU_NODE" \
    -o jsonpath='{.status.allocatable.nvidia\.com/gpu}' 2>/dev/null || echo "0")
  GPU_COUNT=${GPU_COUNT:-0}
  if [[ "$GPU_COUNT" -gt 0 ]]; then
    ok "GPU 节点 ${GPU_NODE}: ${GPU_COUNT} nvidia.com/gpu 可分配"
  else
    fail "GPU 节点 ${GPU_NODE}: nvidia.com/gpu 可分配数量为 0"
  fi
fi

echo ""

# ---------------------------------------------------------------------------
# 2. vLLM 模型 (ws-model-onboarding) — 兼容 InferenceService / LLMInferenceService
# ---------------------------------------------------------------------------
echo "2. vLLM 模型服务 (ws-model-onboarding)..."

MODEL_NS="ws-model-onboarding"
MODEL_NAME="qwen2-5-1-5b-instruct"

# 自动检测当前部署的 IS 类型
llmis_ready=$(oc get llminferenceservices "$MODEL_NAME" -n "$MODEL_NS" \
              -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "")
is_ready=$(oc get inferenceservice "$MODEL_NAME" -n "$MODEL_NS" \
           -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "")

if [[ -n "$llmis_ready" ]]; then
  IS_KIND="LLMInferenceService"
  if [[ "$llmis_ready" == "True" ]]; then
    ok "LLMInferenceService ${MODEL_NAME} Ready（Day 3 模式：HTTPS port 8000）"
  else
    fail "LLMInferenceService ${MODEL_NAME} 未 Ready（status=${llmis_ready}）"
  fi
  POD_LABEL="app.kubernetes.io/name=${MODEL_NAME}"
elif [[ -n "$is_ready" ]]; then
  IS_KIND="InferenceService"
  if [[ "$is_ready" == "True" ]]; then
    ok "InferenceService ${MODEL_NAME} Ready（Day 1&2 模式：HTTP port 8080）"
  else
    fail "InferenceService ${MODEL_NAME} 未 Ready（status=${is_ready}）"
  fi
  POD_LABEL="serving.kserve.io/inferenceservice=${MODEL_NAME},component=predictor"
else
  IS_KIND=""
  fail "未找到 InferenceService 或 LLMInferenceService ${MODEL_NAME}（ns=${MODEL_NS}）"
  POD_LABEL=""
fi

if [[ -n "$POD_LABEL" ]]; then
  predictor=$(oc get pods -n "$MODEL_NS" -l "$POD_LABEL" \
              --no-headers 2>/dev/null | grep -v Completed | head -1 || true)
  if [[ -z "$predictor" ]]; then
    fail "${IS_KIND} workload pod 不存在（ns=${MODEL_NS}, label=${POD_LABEL}）"
  else
    ready=$(echo "$predictor" | awk '{print $2}')
    phase=$(echo "$predictor" | awk '{print $3}')
    if [[ "$phase" == "Running" ]]; then
      ok "${IS_KIND} pod Running (${ready})"
    else
      fail "${IS_KIND} pod 状态 ${phase}（期望 Running，ready=${ready}）"
    fi
  fi
fi

# Route 配置 + 可达性检查（两种模式）
route_json=$(oc get route "$MODEL_NAME" -n "$MODEL_NS" -o json 2>/dev/null || echo "")
if [[ -z "$route_json" ]]; then
  fail "Route ${MODEL_NAME} 不存在（ns=${MODEL_NS}）"
else
  route_host=$(echo "$route_json" | python3 -c "import sys,json; print(json.load(sys.stdin)['spec']['host'])" 2>/dev/null || echo "")
  route_svc=$(echo "$route_json"  | python3 -c "import sys,json; print(json.load(sys.stdin)['spec']['to']['name'])" 2>/dev/null || echo "")
  route_tls=$(echo "$route_json"  | python3 -c "import sys,json; print(json.load(sys.stdin)['spec']['tls']['termination'])" 2>/dev/null || echo "")

  # 验证 Route 目标 service 和 TLS 模式与当前 IS 类型匹配
  if [[ "$IS_KIND" == "LLMInferenceService" ]]; then
    expected_svc="${MODEL_NAME}-kserve-workload-svc"
    expected_tls="reencrypt"
  elif [[ "$IS_KIND" == "InferenceService" ]]; then
    expected_svc="${MODEL_NAME}-predictor"
    expected_tls="edge"
  else
    expected_svc=""
    expected_tls=""
  fi

  if [[ -n "$expected_svc" && "$route_svc" != "$expected_svc" ]]; then
    fail "Route 目标 service 不匹配：实际=${route_svc}，期望=${expected_svc}（${IS_KIND} 模式）"
  elif [[ -n "$expected_svc" ]]; then
    ok "Route 目标 service 正确：${route_svc}（${IS_KIND} 模式）"
  fi

  if [[ -n "$expected_tls" && "$route_tls" != "$expected_tls" ]]; then
    fail "Route TLS 不匹配：实际=${route_tls}，期望=${expected_tls}（${IS_KIND} 模式）"
  elif [[ -n "$expected_tls" ]]; then
    ok "Route TLS termination 正确：${route_tls}"
  fi

  # HTTP 可达性
  if [[ -n "$route_host" ]]; then
    http_code=$(curl -sk -o /dev/null -w '%{http_code}' \
                "https://${route_host}/v1/models" --max-time 10 || echo "000")
    if [[ "$http_code" == "200" ]]; then
      ok "Route ${MODEL_NAME} 可达（https://${route_host}/v1/models → 200）"
    elif [[ "$http_code" == "401" || "$http_code" == "403" ]]; then
      ok "Route ${MODEL_NAME} 可达（https://${route_host}/v1/models → ${http_code}，需认证属正常）"
    else
      fail "Route ${MODEL_NAME} 不可达（https://${route_host}/v1/models → ${http_code}）"
    fi
  fi
fi

echo ""

# ---------------------------------------------------------------------------
# 3. EvalHub (ws-eval)
# ---------------------------------------------------------------------------
echo "3. EvalHub (ws-eval)..."

EVAL_NS="ws-eval"

eh_phase=$(oc get evalhub evalhub -n "$EVAL_NS" \
           -o jsonpath='{.status.phase}' 2>/dev/null || echo "")
if [[ "$eh_phase" == "Ready" ]]; then
  ok "EvalHub CR phase: Ready"
elif [[ -z "$eh_phase" ]]; then
  fail "EvalHub CR 不存在或无法读取"
else
  fail "EvalHub CR phase: ${eh_phase}（期望 Ready）"
fi

eh_pod=$(oc get pods -n "$EVAL_NS" -l app=eval-hub --no-headers 2>/dev/null | head -1)
if [[ -z "$eh_pod" ]]; then
  fail "evalhub pod 不存在（ns=${EVAL_NS}）"
else
  ready=$(echo "$eh_pod" | awk '{print $2}')
  phase=$(echo "$eh_pod" | awk '{print $3}')
  if [[ "$phase" == "Running" ]]; then
    ok "evalhub pod Running (${ready})"
  else
    fail "evalhub pod 状态 ${phase}（ready=${ready}）"
  fi
fi

echo ""

# ---------------------------------------------------------------------------
# 4. MinIO (s3-storage)
# ---------------------------------------------------------------------------
echo "4. MinIO S3 存储 (s3-storage)..."

MINIO_NS="s3-storage"

minio_pod=$(oc get pods -n "$MINIO_NS" -l app=minio --no-headers 2>/dev/null | grep -v Completed | head -1 || true)
if [[ -z "$minio_pod" ]]; then
  fail "MinIO pod 不存在（ns=${MINIO_NS}）"
else
  phase=$(echo "$minio_pod" | awk '{print $3}')
  pod_name=$(echo "$minio_pod" | awk '{print $1}')
  if [[ "$phase" == "Running" ]]; then
    ok "MinIO pod Running"
    bucket=$(oc exec -n "$MINIO_NS" "$pod_name" -- mc ls local/ 2>/dev/null \
             | grep "mlflow-artifacts" || echo "")
    if [[ -n "$bucket" ]]; then
      ok "MinIO bucket mlflow-artifacts 存在"
    else
      fail "MinIO bucket mlflow-artifacts 不存在（lm-eval 结果无法写入）"
    fi
  else
    fail "MinIO pod 状态 ${phase}（期望 Running）"
  fi
fi

echo ""

# ---------------------------------------------------------------------------
# 5. Showroom (workshop-showroom)
# ---------------------------------------------------------------------------
echo "5. Showroom 教材服务 (workshop-showroom)..."

SHOWROOM_NS="workshop-showroom"

showroom_pod=$(oc get pods -n "$SHOWROOM_NS" -l app.kubernetes.io/name=showroom \
              --no-headers 2>/dev/null | head -1)
if [[ -z "$showroom_pod" ]]; then
  fail "showroom pod 不存在（ns=${SHOWROOM_NS}）"
else
  phase=$(echo "$showroom_pod" | awk '{print $3}')
  if [[ "$phase" == "Running" ]]; then
    ok "showroom pod Running"
  else
    fail "showroom pod 状态 ${phase}（期望 Running）"
  fi
fi

showroom_host=$(oc get route showroom -n "$SHOWROOM_NS" \
               -o jsonpath='{.spec.host}' 2>/dev/null || echo "")
if [[ -z "$showroom_host" ]]; then
  fail "showroom route 不存在"
else
  http_code=$(curl -sk -o /dev/null -w '%{http_code}' "https://${showroom_host}/" \
              --max-time 10 || echo "000")
  if [[ "$http_code" == "200" ]]; then
    ok "showroom HTTP 可达 (https://${showroom_host}/, 200)"
  else
    fail "showroom HTTP 不可达（https://${showroom_host}/, 返回 ${http_code}）"
  fi
fi

echo ""

# ---------------------------------------------------------------------------
# 6. ArgoCD Application 状态汇报 (openshift-gitops)
# ---------------------------------------------------------------------------
echo "6. ArgoCD Application 状态..."

ARGOCD_NS="openshift-gitops"
SKIP_APPS=()

apps=$(oc get applications.argoproj.io -n "$ARGOCD_NS" \
       --no-headers -o custom-columns="NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status" \
       2>/dev/null || echo "")

if [[ -z "$apps" ]]; then
  warn "ArgoCD: 无法读取 Application 列表（是否有权限？）"
else
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    name=$(echo "$line" | awk '{print $1}')
    sync=$(echo "$line" | awk '{print $2}')
    health=$(echo "$line" | awk '{print $3}')

    if [[ "$name" == "field-content-kueuefakegpu" ]]; then
      warn "ArgoCD ${name}: disabled（sync=${sync}, health=${health}）"
      continue
    fi

    if [[ "$sync" == "Synced" && "$health" == "Healthy" ]]; then
      ok "ArgoCD ${name}: Synced / Healthy"
    else
      warn "ArgoCD ${name}: sync=${sync}, health=${health}"
    fi
  done <<< "$apps"
fi

warn "ArgoCD maas-client-plugin: 未注册（MaaS 尚未部署）"

echo ""

# ---------------------------------------------------------------------------
# 汇总
# ---------------------------------------------------------------------------
echo "================================"
echo "  PASS: ${PASS}  FAIL: ${FAIL}"
echo "================================"
echo ""

if [[ "$FAIL" -gt 0 ]]; then
  echo "🔴 环境未就绪，请修复以上 FAIL 项后重新检查。"
  exit 1
else
  echo "✅ 所有检查通过，Lab 环境已就绪。"
  exit 0
fi
