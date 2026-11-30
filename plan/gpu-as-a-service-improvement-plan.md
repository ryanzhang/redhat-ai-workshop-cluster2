# GPU as a Service — Workshop 改进计划

> **当前集群**：OpenShift 4.22 · RHOAI 3.5.3 · GPU Operator v26.7.2 · L4 GPU (g6.2xlarge)
> **文档目的**：记录 GPU as a Service 能力的缺口及改进优先级

---

## 当前状态快照

### DataScienceCluster 组件现状

| 组件 | 状态 | 影响 |
|------|------|------|
| Dashboard | ✅ Managed | 正常 |
| KServe + vLLM | ✅ Managed | 推理服务正常，granite4-tiny 已部署 |
| Model Registry | ✅ Managed | 模型注册表正常 |
| TrustyAI | ✅ Managed | AI 可信度监控正常 |
| Workbenches | ✅ Managed | Jupyter 工作台正常 |
| **Kueue** | 🔴 Removed | **GPU 配额管控完全缺失** |

---

## P1：启用 Kueue（GPU 配额管控）

### 问题

当前集群无任何 GPU 配额管控，Workshop 环境下多个学员共用一套 GPU 资源：
- 任意学员可无限申请 GPU，一人独占导致其他人无法使用
- 没有队列、没有公平调度、没有团队资源隔离
- 这不是 GPU as a Service，是 GPU 自助抢占

### 修复步骤

**Step 1：在 DataScienceCluster 中启用 Kueue**

```bash
oc edit datasciencecluster
```

修改 kueue 配置：

```yaml
kueue:
  managementState: Managed
  autoCreateQueues: true          # 自动为每个 DataScienceProject 创建 LocalQueue
  defaultClusterQueueName: default
  defaultLocalQueueName: default
```

**Step 2：创建 ClusterQueue 定义 GPU 配额**

```yaml
apiVersion: kueue.x-k8s.io/v1beta1
kind: ResourceFlavor
metadata:
  name: nvidia-l4-flavor
spec:
  nodeLabels:
    feature.node.kubernetes.io/pci-10de.present: "true"
---
apiVersion: kueue.x-k8s.io/v1beta1
kind: ClusterQueue
metadata:
  name: default
spec:
  namespaceSelector: {}           # 允许所有 namespace 使用
  resourceGroups:
  - coveredResources: ["nvidia.com/gpu"]
    flavors:
    - name: nvidia-l4-flavor
      resources:
      - name: nvidia.com/gpu
        nominalQuota: 1           # 集群共 1 块 L4 GPU，按需调整
```

**Step 3：验证**

```bash
oc get clusterqueue default
oc get localqueue -A              # autoCreateQueues=true 后每个 Project 自动创建
```

---

## P2：GPU 指标与 Token 使用 Dashboard

### 现有基础设施

集群已具备以下监控组件，无需额外安装：

| 组件 | 状态 | 说明 |
|------|------|------|
| NVIDIA DCGM Exporter | ✅ 运行中 | 暴露 GPU 利用率、显存、温度、功耗等指标（端口 9400） |
| Prometheus | ✅ 运行中 | `openshift-monitoring` namespace |
| User Workload Monitoring | ✅ 已启用 | `openshift-user-workload-monitoring` namespace |
| RHOAI Monitoring | ✅ 已启用 | `redhat-ods-monitoring` namespace |
| vLLM Metrics | ✅ 随 KServe 自动暴露 | Token 计量指标（prompt/generation tokens） |

**缺失**：Grafana（无可视化 Dashboard）

### 2.1 GPU 指标（DCGM）

DCGM Exporter 已在运行，以下指标可直接在 Prometheus 查询：

| 指标名称 | 含义 |
|---------|------|
| `DCGM_FI_DEV_GPU_UTIL` | GPU 算力利用率（%） |
| `DCGM_FI_DEV_MEM_COPY_UTIL` | 显存带宽利用率（%） |
| `DCGM_FI_DEV_FB_USED` | 已用显存（MB） |
| `DCGM_FI_DEV_FB_FREE` | 可用显存（MB） |
| `DCGM_FI_DEV_POWER_USAGE` | GPU 功耗（W） |
| `DCGM_FI_DEV_GPU_TEMP` | GPU 温度（°C） |

### 2.2 Token 使用指标（vLLM）

vLLM 自动暴露 OpenMetrics 格式的 Token 指标，**不需要 MaaS** 就能看到聚合数据：

| 指标名称 | 含义 |
|---------|------|
| `vllm:prompt_tokens_total` | 累计输入 token 总量 |
| `vllm:generation_tokens_total` | 累计输出 token 总量 |
| `vllm:request_success_total` | 成功请求总数 |
| `vllm:time_to_first_token_seconds` | 首 token 延迟（P50/P90/P99） |
| `vllm:request_queue_time_seconds` | 请求排队等待时长 |
| `vllm:gpu_cache_usage_perc` | KV Cache 使用率（%） |

