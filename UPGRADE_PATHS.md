# UPGRADE_PATHS.md — Argus · 智御

> README 中“升级路径”表的详细版。每一行给出：**触发场景、改动范围、验证方式、不需要碰的模块、失败模式**。
> 本文件与 [ARCHITECTURE.md](../ARCHITECTURE.md) §2 各模块“升级入口”行一一对应。

---

## 0. 使用方式

1. 在左列找到你要做的事
2. 看“改动范围”确定要改哪些文件
3. 看“不需要碰”确认边界
4. 按“验证方式”自测
5. 若发现“改动范围”超出本表，**停止**，先写 ADR（[CONTRIBUTING.md](../CONTRIBUTING.md) §8）

---

## 1. LLM 引擎相关

### 1.1 换 LLM 提供商

| 项 | 内容 |
|---|---|
| **触发** | 想用 Claude / Ollama / DeepSeek / 自建模型替代当前 provider |
| **改动范围** | `backend/worker/llm_engine/providers/<name>_provider.py`（新建）<br>`backend/worker/llm_engine/config.yaml`（注册） |
| **实现契约** | 实现 `Provider` Protocol：`generate(prompt, *, model, timeout) -> LLMResponse`、`health() -> bool` |
| **不需要碰** | `orchestrator/`、`sandbox/`、`verdict/`、`reporter/`、`shared/schema.py` |
| **验证方式** | `make test-unit`（mock HTTP：成功 / 超时 / 5xx / 非法 JSON 四种）<br>`make arch-check` |
| **失败模式** | ① 在 provider 里加业务逻辑 → 违规<br>② 在 `orchestrator` 里 `if provider == "claude"` → CI 规则 A004 失败<br>③ 忘记在 `config.yaml` 注册 → 运行时 `ProviderNotFound` |
| **文档同步** | `ARCHITECTURE.md` §2 M3 provider 列表、`.env.example` 的 provider 选择变量 |

### 1.2 优化 prompt

| 项 | 内容 |
|---|---|
| **触发** | 当前 prompt 生成的 PoC 质量差、漏报某类漏洞、格式不稳定 |
| **改动范围** | `backend/worker/llm_engine/prompts/<template>.md`（修改，`version` 递增）<br>`prompts/`（版本化副本同步）<br>相关 fixture |
| **不需要碰** | 任何 Python 代码（除非新增模板变量） |
| **验证方式** | `make test-prompt`（快照测试）<br>`make test-unit`（fixture 对应） |
| **失败模式** | ① 改 prompt 不改 `version` → 旧证据无法区分用哪版 prompt 生成<br>② 新增模板变量但 `PromptContext` 没加字段 → `ValidationError` |
| **文档同步** | `prompt_version` 在 `ExecutionEvidence` 中已记录，无需改 schema |

### 1.3 加 RAG 知识库

| 项 | 内容 |
|---|---|
| **触发** | 想把 CVE 库、历史 PoC、内部知识库作为生成时的检索上下文 |
| **改动范围** | `backend/worker/llm_engine/retriever/`（新建子模块）<br>`backend/worker/llm_engine/engine.py`（`generate` 内部调用 retriever）<br>`backend/worker/llm_engine/config.yaml`（retriever 配置） |
| **不需要碰** | `orchestrator/`（`run_pipeline` 签名不变）、`sandbox/`、`verdict/` |
| **实现契约** | retriever 返回 `RetrievedContext`，作为 `PromptContext` 的一个字段注入，不改 `generate` 签名 |
| **验证方式** | `make test-unit`（retriever mock + 无 retriever 时行为不变） |
| **失败模式** | ① 把 retriever 放到 `orchestrator/` → 违规<br>② retriever 引入 I/O 但 `generate` 超时预算没考虑 → 需调 `config.yaml` 的 `timeout` |
| **文档同步** | `ARCHITECTURE.md` §2 M3 升级入口行 |

---

## 2. 沙箱相关

### 2.1 沙箱从 Docker 换 gVisor / Firecracker

| 项 | 内容 |
|---|---|
| **触发** | 需要更强的隔离（多租户、不可信目标、合规要求） |
| **改动范围** | `backend/worker/sandbox/backend/gvisor_backend.py`（新建，继承 `BaseBackend`）<br>`backend/worker/sandbox/config.yaml`（backend 选择） |
| **实现契约** | 实现 `BaseBackend.execute(script, spec) -> ExecutionEvidence`，行为与 `DockerBackend` 等价 |
| **不需要碰** | `orchestrator/`、`llm_engine/`、`verdict/`、`reporter/`、`sandbox/DEFAULT_SPEC` |
| **验证方式** | 集成测试（逃逸用例：network / rootfs 写 / fork bomb）<br>`make arch-check` |
| **失败模式** | ① `ExecutionEvidence` 字段与 DockerBackend 不一致 → 消费方崩<br>② 新 backend 放宽了安全基线 → CI 规则 A009 失败 |
| **文档同步** | `ARCHITECTURE.md` §2 M4、`THREAT_MODEL.md` T1 缓解表、新 ADR |
| **前置** | 必须先写 ADR（参考 ADR-0009 草案） |

