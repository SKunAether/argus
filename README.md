# Argus · 智御

> **Hundred eyes. One verdict.**
> LLM 生成候选 PoC，一次性沙箱裁决真相。AI 说了不算，证据说了算。

[![CI](https://github.com/SKunAether/argus/actions/workflows/ci.yml/badge.svg)](https://github.com/SKunAether/argus/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Python 3.12+](https://img.shields.io/badge/python-3.12%2B-blue)](https://www.python.org/)
[![Docker](https://img.shields.io/badge/sandbox-Docker-2496ED?logo=docker)](https://www.docker.com/)
[![Status: v0.1-dev](https://img.shields.io/badge/status-v0.1--dev-orange)]()

---

**Argus（智御）** 是一个 **AI 驱动的 SRC 自动化挖掘与验证平台**。它把“LLM 生成假设”和“漏洞是否成立”在架构上彻底分开：

- **LLM 只负责生成候选 PoC**，它说的话不构成结论；
- **一次性 Docker 沙箱负责真实执行**，收集退出码、回显、文件产物、HTTP 证据；
- **裁决器只信任 `ExecutionEvidence`**，按可审计、可加权的规则输出 `Verdict`；
- **编排器、沙箱、裁决器互不感知**，任何单点升级不要求同时改另外两个地方。

面向需要**可复现证据链**、**可审计裁决**、**可插拔 LLM 与沙箱后端**的授权安全测试团队。

> ⚠️ **状态说明**：当前为 `v0.1-dev`，架构契约已定稿，核心模块按 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 逐步落地。Quick Start 中的命令在 v0.1 发布时全部可用。

---

## 设计哲学

五条原则决定这个仓库里**允许**出现什么代码、**不允许**出现什么代码。每条都在 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 中有执行细则，CI 会对部分条目做静态检查。

| # | 原则 | 含义 | 反模式（PR 会被拒） |
|---|---|---|---|
| P1 | **Evidence over Claims** | 裁决只消费 `ExecutionEvidence`，不消费 LLM 文本 | `verdict/` 中出现 `llm_response` 字段 |
| P2 | **Boundaries as Contracts** | 模块边界由类型与接口定义，不靠口头约定 | 跨模块直接 import 内部实现 |
| P3 | **Locality of Change** | 单一能力升级只允许改动一个目录 | “加个字段”导致 5 个模块同时改 |
| P4 | **Zero Trust in Execution** | 不可信代码只在沙箱执行；沙箱默认无网络、只读 rootfs、资源硬上限 | 在 worker 进程里 `exec()` 用户输入 |
| P5 | **Observability by Default** | 每个跨模块调用有 trace span，判定有结构化 log | 用 `print` 代替 logger |

---

## 系统架构

### 部署视图（四层，依赖严格向下）

```mermaid
flowchart TB
    subgraph L1["L1 · Web Console"]
        UI["React 18 + TypeScript + Vite<br/>Ant Design 5 · SSE via EventSource"]
    end

    subgraph L2["L2 · API 层"]
        API["FastAPI + Pydantic v2<br/>routes：参数校验 · 入队 · 查询 · SSE"]
    end

    subgraph L3["L3 · Worker 层 (Celery)"]
        ORC["orchestrator<br/>流程控制 · 迭代轮次 · 终止条件"]
        LLM["llm_engine<br/>providers / prompts"]
        SBX["sandbox_mgr<br/>runtime_spec · execute"]
        VRD["verdict<br/>signals / combiner"]
        RPT["reporter<br/>markdown / json"]
        ORC --> LLM
        ORC --> SBX
        ORC --> VRD
        ORC --> RPT
    end

    subgraph L4["L4 · 沙箱执行层"]
        DK["Docker · 一次性容器<br/>network=none · read-only rootfs<br/>mem / pids / timeout 硬上限"]
    end

    subgraph INFRA["基础设施"]
        PG[("PostgreSQL 16<br/>tasks · verdicts · audits")]
        RD[("Redis 7<br/>broker · SSE pub/sub")]
    end

    UI -- "REST / SSE" --> API
    API -- "Celery task" --> ORC
    API --> PG
    API --> RD
    SBX -- "Docker SDK" --> DK
    ORC --> RD
    VRD --> PG
```

**依赖方向是硬约束**，CI 静态检查会对以下情况直接失败：

- L3 被调用模块之间**禁止互相 import**：`llm_engine` 不 import `sandbox`，`sandbox` 不 import `verdict`，`verdict` 不 import `llm_engine`。
- `orchestrator/` 中**禁止**出现 `docker`、`prompt`、`threshold` 等字面量。
- `sandbox/` 中**禁止**根据漏洞类型分支（`if vuln_type == ...`）。
- `verdict/` 中**禁止**引用 `LLMResponse` 类型。

### 单次任务数据流

```mermaid
sequenceDiagram
    autonumber
    participant U as 用户
    participant API as API (L2)
    participant Q as Celery Queue
    participant O as Orchestrator
    participant L as LLM Engine
    participant S as Sandbox
    participant V as Verdict
    participant R as Reporter
    participant DB as PostgreSQL

    U->>API: POST /api/v1/tasks
    API->>DB: 创建 task (status=queued)
    API->>Q: enqueue run_pipeline(task_id)
    API-->>U: 202 Accepted + task_id

    Q->>O: 派发 run_pipeline
    loop 每轮迭代（上限由 config 控制）
        O->>L: generate(prompt_ctx, history)
        L-->>O: candidate PoC script
        O->>S: execute(script, runtime_spec)
        S-->>O: ExecutionEvidence
        O->>V: judge(evidence)
        V-->>O: Verdict
        alt Verdict = confirmed
            O->>R: report(verdict)
            O->>DB: 持久化 task + verdict + evidence_ref
        else Verdict = rejected / inconclusive
            O->>L: retry(feedback=verdict.signals)
        end
    end
    O-->>U: SSE 推送漏斗事件（每个阶段）
```

**关键设计点**：`Verdict.signals` 必须可追溯到 `ExecutionEvidence` 的具体字段；不允许出现“LLM 认为”作为信号来源。这是 P1 的落地检查点。

---

## 升级路径

这是本项目最核心的架构承诺：**单点升级不牵连全局**。下表每一行都是一条可验证的改动边界。

| 你想升级什么 | 改哪个位置 | 不需要碰 |
|---|---|---|
| 换 LLM 提供商（OpenAI → Claude → Ollama） | `backend/worker/llm_engine/providers/` | 编排器、沙箱、裁决 |
| 优化 prompt / 加 RAG 知识库 | `backend/worker/llm_engine/prompts/`（RAG 加 `retriever/`） | 编排器、沙箱、裁决 |
| 加新漏洞类型（如 SSRF） | `llm_engine/prompts/` + `sandbox/runtime_spec.py` | 编排器、裁决 |
| 沙箱从 Docker 换 gVisor / Firecracker | `backend/worker/sandbox/backend/` | 所有其他模块 |
| 支持多服务沙箱环境（DB + Cache） | `sandbox/runtime_spec.py` + 容器编排逻辑 | LLM、裁决 |
| 裁决从退出码改为多信号加权 | `backend/worker/verdict/signals/` + `combiner.py` | LLM、沙箱、编排 |
| 新增报告格式（H1 模板 / SARIF） | `backend/worker/reporter/` | 所有上游模块 |
| 新增 API 端点（批量提交 / 定时扫描） | `backend/app/api/v1/` | Worker 全部 |
| 前端大屏改版 | `frontend/` | 后端完全不动 |

如果某次改动无法只落在“改哪个位置”一列，说明这次改动**跨越了架构边界**，需要先写 ADR（[docs/adr/](docs/adr/)），不能直接提交代码。

---

## 技术栈

| 层 | 选型 | 理由 |
|---|---|---|
| L1 前端 | React 18 · TypeScript · Vite · Ant Design 5 · Zustand | 后台组件现成；SSE 用原生 `EventSource`，不引入 socket.io |
| L2 API | FastAPI · Pydantic v2 · sse-starlette | 入参 schema 即契约；OpenAPI 自动生成，前后端类型同步 |
| L3 Worker | Celery 5 · Redis broker | 文档指定；`acks_late` + 任务路由支持长任务不堵短任务 |
| L4 沙箱 | Docker SDK for Python | 文档指定；`backend/` 已留抽象，后续可换 gVisor |
| 数据库 | PostgreSQL 16 · Alembic | 结构化数据 + schema 迁移从第一天开始 |
| 缓存/Broker | Redis 7 | 一份 Redis 兼 broker + SSE pub/sub |
| LLM | OpenAI / Anthropic / Ollama 可切 | `providers/` 抽象，差异只在一个目录 |
| 代码质量 | uv · Ruff · mypy(strict) · pytest · pytest-asyncio · respx | 速度 + 类型契约 + 异步测试友好 |
| 安全扫描 | pip-audit · bandit · gitleaks | CI 中跑，Critical 阻断 merge |
| 部署 | docker compose（MVP）→ K8s（多机后） | 不过早抽象 |

**效率相关的关键配置**（写在 `backend/app/core/config.py`，不硬编码）：

- Celery `acks_late=True` + `task_reject_on_worker_lost=True`：Worker 崩溃任务自动重入队，长 PoC 不丢。
- Celery `task_routes`：`orchestrator.*` / `llm_engine.*` / `sandbox.*` 分队列，LLM 长任务不堵沙箱短任务。
- Celery `rate_limit`：对 LLM 调用做保护，防单任务烧穿 API quota。
- 沙箱 `mem_limit` / `pids_limit` / `timeout`：全部来自 `runtime_spec`，硬上限在配置层。

---

## 安全模型

不可信代码的边界只有一条：**沙箱**。沙箱之外的任何进程都不允许执行 LLM 生成的脚本。

| 威胁 | 缓解 |
|---|---|
| PoC 脚本逃逸宿主机 | 一次性容器 · `network=none` 默认 · 只读 rootfs · 非 root 用户 · `mem`/`pids`/`timeout` 硬上限 · 不挂载 docker.sock |
| LLM 幻觉污染裁决 | 裁决器只消费 `ExecutionEvidence`（P1），静态检查禁止 `verdict/` import `LLMResponse` |
| Prompt 注入影响其他任务 | 每任务独立 prompt 上下文；不共享 LLM 会话 |
| 证据被篡改 | `ExecutionEvidence` 落库时带 sha256；`evidence_ref` 指向不可变存储路径 |
| API Key 泄露 | 只从环境变量读；`.env` 进 `.gitignore`；CI 有 `gitleaks` 扫描 |

完整威胁模型见 [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md)。

---

## Quick Start

> v0.1-dev 阶段，以下命令将在 v0.1 发布时全部可用。当前可参考 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 了解契约。

前置：Docker 24+、Python 3.12+、Redis 7（或直接用 compose 拉起）。

```bash
git clone https://github.com/<owner>/argus.git
cd argus
cp .env.example .env          # 填入 LLM API Key，或指向本地 Ollama
make install                  # uv 安装依赖
make dev                      # compose 拉起 API + Worker + Redis + Postgres
```

提交第一个任务：

```bash
argus submit \
  --target http://demo-target:5000 \
  --hint "IDOR in /api/notes/{id}"
```

查询与订阅：

```bash
argus status <task_id>
argus watch  <task_id>        # SSE 漏斗事件流
```

---

## 仓库结构

```text
argus/
├── backend/
│   ├── app/                    # L2 · API 层
│   └── worker/                 # L3 · Worker 层
│       ├── orchestrator/       # 流程控制（唯一知道完整流水线）
│       ├── llm_engine/         # providers / prompts
│       ├── sandbox/            # manager / runtime_spec / backend
│       ├── verdict/            # signals / combiner
│       └── reporter/           # markdown / json
├── frontend/                   # L1 · Web Console
├── docs/
│   ├── ARCHITECTURE.md         # 模块契约（可检查的约束）
│   ├── THREAT_MODEL.md         # 威胁模型
│   ├── UPGRADE_PATHS.md        # 升级路径速查（本文表格的详细版）
│   └── adr/                    # 架构决策记录（0001–0008）
├── examples/                   # 演示靶场 + 样例任务
├── prompts/                    # 版本化 prompt
├── scripts/                    # bootstrap / dev
├── tests/                      # architecture / backend
├── .ci/                        # 架构静态检查
├── .github/                    # CI / Issue 模板 / PR 模板
├── AGENTS.md                   # AI coding agent 的唯一真源
├── CONTRIBUTING.md
├── SECURITY.md
├── Makefile
├── docker-compose.yml
├── pyproject.toml
└── .env.example
```

---

## 文档

| 文档 | 内容 | 读者 |
|---|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 模块契约、数据契约、三条架构纪律、CI 规则 | 架构师 / 贡献者 |
| [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md) | 威胁模型与沙箱边界 | 安全工程师 |
| [docs/UPGRADE_PATHS.md](docs/UPGRADE_PATHS.md) | 升级路径速查（详细版） | 所有贡献者 |
| [docs/adr/](docs/adr/) | 架构决策记录 | 架构师 |
| [AGENTS.md](AGENTS.md) | AI coding agent 的工作约定 | Agent / 维护者 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 贡献流程与测试期望 | 贡献者 |
| [SECURITY.md](SECURITY.md) | 漏洞报告政策 | 安全研究者 |

---

## 合规声明

Argus 仅用于**授权安全测试**、自有资产审计和合法漏洞赏金 / SRC 场景。使用者对自己提交的每一个 target 负有授权责任。项目本身不提供、也不鼓励对未授权目标的扫描能力。

发现本项目自身的安全问题，请走 [SECURITY.md](SECURITY.md)，不要开公开 issue。

## License

MIT。见 [LICENSE](LICENSE)。