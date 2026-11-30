# AGENTS.md — Argus · 智御

> **AI coding agent 在本仓库工作时，只读这一份文件。**
> 工具特定文件（`CLAUDE.md`、`.cursorrules`、`.github/copilot-instructions.md`、`.windsurfrules` 等）必须是指向本文件的符号链接，不允许复制内容。内容分叉视为违规。
>
> 本文件是 [ARCHITECTURE.md](ARCHITECTURE.md) 的**操作层摘要**。两者冲突时以 ARCHITECTURE.md 为准，并立即开 issue 修正本文件。

---

## 1. 仓库概览

Argus 是一个 AI 驱动的 SRC 自动化挖掘与验证平台。四层架构，依赖严格向下：

```text
L1  frontend/                 Web Console (React)
L2  backend/app/              API 层 (FastAPI)
L3  backend/worker/           Worker 层 (Celery)
      orchestrator/           流程控制（唯一知道完整流水线）
      llm_engine/             LLM 调用 + prompt
      sandbox/                一次性 Docker 容器执行
      verdict/                纯函数裁决
      reporter/               报告格式化
L4  Docker 容器               不可信代码唯一执行场所
```

**一句话记住边界**：`llm_engine` 不知道沙箱，`sandbox` 不知道裁决，`verdict` 不知道 LLM。`orchestrator` 是唯一允许同时 import 其他四个模块的地方。

---

## 2. 构建与运行

所有命令从仓库根目录执行。**不要**自己拼 `pip install`、`pytest`、`ruff` 的裸命令，统一走 `make`。

| 目标 | 命令 |
|---|---|
| 安装依赖 | `make install` |
| 启动完整开发环境 | `make dev` |
| 跑全部测试 | `make test` |
| 只跑单元测试 | `make test-unit` |
| 只跑集成测试（需 Docker） | `make test-integration` |
| Lint + 格式化检查 | `make lint` |
| 自动格式化 | `make fmt` |
| 架构静态检查 | `make arch-check` |
| 安全扫描 | `make sec-scan` |
| 清理环境 | `make clean` |

**提交前必须全绿**：`make lint && make arch-check && make test-unit`。集成测试若本地无 Docker 可跳过，但 CI 会跑。

---

## 3. 架构约束（CI 强制，违反即失败）

这些规则由 `.ci/architecture_check.py` 检查，规则 ID 与 ARCHITECTURE.md §6 一一对应。**不要试图绕过检查**，绕过等于架构违规。

| 规则 | 约束 |
|---|---|
| A001 | `backend/app/` 禁止 import `worker.*` 的非 `tasks` 模块 |
| A002 | `llm_engine` / `sandbox` / `verdict` / `reporter` 之间禁止互相 import |
| A003 | `verdict/` 禁止 import `worker.llm_engine`（含类型引用） |
| A004 | `orchestrator/` 禁止字面量：`docker`、`prompt`、`threshold`、`openai`、`anthropic` |
| A005 | `sandbox/` 禁止字面量：`vuln_type`、`confidence`、`weight`、`threshold` |
| A006 | `reporter/` 禁止类型引用：`CandidatePoC`、`LLMResponse` |
| A007 | 所有 `schema.py` 的 `BaseModel` 必须 `frozen=True, extra="forbid"` |
| A008 | `verdict/judge` 必须纯函数：无 `open(`、无 `requests.`、无 `random.`、无 `time.time(` |
| A009 | `sandbox/DEFAULT_SPEC` 的安全字段不得被放宽（`network_mode`、`read_only`、`cap_drop`、`security_opt`） |
| A010 | `backend/worker/*/config.yaml` 必须能通过对应 `Settings` 类校验 |

**如果你认为某条规则挡路**：不要改 `.ci/architecture_check.py`。正确做法是写 `docs/adr/NNNN-<slug>.md`，说明为什么需要例外、例外范围、如何限制风险。ADR 未 Accepted 前，按规则写代码。

---

## 4. 新代码放哪里（决策表）

按改动类型查表，**不要**自己发明新目录。

