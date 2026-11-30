# Argus · 智御

> **Hundred eyes. One verdict.**
> LLM 生成候选 PoC，一次性沙箱裁决真相。AI 说了不算，证据说了算。

[![CI](https://github.com/<owner>/argus/actions/workflows/ci.yml/badge.svg)](https://github.com/<owner>/argus/actions/workflows/ci.yml)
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

> ⚠️ **状态说明**：当前为 `v0.1-dev`，架构契约已定稿，核心模块按 [ARCHITECTURE.md](ARCHITECTURE.md) 逐步落地。Quick Start 中的命令在 v0.1 发布时全部可用。

---

## 设计哲学

五条原则决定这个仓库里**允许**出现什么代码、**不允许**出现什么代码。每条都在 [ARCHITECTURE.md](ARCHITECTURE.md) 中有执行细则，CI 会对部分条目做静态检查。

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