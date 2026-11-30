# ARCHITECTURE.md — Argus · 智御

> **本文档是模块边界的契约，不是说明。**
> 代码行为与本文档冲突时，以本文档为准；差异必须通过 ADR 提案修改，不允许"先写代码后补文档"。
> 本文档中标记为 **[CI]** 的条目由静态检查强制，标记为 **[Review]** 的条目由 CODEOWNERS 人工把关。

**版本**：v1.0 · 与 README v0.1-dev 同步
**适用范围**：`backend/` 全部代码、`frontend/` 与后端的接口契约
**维护者**：架构组（见 `.github/CODEOWNERS`）

---

## 目录

1. [架构总则](#1-架构总则)
2. [模块契约](#2-模块契约)
3. [数据契约](#3-数据契约)
4. [跨模块调用协议](#4-跨模块调用协议)
5. [三条架构纪律与执行细则](#5-三条架构纪律与执行细则)
6. [CI 静态检查规则](#6-ci-静态检查规则)
7. [可观测性契约](#7-可观测性契约)
8. [配置契约](#8-配置契约)
9. [测试策略](#9-测试策略)
10. [ADR 索引与决策流程](#10-adr-索引与决策流程)

---

## 1. 架构总则

### 1.1 分层与依赖方向

系统分为四层，依赖方向**严格向下**，不允许反向依赖、不允许跨层跳跃：

```text
L1  Web Console (React)          ── 只通过 REST / SSE 与 L2 通信
L2  API 层 (FastAPI)             ── 只通过 Celery task 与 L3 通信
L3  Worker 层 (Celery)           ── 只通过 Docker SDK 与 L4 通信
L4  沙箱执行层 (Docker)           ── 无出站依赖（network=none）
```

**L3 内部依赖规则**（[CI] 强制）：

```text
orchestrator  ──→  llm_engine
              ──→  sandbox
              ──→  verdict
              ──→  reporter

llm_engine  ✗→  sandbox      （禁止）
llm_engine  ✗→  verdict      （禁止）
sandbox     ✗→  verdict      （禁止）
sandbox     ✗→  llm_engine   （禁止）
verdict     ✗→  llm_engine   （禁止）
verdict     ✗→  sandbox      （禁止）
reporter    ✗→  llm_engine   （禁止）
reporter    ✗→  sandbox      （禁止）
reporter    ✗→  verdict 之外 （只消费 Verdict）
```

`orchestrator` 是**唯一**允许同时 import 其他四个模块的模块。这是"编排器知道完整流水线"这条设计约束的类型系统落地。

### 1.2 为什么是这条依赖方向

**权衡说明**：替代方案是"事件总线"（event bus）——所有模块发布/订阅事件，彻底解耦。我们**拒绝**这个方案，理由有三：

1. **调试成本**：事件总线的调用链在运行时才确定，`Verdict` 是怎么产生的无法通过静态阅读代码得出，与 P1（Evidence over Claims）要求的"可审计裁决"直接冲突。
2. **类型安全**：总线上的事件是 `dict` 或 `Any`，mypy strict 失去意义，数据契约退化为口头约定。
3. **错误传播**：总线上的异常无处归因，而编排器需要知道"是 LLM 挂了还是沙箱挂了"来决定是否重试。

**结论**：在单进程内用直接函数调用 + 类型化接口，用 CI 静态检查守住"不互相 import"。跨进程（L2→L3）才用 Celery，因为那里本来就有进程边界。

### 1.3 单点升级不牵连全局

每个模块必须满足：**修改该模块的内部实现，不需要修改其他模块的任何文件，不需要修改其他模块的任何测试。**

这条是可验证的：PR 中如果出现"改 A 模块顺带改了 B 模块"，要么是 A 的接口设计有缺陷，要么是 B 越界消费了 A 的内部实现。两种情况都需要回退重构，而不是合并。

---

## 2. 模块契约

每个模块按统一格式描述：**职责 / 唯一接口 / 明确不负责 / 允许依赖 / 禁止依赖 / CI 检查项 / 升级入口**。

### M1 · API 层（`backend/app/`）

| 项 | 内容 |
|---|---|
| **职责** | 接收任务、参数校验、任务入队、状态查询、SSE 事件推送 |
| **唯一对外接口** | REST 端点（见 `openapi.json`） |
| **明确不负责** | 任何 LLM 调用、任何 Docker 调用、任何裁决逻辑、任何业务重计算 |
| **允许依赖** | `pydantic`、`fastapi`、`celery`（仅 `send_task`）、`sqlalchemy`（只读查询）、`redis`（SSE pub/sub） |
| **禁止依赖** | `worker.llm_engine`、`worker.sandbox`、`worker.verdict`、`worker.reporter`、`worker.orchestrator` 的**内部实现**（只能通过 task 名调用） |
| **CI 检查项** | `app/` 下禁止出现 `docker`、`openai`、`anthropic`、`subprocess` 字面量；禁止 import `worker.*` 的非 `tasks` 模块 |
| **升级入口** | 新增端点 → `app/api/v1/`；新增入参字段 → `app/schemas/` |

**关键约束**：API 层调用 Worker 只能通过 `celery_app.send_task("worker.orchestrator.tasks.run_pipeline", ...)`，**禁止** `from worker.orchestrator import run_pipeline`。这保证 L2 与 L3 之间只有序列化消息边界，没有 Python 对象边界。

### M2 · 编排器（`backend/worker/orchestrator/`）

| 项 | 内容 |
|---|---|
| **职责** | 流程控制、状态传递、迭代轮次管理、终止条件判定、SSE 事件发布 |
| **唯一接口** | `run_pipeline(task_id: UUID, config: PipelineConfig) -> PipelineResult` |
| **明确不负责** | 不写 prompt、不写 Docker 命令、不写裁决规则、不做任何 I/O（除 SSE pub 和 DB 状态更新） |
| **允许依赖** | `worker.llm_engine`、`worker.sandbox`、`worker.verdict`、`worker.reporter` 的**公共接口** |
| **禁止依赖** | 上述模块的**内部实现**（`_private` 函数、`providers/openai_provider.py` 的具体类等） |
| **CI 检查项** | `orchestrator/` 下禁止出现 `docker`、`prompt`、`threshold`、`openai`、`anthropic` 字面量；禁止 `subprocess`；禁止直接 `import docker` |
| **升级入口** | 加多 Agent 协作 / 人工介入 / 新终止条件 → 只改此模块 |

**`run_pipeline` 的职责边界**（[Review] 强制）：它只能做四件事——调用下游、判空、累加轮次、更新状态。任何"如果证据里 X 则 Y"的业务逻辑都属于 `verdict/`，不属于 `orchestrator/`。

### M3 · LLM 引擎（`backend/worker/llm_engine/`）

| 项 | 内容 |
|---|---|
| **职责** | 接收 `PromptContext`，调用 provider，返回 `CandidatePoC`；管理 prompt 模板与版本 |
| **唯一接口** | `async def generate(ctx: PromptContext, provider: ProviderName) -> CandidatePoC` |
| **明确不负责** | 不执行代码、不判断漏洞、不感知沙箱、不感知裁决规则 |
| **允许依赖** | `pydantic`、`httpx`、`jinja2`、provider SDK |
| **禁止依赖** | `worker.sandbox`、`worker.verdict`、`worker.reporter`、`docker` |
| **CI 检查项** | `llm_engine/` 下禁止 import `worker.sandbox` / `worker.verdict`；禁止 `subprocess`；prompt 字符串只能出现在 `prompts/` 目录 |
| **升级入口** | 换模型 → `providers/`；改 prompt → `prompts/`；加 RAG → 新建 `retriever/`，`generate` 签名不变 |

**Provider 契约**（所有 provider 必须实现，[CI] 用 `Protocol` 检查）：

```python
class Provider(Protocol):
    name: str
    async def generate(self, prompt: str, *, model: str, timeout: float) -> LLMResponse: ...
    async def health(self) -> bool: ...
```

**Prompt 版本化**：`prompts/` 下每个文件必须带 `version: int` 头注释，`PromptContext` 记录用了哪个版本，`ExecutionEvidence` 落库时携带 `prompt_version`，保证裁决可复现。

### M4 · 沙箱管理器（`backend/worker/sandbox/`）

| 项 | 内容 |
|---|---|
| **职责** | 根据 `RuntimeSpec` 拉起一次性容器，注入脚本，执行，收集证据，销毁容器 |
| **唯一接口** | `async def execute(script: str, spec: RuntimeSpec) -> ExecutionEvidence` |
| **明确不负责** | 不知道漏洞类型、不做判定、不重试（重试由 orchestrator 决策）、不解析证据语义 |
| **允许依赖** | `docker`（SDK）、`pydantic`、`asyncio` |
| **禁止依赖** | `worker.llm_engine`、`worker.verdict`、`worker.reporter`、`worker.orchestrator` |
| **CI 检查项** | `sandbox/` 下禁止出现 `vuln_type`、`llm`、`verdict` 字面量；禁止 `if ... == "idor"` 之类的漏洞类型分支 |
| **升级入口** | Docker → gVisor → `backend/`；多服务环境 → `runtime_spec.py` + `compose_builder.py` |

**沙箱安全基线**（`DockerBackend` 必须强制，不可配置关闭，[CI] 检查默认值）：

```python
DEFAULT_SPEC = RuntimeSpec(
    network_mode="none",          # 默认无网络
    read_only=True,               # rootfs 只读
    user="65534:65534",           # nobody
    mem_limit="256m",
    pids_limit=64,
    cpu_quota=50_000,             # 0.5 core
    timeout_seconds=60,
    cap_drop=["ALL"],
    security_opt=["no-new-privileges"],
    volumes={},                   # 不挂载宿主机路径
)
```

`RuntimeSpec` 的字段可以**收紧**，不能**放宽**。放宽必须走 ADR，并由安全组 review。

### M5 · 裁决器（`backend/worker/verdict/`）

| 项 | 内容 |
|---|---|
| **职责** | 消费 `ExecutionEvidence`，按 signal 加权，输出 `Verdict` |
| **唯一接口** | `def judge(evidence: ExecutionEvidence) -> Verdict` |
| **明确不负责** | 不碰 Docker、不碰 LLM、不做 I/O、不做报告格式化 |
| **允许依赖** | `pydantic`、`worker.verdict.signals.*`、`worker.verdict.combiner` |
| **禁止依赖** | `worker.llm_engine`（**包括其类型**）、`worker.sandbox`、`worker.reporter`、`docker` |
| **CI 检查项** | `verdict/` 下禁止 import `worker.llm_engine`；禁止出现 `llm_response`、`candidate` 字段；`judge` 必须是纯函数（无 I/O，[CI] 用 `flake8-pure` 或自定义 AST 检查） |
| **升级入口** | 新增信号 → `signals/`；调权重/阈值 → `combiner.py` 的配置文件 |

**Signal 契约**（每个 signal 独立实现，互不感知）：

```python
class Signal(Protocol):
    name: str
    weight: float            # 权重从配置读，不硬编码
    def evaluate(self, evidence: ExecutionEvidence) -> SignalResult: ...
```

`SignalResult` 必须包含 `fired: bool`、`confidence: float`、`evidence_paths: list[str]`（指向 `ExecutionEvidence` 的具体字段路径，如 `artifacts[0].http.status_code`）。**没有 `evidence_paths` 的 signal 不允许注册**——这是 P1 的强制执行点。

**Combiner 契约**：只做加权求和 + 阈值判定，不做特征提取。`Verdict.signals` 保留每个 signal 的原始 `SignalResult`，供报告器和审计使用。

### M6 · 报告器（`backend/worker/reporter/`）

| 项 | 内容 |
|---|---|
| **职责** | 将 `Verdict` 格式化为 Markdown / JSON / SARIF |
| **唯一接口** | `def render(verdict: Verdict, format: ReportFormat) -> str` |
| **明确不负责** | 不参与裁决、不重新计算置信度、不消费原始 LLM 输出 |
| **允许依赖** | `pydantic`、`jinja2`、`worker.verdict.schema`（仅类型） |
| **禁止依赖** | `worker.llm_engine`、`worker.sandbox`、`worker.orchestrator`、`docker` |
| **CI 检查项** | `reporter/` 下禁止出现 `CandidatePoC`、`LLMResponse` 类型 |
| **升级入口** | 新格式 → 新建 `<format>_reporter.py`，在 `registry.py` 注册 |

---

## 3. 数据契约

数据契约是模块间唯一的耦合面。**所有跨模块传递的类型必须定义在 `backend/worker/<module>/schema.py` 或 `backend/shared/schema.py`**，且用 Pydantic v2 `BaseModel` 定义，`model_config = ConfigDict(frozen=True, extra="forbid")`。

### 3.1 核心类型

```python
# backend/shared/schema.py — 跨模块共享的最小类型集

from __future__ import annotations
from datetime import datetime
from typing import Literal
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field

class FrozenModel(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")

class RuntimeSpec(FrozenModel):
    network_mode: Literal["none", "bridge"] = "none"
    read_only: bool = True
    user: str = "65534:65534"
    mem_limit: str = "256m"
    pids_limit: int = 64
    cpu_quota: int = 50_000
    timeout_seconds: int = 60
    cap_drop: tuple[str, ...] = ("ALL",)
    security_opt: tuple[str, ...] = ("no-new-privileges",)
    volumes: dict[str, str] = Field(default_factory=dict)

class Artifact(FrozenModel):
    kind: Literal["file", "http", "stdout", "stderr"]
    path: str | None = None
    sha256: str
    size_bytes: int
    content_ref: str            # 指向不可变存储（MinIO / 本地 content-addressed dir）
    http_status: int | None = None
    http_headers: dict[str, str] | None = None

class ExecutionEvidence(FrozenModel):
    execution_id: UUID
    exit_code: int
    timed_out: bool
    duration_ms: int
    stdout: str
    stderr: str
    artifacts: tuple[Artifact, ...]
    runtime_spec: RuntimeSpec
    prompt_version: int
    created_at: datetime

class SignalResult(FrozenModel):
    name: str
    fired: bool
    confidence: float = Field(ge=0.0, le=1.0)
    evidence_paths: tuple[str, ...] = Field(min_length=1)
    detail: dict[str, str | int | float | bool] = Field(default_factory=dict)

class Verdict(FrozenModel):
    status: Literal["confirmed", "rejected", "inconclusive"]
    confidence: float = Field(ge=0.0, le=1.0)
    signals: tuple[SignalResult, ...]
    evidence_ref: str           # ExecutionEvidence 的存储路径
    ruleset_version: str        # combiner 配置的版本，保证可复现
```

### 3.2 数据契约的三条不变量（[CI] 运行时断言 + 单元测试覆盖）

1. **`Verdict.signals[i].evidence_paths` 非空**：每个被采信的 signal 必须能指向 `ExecutionEvidence` 的具体字段。空 `evidence_paths` 直接 `ValidationError`。
2. **`ExecutionEvidence` 不可变**：`frozen=True` + 落库时带 `sha256`。任何修改都产生新 `execution_id`，旧证据永久保留。
3. **`Verdict` 必须携带 `ruleset_version`**：裁决规则变化时版本号递增，同一份 `ExecutionEvidence` 用不同 `ruleset_version` 可以复现出当时的裁决结果。

### 3.3 类型放置规则

| 类型用途 | 放置位置 | 例子 |
|---|---|---|
| 跨 ≥2 个 L3 模块共享 | `backend/shared/schema.py` | `ExecutionEvidence`、`Verdict` |
| 仅单模块内部 | `backend/worker/<module>/schema.py` | `CandidatePoC`（仅 llm_engine 产生、orchestrator 消费，但只经 orchestrator 中转） |
| API 入参/出参 | `backend/app/schemas/` | `TaskCreateRequest`、`TaskStatusResponse` |

**禁止**：`llm_engine` 定义 `Verdict` 相关类型，`verdict` 定义 `CandidatePoC` 相关类型。任何模块**不允许定义它不负责产生的数据的类型**。

---

## 4. 跨模块调用协议

### 4.1 同步 vs 异步

| 调用 | 方式 | 理由 |
|---|---|---|
| L2 → L3（提交任务） | Celery `send_task`（异步） | 任务执行时间不可预测；HTTP 请求不能阻塞 |
| L3 内部（orchestrator → 其他） | 直接 `async` 调用 | 单进程内，无需消息序列化开销 |
| L4 → 宿主机（证据回传） | 容器 stdout/stderr + 挂载 tmpfs 证据目录 | 不引入额外网络服务 |
| L3 → SSE 客户端 | Redis pub/sub | L2 订阅 Redis，推送 SSE |

### 4.2 超时、重试、幂等

每个下游调用必须显式声明超时，**禁止**默认无限等待：

```python
TIMEOUTS = {
    "llm.generate": 120.0,        # 秒，从 config 读
    "sandbox.execute": 90.0,      # 比 runtime_spec.timeout 多 30s 给容器启动
    "verdict.judge": 5.0,         # 纯函数，5s 是保险值
    "reporter.render": 10.0,
}
```

**重试策略**：

| 失败类型 | 策略 | 归因 |
|---|---|---|
| LLM provider 5xx / 超时 | 指数退避重试 3 次（`orchestrator` 决策） | 可重试 |
| LLM 返回格式非法 | 不重试，反馈给下一轮迭代（`verdict.signals` 带 `parse_error`） | 可迭代 |
| 沙箱 `timed_out=True` | 不重试，作为证据交给 verdict | 证据本身 |
| 沙箱 Docker daemon 不可达 | 指数退避重试 2 次，仍失败则任务 `failed` | 基础设施 |
| verdict 抛异常 | 不重试，任务 `failed` + 告警 | 代码 bug，必须修 |

**幂等**：`run_pipeline(task_id)` 必须幂等——同一 `task_id` 重复调用时，若已有 `confirmed` 的 `Verdict` 则直接返回，不重复执行沙箱。幂等键是 `task_id + ruleset_version`。

### 4.3 错误传播

```python
class ArgusError(Exception):
    retriable: bool = False
    module: str                   # "llm_engine" / "sandbox" / "verdict" / "reporter"

class LLMProviderError(ArgusError): retriable = True;  module = "llm_engine"
class LLMResponseParseError(ArgusError): retriable = False; module = "llm_engine"
class SandboxInfraError(ArgusError): retriable = True;  module = "sandbox"
class SandboxExecutionError(ArgusError): retriable = False; module = "sandbox"
class VerdictError(ArgusError): retriable = False; module = "verdict"
```

`orchestrator` 根据 `err.retriable` 和 `err.module` 决定是否重试、是否上报、是否终止。**下游模块不允许自己重试**——重试是编排决策，不是模块决策。

---

## 5. 三条架构纪律与执行细则

### 纪律一：差异只在一个目录内消化

| 差异类型 | 唯一消化目录 | 扩散即违规 |
|---|---|---|
| LLM 提供商差异 | `llm_engine/providers/` | `orchestrator` 出现 `if provider == "openai"` |
| 沙箱后端差异 | `sandbox/backend/` | `verdict` 出现 `if backend == "docker"` |
| 裁决信号差异 | `verdict/signals/` | `reporter` 出现 `if signal.name == "pii_combo"` |
| 报告格式差异 | `reporter/` 的各 `<format>_reporter.py` | 其他模块出现 `if format == "sarif"` |
| 流量格式差异（未来扩展） | 预留 `parser/`（v0.2） | — |

**[CI] 检查方式**：在 `.ci/architecture_check.py` 中对上述目录之外的代码做 AST 扫描，出现禁止字面量（如 `"openai"`、`"docker"`、`"sarif"` 作为比较值）则 CI 失败。

### 纪律二：判定逻辑与执行逻辑必须是两个模块

**可执行判定**：

- `sandbox.execute` 返回的 `ExecutionEvidence` 是**只读数据**，任何模块不得修改。
- `verdict.judge` 是**纯函数**（无 I/O、无全局状态、无随机性），相同输入必然相同输出。单测用 property-based testing（Hypothesis）验证。
- `verdict/` 目录下不允许出现 `requests`、`httpx`、`docker`、`subprocess` import。
- `sandbox/` 目录下不允许出现 `confidence`、`weight`、`threshold` 字面量（这些是判定概念）。

**为什么强制纯函数**：调裁决规则时永远不需要重新测试 Docker 执行路径；调沙箱执行时永远不需要重新验证裁决逻辑。两个模块的测试套件完全独立，CI 可并行跑。

### 纪律三：配置与代码分离

**所有可调参数必须在配置文件中，代码中只允许出现配置项的 key，不允许出现配置项的值。**

```yaml
# backend/worker/verdict/config.yaml
ruleset_version: "1.0.0"
signals:
  exit_code_zero:
    enabled: true
    weight: 0.3
  http_evidence_match:
    enabled: true
    weight: 0.4
  stderr_keyword:
    enabled: true
    weight: 0.2
  timeout_penalty:
    enabled: true
    weight: -0.1
thresholds:
  confirmed: 0.75
  rejected: 0.25
```

```python
# ✅ 正确
weight = config.signals[name].weight

# ❌ 违规（值硬编码）
weight = 0.3 if name == "exit_code_zero" else 0.4
```

**[CI] 检查方式**：`backend/worker/*/config.yaml` 必须存在且被 schema 校验（用 Pydantic Settings）；代码中数值字面量出现在 `verdict/combiner.py`、`orchestrator/pipeline.py` 的判定逻辑中则告警。

---

## 6. CI 静态检查规则

`.github/workflows/ci.yml` 中 `architecture-check` job 执行 `.ci/architecture_check.py`，规则如下（每条都对应上文某个约束）：

| 规则 ID | 检查内容 | 失败后果 |
|---|---|---|
| A001 | `backend/app/` 下禁止 import `worker.*` 的非 `tasks` 模块 | CI fail |
| A002 | `llm_engine/`、`sandbox/`、`verdict/`、`reporter/` 之间禁止互相 import | CI fail |
| A003 | `verdict/` 禁止 import `worker.llm_engine`（含类型） | CI fail |
| A004 | `orchestrator/` 下禁止字面量：`docker`、`prompt`、`threshold`、`openai`、`anthropic` | CI fail |
| A005 | `sandbox/` 下禁止字面量：`vuln_type`、`confidence`、`weight`、`threshold` | CI fail |
| A006 | `reporter/` 下禁止类型引用：`CandidatePoC`、`LLMResponse` | CI fail |
| A007 | 所有 `schema.py` 中的 `BaseModel` 必须 `frozen=True, extra="forbid"` | CI fail |
| A008 | `verdict/judge` 必须是纯函数（AST 检查：无 `open(`、无 `requests.`、无 `random.`） | CI fail |
| A009 | `DEFAULT_SPEC` 中安全字段（`network_mode`、`read_only`、`cap_drop`）不得被放宽 | CI fail |
| A010 | `backend/worker/*/config.yaml` 必须通过对应 `Settings` 类校验 | CI fail |

`architecture_check.py` 用 `ast` 模块 + `libcst`，不依赖运行时；每条规则有对应的单元测试（`tests/architecture/test_a00x.py`），规则本身的 bug 也能被测试捕获。

**CODEOWNERS 人工把关项**（[Review]，无法自动化的约束）：

- 修改 `shared/schema.py` 中任何 `FrozenModel` 字段 → 需架构组 + 消费方 owner 双签。
- 修改 `sandbox/DEFAULT_SPEC` 放宽任一项 → 需安全组签。
- 修改 `verdict/combiner.py` 的加权算法（不是权重值） → 需架构组签。
- 新增 `providers/` 下 provider → 需至少一位维护者验证 mock 测试覆盖。

---

## 7. 可观测性契约

**每个跨模块调用必须产生一个 OpenTelemetry span，命名规则固定**：

| span 名 | 产生方 | 必带属性 |
|---|---|---|
| `pipeline.run` | orchestrator | `task_id`、`iteration`、`pipeline_version` |
| `llm.generate` | llm_engine | `provider`、`model`、`prompt_version`、`input_tokens`、`output_tokens` |
| `sandbox.execute` | sandbox | `execution_id`、`runtime_spec_hash`、`timed_out`、`exit_code` |
| `verdict.judge` | verdict | `ruleset_version`、`status`、`confidence` |
| `reporter.render` | reporter | `format`、`output_bytes` |

**Metric 命名**（Prometheus 风格，`argus_` 前缀）：

```text
argus_pipeline_duration_seconds{status}          histogram
argus_pipeline_iterations_total                   counter
argus_llm_tokens_total{provider,model}            counter
argus_llm_errors_total{provider,error_type}       counter
argus_sandbox_executions_total{result}            counter
argus_sandbox_duration_seconds                    histogram
argus_verdict_total{status}                       counter
argus_queue_depth{queue}                          gauge
```

**结构化日志字段**（JSON，每条日志必带）：`ts`、`level`、`module`、`task_id`、`execution_id`、`trace_id`、`span_id`、`msg`。用 `structlog`，禁止 `print` 和裸 `logging.info("...")`。

**审计日志**（单独落库，`audit_log` 表，只增不改）：任务创建、每次 `Verdict` 产生、证据落库、报告导出。审计日志用于合规追溯，与业务日志分离存储。

---

## 8. 配置契约

**三层配置，优先级从高到低**：

1. 环境变量（`ARGUS_*` 前缀）—— 部署时注入，最高优先级
2. 模块内 `config.yaml` —— 可调参数（权重、阈值、超时）
3. 代码中 `Settings` 类的默认值 —— 最小可用默认

**配置必须用 Pydantic Settings 声明**，不允许 `os.getenv` 裸取：

```python
# backend/core/config.py
class SandboxSettings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="ARGUS_SANDBOX_")
    default_timeout_seconds: int = 60
    max_timeout_seconds: int = 300
    max_mem_limit: str = "1g"
```

**禁止**：`.env` 中的值在代码里做 `int()` 转换失败后 `try/except` 兜底默认。Pydantic Settings 校验失败必须让进程启动失败——配置错误在启动时暴露，不在运行时暴露。

---

## 9. 测试策略

**测试金字塔**（每个模块的测试套件独立，CI 并行）：

| 层 | 范围 | 依赖 | 运行时间 | 位置 |
|---|---|---|---|---|
| 单元 | 单模块纯逻辑 | 无 | < 10s | `backend/tests/unit/<module>/` |
| 契约 | 模块间接口形状（mock 下游） | 无 | < 30s | `backend/tests/contract/` |
| 集成 | orchestrator + 真实 Docker + fake LLM | Docker | < 5min | `backend/tests/integration/` |
| E2E | 全链路 + 真实 LLM（可选） | Docker + API Key | 手动 / nightly | `backend/tests/e2e/` |

**每个模块的测试覆盖率门槛**（[CI] 强制）：

| 模块 | 行覆盖 | 分支覆盖 | 特殊要求 |
|---|---|---|---|
| `verdict/` | ≥ 95% | ≥ 90% | 每个 signal 必须有正反用例 + property-based |
| `sandbox/` | ≥ 85% | ≥ 80% | 必须有逃逸用例（network、写 rootfs、fork bomb） |
| `llm_engine/` | ≥ 80% | ≥ 70% | 每个 provider 有 mock 测试 |
| `orchestrator/` | ≥ 90% | ≥ 85% | 必须有重试、超时、幂等用例 |
| `app/` | ≥ 80% | ≥ 75% | 每个端点有 OpenAPI schema 校验 |

**禁止**：为了覆盖率写 `assert True` 或 mock 掉被测对象本身。覆盖率是下限，不是目标。

---

## 10. ADR 索引与决策流程

**ADR（Architecture Decision Record）位置**：`docs/adr/NNNN-<slug>.md`，用 Michael Nygard 模板（Context / Decision / Consequences / Alternatives）。

**已记录的决策**：

| 编号 | 标题 | 状态 |
|---|---|---|
| 0001 | 用直接调用而非事件总线做 L3 内部通信 | Accepted |
| 0002 | 沙箱默认 `network=none`，网络能力按需显式开启 | Accepted |
| 0003 | `Verdict` 必须携带 `ruleset_version` 保证可复现 | Accepted |
| 0004 | `verdict.judge` 必须是纯函数 | Accepted |
| 0005 | 数据契约用 Pydantic `frozen=True` + `extra="forbid"` | Accepted |
| 0006 | API 层与 Worker 层之间只走 Celery 消息，不共享 Python 对象 | Accepted |
| 0007 | 选择 PostgreSQL 16 而非 15 | Accepted |
| 0008 | 选择 Ruff + mypy strict 而非 flake8 + black + isort | Accepted |

**新决策流程**：

1. 在 PR 中新增 `docs/adr/NNNN-<slug>.md`，状态 `Proposed`。
2. 架构组 review，至少一位 maintainer approve。
3. 合并后状态改 `Accepted`，并在本文件对应章节引用。
4. **违反本文档现有约束的代码，必须有对应 Accepted ADR 才能合并**——ADR 是修改契约的唯一合法路径。

---

## 附：本文档与 README 的对应关系

| README 章节 | 本文档对应章节 |
|---|---|
| 设计哲学 P1–P5 | §5 三条纪律、§3 数据契约、§6 CI 规则 |
| 系统架构图 | §1.1 分层与依赖方向 |
| 升级路径表 | §2 各模块"升级入口"行、§5 纪律一 |
| 技术栈表 | §7 可观测性、§8 配置契约 |
| 安全模型 | §2 M4 沙箱安全基线、§6 A009 |
| 仓库结构 | §2 模块路径、§3.3 类型放置规则 |

**本文档的修改本身也走 ADR 流程。**