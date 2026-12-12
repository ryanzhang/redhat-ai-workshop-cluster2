#!/usr/bin/env bash
# Lab 1-B GuideLLM 性能基线 测试脚本
# 验证：EvalHub GuideLLM 任务可提交、完成并返回有效性能指标
# 用法：bash scripts/test/lab-d1-guidellm.sh [--keep]
# 前置：bash scripts/check-cluster.sh 已通过
#
# ⚠️  已知问题：EvalHub sidecar 对 vLLM kserve-workload-svc（HTTPS port 8000）
#    的 TLS 验证失败（x509: certificate signed by unknown authority）。
#    当 EvalHub operator 支持 model TLS 配置后此限制将解除。
#    在此之前，Step 5 指标验证预计 FAIL；Steps 1-4 仍可验证基础路径。

set -uo pipefail

KEEP=false
[[ "${1:-}" == "--keep" ]] && KEEP=true

PASS=0; FAIL=0

ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
fail() { echo "  🔴 FAIL: $*"; FAIL=$((FAIL+1)); }
info() { echo "  ℹ️  $*"; }
warn() { echo "  ⚠️  $*"; }

NAMESPACE="ws-eval"
MODEL_NS="ws-model-onboarding"
MODEL_NAME="qwen2-5-1-5b-instruct"
JOB_TIMEOUT=300   # 最多等待 5 分钟

# 从 LLMInferenceService 动态获取 model URI（与 Lab 内容一致）
MODEL_SVC=$(oc get llminferenceservice "$MODEL_NAME" -n "$MODEL_NS" \
  -o jsonpath='{.status.workloads.service.name}' 2>/dev/null || true)
if [[ -n "$MODEL_SVC" ]]; then
  MODEL_URI="https://${MODEL_SVC}.${MODEL_NS}.svc.cluster.local:8000/v1"
else
  MODEL_URI="https://${MODEL_NAME}-kserve-workload-svc.${MODEL_NS}.svc.cluster.local:8000/v1"
fi

echo ""
echo "=== Lab 1-B GuideLLM 性能基线 测试 ==="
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

