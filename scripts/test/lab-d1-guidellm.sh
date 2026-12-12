#!/usr/bin/env bash
# Lab D1 GuideLLM 测试脚本
# 验证：EvalHub GuideLLM 任务可提交、完成、并返回有效性能指标
# 用法：bash scripts/test/lab-d1-guidellm.sh [--keep]
# 前置：bash scripts/check-cluster.sh 已通过
# 无需清理（EvalHub job 不创建 K8s 资源）

set -uo pipefail

KEEP=false
[[ "${1:-}" == "--keep" ]] && KEEP=true

PASS=0; FAIL=0

ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
fail() { echo "  🔴 FAIL: $*"; FAIL=$((FAIL+1)); }
info() { echo "  ℹ️  $*"; }

NAMESPACE="ws-eval"
MODEL_NS="ws-model-onboarding"
MODEL_NAME="qwen2-5-1-5b-instruct"
MODEL_URI="http://${MODEL_NAME}-predictor.${MODEL_NS}.svc.cluster.local:8080/v1"
JOB_TIMEOUT=300   # 最多等待 5 分钟

echo ""
echo "=== D1 GuideLLM Lab 测试 ==="
echo ""

# ---------------------------------------------------------------------------
# Step 1: 前置检查
# ---------------------------------------------------------------------------
echo "1. 前置检查..."

EH_HOST=$(oc get route evalhub -n "$NAMESPACE" -o jsonpath='{.spec.host}' 2>/dev/null || true)
if [[ -z "$EH_HOST" ]]; then
  fail "EvalHub route 不存在（ns=${NAMESPACE}）"
  echo ""
  echo "🔴 前置条件不满足，退出测试。请先运行 check-cluster.sh"
  exit 1
fi
ok "EvalHub route: ${EH_HOST}"

EH="https://${EH_HOST}"
TOKEN=$(oc whoami -t 2>/dev/null || true)
if [[ -z "$TOKEN" ]]; then
  fail "oc whoami -t 失败，请先 oc login"
  exit 1
fi
H=(-H "Authorization: Bearer ${TOKEN}" -H "X-Tenant: ${NAMESPACE}")

# ---------------------------------------------------------------------------
# Step 2: 验证 GuideLLM provider ConfigMap 存在且包含 quick_perf_test
# ---------------------------------------------------------------------------
echo ""
echo "2. 检查 evalhub-provider-guidellm ConfigMap..."

CM_DATA=$(oc get cm evalhub-provider-guidellm -n "$NAMESPACE" -o jsonpath='{.data}' 2>/dev/null || true)
if [[ -z "$CM_DATA" ]]; then
  fail "evalhub-provider-guidellm ConfigMap 不存在（ns=${NAMESPACE}）"
else
  ok "evalhub-provider-guidellm ConfigMap 存在"
  if echo "$CM_DATA" | grep -q "quick_perf_test"; then
    ok "quick_perf_test benchmark 已注册"
  else
    fail "quick_perf_test 未在 ConfigMap 中找到"
  fi
fi

# ---------------------------------------------------------------------------
# Step 3: 提交 GuideLLM quick_perf_test 任务
# ---------------------------------------------------------------------------
echo ""
echo "3. 提交 GuideLLM quick_perf_test 任务..."

