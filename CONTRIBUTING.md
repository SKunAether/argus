# CONTRIBUTING.md — Argus · 智御

> 本文档面向人类贡献者。AI coding agent 请读 [AGENTS.md](AGENTS.md)。
> 本文档与 [ARCHITECTURE.md](ARCHITECTURE.md) 的约束冲突时，以 ARCHITECTURE.md 为准。

---

## 目录

1. [开始之前](#1-开始之前)
2. [环境搭建](#2-环境搭建)
3. [开发工作流](#3-开发工作流)
4. [提交规范](#4-提交规范)
5. [PR 规范](#5-pr-规范)
6. [测试要求](#6-测试要求)
7. [文档同步](#7-文档同步)
8. [架构变更](#8-架构变更)
9. [代码风格](#9-代码风格)
10. [安全与合规](#10-安全与合规)

---

## 1. 开始之前

### 1.1 先读三份文档

按顺序读，不要跳：

1. [README.md](README.md) — 项目是什么、给谁用
2. [ARCHITECTURE.md](ARCHITECTURE.md) — 模块边界、数据契约、CI 静态检查规则
3. [AGENTS.md](AGENTS.md) — 改动放哪里、禁止什么、测试门槛

**如果你只想改一行文档或修一个 typo**：可以跳过 §1.1，直接看 §4 和 §5。

### 1.2 适合贡献的类型

| 类型 | 适合谁 | 入口 |
|---|---|---|
| 修 bug | 所有人 | Issue → PR |
| 新增裁决信号 | 熟悉安全检测逻辑 | 先开 issue 讨论信号设计 |
| 新增 LLM provider | 熟悉某家 SDK | 按 AGENTS.md §9.2 |
| 新增沙箱后端（gVisor 等） | 熟悉容器隔离 | 先写 ADR |
| 文档改进 | 所有人 | 直接 PR |
| 架构变更 | 需要 ADR | 先写 ADR，Accepted 后再写代码 |

**不建议直接 PR 的类型**（先开 issue 讨论）：新增 API 端点、修改数据契约、修改 CI 架构规则、新增顶层依赖。

### 1.3 行为准则

本项目采用 [Contributor Covenant v2.1](https://www.contributor-covenant.org/version/2/1/code_of_conduct/)。参与即表示同意。不可接受的行为请报告至 `conduct@<project-domain>`（占位，v0.1 发布时填入）。

---

## 2. 环境搭建

### 2.1 前置依赖

| 依赖 | 版本 | 检查命令 |
|---|---|---|
| Python | 3.12+ | `python --version` |
| uv | 最新 | `uv --version` |
| Docker | 24+ | `docker --version` |
| Docker Compose | v2 | `docker compose version` |
| Node.js（仅前端） | 20+ | `node --version` |
| make | 任意 | `make --version` |

### 2.2 初始化

```bash
git clone git@github.com:<owner>/argus.git
cd argus
cp .env.example .env          # 编辑，填入 LLM API Key 或指向 Ollama
make install                  # uv 安装后端依赖；前端依赖需 cd frontend && npm install
```

### 2.3 启动开发环境

```bash
make dev
```

拉起：API（:8000）、Worker、Redis（:6379）、PostgreSQL（:5432）。前端单独 `cd frontend && npm run dev`。

### 2.4 常用命令

```bash
make test              # 全部测试
make test-unit         # 仅单元测试
make test-integration  # 仅集成测试（需 Docker）
make lint              # ruff check + format --check + mypy
make fmt               # 自动格式化
make arch-check        # 架构静态检查（对应 ARCHITECTURE.md §6）
make sec-scan          # pip-audit + bandit + gitleaks
make clean             # 清理容器和缓存
```

**提交前必须全绿**：`make lint && make arch-check && make test-unit`。

---

## 3. 开发工作流

### 3.1 分支模型

从 `main` 切出，命名规则：

```text
feat/<slug>          新功能
fix/<slug>           bug 修复
refactor/<slug>      重构（不改行为）
docs/<slug>          文档
test/<slug>          测试
chore/<slug>         构建 / CI / 依赖
perf/<slug>          性能优化
```

`<slug>` 用小写字母 + 连字符，能看出改动内容。例：`feat/anthropic-provider`、`fix/verdict-timeout-inconclusive`。

### 3.2 本地验证顺序

1. 写代码
2. 写测试（先看 §6 的门槛）
3. `make fmt && make lint`
4. `make arch-check`
5. `make test-unit`
6. 涉及沙箱 / 端到端：`make test-integration`
7. 涉及 prompt：跑 `make test-prompt`（快照测试）
8. 提交

### 3.3 rebase 与合并

- PR 合并前必须 rebase 到最新 `main`，**不允许** merge commit
- 合并方式：**squash merge**，最终 commit message 用 PR 标题
- 删除远端分支在合并后自动完成

---

## 4. 提交规范

### 4.1 Conventional Commits

格式：`<type>(<scope>): <subject>`

**type**：

| type | 用途 |
|---|---|
| `feat` | 新功能 |
| `fix` | bug 修复 |
| `refactor` | 重构，行为不变 |
| `perf` | 性能优化 |
| `docs` | 文档 |
| `test` | 测试 |
| `chore` | 构建 / 依赖 / CI |
| `build` | 构建系统变更 |

**scope** 必须对应到模块，从下表选：

```text
app              backend/app/
orchestrator     backend/worker/orchestrator/
llm_engine       backend/worker/llm_engine/
sandbox          backend/worker/sandbox/
verdict          backend/worker/verdict/
reporter         backend/worker/reporter/
shared           backend/shared/
frontend         frontend/
ci               .github/ 或 .ci/
docs             docs/ 或根目录 md
adr              docs/adr/
deps             依赖升级
```

**不允许的 scope**：`backend`、`core`、`misc`、`stuff`、`general`。scope 必须能对应到具体目录。

**subject**：小写开头，不加句号，动词原形（英文）或动词短语（中文），不超过 72 字符。

### 4.2 示例

```text
feat(llm_engine): add Anthropic provider
fix(verdict): treat sandbox timeout as inconclusive, not rejected
refactor(sandbox): extract RuntimeSpec validation to schema.py
docs(adr): add ADR-0009 on gVisor backend selection
test(orchestrator): cover idempotent run_pipeline with existing verdict
chore(ci): bump ruff to 0.6.x
perf(verdict): vectorize signal combination for 10k evidence batch
```

### 4.3 破坏性变更

在 type 后加 `!`，并在 body 中写 `BREAKING CHANGE:` 段落：

```text
feat(shared)!: rename ExecutionEvidence.evidence to artifacts

BREAKING CHANGE: `ExecutionEvidence.evidence` 字段重命名为 `artifacts`。
所有消费方需同步更新。见 ADR-0011。
```

### 4.4 禁止的提交

- ❌ 提交 `.env`、真实 API Key、未脱敏的 `ExecutionEvidence`
- ❌ 提交注释掉的代码（用 git 历史即可）
- ❌ 提交 `print()` 调试语句
- ❌ 一次提交混合多个不相关的改动（拆成多个 commit）
- ❌ commit message 只有 `fix` / `update` / `wip`

---

## 5. PR 规范

### 5.1 PR 标题

与 commit message 同格式。squash merge 时作为最终 commit。

### 5.2 PR 模板（自动加载 `.github/PULL_REQUEST_TEMPLATE.md`）

必填项：

| 项 | 内容 |
|---|---|
| **改动归属** | 第一行写“改动落在 `<目录>`”，必须能在 AGENTS.md §4 决策表找到对应行 |
| **改动类型** | feat / fix / refactor / docs / test / chore / perf |
| **关联 issue** | `Closes #123` 或 `Refs #123` |
| **架构影响** | 跨模块边界？是则链接对应 ADR；否则写“无” |
| **测试证据** | 新增/修改的测试简述；覆盖率变化（CI 会贴） |
| **文档同步** | 按 AGENTS.md §8 清单逐项勾选 |
| **截图**（前端） | 改动前后对比 |

### 5.3 Review 期望

| 改动范围 | 需要 approve 数 | 特殊要求 |
|---|---|---|
| `verdict/`、`sandbox/DEFAULT_SPEC`、`shared/schema.py` | 2 | 至少一位架构组 |
| `llm_engine/providers/`、`sandbox/backend/` | 2 | 至少一位熟悉该后端的 maintainer |
| `.ci/architecture_check.py`、`.github/workflows/` | 2 | 至少一位架构组 + 附 ADR |
| 其他代码 | 1 | — |
| 文档 / typo | 1 | — |

### 5.4 合并条件（全部满足）

- [ ] CI 全绿（lint / test / arch-check / sec-scan）
- [ ] 覆盖率未下降（或下降有合理解释）
- [ ] 所需 approve 数达标
- [ ] 无未解决 review comment
- [ ] rebase 到最新 `main`
- [ ] PR 标题符合 §4.1

**不允许**：admin override 合并 `architecture-check` 失败、`sec-scan` 有 Critical 的 PR。

---

## 6. 测试要求

### 6.1 覆盖率门槛

按 ARCHITECTURE.md §9，CI 强制：

| 模块 | 行覆盖 | 分支覆盖 |
|---|---|---|
| `verdict/` | ≥ 95% | ≥ 90% |
| `sandbox/` | ≥ 85% | ≥ 80% |
| `orchestrator/` | ≥ 90% | ≥ 85% |
| `llm_engine/` | ≥ 80% | ≥ 70% |
| `app/` | ≥ 80% | ≥ 75% |

### 6.2 每类改动的测试要求

| 改动 | 必须有的测试 |
|---|---|
| 新增 `verdict/signals/<name>.py` | fired 用例 + not fired 用例 + `evidence_paths` 断言 + Hypothesis property |
| 新增 `llm_engine/providers/<name>.py` | mock HTTP：成功 / 超时 / 5xx / 非法 JSON |
| 新增 `sandbox/backend/<name>.py` | 逃逸用例：network 拒绝 / rootfs 写拒绝 / fork bomb 拦截 |
| 新增 API 端点 | OpenAPI schema 快照 + 参数校验失败 + 正常流程 |
| 修改 `shared/schema.py` | 所有消费方的契约测试 |
| 修改 `config.yaml` 权重 | 现有 verdict 测试必须仍通过（否则 `ruleset_version` 需递增并说明） |
| 修 bug | 复现该 bug 的回归测试 |

### 6.3 测试命名

```python
# 格式：test_<被测行为>_<预期结果>
def test_judge_returns_inconclusive_on_timeout(): ...
def test_signal_exit_code_fires_on_nonzero_exit(): ...
def test_sandbox_blocks_network_access(): ...
```

### 6.4 禁止

- ❌ `assert True` 凑覆盖率
- ❌ mock 掉被测对象本身
- ❌ 单元测试连真实 Docker / 真实 LLM
- ❌ 测试间共享可变全局状态

---

## 7. 文档同步

按 [AGENTS.md §8](AGENTS.md#8-文档同步检查清单) 执行。**PR 模板里有勾选清单**，不允许跳过。

高优先级文档：

| 改动 | 必同步 |
|---|---|
| 模块接口 / 数据契约 | `ARCHITECTURE.md` §2 / §3 |
| CI 架构规则 | `ARCHITECTURE.md` §6、`AGENTS.md` §3、`.ci/architecture_check.py` 的测试 |
| 安全基线 | `ARCHITECTURE.md` §2 M4、`docs/THREAT_MODEL.md` |
| 新增 ADR | `ARCHITECTURE.md` §10 索引 |
| 配置项 | `.env.example`、README 配置表 |

**链接暂时 404 可接受**（`docs/THREAT_MODEL.md` 等在逐步创建），但超过两个 PR 周期未补即视为文档债，开 issue 跟踪。

---

## 8. 架构变更

### 8.1 什么算架构变更

以下任一即算：

- 跨模块边界新增依赖
- 修改 `shared/schema.py` 中的 `FrozenModel` 字段
- 放宽 `sandbox/DEFAULT_SPEC` 的安全字段
- 修改 CI 架构规则（`.ci/architecture_check.py`）
- 新增顶层依赖（`pyproject.toml` 的 `[project.dependencies]`）
- 修改 L3 内部的调用关系

### 8.2 流程

1. 写 `docs/adr/NNNN-<slug>.md`，状态 `Proposed`
2. 用 Michael Nygard 模板：**Context / Decision / Consequences / Alternatives**
3. 提 PR，只含 ADR 文件，**不含代码**
4. 架构组 review，至少一位 maintainer approve
5. 合并后状态改 `Accepted`，在 `ARCHITECTURE.md` §10 索引注册
6. **Accepted 后才允许写实现代码**

### 8.3 ADR 模板

```markdown
# ADR-NNNN: <标题>

- **状态**：Proposed / Accepted / Deprecated / Superseded by ADR-XXXX
- **日期**：YYYY-MM-DD
- **决策者**：@<github-handle>

## Context

<为什么需要这个决策。当前架构的什么限制 / 什么问题触发了它。>

## Decision

<决策是什么。用祈使句。>

## Consequences

<正面和负面后果。对现有模块的影响。需要同步修改的文档。>

## Alternatives

<考虑过哪些方案，为什么拒绝。每个方案给一句话理由。>
```

---

## 9. 代码风格

### 9.1 工具链

| 工具 | 用途 | 配置 |
|---|---|---|
| Ruff | lint + format | `pyproject.toml` |
| mypy (strict) | 类型检查 | `pyproject.toml` |
| structlog | 日志 | 禁止 `print` 和裸 `logging.info` |

### 9.2 硬性规则

- 所有公共函数/方法必须有类型注解
- 所有 `BaseModel` 必须 `frozen=True, extra="forbid"`（除非有 ADR 例外）
- 所有跨模块类型必须定义在 `schema.py`
- 配置项必须走 Pydantic Settings，禁止 `os.getenv` 裸取
- 日志必须用 `structlog`，带 `task_id` / `execution_id` / `trace_id`
- 异常必须继承 `ArgusError`，带 `retriable` 和 `module` 属性

### 9.3 命名

| 类型 | 规则 | 例 |
|---|---|---|
| 类 | PascalCase | `ExecutionEvidence` |
| 函数/方法 | snake_case | `run_pipeline` |
| 常量 | UPPER_SNAKE | `DEFAULT_TIMEOUT` |
| 模块私有 | 前缀 `_` | `_validate_spec` |
| Pydantic 模型 | PascalCase，无后缀 | `Verdict`、`RuntimeSpec` |
| Protocol | PascalCase | `Provider`、`Signal` |
| 测试 | `test_<行为>_<预期>` | `test_judge_timeout_inconclusive` |

### 9.4 import 顺序

由 Ruff 自动排序（`isort` 规则），不手动整理。分组：标准库 → 第三方 → 本项目。

### 9.5 注释与文档字符串

- 公共函数必须有 docstring（Google style）
- 复杂逻辑的“为什么”必须有注释，“是什么”靠代码本身
- 禁止注释掉的代码（用 git 历史）
- 禁止 TODO 无 owner 无 issue 链接：`# TODO(@handle, #123): ...`

---

## 10. 安全与合规

### 10.1 提交前自查

- [ ] 没有提交 `.env` 或任何含 API Key 的文件
- [ ] 没有提交真实 target 的扫描结果、未脱敏的 `ExecutionEvidence`
- [ ] PoC 脚本只出现在测试 fixture 中，且目标为 `examples/target-app` 本地靶场
- [ ] 没有在日志、异常、报错信息中打印 API Key、完整 prompt、完整 PoC
- [ ] `make sec-scan` 通过

### 10.2 发现项目自身漏洞

**不要**开公开 issue。走 [SECURITY.md](SECURITY.md) 的私下报告流程。

### 10.3 使用边界

Argus 仅用于**授权安全测试**、自有资产审计、合法漏洞赏金 / SRC 场景。贡献的测试、示例、fixture **不得**包含未授权目标的真实数据。

### 10.4 依赖安全

新增依赖前：

1. 检查 `pip-audit` 无已知 CVE
2. 检查 license 与 MIT 兼容
3. 检查维护活跃度（最近 6 个月有 commit）
4. 在 PR 中说明为什么需要这个依赖，是否可以用标准库替代

---

## 附：首次贡献者路径

第一次贡献建议从以下开始（按难度递增）：

1. **文档 typo / 链接修正** — 直接 PR，1 位 approve
2. **为现有模块补测试** — 看覆盖率报告找缺口，直接 PR
3. **新增裁决信号** — 按 AGENTS.md §9.1，需先开 issue 讨论信号设计
4. **新增 LLM provider** — 按 AGENTS.md §9.2
5. **新增沙箱后端** — 需先写 ADR

有疑问开 issue，用 `question` 标签。维护者会在 3 个工作日内回复。