| 改动类型 | 目标位置 | 同步更新 |
|---|---|---|
| 新增 API 端点 | `backend/app/api/v1/` | `app/schemas/`、OpenAPI 快照测试 |
| 新增 API 入参/出参字段 | `backend/app/schemas/` | 前端类型重新生成 |
| 新增 LLM 提供商 | `backend/worker/llm_engine/providers/<name>_provider.py` | `providers/base.py` Protocol 测试、`config.yaml` |
| 新增 / 修改 prompt | `backend/worker/llm_engine/prompts/` | `prompts/` 版本化副本、相关 fixture、`prompt_version` 递增 |
| 新增沙箱后端（gVisor 等） | `backend/worker/sandbox/backend/<name>_backend.py` | `sandbox/backend/base.py` 的子类测试 |
| 新增裁决信号 | `backend/worker/verdict/signals/<name>.py` | `verdict/config.yaml` 注册 + 正反用例 |
| 调整裁决权重 / 阈值 | `backend/worker/verdict/config.yaml` | **不改代码**；`ruleset_version` 递增 |
| 新增报告格式 | `backend/worker/reporter/<format>_reporter.py` | `reporter/registry.py` 注册 + 快照测试 |
| 新增漏洞类型 | `llm_engine/prompts/` + `sandbox/runtime_spec.py`（如需新运行时） | **不改** `orchestrator/` 和 `verdict/` |
| 新增跨模块数据类型 | `backend/shared/schema.py` | 所有消费方测试、ARCHITECTURE.md §3 |
| 新增模块内数据类型 | `backend/worker/<module>/schema.py` | 本模块测试 |
| 新增配置项 | `<module>/config.yaml` + `backend/core/config.py` 的 Settings | `.env.example`、README 配置表 |
| 新增 CI 架构规则 | `.ci/architecture_check.py` + `tests/architecture/` | ARCHITECTURE.md §6、本文件 §3 |
| 新增可观测性字段 | 对应模块的 span / metric 埋点 | ARCHITECTURE.md §7 |

**找不到对应行**：说明改动跨越了架构边界，先写 ADR，不要直接写代码。

---

## 5. 禁止事项（PR 会被拒）

### 5.1 跨模块违规

- ❌ `orchestrator/` 里写 Docker 命令、prompt 字符串、裁决阈值
- ❌ `sandbox/` 里按漏洞类型分支（`if vuln_type == "idor"`）
- ❌ `verdict/` 里 import `llm_engine`，或读取 LLM 原始响应
- ❌ `reporter/` 里重新计算置信度或调用 verdict 的 internal 函数
- ❌ `app/` 里直接 `from worker.orchestrator import run_pipeline`（必须走 `celery_app.send_task`）

### 5.2 数据契约违规

- ❌ 新增不带 `frozen=True` 的 `BaseModel`
- ❌ 给 `ExecutionEvidence` 加可变字段或在消费方原地修改
- ❌ `SignalResult.evidence_paths` 留空
- ❌ `Verdict` 不带 `ruleset_version`

### 5.3 执行安全违规

- ❌ 在 Worker 进程内 `exec()` / `eval()` / `subprocess.run()` 用户输入或 LLM 输出
- ❌ 放宽 `sandbox/DEFAULT_SPEC` 的安全字段而不走 ADR
- ❌ 把 docker.sock 挂进沙箱容器
- ❌ 在日志或异常里打印 API Key、完整 prompt、完整 PoC

### 5.4 配置与硬编码

- ❌ 在 `verdict/combiner.py`、`orchestrator/pipeline.py` 里出现数值阈值
- ❌ 用 `os.getenv` 裸取配置（必须用 Pydantic Settings）
- ❌ 用 `print` 代替 `structlog` 的 logger
- ❌ 用 `Base.metadata.create_all()` 代替 Alembic 迁移

### 5.5 流程违规

- ❌ 直接改 `main`（必须走 PR）
- ❌ PR 中提交 `.env`、真实 API Key、未脱敏的 `ExecutionEvidence`
- ❌ 为了过 CI 修改 `.ci/architecture_check.py` 而不附 ADR

---

## 6. 测试约定

### 6.1 分层与位置