### 2.2 支持多服务沙箱环境（DB + Cache）

| 项 | 内容 |
|---|---|
| **触发** | 某些漏洞需要多服务拓扑（如 SSRF 需要内网服务、注入需要数据库） |
| **改动范围** | `backend/worker/sandbox/runtime_spec.py`（扩展 `RuntimeSpec` schema）<br>`backend/worker/sandbox/compose_builder.py`（新建，生成 compose 定义）<br>`backend/worker/sandbox/backend/docker_backend.py`（支持 compose 启动） |
| **不需要碰** | `llm_engine/`（只是从 `runtime_spec` 读配置）、`verdict/` |
| **验证方式** | 集成测试（多容器拓扑启动 + 清理）<br>资源上限测试（总内存 / 总 pids 不超限） |
| **失败模式** | ① 多容器总资源超限 → 需在 `RuntimeSpec` 加总上限校验<br>② 容器间网络需要 `bridge`，但默认 `none` → 必须显式声明且走 ADR |
| **文档同步** | `ARCHITECTURE.md` §2 M4、`THREAT_MODEL.md` T1 |
| **前置** | 涉及放宽 `network_mode`，必须 ADR |

---

## 3. 裁决相关

### 3.1 新增裁决信号

| 项 | 内容 |
|---|---|
| **触发** | 发现某类证据没被现有信号覆盖（如 DNS 回连、时序异常、PII 组合） |
| **改动范围** | `backend/worker/verdict/signals/<name>.py`（新建，实现 `Signal` Protocol）<br>`backend/worker/verdict/config.yaml`（注册 `enabled` + `weight`）<br>`ruleset_version` 递增（patch 位） |
| **实现契约** | `evaluate(evidence) -> SignalResult`，`evidence_paths` 必须非空且指向 `ExecutionEvidence` 的具体字段 |
| **不需要碰** | `llm_engine/`、`sandbox/`、`orchestrator/`、`reporter/` |
| **验证方式** | fired 用例 + not fired 用例 + `evidence_paths` 断言 + Hypothesis property<br>`make test-unit` |
| **失败模式** | ① `evidence_paths` 为空 → Pydantic `ValidationError`<br>② signal 里做 I/O → CI 规则 A008 失败<br>③ 权重硬编码 → CI 规则 A005 失败 |
| **文档同步** | `ARCHITECTURE.md` §2 M5 signal 列表、`verdict/config.yaml` 注释 |

### 3.2 调整裁决权重 / 阈值

| 项 | 内容 |
|---|---|
| **触发** | 发现某信号权重过高 / 过低，或 `confirmed` 阈值需要调 |
| **改动范围** | **只改** `backend/worker/verdict/config.yaml`<br>`ruleset_version` 递增 |
| **不需要碰** | 任何代码 |
| **验证方式** | `make test-unit`（现有 verdict 测试必须仍通过，否则说明改动超出“调参”）<br>回放历史证据（v0.2 提供 `argus replay`） |
| **失败模式** | ① 改了 `combiner.py` 的加权算法（不只是权重值）→ 这是架构变更，需 ADR<br>② 忘记递增 `ruleset_version` → 新旧证据无法区分裁决规则 |
| **文档同步** | `verdict/config.yaml` 的注释 |

### 3.3 裁决从退出码改为多信号加权

| 项 | 内容 |
|---|---|
| **触发** | v0.1 只有 `exit_code_rule`，需要引入多信号 |
| **改动范围** | `backend/worker/verdict/signals/`（新增多个 signal）<br>`backend/worker/verdict/combiner.py`（加权逻辑）<br>`config.yaml`（权重与阈值） |
| **不需要碰** | `llm_engine/`、`sandbox/`、`orchestrator/` |
| **验证方式** | 每个 signal 的正反用例 + combiner 的组合用例<br>property-based（相同输入相同输出） |
| **失败模式** | combiner 引入随机性 / 时间依赖 → CI 规则 A008 失败 |
| **文档同步** | `ARCHITECTURE.md` §2 M5 |

---

## 4. 报告相关

### 4.1 新增报告格式（SARIF / H1 模板 / JUnit XML）

