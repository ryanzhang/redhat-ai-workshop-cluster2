#!/usr/bin/env bash
# Static checks for Lab content integrity.
# Usage: bash scripts/check-lab.sh
# No cluster login required — all checks are local file analysis.

set -euo pipefail

CONTENT_DIR="$(cd "$(dirname "$0")/../content/modules/ROOT/pages" && pwd)"
NAV_FILE="$(cd "$(dirname "$0")/../content/modules/ROOT" && pwd)/nav.adoc"
ANTORA_YML="$(cd "$(dirname "$0")/../content" && pwd)/antora.yml"
PASS=0
FAIL=0

ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
fail() { echo "  🔴 FAIL: $*"; FAIL=$((FAIL+1)); }
warn() { echo "  ⚠️  WARN: $*"; }

echo ""
echo "=== Lab静态检查 ==="
echo ""

# --- 1. 无 CHANGE-ME 占位符 ---
echo "1. 检查 CHANGE-ME 占位符..."
hits=$(grep -rl "CHANGE-ME\|CHANGEME\|YOUR_VALUE\|<YOUR" "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  while IFS= read -r f; do fail "CHANGE-ME placeholder in $(basename "$f")"; done <<< "$hits"
else
  ok "无 CHANGE-ME 占位符"
fi

# --- 2. 无硬编码凭证（OCP_PASSWORD 赋值） ---
echo "2. 检查硬编码凭证..."
hits=$(grep -rn 'OCP_PASSWORD="[^$%{]' "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  echo "$hits" | while IFS= read -r line; do fail "硬编码密码: $line"; done
else
  ok "无硬编码 OCP_PASSWORD"
fi

# --- 3. 无硬编码 oc login（带实际 URL 或密码） ---
echo "3. 检查 oc login 硬编码..."
hits=$(grep -rn 'oc login.*api\..*\.com\|oc login.*-p "[^{]' "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  echo "$hits" | while IFS= read -r line; do fail "硬编码 oc login: $line"; done
else
  ok "无硬编码 oc login URL"
fi

# --- 4. 无未替换的 {password} 占位符（应使用 {user_password}） ---
echo "4. 检查 {password} 占位符..."
hits=$(grep -rn '{password}' "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  echo "$hits" | while IFS= read -r line; do fail "{password} 未替换为 {user_password}: $line"; done
else
  ok "无 {password} 占位符"
fi

# --- 5. 无硬编码 ai-eval-demo namespace ---
echo "5. 检查 ai-eval-demo 命名空间..."
hits=$(grep -rn 'ai-eval-demo' "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  echo "$hits" | while IFS= read -r line; do fail "硬编码 ai-eval-demo: $line"; done
else
  ok "无硬编码 ai-eval-demo"
fi

# --- 6. 检查 antora.yml 中必需属性存在 ---
echo "6. 检查 antora.yml 属性..."
required_attrs=(evalhub_namespace model_namespace user_password workshop_version gpu_namespace lab_repo_url)
for attr in "${required_attrs[@]}"; do
  if grep -q "^    ${attr}:" "$ANTORA_YML" 2>/dev/null; then
    ok "antora.yml: ${attr} 存在"
  else
    fail "antora.yml: 缺少 ${attr}"
  fi
done

# --- 7. nav.adoc 中所有页面文件都存在 ---
echo "7. 检查 nav.adoc 中页面文件..."
while IFS= read -r line; do
  if echo "$line" | grep -q 'xref:'; then
    page=$(echo "$line" | sed 's/.*xref:\([^[]*\.adoc\).*/\1/')
    if [[ -n "$page" && "$page" != "$line" ]]; then
      if [[ -f "$CONTENT_DIR/$page" ]]; then
        ok "nav: $page 存在"
      else
        fail "nav: $page 文件不存在"
      fi
    fi
  fi
done < "$NAV_FILE"

# --- 8. 检查无 mermaid 代码块（Antora 默认不支持） ---
echo "8. 检查 mermaid 代码块..."
hits=$(grep -rln '^\[source,mermaid\]\|^----$' "$CONTENT_DIR" 2>/dev/null | xargs -I{} grep -l 'mermaid' {} 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  while IFS= read -r f; do warn "疑似 mermaid 块 in $(basename "$f")（需确认渲染支持）"; done <<< "$hits"
else
  ok "无 mermaid 代码块"
fi

# --- 9. 检查 // UNVERIFIED 标记 ---
echo "9. 检查 UNVERIFIED 标记..."
hits=$(grep -rn '// UNVERIFIED\|// TODO\|// FIXME' "$CONTENT_DIR" 2>/dev/null || true)
if [[ -n "$hits" ]]; then
  echo "$hits" | while IFS= read -r line; do warn "未验证标记: $line"; done
else
  ok "无 UNVERIFIED/TODO/FIXME 标记"
fi

# --- 10. 标题前有空行检查（AsciiDoc 规范） ---
echo "10. 检查章节标题格式..."
bad=0
for f in "$CONTENT_DIR"/*.adoc; do
  fname=$(basename "$f")
  # 检查 == 或更深层标题前缺少空行的情况
  result=$(awk '
    NR > 1 && /^={1,6} / && prev != "" && prev !~ /^\[/ {
      print FILENAME ":" NR ": 标题前缺少空行: " $0
    }
    { prev = $0 }
  ' FILENAME="$fname" "$f" 2>/dev/null || true)
  if [[ -n "$result" ]]; then
    echo "$result" | while IFS= read -r line; do warn "$line"; done
    ((bad++))
  fi
done
if [[ $bad -eq 0 ]]; then
  ok "章节标题格式正常"
fi

# --- 汇总 ---
echo ""
echo "=== 检查结果 ==="
echo "  ✅ 通过: $PASS"
echo "  🔴 失败: $FAIL"
echo ""
if [[ $FAIL -gt 0 ]]; then
  echo "🔴 存在 $FAIL 个问题，请修复后再发布。"
  exit 1
else
  echo "✅ 所有静态检查通过。"
fi