| 层 | 位置 | 标记 | 依赖 |
|---|---|---|---|
| 单元 | `backend/tests/unit/<module>/` | 无 | 无 |
| 契约 | `backend/tests/contract/` | 无 | 无（mock 下游） |
| 集成 | `backend/tests/integration/` | `@pytest.mark.integration` | Docker |
| E2E | `backend/tests/e2e/` | `@pytest.mark.e2e` | Docker + 真实 LLM |
| 架构规则自测 | `tests/architecture/` | 无 | 无 |

### 6.2 覆盖率门槛（CI 强制）

| 模块 | 行覆盖 | 分支覆盖 |
|---|---|---|
| `verdict/` | ≥ 95% | ≥ 90% |
| `sandbox/` | ≥ 85% | ≥ 80% |
| `orchestrator/` | ≥ 90% | ≥ 85% |
| `llm_engine/` | ≥ 80% | ≥ 70% |
| `app/` | ≥ 80% | ≥ 75% |

### 6.3 必须有的测试

- **新增 `verdict/signals/` 下的 signal**：至少一个 fired 用例 + 一个 not fired 用例 + 一个 `evidence_paths` 指向正确字段的断言 + Hypothesis property test
- **新增 `llm_engine/providers/` 下的 provider**：mock HTTP 成功 / 超时 / 5xx / 非法 JSON 四种
- **新增 `sandbox/backend/` 下的 backend**：至少一个逃逸用例（network 拒绝、rootfs 写拒绝、fork bomb 被 `pids_limit` 拦截）
- **新增 API 端点**：请求/响应 OpenAPI schema 快照 + 参数校验失败用例
- **新增配置项**：`Settings` 解析失败用例 + 默认值用例

### 6.4 禁止的测试写法

- ❌ `assert True` / 空测试函数凑覆盖率
- ❌ mock 掉被测对象本身（如测 `judge` 时 mock `judge`）
- ❌ 在单元测试里连真实 Docker / 真实 LLM
- ❌ 测试之间共享可变全局状态

---

## 7. 提交与 PR 流程

### 7.1 提交信息

Conventional Commits，scope 必须是对应模块名：

```text
feat(llm_engine): add Anthropic provider
fix(verdict): treat timeout as inconclusive, not rejected
refactor(sandbox): extract RuntimeSpec validation
docs(adr): add ADR-0009 on gVisor backend
test(orchestrator): cover idempotent run_pipeline
chore(ci): bump ruff to 0.6.x
```

不允许的 scope：`backend`、`core`、`misc`、`stuff`。scope 必须能对应到 `backend/worker/<module>/` 或 `backend/app/` 或 `docs/` 或 `ci`。

### 7.2 PR 必须包含

- **PR 标题**：符合 Conventional Commit 格式（squash merge 时作为最终 commit message）
- **改动归属**：正文第一行写“改动落在 `<目录>`”，必须能在 §4 决策表中找到对应行
- **测试证据**：新增/修改测试的简述，CI 覆盖率变化
- **架构影响**：如果跨了模块边界，必须链接对应 ADR
- **文档同步**：按 §8 检查清单勾选

### 7.3 Review 期望

- `verdict/`、`sandbox/DEFAULT_SPEC`、`shared/schema.py` 的改动需要 **2 位 maintainer approve**，其中至少一位是架构组
- 其他模块 1 位 maintainer approve
- CI 全绿是合并前提；`architecture-check` 失败**不允许**用 admin override 合并

---

## 8. 文档同步检查清单

改代码时，按下表检查是否需要同步文档。**PR 模板里有这个清单，逐项勾选。**

| 如果你改了 | 必须同步 |
|---|---|
| 模块边界 / 接口签名 | `ARCHITECTURE.md` §2 |
| 跨模块数据类型 | `ARCHITECTURE.md` §3、`backend/shared/schema.py` |
| 升级路径 | `ARCHITECTURE.md` §2 升级入口行、README 升级路径表 |
| CI 架构规则 | `ARCHITECTURE.md` §6、本文件 §3、`.ci/architecture_check.py` 的测试 |
| 可观测性字段 / span 名 | `ARCHITECTURE.md` §7 |
| 配置项 | `.env.example`、README 配置表、`backend/core/config.py` |
| prompt 模板 | `prompts/` 版本化副本、`prompt_version` 递增、相关 fixture |
| 安全基线 | `ARCHITECTURE.md` §2 M4、`docs/THREAT_MODEL.md`、ADR |
| 新增 ADR | `ARCHITECTURE.md` §10 索引表 |
| 新增依赖 | `pyproject.toml`、`make install` 验证、`pip-audit` 通过 |