EH_PHASE=$(oc get evalhub evalhub -n "$NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || true)
if [[ "$EH_PHASE" == "Ready" ]]; then
  ok "EvalHub CR phase: Ready"
else
  fail "EvalHub CR phase: ${EH_PHASE}（期望 Ready）"
fi

# ---------------------------------------------------------------------------
# Step 2: 验证 GuideLLM provider ConfigMap 及 quick_perf_test benchmark
# ---------------------------------------------------------------------------
echo ""
echo "2. 检查 evalhub-provider-guidellm ConfigMap..."

CM_DATA=$(oc get cm evalhub-provider-guidellm -n "$NAMESPACE" -o jsonpath='{.data}' 2>/dev/null || true)
if [[ -z "$CM_DATA" ]]; then
  fail "evalhub-provider-guidellm ConfigMap 不存在（ns=${NAMESPACE}）"
  echo ""
  echo "🔴 GuideLLM provider 未注册，请检查 EvalHub CR spec.providers"
  exit 1
fi
ok "evalhub-provider-guidellm ConfigMap 存在"

if echo "$CM_DATA" | grep -q "quick_perf_test"; then
  ok "quick_perf_test benchmark 已注册"
else
  fail "quick_perf_test 未在 ConfigMap 中找到"
fi

# 验证 provider 已激活
ACTIVE_PROVIDERS=$(curl -sSk \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "X-Tenant: ${NAMESPACE}" \
  "${EH}/api/v1/evaluations/providers" 2>/dev/null \
  | python3 -c "import json,sys; items=json.load(sys.stdin).get('items',[]); print(' '.join(i.get('resource',{}).get('id','') for i in items))" 2>/dev/null || true)

if echo "$ACTIVE_PROVIDERS" | grep -q "guidellm"; then
  ok "guidellm provider 已激活（active providers: ${ACTIVE_PROVIDERS}）"
else
  fail "guidellm 未出现在激活 provider 列表中（got: ${ACTIVE_PROVIDERS}）"
fi

# ---------------------------------------------------------------------------
# Step 3: 提交 GuideLLM quick_perf_test 任务
# ---------------------------------------------------------------------------
echo ""
echo "3. 提交 GuideLLM quick_perf_test 任务..."

JOB_JSON=$(python3 -c "
import json
print(json.dumps({
  'name': 'lab-test-guidellm',
  'model': {'url': '${MODEL_URI}', 'name': '${MODEL_NAME}'},
  'experiment': {'name': 'lab-test-guidellm'},
  'benchmarks': [{
    'id': 'quick_perf_test',
    'provider_id': 'guidellm',
    'parameters': {'rate': 2, 'max_requests': 5, 'max_seconds': 30}
  }]
}))" 2>/dev/null || true)

if [[ -z "$JOB_JSON" ]]; then
  fail "无法生成 job JSON（python3 不可用？）"
  exit 1
fi

JOB_RESPONSE=$(echo "$JOB_JSON" | curl -sSk \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "X-Tenant: ${NAMESPACE}" \
  -H "Content-Type: application/json" \
  -X POST "${EH}/api/v1/evaluations/jobs" \
  -d @- 2>/dev/null || true)

JOB_ID=$(echo "$JOB_RESPONSE" | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(d.get('resource',{}).get('id','') or d.get('id',''))" 2>/dev/null || true)

if [[ -z "$JOB_ID" ]]; then
  fail "任务提交失败，未获取到 Job ID"
  info "Response: ${JOB_RESPONSE}"
  exit 1
fi
ok "任务提交成功，Job ID: ${JOB_ID}"

INITIAL_STATE=$(echo "$JOB_RESPONSE" | python3 -c "
import json,sys; d=json.load(sys.stdin); print(d.get('status',{}).get('state','unknown'))" 2>/dev/null || true)
info "初始状态: ${INITIAL_STATE}"

# ---------------------------------------------------------------------------
# Step 4: 等待任务完成
# ---------------------------------------------------------------------------
echo ""
echo "4. 等待 GuideLLM 任务完成（最多 ${JOB_TIMEOUT}s）..."

FINAL_STATE=""
ELAPSED=0
while [[ $ELAPSED -lt $JOB_TIMEOUT ]]; do
  RES=$(curl -sSk \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "X-Tenant: ${NAMESPACE}" \
    "${EH}/api/v1/evaluations/jobs/${JOB_ID}" 2>/dev/null || true)
  STATE=$(echo "$RES" | python3 -c "
import json,sys; d=json.load(sys.stdin); print(d.get('status',{}).get('state','unknown'))" 2>/dev/null || true)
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
  # 区分 failed 原因：有指标 → pass_criteria 未达标（正常）；无指标 → 执行错误（TLS/连接问题）
  HAS_METRICS=$(echo "$RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
bs=d.get('results',{}).get('benchmarks',[])
has=any(b.get('metrics') for b in bs)
print('yes' if has else 'no')" 2>/dev/null || echo "no")
  if [[ "$HAS_METRICS" == "yes" ]]; then
    ok "任务状态: failed（性能未达 pass_criteria 阈值，属于正常评估结果）"
  else
    warn "任务状态: failed 且无指标数据"
    warn "已知原因：EvalHub sidecar model TLS 验证失败（x509: certificate signed by unknown authority）"
    warn "请等待 EvalHub operator 支持 model.insecure_skip_verify 配置"
    FAIL=$((FAIL+1))
  fi
elif [[ -z "$FINAL_STATE" ]]; then
  fail "任务在 ${JOB_TIMEOUT}s 内未完成（超时）"
  exit 1
else
  fail "任务状态异常: ${FINAL_STATE}"
fi

# ---------------------------------------------------------------------------
# Step 5: 验证性能指标
# ---------------------------------------------------------------------------
echo ""
echo "5. 验证性能指标..."

FINAL_RES=$(curl -sSk \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "X-Tenant: ${NAMESPACE}" \
  "${EH}/api/v1/evaluations/jobs/${JOB_ID}" 2>/dev/null || true)

BENCH_COUNT=$(echo "$FINAL_RES" | python3 -c "
import json,sys; d=json.load(sys.stdin); print(len(d.get('results',{}).get('benchmarks',[])))" 2>/dev/null || echo "0")

if [[ "${BENCH_COUNT}" -gt 0 ]]; then
  ok "results.benchmarks 存在（${BENCH_COUNT} 条）"
else
  fail "results.benchmarks 为空（job 未产生性能数据）"
fi

for METRIC in output_tokens_per_second mean_ttft_ms requests_per_second; do
  VAL=$(echo "$FINAL_RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
bs=d.get('results',{}).get('benchmarks',[])
val=bs[0].get('metrics',{}).get('${METRIC}') if bs else None
print(val if val is not None else '')" 2>/dev/null || true)
  if [[ -n "$VAL" && "$VAL" != "None" ]]; then
    ok "指标 ${METRIC}: ${VAL}"
  else
    fail "指标 ${METRIC} 缺失"
  fi
done

SUMMARY=$(echo "$FINAL_RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for b in d.get('results',{}).get('benchmarks',[]):
    bid=b.get('id','?')
    m=b.get('metrics',{})
    rps=m.get('requests_per_second','N/A')
    toks=m.get('output_tokens_per_second')
    ttft=m.get('mean_ttft_ms')
    p=b.get('test',{}).get('pass','N/A')
    toks_str=round(toks) if toks else 'N/A'
    ttft_str=round(ttft) if ttft else 'N/A'
    print(f'Benchmark: {bid} | Pass: {p} | RPS: {rps} | OutTok/s: {toks_str} | TTFT: {ttft_str}ms')
" 2>/dev/null || true)
if [[ -n "$SUMMARY" ]]; then
  echo ""
  echo "  📊 性能指标摘要："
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
  echo "🔴 Lab 1-B GuideLLM 测试未通过，请修复以上 FAIL 项。"
  exit 1
else
  echo "✅ Lab 1-B GuideLLM 测试通过。"
  exit 0
fi
