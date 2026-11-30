# SECURITY.md — Argus · 智御

> 本文档说明 Argus 项目自身的安全漏洞如何报告、如何处理，以及项目的安全边界。

---

## 支持的版本

| 版本 | 支持状态 | 说明 |
|---|---|---|
| `0.x` | 当前开发线 | 接收安全修复，不保证向后兼容 |
| `< 0.1` | 不支持 | 无公开版本 |

v1.0 发布后将按 `main` 最新 + 最近一个 minor 版本维护安全修复。patch 版本发布后 90 天内提供安全修复。

---

## 报告漏洞

### 不要为安全漏洞开公开 issue

公开 issue 会让漏洞在修复前暴露给所有人。**请通过以下任一私下渠道报告**：

1. **GitHub Security Advisories**（首选）  
   `https://github.com/<owner>/argus/security/advisories/new`
2. **邮件**（备用）  
   `security@<project-domain>`（占位，v0.1 发布时填入）

邮件报告请用 PGP 加密（公钥指纹：`<fingerprint>`，v0.1 发布时填入）。

### 报告内容

请尽量包含：

| 项 | 说明 |
|---|---|
| **受影响模块** | `app` / `orchestrator` / `llm_engine` / `sandbox` / `verdict` / `reporter` / 前端 / CI |
| **受影响版本** | 从 `git describe --tags` 或 release 页面取 |
| **复现步骤** | 最小可复现步骤，附命令或脚本 |
| **影响范围** | 能读到什么 / 能改什么 / 能否逃逸沙箱 / 能否泄露 API Key |
| **PoC** | 如有，附最小 PoC；**不要**对真实第三方目标执行 |
| **环境** | OS、Docker 版本、内核版本、Python 版本、部署方式（compose / K8s） |
| **是否已公开** | 是否已在其他地方公开、是否设了披露截止日期 |

### 报告者责任

- **不要**对未授权目标执行 PoC
- **不要**在修复前公开细节
- **不要**访问、修改、删除不属于你的数据
- **不要**用社会工程手段获取信息
- **不要**做 DoS 测试（如必须，先联系我们）

---

## 响应预期

| 阶段 | 时限 |
|---|---|
| 确认收到 | 3 个工作日内 |
| 初步分诊（确认/拒绝/需更多信息） | 7 个工作日内 |
| 修复方案（Critical / High） | 30 天内 |
| 修复方案（Medium） | 90 天内 |
| 修复方案（Low） | 下个 minor 版本 |
| 公开披露 | 修复发布后，经报告者同意 |

如果 7 个工作日内未收到分诊结果，请邮件跟进。

---

## 严重程度分级

采用 CVSS 3.1 评分，结合项目特性做如下映射：

| 等级 | CVSS | 典型场景 |
|---|---|---|
| **Critical** | 9.0–10.0 | 沙箱逃逸到宿主机；任意代码执行；远程未授权访问数据库 |
| **High** | 7.0–8.9 | API 越权访问他人任务；LLM 输出被注入到其他任务；API Key 泄露 |
| **Medium** | 4.0–6.9 | DoS（单任务拖垮 Worker）；信息泄露（非敏感）；CSRF |
| **Low** | 0.1–3.9 | 需高权限才能触发的问题；理论上的风险 |

**Sandbox escape 一律按 Critical 处理**，即使利用条件苛刻。

---

## 披露政策

采用**协调披露**：

1. 报告者私下报告
2. 我们确认、修复、发布
3. 修复发布后，经报告者同意，在 GitHub Security Advisory 中公开细节
4. 报告者在 Advisory 中致谢（除非要求匿名）

**默认披露时间线**：修复发布后 7 天公开 Advisory。如果报告者希望更早或更晚，协商决定。

---

## 范围

### In scope

- Argus 自身代码：`backend/`、`frontend/`、`scripts/`
- 容器镜像与 Dockerfile
- CI 配置（`.github/workflows/`、`.ci/`）
- 沙箱隔离逻辑（`sandbox/`）
- 依赖链安全问题（如某依赖有 RCE，且 Argus 实际调用了受影响代码路径）
- 文档中的错误安全建议

### Out of scope