| 项 | 内容 |
|---|---|
| **触发** | 需要对接 CI 系统、漏洞平台、HackerOne 提交格式 |
| **改动范围** | `backend/worker/reporter/<format>_reporter.py`（新建）<br>`backend/worker/reporter/registry.py`（注册）<br>`backend/worker/reporter/config.yaml`（默认格式） |
| **不需要碰** | `verdict/`、`llm_engine/`、`sandbox/`、`orchestrator/` |
| **实现契约** | `render(verdict, format) -> str`，只消费 `Verdict` |
| **验证方式** | 快照测试（固定 `Verdict` → 固定输出） |
| **失败模式** | ① reporter 重新计算置信度 → 违规<br>② reporter 消费 `ExecutionEvidence` 原始字段做二次判定 → 违规（应只消费 `Verdict` 已含的 `signals`） |
| **文档同步** | `ARCHITECTURE.md` §2 M6、README 报告格式列表 |

---

## 5. API / 前端相关

### 5.1 新增 API 端点（批量提交 / 定时扫描）

| 项 | 内容 |
|---|---|
| **触发** | 需要批量提交、cron 扫描、Webhook 回调 |
| **改动范围** | `backend/app/api/v1/<resource>.py`（新建 router）<br>`backend/app/schemas/`（入参 / 出参）<br>`backend/app/main.py`（注册 router） |
| **不需要碰** | Worker 全部 |
| **实现契约** | 端点只做：参数校验 → `celery_app.send_task` → 返回 202 / 查询 DB → 返回状态 |
| **验证方式** | OpenAPI schema 快照 + 参数校验失败用例 + 正常流程 |
| **失败模式** | ① 端点里 `from worker.orchestrator import ...` → CI 规则 A001 失败<br>② 端点里写裁决逻辑 → 违规 |
| **文档同步** | README Quick Start（若新增用户可见命令） |

### 5.2 前端大屏改版

| 项 | 内容 |
|---|---|
| **触发** | UI 改版、新增可视化、交互优化 |
| **改动范围** | `frontend/` 全部 |
| **不需要碰** | 后端完全不动（除非新增字段，走 5.1） |
| **验证方式** | 前端单测 + 视觉回归（v0.2） |
| **失败模式** | 前端直接调 LLM provider API → 泄露 Key，违规 |
| **文档同步** | 截图放 PR |

---

## 6. 加新漏洞类型（跨模块）

### 6.1 加 SSRF

| 项 | 内容 |
|---|---|
| **触发** | 需要支持 SSRF 检测 |
| **改动范围** | ① `backend/worker/llm_engine/prompts/ssrf.md`（新建，`version: 1`）<br>② `backend/worker/sandbox/runtime_spec.py`（若 SSRF 需要网络出口，定义 `RuntimeSpec` 的 SSRF 变体：`network_mode="bridge"` + 出口白名单）<br>③ `backend/worker/verdict/signals/dns_callback.py`（若需 DNS 回连信号）<br>④ `verdict/config.yaml`（注册信号 + 权重） |
| **不需要碰** | `orchestrator/`、`reporter/` |
| **验证方式** | prompt fixture + signal 正反用例 + 集成测试（靶场 SSRF） |
| **失败模式** | ① 放开 `network_mode` 但不加出口白名单 → T1 风险<br>② 在 `orchestrator` 里 `if vuln_type == "ssrf"` → CI 规则 A004 失败 |
| **前置** | 放开网络必须 ADR |

### 6.2 加 IDOR（v0.1 已支持，作为参考）

| 项 | 内容 |
|---|---|
| **改动范围** | 仅 `llm_engine/prompts/idor.md`（已有） |
| **不需要碰** | 其他全部（IDOR 不需要特殊运行时、不需要新信号——`http_evidence_match` 已覆盖） |
| **说明** | 这是“加漏洞类型只改 prompt”的理想情况。SSRF 因为需要网络出口而额外改 `runtime_spec`，属于合理例外 |

---

## 7. 改动范围越界时的处理

如果按本表动手，发现实际要改的文件超出“改动范围”列，说明：

1. **接口设计有缺陷**：某个模块的接口不能支撑新能力，需要扩展接口 → 属于架构变更
2. **边界被穿透**：某个模块越界消费了其他模块的内部实现 → 先修边界，再做升级

两种情况都**停止**当前改动，写 ADR：

```
docs/adr/NNNN-<slug>.md
```

ADR Accepted 后再动手。绕过流程直接改代码，PR 会被拒。

---

## 8. 升级路径与 ADR 索引

| 升级路径 | 相关 ADR |
|---|---|
| 换 LLM provider | ADR-0001（L3 直接调用）、ADR-0005（数据契约） |
| 沙箱换后端 | ADR-0002（network=none）、ADR-0009（gVisor，草案） |
| 新增裁决信号 | ADR-0004（judge 纯函数） |
| 调整裁决权重 | ADR-0003（ruleset_version） |
| 多服务沙箱 | ADR-0002 的例外，需新 ADR |
| 新增数据字段 | ADR-0005、ADR-0006（API/Worker 边界） |