> **MaaS vs GPU as a Service 的区别**：
> - `GPU as a Service (vLLM 指标)`：可以看到聚合 Token 总量、按模型统计，但**无法区分是哪个用户/API Key 调用的**
> - `MaaS`：按 API Key 计量，支持每用户 Token 配额限制，适合计费场景（Workshop 后续章节涵盖）

### 2.3 部署 Grafana 实现可视化

**Step 1：安装 Grafana Operator**

```bash
cat <<EOF | oc apply -f -
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: grafana-operator
  namespace: openshift-operators
spec:
  channel: v5
  name: grafana-operator
  source: community-operators
  sourceNamespace: openshift-marketplace
EOF
```

**Step 2：创建 Grafana 实例**

```yaml
apiVersion: grafana.integreatly.org/v1beta1
kind: Grafana
metadata:
  name: gpu-grafana
  namespace: redhat-ods-monitoring
  labels:
    dashboards: gpu-grafana
spec:
  route:
    spec: {}
  config:
    auth:
      disable_login_form: "false"
    auth.anonymous:
      enabled: "true"
      org_role: Viewer
```

**Step 3：接入 Prometheus 数据源**

```yaml
apiVersion: grafana.integreatly.org/v1beta1
kind: GrafanaDatasource
metadata:
  name: prometheus-ds
  namespace: redhat-ods-monitoring
spec:
  instanceSelector:
    matchLabels:
      dashboards: gpu-grafana
  datasource:
    name: Prometheus
    type: prometheus
    access: proxy
    url: https://thanos-querier.openshift-monitoring.svc.cluster.local:9091
    jsonData:
      httpHeaderName1: Authorization
      tlsSkipVerify: true
    secureJsonData:
      httpHeaderValue1: "Bearer <prometheus-token>"
```

**Step 4：导入 Dashboard**

- **NVIDIA DCGM Dashboard**：Grafana 官方 ID `12239`（NVIDIA DCGM Exporter Dashboard）
- **vLLM Dashboard**：从 [vLLM 官方 repo](https://github.com/vllm-project/vllm/tree/main/examples/online_serving/prometheus_grafana) 导入

---

## P3（附加）：测试 vLLM 部署的 Granite 模型 — UI 选项

### 关于 GenAI Playground

**GenAI Playground 不是 RHOAI 的内置独立组件**，不在 DataScienceCluster 的 components 列表里。

RHOAI Dashboard 在 "模型部署" 页面对每个 InferenceService 提供一个基础的 **"Test" 功能**，可以发送单条请求并查看响应，但体验非常简单，不适合演示用途。

### 推荐方案：Open WebUI

[Open WebUI](https://github.com/open-webui/open-webui) 是目前最成熟的开源 LLM 聊天界面，支持 OpenAI 兼容 API（即 vLLM 暴露的接口），是 Workshop 场景的最佳选择。

**部署到集群：**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: open-webui
  namespace: ws-models
spec:
  replicas: 1
  selector:
    matchLabels:
      app: open-webui
  template:
    metadata:
      labels:
        app: open-webui
    spec:
      containers:
      - name: open-webui
        image: ghcr.io/open-webui/open-webui:main
        env:
        - name: OPENAI_API_BASE_URL
          value: "https://granite4-tiny-ws-models.apps.ocp.5wqtb.sandbox3511.opentlc.com/v1"
        - name: OPENAI_API_KEY
          value: "dummy"               # vLLM 在无认证时接受任意 key
        - name: WEBUI_AUTH
          value: "false"               # Workshop 场景关闭登录
        ports:
        - containerPort: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: open-webui
  namespace: ws-models
spec:
  selector:
    app: open-webui
  ports:
  - port: 8080
    targetPort: 8080
---
apiVersion: route.openshift.io/v1
kind: Route
metadata:
  name: open-webui
  namespace: ws-models
spec:
  to:
    kind: Service
    name: open-webui
  port:
    targetPort: 8080
  tls:
    termination: edge
```

**验证连通性：**

```bash
# 确认 granite 模型接口可用
curl -k https://granite4-tiny-ws-models.apps.ocp.5wqtb.sandbox3511.opentlc.com/v1/models \
  -H "Authorization: Bearer dummy"

# 访问 Open WebUI
oc get route open-webui -n ws-models
```

### RHOAI Dashboard 内置测试（适合快速验证）

在 RHOAI Dashboard → 模型服务 → 点击已部署的 `granite4-tiny` → "Test" 标签，可以直接发送 HTTP 请求测试，无需额外部署。适合管理员快速验证，不适合学员演示用途。

---

## 改进优先级总结

| 优先级 | 改进项 | 预计工作量 | 收益 |
|-------|--------|-----------|------|
| P1 🔴 | 启用 Kueue GPU 配额管控 | 30 分钟 | Workshop 多学员 GPU 公平分配 |
| P2 ⚠️ | 部署 Grafana + 导入 Dashboard | 1-2 小时 | GPU 利用率和 Token 指标可视化 |
| P3 ✅ | 部署 Open WebUI 测试 Granite | 15 分钟 | 学员有直观的 LLM 聊天测试界面 |

> P4（MaaS Token 计费）和 P5（AI Pipelines）在 Workshop 后续章节中单独涵盖，此计划不包含。
