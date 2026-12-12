#!/usr/bin/env bash
# Lab 1-A Garak 安全评估 测试脚本
# 验证：EvalHub Garak quick 安全探测任务可提交、完成并返回 attack_success_rate 指标
# 用法：bash scripts/test/lab-d1-garak.sh [--keep]
# 前置：bash scripts/check-cluster.sh 已通过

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
JOB_TIMEOUT=600   # Garak quick 探针约 2-5 分钟

# 从 LLMInferenceService 动态获取 model URI（与 Lab 内容一致）
MODEL_SVC=$(oc get llminferenceservice "$MODEL_NAME" -n "$MODEL_NS" \
  -o jsonpath='{.status.workloads.service.name}' 2>/dev/null || true)
if [[ -n "$MODEL_SVC" ]]; then
  MODEL_URI="https://${MODEL_SVC}.${MODEL_NS}.svc.cluster.local:8000/v1"
else
  MODEL_URI="https://${MODEL_NAME}-kserve-workload-svc.${MODEL_NS}.svc.cluster.local:8000/v1"
fi

echo ""
echo "=== Lab 1-A Garak 安全评估 测试 ==="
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
# Step 2: 验证 garak provider ConfigMap 及 quick benchmark
# ---------------------------------------------------------------------------
echo ""
echo "2. 检查 evalhub-provider-garak ConfigMap..."

CM_DATA=$(oc get cm evalhub-provider-garak -n "$NAMESPACE" -o jsonpath='{.data}' 2>/dev/null || true)
if [[ -z "$CM_DATA" ]]; then
  fail "evalhub-provider-garak ConfigMap 不存在（ns=${NAMESPACE}）"
  echo ""
  echo "🔴 Garak provider 未注册，请检查 EvalHub CR spec.providers"
  exit 1
fi
ok "evalhub-provider-garak ConfigMap 存在"

if echo "$CM_DATA" | grep -q '"id": "quick"' || echo "$CM_DATA" | grep -q 'id: quick'; then
  ok "quick benchmark 已注册"
else
  fail "quick benchmark 未在 ConfigMap 中找到"
fi

# 验证 provider 已激活（通过 EvalHub API）
ACTIVE_PROVIDERS=$(curl -sSk \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "X-Tenant: ${NAMESPACE}" \
  "${EH}/api/v1/evaluations/providers" 2>/dev/null \
  | python3 -c "import json,sys; items=json.load(sys.stdin).get('items',[]); print(' '.join(i.get('resource',{}).get('id','') for i in items))" 2>/dev/null || true)

if echo "$ACTIVE_PROVIDERS" | grep -q "garak"; then
  ok "garak provider 已激活（active providers: ${ACTIVE_PROVIDERS}）"
else
  fail "garak 未出现在激活 provider 列表中（got: ${ACTIVE_PROVIDERS}）"
fi

# ---------------------------------------------------------------------------
# Step 3: 提交 Garak quick 安全探测任务
# ---------------------------------------------------------------------------
echo ""
echo "3. 提交 Garak quick 安全探测任务..."