BENCHMARKS_JSON=$(jq -Rn --arg p "quick_perf_test" '
  $p | split(",") | map({
    id: .,
    provider_id: "guidellm",
    parameters: {
      rate: 2,
      max_requests: 5,
      max_seconds: 30
    }
  })
' 2>/dev/null || true)

if [[ -z "$BENCHMARKS_JSON" ]]; then
  fail "jq 命令失败，请确认 jq 已安装"
  exit 1
fi

JOB_RESPONSE=$(jq -n \
  --arg name "lab-test-guidellm-$(date +%s)" \
  --arg u "${MODEL_URI}" \
  --arg m "${MODEL_NAME}" \
  --arg exp "lab-test-guidellm" \
  --argjson b "${BENCHMARKS_JSON}" \
  '{
    name: $name,
    model: { url: $u, name: $m },
    experiment: { name: $exp },
    benchmarks: $b
  }' | curl -sSk "${H[@]}" -H "Content-Type: application/json" \
    -X POST "${EH}/api/v1/evaluations/jobs" -d @- 2>/dev/null || true)

JOB_ID=$(echo "${JOB_RESPONSE}" | jq -r '.resource.id // .id // empty' 2>/dev/null || true)

if [[ -z "$JOB_ID" ]]; then
  fail "任务提交失败，未获取到 Job ID"
  info "Response: ${JOB_RESPONSE}"
else
  ok "任务提交成功，Job ID: ${JOB_ID}"
  INITIAL_STATE=$(echo "${JOB_RESPONSE}" | jq -r '.status.state // "unknown"' 2>/dev/null || true)
  info "初始状态: ${INITIAL_STATE}"
fi

[[ -z "$JOB_ID" ]] && { echo ""; echo "🔴 无法继续，Job 提交失败"; exit 1; }

# ---------------------------------------------------------------------------
# Step 4: 等待任务完成
# ---------------------------------------------------------------------------
echo ""
echo "4. 等待 GuideLLM 任务完成（最多 ${JOB_TIMEOUT}s）..."

FINAL_STATE=""
ELAPSED=0
while [[ $ELAPSED -lt $JOB_TIMEOUT ]]; do
  RES=$(curl -sSk "${H[@]}" "${EH}/api/v1/evaluations/jobs/${JOB_ID}" 2>/dev/null || true)
  STATE=$(echo "$RES" | jq -r '.status.state // "unknown"' 2>/dev/null || true)
  case "$STATE" in
    completed|failed|cancelled)
      FINAL_STATE="$STATE"
      info "任务结束，状态: ${STATE}（${ELAPSED}s）"
      break
      ;;
    *)
      printf "  ⏳ 状态: %-12s (%ds)\r" "$STATE" "$ELAPSED"
      sleep 10
      ELAPSED=$((ELAPSED + 10))
      ;;
  esac
done
echo ""

if [[ "$FINAL_STATE" == "completed" ]]; then
  ok "任务状态: completed"
elif [[ "$FINAL_STATE" == "failed" ]]; then
  ok "任务状态: failed（GuideLLM pass=false 是正常结果，表示未达 RPS 阈值，不代表脚本错误）"
elif [[ -z "$FINAL_STATE" ]]; then
  fail "任务在 ${JOB_TIMEOUT}s 内未完成（超时）"
  exit 1
else
  fail "任务状态异常: ${FINAL_STATE}"
fi

# ---------------------------------------------------------------------------
# Step 5: 验证结果包含有效性能指标
# ---------------------------------------------------------------------------
echo ""
echo "5. 验证性能指标..."

FINAL_RES=$(curl -sSk "${H[@]}" "${EH}/api/v1/evaluations/jobs/${JOB_ID}" 2>/dev/null || true)

# 验证 benchmarks 结果存在
BENCH_COUNT=$(echo "$FINAL_RES" | jq '.results.benchmarks | length' 2>/dev/null || echo "0")
if [[ "${BENCH_COUNT:-0}" -gt 0 ]]; then
  ok "results.benchmarks 存在（${BENCH_COUNT} 条）"
else
  fail "results.benchmarks 为空或不存在"
fi

# 验证关键指标字段
for METRIC in output_tokens_per_second mean_ttft_ms requests_per_second; do
  VAL=$(echo "$FINAL_RES" | jq -r ".results.benchmarks[0].metrics.${METRIC} // empty" 2>/dev/null || true)
  if [[ -n "$VAL" && "$VAL" != "null" ]]; then
    ok "指标 ${METRIC}: ${VAL}"
  else
    fail "指标 ${METRIC} 缺失"
  fi
done

# 打印摘要行（与 Lab 预期格式一致）
SUMMARY=$(echo "$FINAL_RES" | jq -r '
  .results.benchmarks[] |
  "Benchmark: \(.id) | Pass: \(.test.pass) | RPS: \(.metrics.requests_per_second) | OutTok/s: \(.metrics.output_tokens_per_second | round) | TTFT: \(.metrics.mean_ttft_ms | round)ms"
' 2>/dev/null || true)
if [[ -n "$SUMMARY" ]]; then
  echo ""
  echo "  📊 结果摘要："
  echo "  ${SUMMARY}"
fi

# ---------------------------------------------------------------------------
# 汇总
# ---------------------------------------------------------------------------
echo ""
echo "================================"
echo "  PASS: ${PASS}  FAIL: ${FAIL}"
echo "================================"
echo ""

if [[ "$FAIL" -gt 0 ]]; then
  echo "🔴 D1 GuideLLM 测试未通过，请修复以上 FAIL 项。"
  exit 1
else
  echo "✅ D1 GuideLLM 测试通过。"
  exit 0
fi