**文档链接暂时 404 是正常的**（`docs/THREAT_MODEL.md` 等在逐步创建），但**不允许**在 README 或 ARCHITECTURE 中写入指向不存在文件的链接后长期不补——超过两个 PR 周期未补的链接视为文档债，开 issue 跟踪。

---

## 9. 常见任务速查

### 9.1 我要加一个新的裁决信号

1. 新建 `backend/worker/verdict/signals/<name>.py`，实现 `Signal` Protocol
2. `evidence_paths` 必须非空，指向 `ExecutionEvidence` 的具体字段
3. 在 `backend/worker/verdict/config.yaml` 注册 `enabled` 和 `weight`
4. `ruleset_version` 递增（patch 位）
5. 写测试：fired / not fired / `evidence_paths` 正确 / Hypothesis property
6. 更新 README 升级路径表？不需要（表里已覆盖“新增信号 → signals/”这一行）
7. 跑 `make arch-check && make test-unit`

### 9.2 我要换 LLM 提供商

1. 新建 `backend/worker/llm_engine/providers/<name>_provider.py`，实现 `Provider` Protocol
2. 实现 `generate` / `health`，超时从 `config.yaml` 读
3. 写 mock 测试：成功 / 超时 / 5xx / 非法 JSON
4. 在 `backend/worker/llm_engine/config.yaml` 的 `providers` 列表注册
5. **不改** `orchestrator/`、`verdict/`、`sandbox/`
6. 跑 `make arch-check && make test-unit`

### 9.3 我要加一个新的漏洞类型

1. 在 `backend/worker/llm_engine/prompts/` 新增或扩展对应 prompt，`version` 递增
2. 如果新漏洞需要新的运行时环境（如 SSRF 需要网络出口），改 `backend/worker/sandbox/runtime_spec.py` 的默认值和校验逻辑
3. 如果新漏洞需要新的裁决信号（如 SSRF 看 DNS 回连），走 §9.1
4. **不改** `orchestrator/`、`reporter/`
5. 跑 `make arch-check && make test-unit`

### 9.4 我要加一个新的 API 端点

1. `backend/app/api/v1/<resource>.py` 新增 router
2. `backend/app/schemas/` 新增入参/出参 Pydantic 模型
3. 端点的职责只有：参数校验 → `celery_app.send_task` → 返回 202 / 查询 DB → 返回状态
4. **禁止**在端点里写 LLM / Docker / 裁决逻辑
5. 写 OpenAPI schema 快照测试 + 参数校验失败用例
6. 跑 `make arch-check && make test-unit`

### 9.5 我认为现有架构约束需要例外

1. **不要**直接改 `.ci/architecture_check.py`
2. 写 `docs/adr/NNNN-<slug>.md`，状态 `Proposed`
3. Context 写清楚：为什么现有约束挡路、例外范围多大、如何限制风险、谁承担后果
4. Alternatives 写清楚：考虑过哪些不破坏约束的方案，为什么不可行
5. 提 PR 等架构组 review，Accepted 后再写代码

---

## 10. 遇到不确定时的决策顺序

1. **查本文件**：§4 决策表是否覆盖？
2. **查 ARCHITECTURE.md**：对应模块的契约是否说清楚？
3. **查 docs/adr/**：是否有已记录的决策覆盖？
4. **查 `git log --oneline -- <路径>`**：这块代码最近谁改的、为什么改？
5. **都没有**：开 issue 描述问题，**不要**先写代码再补文档。架构边界上的不确定性，写代码的成本远高于先讨论。

---

**本文件与 ARCHITECTURE.md 是双向引用的。修改任一份必须检查另一份是否需要同步。**