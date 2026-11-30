<!-- .github/PULL_REQUEST_TEMPLATE.md -->
## 改动归属

改动落在 `<!-- 填目录，如 backend/worker/verdict/ -->`

> 必须能在 [AGENTS.md §4](../AGENTS.md#4-新代码放哪里决策表) 决策表找到对应行。

## 改动类型

- [ ] `feat` 新功能
- [ ] `fix` bug 修复
- [ ] `refactor` 重构（不改行为）
- [ ] `perf` 性能优化
- [ ] `docs` 文档
- [ ] `test` 测试
- [ ] `chore` 构建 / CI / 依赖

## 关联 issue

Closes #
Refs #

## 改动说明

<!-- 这个 PR 做了什么，为什么这么做。3-5 句。 -->

## 架构影响

- [ ] 无（未跨模块边界）
- [ ] 有（已附 ADR：`docs/adr/NNNN-<slug>.md`）

涉及以下任一即必须选“有”：

- [ ] 跨模块新增依赖
- [ ] 修改 `backend/shared/schema.py` 的 `FrozenModel` 字段
- [ ] 放宽 `sandbox/DEFAULT_SPEC` 的安全字段
- [ ] 修改 `.ci/architecture_check.py`
- [ ] 新增顶层依赖（`pyproject.toml` 的 `[project.dependencies]`）

## 测试

### 新增 / 修改的测试

<!-- 简述。列出文件路径。 -->

### 本地验证

- [ ] `make fmt` 通过
- [ ] `make lint` 通过
- [ ] `make arch-check` 通过
- [ ] `make test-unit` 通过
- [ ] `make test-integration` 通过（如涉及沙箱 / 端到端）
- [ ] `make sec-scan` 通过

### 覆盖率变化

<!-- CI 会贴。如果下降，说明原因。 -->

## 文档同步（按 [AGENTS.md §8](../AGENTS.md#8-文档同步检查清单)）

- [ ] 无需同步
- [ ] `ARCHITECTURE.md` 已更新（模块边界 / 数据契约 / CI 规则 / 可观测性）
- [ ] `AGENTS.md` 已更新（决策表 / 禁止事项 / 测试要求）
- [ ] `.env.example` 已更新（配置项）
- [ ] `README.md` 已更新（技术栈 / 升级路径 / 配置表）
- [ ] `docs/adr/` 已新增（架构变更）
- [ ] `docs/THREAT_MODEL.md` 已更新（安全边界变化）
- [ ] prompt 版本化副本已更新（`prompts/`）

## 安全自查

- [ ] 没有提交 `.env` / API Key / 未脱敏 `ExecutionEvidence`
- [ ] PoC 脚本仅在测试 fixture 中，目标为本地靶场
- [ ] 日志 / 异常不打印敏感信息

## 截图（前端改动必填）

<!-- 改动前后对比。 -->

## Reviewer 备注

<!-- 需要 reviewer 特别注意的地方。 -->