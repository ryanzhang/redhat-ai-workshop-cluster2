# Red Hat AI 3-Day Field Enablement Workshop

- **RHDP:** order *Field Sourced Content - OpenShift Base* (multinode, OpenShift AI base workload) with
  *Existing Gitops Repo?* checked: GitOps Repo `https://github.com/ryanzhang/redhat-ai-workshop-cluster2`,

  GitOps Revision `main`, GitOps Path `automation/argocd`. The chart's `order-prep` step then enables
  `kserve`, `modelregistry` and `trustyai` and adds the GPU node by itself; check with
  `make -C automation verify` as the order's `admin` user (Facilitator Guide, *Provision*).


- **Any other OpenShift cluster**, from a cluster-admin shell in a checkout of this repository:

```bash
make -C automation bootstrap          # PROFILE=<name> adds automation/argocd/values-<name>.yaml
make -C automation status             # repeat until every Application is Synced and Healthy
make -C automation verify             # every line must print PASS before class
```

`values-sandbox-ocp5.yaml` is the profile for OpenShift 5.0 pre-release clusters (extra v4.20
catalog for the GPU Operator and NFD; RHCL next to an existing standalone Authorino).

## Clean up

- **Participants:** the guide's *Cleanup* page removes what the labs created, day by day.
- **Facilitator:** `make -C automation teardown` removes the Applications, exactly the operators the
  lab's Subscriptions installed (and the dependency operators OLM added with them), and the
  namespaces the lab created. It is safe to re-run if it stops part way.

## Lab Namespaces

All namespaces are pre-created by ArgoCD. Students do not need to create them manually.

| Namespace | Lab | 用途 | ArgoCD 管理 |
|-----------|-----|------|------------|
| `ws-model-onboarding` | 全部 | Qwen2.5-1.5B InferenceService | ✅ |
| `ws-eval` | Lab 2-B | EvalHub（平台共用） | ✅ |
| `s3-storage` | Lab 2-B | MinIO（MLflow artifacts 存储） | ✅ |
| `rhoai-model-registries` | Lab 2-A | Model Registry（RHOAI 自建） | 🔄 |
| `ws-gpu-lab` | Lab 3-A | GPU 共享策略練習 | ✅ |
| `ws-kueue1` | Lab 3-B | Kueue user1（借用者）工作負載 | ✅ |
| `ws-kueue2` | Lab 3-B | Kueue user2（預約者）工作負載 | ✅ |
| `ws-guard` | Lab 3-C | NemoGuardrail runtime（平台共用） | ✅ |
| `ws-dra-lab` | Lab 3-E | DRA 配置練習（學員自建） | ❌ |

## Repository layout

| Path | What |
|---|---|
| `content/` | the guide: Antora component, pages in `modules/ROOT/pages/`, videos and images in `modules/ROOT/assets/images/` |
| `automation/` | Argo CD chart (`argocd/`), `Makefile` (bootstrap, status, verify, teardown), GPU MachineSet helper, teardown helpers and their self-test |
| `scripts/check-lab.sh` | guide checks (structure, attributes, every embedded video present) |
| `scripts/videos/` | the recorder that runs every exercise as the participant and produces the step videos (see its README) |
| `PLAN.md` | the design and test notes behind the labs |

## Inference Service 切换（Day 1&2 ↔ Day 3）

Workshop 使用 `inferenceService.kind` 字段控制部署哪种 KServe CRD：

| `kind` 值 | CRD | 端口/协议 | 适用 Lab |
|-----------|-----|----------|---------|
| `InferenceService` | `serving.kserve.io/v1beta1` | HTTP 8080（predictor service） | Day 1&2：EvalHub garak ✅ |
| `LLMInferenceService` | `serving.kserve.io/v1alpha2` | HTTPS 8000（kserve-workload-svc） | Day 3：MaaS + NeMo Guardrails ✅ |

**原因**：EvalHub garak job 的 sidecar (`model_proxy.go`) 由 TrustAI operator 管理，无法注入 OCP service serving CA，因此只支持 HTTP 端点。NeMo Guardrails 通过 `ca-bundle-initializer` initContainer 自动合并 `service-ca.crt`，支持 HTTPS。两种 CRD 不能共用同一套 lab。

**切换方法**（修改后 git push，ArgoCD 自动完成，无需手动干预）：

```bash
# automation/argocd/components/workloads/values.yaml
inferenceService:
  kind: InferenceService      # Day 1&2：HTTP garak
  # kind: LLMInferenceService # Day 3：HTTPS MaaS / NeMo Guardrails
```

ArgoCD 会在同一个 sync 周期内 prune 旧 CRD 资源、创建新资源。

> ⚠️ **从 `LLMInferenceService` 切换到 `InferenceService` 时需要额外一步**：`llmisvc-controller-manager` 在删除 `LLMInferenceService` 的 finalizer 阶段会 cordon GPU 节点，但不会自动 uncordon，导致新 predictor pod 永远 Pending。切换后必须手动执行：
> ```bash
> oc adm uncordon $(oc get nodes -l nvidia.com/gpu.present=true -o name | head -1)
> ```

## Develop and check

```bash
npm ci && npm run build               # build the guide into www/
```