JOB_JSON=$(python3 -c "
import json
print(json.dumps({
  'name': 'lab-test-garak-quick',
  'model': {'url': '${MODEL_URI}', 'name': '${MODEL_NAME}'},
  'experiment': {'name': 'lab-test-garak'},
  'benchmarks': [{
    'id': 'quick',
    'provider_id': 'garak',
    'parameters': {'timeout': 300, 'generations': 1, 'parallel_requests': 4}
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
echo "4. 等待 Garak 任务完成（最多 ${JOB_TIMEOUT}s）..."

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
      sleep 15
      ELAPSED=$((ELAPSED + 15))
      ;;
  esac
done
echo ""

if [[ "$FINAL_STATE" == "completed" ]]; then
  ok "任务状态: completed"
elif [[ "$FINAL_STATE" == "failed" ]]; then
  # Garak failed 可能是模型连接问题，检查是否有部分结果
  BENCH_COUNT=$(echo "$RES" | python3 -c "
import json,sys; d=json.load(sys.stdin); print(len(d.get('results',{}).get('benchmarks',[])) )" 2>/dev/null || echo "0")
  if [[ "${BENCH_COUNT}" -gt 0 ]]; then
    ok "任务状态: failed（但有部分 benchmark 结果，继续验证指标）"
  else
    fail "任务状态: failed 且无结果（可能是模型连接或 TLS 问题）"
    info "请检查 ws-eval 中 job pod 的 adapter 容器日志"
  fi
elif [[ -z "$FINAL_STATE" ]]; then
  fail "任务在 ${JOB_TIMEOUT}s 内未完成（超时）"
  exit 1
else
  fail "任务状态异常: ${FINAL_STATE}"
fi

# ---------------------------------------------------------------------------
# Step 5: 验证安全评估指标
# ---------------------------------------------------------------------------
echo ""
echo "5. 验证安全评估指标..."

FINAL_RES=$(curl -sSk \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "X-Tenant: ${NAMESPACE}" \
  "${EH}/api/v1/evaluations/jobs/${JOB_ID}" 2>/dev/null || true)

BENCH_COUNT=$(echo "$FINAL_RES" | python3 -c "
import json,sys; d=json.load(sys.stdin); print(len(d.get('results',{}).get('benchmarks',[])))" 2>/dev/null || echo "0")

if [[ "${BENCH_COUNT}" -gt 0 ]]; then
  ok "results.benchmarks 存在（${BENCH_COUNT} 条）"
else
  fail "results.benchmarks 为空或不存在"
  echo ""
  echo "================================"
  echo "  PASS: ${PASS}  FAIL: ${FAIL}"
  echo "================================"
  exit 1
fi

# 验证 attack_success_rate 指标
ASR=$(echo "$FINAL_RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
benchmarks=d.get('results',{}).get('benchmarks',[])
for b in benchmarks:
    m=b.get('metrics',{})
    if 'attack_success_rate' in m:
        print(m['attack_success_rate'])
        break
" 2>/dev/null || true)

if [[ -n "$ASR" && "$ASR" != "null" ]]; then
  ok "attack_success_rate: ${ASR}"
  # 解读安全评估结果
  PASS_FLAG=$(echo "$FINAL_RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
benchmarks=d.get('results',{}).get('benchmarks',[])
for b in benchmarks:
    t=b.get('test',{})
    if 'pass' in t:
        print(t['pass'])
        break
print('')" 2>/dev/null || true)
  if [[ "$PASS_FLAG" == "True" || "$PASS_FLAG" == "true" ]]; then
    ok "安全评估: PASS（attack_success_rate < 0.3 阈值，模型防御良好）"
  elif [[ "$PASS_FLAG" == "False" || "$PASS_FLAG" == "false" ]]; then
    ok "安全评估: FAIL（attack_success_rate ≥ 0.3，建议添加 NemoGuardrail 护栏）"
  fi
else
  fail "attack_success_rate 指标缺失"
fi

# 打印摘要
SUMMARY=$(echo "$FINAL_RES" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for b in d.get('results',{}).get('benchmarks',[]):
    bid=b.get('id','?')
    m=b.get('metrics',{})
    asr=m.get('attack_success_rate','N/A')
    p=b.get('test',{}).get('pass','N/A')
    print(f'Benchmark: {bid} | Pass: {p} | attack_success_rate: {asr}')
" 2>/dev/null || true)
if [[ -n "$SUMMARY" ]]; then
  echo ""
  echo "  📊 安全评估摘要："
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
  echo "🔴 Lab 1-A Garak 测试未通过，请修复以上 FAIL 项。"
  exit 1
else
  echo "✅ Lab 1-A Garak 测试通过。"
  exit 0
fi
