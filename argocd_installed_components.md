# ArgoCD 管理組件狀態報告

> 集群：`api.ocp.tdc88.sandbox694.opentlc.com`
> 更新時間：2026-12-03

---

## ArgoCD Applications

| 應用名稱 | Sync 狀態 | Health 狀態 | 源 Repo | Path |
|---------|-----------|-------------|---------|------|
| field-content | ✅ Synced | ✅ Healthy | redhat-ai-workshop-cluster2 | automation/argocd |
| field-content-platform | ✅ Synced | ✅ Healthy | redhat-ai-workshop-cluster2 | automation/argocd/components/platform |
| field-content-order-prep | ✅ Synced | ✅ Healthy | redhat-ai-workshop-cluster2 | automation/argocd/components/order-prep |
| field-content-showroom | ✅ Synced | ✅ Healthy | rhpds/field-sourced-content-template | examples/helm/components/showroom |

---

## 已安裝 Operators（CSV）

| Operator                            | 版本     | Namespace             | 狀態          |
| ----------------------------------- | ------ | --------------------- | ----------- |
| Red Hat OpenShift AI                | 2.25.8 | redhat-ods-operator   | ✅ Succeeded |
| NVIDIA GPU Operator                 | 26.7.3 | nvidia-gpu-operator   | ✅ Succeeded |
| Red Hat Connectivity Link（Kuadrant） | 1.4.4  | openshift-operators   | ✅ Succeeded |
| Authorino Operator                  | 1.4.4  | openshift-operators   | ✅ Succeeded |
| Limitador Operator                  | 1.4.3  | openshift-operators   | ✅ Succeeded |
| Red Hat Build of Keycloak           | 26.6.9 | keycloak              | ✅ Succeeded |
| OpenShift GitOps                    | 1.22.5 | openshift-gitops      | ✅ Succeeded |
| cert-manager Operator               | 1.21.0 | cert-manager-operator | ✅ Succeeded |
| DevWorkspace Operator               | 1.1.1  | openshift-operators   | ✅ Succeeded |
| Web Terminal                        | 1.17.2 | openshift-operators   | ✅ Succeeded |

---

## RHOAI DataScienceCluster 組件（default-dsc v2.25.8）

| 組件 | managementState | Ready 狀態 |
|------|----------------|-----------|
| dashboard | Managed | ✅ True |
| kserve | Managed | ✅ True |
| modelregistry | Managed | ✅ True |
| trustyai | Managed | ✅ True |
| workbenches | Managed | ✅ True |
| datasciencepipelines | Managed | ✅ True |
| modelController | Managed | ✅ True |
| codeflare | Removed | — |
| feastoperator | Removed | — |
| kueue | Removed | — |
| llamastackoperator | Removed | — |
| modelmeshserving | Removed | — |
| ray | Removed | — |
| trainingoperator | Removed | — |

> DSC 整體狀態：`Ready: True` / `Phase: Ready`

---

## 關鍵 Pod 狀態

### RHOAI（redhat-ods-applications）

| Pod | Ready | 狀態 |
|-----|-------|------|
| rhods-dashboard | 3/3 | ✅ Running |
| kserve-controller-manager | 1/1 | ✅ Running |
| model-registry-operator-controller-manager | 1/1 | ✅ Running |
| trustyai-service-operator-controller-manager | 1/1 | ✅ Running |
| data-science-pipelines-operator-controller-manager | 1/1 | ✅ Running |
| odh-model-controller | 1/1 | ✅ Running |
| notebook-controller-deployment | 1/1 | ✅ Running |
| odh-notebook-controller-manager | 1/1 | ✅ Running |

### GPU Operator（nvidia-gpu-operator）

| Pod | Ready | 狀態 |
|-----|-------|------|
| gpu-operator | 1/1 | ✅ Running |


### Keycloak（keycloak）

| Pod | Ready | 狀態 |
|-----|-------|------|
| keycloak-0 | 1/1 | ✅ Running |
| keycloak-pgsql | 1/1 | ✅ Running |
| rhbk-operator | 1/1 | ✅ Running |

### OpenShift GitOps（openshift-gitops）

| Pod | Ready | 狀態 |
|-----|-------|------|
| openshift-gitops-server | 1/1 | ✅ Running |
| openshift-gitops-application-controller | 1/1 | ✅ Running |
| openshift-gitops-repo-server | 1/1 | ✅ Running |
| openshift-gitops-redis | 1/1 | ✅ Running |
| openshift-gitops-applicationset-controller | 1/1 | ✅ Running |
| openshift-gitops-dex-server | 1/1 | ✅ Running |

### Showroom（workshop-showroom）

| Pod | Ready | 狀態 |
|-----|-------|------|
| showroom | 2/2 | ✅ Running |

---

## 待辦事項

| 項目 | 說明 |
|------|------|
| ⚠️ GPU DRA 配置 | 需要建立 NVIDIADriver + GPUCluster CR 才能讓學員使用 GPU |
| ⚠️ MaaS 配置 | aigateway 組件已 Managed，尚未配置 MaaS Gateway + API Keys |
| ⚠️ EvalHub | 需在 ws-eval namespace 中部署 EvalHub CR |