| 类型 | 说明 |
|---|---|
| LLM 提供商自身漏洞 | 报告给 OpenAI / Anthropic / Ollama |
| 使用者提交的 target 应用漏洞 | Argus 是测试工具，不是被测试对象 |
| 依赖的已知 CVE 但 Argus 未调用受影响路径 | 会在 `pip-audit` 中跟踪，不算独立漏洞 |
| 需要物理接触的攻击 | — |
| 需要已 root 的攻击 | 已 root 后没有安全边界 |
| 社会工程 | — |
| 未授权使用导致的法律后果 | 见 README 合规声明 |
| 缺少安全 header 等低危配置 | 除非能证明实际影响 |
| 自动化扫描器的原始输出 | 请先人工验证再报告 |

### 边界情况

- **LLM prompt 注入**：如果 PoC 能让 LLM 生成恶意脚本**并**逃逸沙箱，算 Critical。如果只是让 LLM 生成错误 PoC 但沙箱拦截了，算 Low（属预期行为）。
- **沙箱资源耗尽**：如果能让沙箱消耗宿主机资源超过 `DEFAULT_SPEC` 的限制，算 High。正常的 PoC 资源耗尽（被 `mem_limit` / `timeout` 拦截）不算漏洞。

---

## 安全设计概览

完整威胁模型见 [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md)。核心边界：

### 不可信代码的唯一执行场所：沙箱

- 一次性容器，执行后销毁
- `network=none` 默认（按需显式开启）
- rootfs 只读
- 非 root 用户（`65534:65534`）
- `mem_limit` / `pids_limit` / `cpu_quota` / `timeout` 硬上限
- `cap_drop=["ALL"]`
- `security_opt=["no-new-privileges"]`
- 不挂载 docker.sock
- 不挂载宿主机路径

### LLM 不参与裁决

- `verdict/` 只消费 `ExecutionEvidence`，CI 静态检查禁止 import `llm_engine`
- `SignalResult.evidence_paths` 必须非空，指向 `ExecutionEvidence` 的具体字段
- `Verdict` 必须携带 `ruleset_version`，保证可复现

### 证据不可篡改

- `ExecutionEvidence` 落库时带 sha256
- `evidence_ref` 指向不可变存储
- 审计日志只增不改

### 密钥管理

- 只从环境变量读
- `.env` 进 `.gitignore`
- CI 有 `gitleaks` 扫描
- 日志和异常不打印 API Key / 完整 prompt / 完整 PoC

---

## 使用者责任

Argus 是**授权安全测试工具**。使用者必须：

1. 对自己提交的每一个 `target_url` 拥有**书面授权**
2. 遵守目标所在司法管辖区的法律
3. 遵守目标所属 SRC / 赏金平台的规则
4. 对 PoC 执行产生的任何影响负责

**项目维护者不对未授权使用承担责任。**

发现 Argus 被用于未授权场景，请报告至 `abuse@<project-domain>`（占位）。

---

## 已知限制（非漏洞）

以下行为是**设计决策**，不是漏洞：

| 行为 | 原因 | 相关 ADR |
|---|---|---|
| LLM 可能生成错误的 PoC | LLM 是候选生成器，不是裁决器 | ADR-0001 |
| 沙箱内 PoC 执行可能很慢 | 一次性容器有启动开销 | — |
| 同一 `task_id` 重复提交返回缓存结果 | 幂等设计 | ARCHITECTURE.md §4.2 |
| `inconclusive` 状态下不重试沙箱 | 超时是证据，不是错误 | ARCHITECTURE.md §4.2 |
| 不支持 Windows 沙箱后端（v0.1） | Docker Desktop 隔离能力有限，v0.2 评估 | — |
| prompt 版本变更后旧证据不可用新 prompt 复现 | 证据带 `prompt_version`，按版本复现 | ADR-0003 |

---

## 安全更新

安全修复通过以下渠道发布：

- GitHub Security Advisory
- Release Notes（标注 `[SECURITY]`）
- 如涉及 Critical，邮件通知已订阅用户（v0.2 起提供订阅）

**建议使用者**：订阅仓库的 `Security alerts`（GitHub 仓库页 → Settings → Notifications）。

---

## 致谢

感谢以下报告者（按时间倒序，经本人同意后列出）：

<!-- 格式：- @handle — 简述（YYYY-MM） -->

*暂无公开致谢。*