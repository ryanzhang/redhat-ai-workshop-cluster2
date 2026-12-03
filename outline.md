# Red Hat AI 培訓工作坊 — Day 2 / Day 3 Lab 大綱

---
基础设施:
openshift ai 3.5.4
L40S
Model: qwen2-5-1-5b-instruct
# Day 1

## EvalHub (2.5h Lab)
### garak 安全評估
- 環境準備
- 練習 1：準備模型存取憑證
- 練習 2：提交 garak 安全評估任務
- 練習 3：等待並查看探測結果
- 解讀結果 / 驗證檢查點
### GuideLLM 性能基線
- 練習 1：提交 GuideLLM 性能測試任務
- 練習 2：等待並查看性能基線結果
- 解讀結果與討論 / 驗證檢查點
### lm-eval 質量基線
- 練習 1：部署 EvalHub
- 練習 2：探索可用 Providers 與 Benchmarks
- 練習 4：錯誤密鑰（負控實驗）(Optional)
- 練習 6：從 Dashboard 執行相同評估
-用llminferenceservice
- 驗證檢查點

## 第二天：模型安全評估與治理記錄

### Model onboarding 治理記錄
- 練習 1：查看 Model Registry 中的模型記錄
- 練習 2：通過 OpenShift AI Dashboard 查看 Model Card
- 練習 3：理解完整證據鏈（安全 + 質量 + 性能）
- 驗證檢查點

---

## 第三天：模型服務與資源管理

### Lab 3-A：GPU 共享策略

**Part 1 — Time-slicing**
- 練習 1：配置 GPU Time-slicing
- 觀察 Time-slicing 行為

**Part 2 — DRA（Dynamic Resource Allocation）**
- 練習 5：讀取 DRA 發布的 ResourceSlice
- 練習 6：通過 CEL 屬性申請 GPU
- 練習 7：兩個負向驗證（獨占 / 不滿足選擇器）
- 練習 8：兩個 Pod 共享同一塊 GPU
- 练习(big):  Kuque Lab GPUaaS using Kueue with Fake GPUs [https://rhpds.github.io/gpu-resource-mgmt-showroom/modules/index.html](https://rhpds.github.io/gpu-resource-mgmt-showroom/modules/index.html)
- 驗證檢查點

### Lab 3-C：NemoGuardrail 運行時防護
- 練習 1：帶正則表達式規則的受保護端點
- 練習 2：正則表達式規則 vs LLM 評判器對比
- 练习 3:  input, output 校正
- 練習 3：有無護欄的模型行為對比
- llminferenceservice 不依赖MaaS
- 驗證檢查點
### Lab 3-B：MaaS — 模型即服務
- 練習 1：MaaS 數據庫（PostgreSQL）
- 練習 2：建立 Kuadrant 實例（Authorino / Limitador）
- 練習 3：MaaS 閘道（Gateway API）
- 練習 4：啟用 MaaS（DataScienceCluster）
- 練習 5：計量使用量（TelemetryPolicy）
- 練習 6：發布模型並設置訂閱層級
- 練習 7：生成密鑰並驗證配額
- 驗證檢查點

### 【選修】llm-d 分散式推理
- 練習 1：釋放 GPU
- 練習 2：在調度器後部署兩個副本
- 練習 3：建立推理閘道
- 練習 4：讀取調度器配置
- 練習 5：觀察調度器按前綴路由
- 練習 6：丟失副本—故障與恢復
- 驗證檢查點
