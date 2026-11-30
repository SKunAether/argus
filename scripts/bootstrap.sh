#!/usr/bin/env bash
# ============================================================
# Argus · 智御 — 仓库骨架初始化脚本
#
# 用法（在仓库根目录执行）：
#   bash scripts/bootstrap.sh
#
# 作用：
#   - 创建目录结构
#   - 创建所有空占位文件（touch，不覆盖已存在文件）
#   - 幂等：可重复执行
#
# 不做：
#   - 不写文件内容（内容逐文件手动填）
#   - 不改 LICENSE / .gitignore（GitHub 已生成）
# ============================================================

set -euo pipefail

# ---------- 前置检查 ----------
if [[ ! -d .git ]]; then
  echo "❌ 当前目录不是 git 仓库根目录。请 cd 到 argus/ 再执行。"
  exit 1
fi

if [[ ! -f LICENSE ]] || [[ ! -f .gitignore ]]; then
  echo "⚠️  警告：没有找到 LICENSE 或 .gitignore。"
  echo "    确认这是 argus 仓库根目录。继续执行？(y/N)"
  read -r ans
  [[ "$ans" == "y" ]] || exit 1
fi

echo "🔨 Argus bootstrap — 开始创建骨架"
echo ""

# ---------- 创建目录 ----------
echo "📁 创建目录..."
mkdir -p docs/adr
mkdir -p .github/ISSUE_TEMPLATE
mkdir -p .github/workflows
mkdir -p backend/app/api/v1
mkdir -p backend/app/core
mkdir -p backend/app/schemas
mkdir -p backend/worker/orchestrator
mkdir -p backend/worker/llm_engine/providers
mkdir -p backend/worker/llm_engine/prompts
mkdir -p backend/worker/sandbox/backend
mkdir -p backend/worker/verdict/signals
mkdir -p backend/worker/reporter
mkdir -p backend/shared
mkdir -p frontend/src
mkdir -p tests/architecture
mkdir -p tests/backend/unit
mkdir -p tests/backend/contract
mkdir -p tests/backend/integration
mkdir -p .ci
mkdir -p prompts
mkdir -p examples/target-app
mkdir -p scripts

echo "   ✓ 目录已创建"
echo ""

# ---------- 创建空文件 ----------
# touch：幂等，不覆盖已有内容

echo "📄 创建 P0 根目录文件..."
touch README.md
touch .env.example
touch Makefile
touch docker-compose.yml
touch pyproject.toml
echo "   ✓ P0 完成"

echo "📄 创建 P1 文档..."
touch AGENTS.md
touch CONTRIBUTING.md
touch SECURITY.md
touch CODE_OF_CONDUCT.md
touch CHANGELOG.md
touch docs/ARCHITECTURE.md
touch docs/THREAT_MODEL.md
touch docs/UPGRADE_PATHS.md
touch docs/adr/README.md
touch docs/adr/template.md
touch docs/adr/0001-l3-direct-call-over-event-bus.md
touch docs/adr/0002-sandbox-network-none-default.md
touch docs/adr/0003-verdict-ruleset-version.md
touch docs/adr/0004-verdict-judge-pure-function.md
touch docs/adr/0005-pydantic-frozen-extra-forbid.md
touch docs/adr/0006-api-worker-celery-only.md
touch docs/adr/0007-postgresql-16.md
touch docs/adr/0008-ruff-mypy-strict.md
echo "   ✓ P1 完成"

echo "📄 创建 P2 GitHub 流程文件..."
touch .github/PULL_REQUEST_TEMPLATE.md
touch .github/CODEOWNERS
touch .github/ISSUE_TEMPLATE/bug.yml
touch .github/ISSUE_TEMPLATE/feature.yml
touch .github/ISSUE_TEMPLATE/config.yml
touch .github/workflows/ci.yml
echo "   ✓ P2 完成"

echo "📄 创建 P3 代码骨架..."
# backend/app
touch backend/Dockerfile
touch backend/app/__init__.py
touch backend/app/main.py
touch backend/app/api/__init__.py
touch backend/app/api/v1/__init__.py
touch backend/app/api/v1/tasks.py
touch backend/app/api/v1/stream.py
touch backend/app/core/__init__.py
touch backend/app/core/config.py
touch backend/app/core/celery_app.py
touch backend/app/schemas/__init__.py
# backend/worker
touch backend/worker/__init__.py
touch backend/worker/orchestrator/__init__.py
touch backend/worker/orchestrator/pipeline.py
touch backend/worker/orchestrator/tasks.py
touch backend/worker/llm_engine/__init__.py
touch backend/worker/llm_engine/engine.py
touch backend/worker/llm_engine/providers/__init__.py
touch backend/worker/llm_engine/providers/base.py
touch backend/worker/llm_engine/prompts/__init__.py
touch backend/worker/sandbox/__init__.py
touch backend/worker/sandbox/manager.py
touch backend/worker/sandbox/runtime_spec.py
touch backend/worker/sandbox/backend/__init__.py
touch backend/worker/sandbox/backend/base.py
touch backend/worker/verdict/__init__.py
touch backend/worker/verdict/verdictor.py
touch backend/worker/verdict/combiner.py
touch backend/worker/verdict/signals/__init__.py
touch backend/worker/reporter/__init__.py
touch backend/worker/reporter/registry.py
# backend/shared
touch backend/shared/__init__.py
touch backend/shared/schema.py
# frontend
touch frontend/package.json
touch frontend/tsconfig.json
touch frontend/vite.config.ts
touch frontend/index.html
touch frontend/src/main.tsx
touch frontend/src/App.tsx
# tests
touch tests/architecture/__init__.py
touch tests/backend/unit/__init__.py
touch tests/backend/contract/__init__.py
touch tests/backend/integration/__init__.py
# CI 架构检查
touch .ci/architecture_check.py
echo "   ✓ P3 完成"

echo "📄 创建 P4 辅助文件..."
touch prompts/README.md
touch examples/target-app/README.md
touch scripts/dev.sh
echo "   ✓ P4 完成"

echo ""
echo "✅ 骨架创建完成"
echo ""
echo "📊 文件统计："
echo "   文档（P0+P1+P2）: $(find . -path ./.git -prune -o \( -name '*.md' -o -name '*.yml' -o -name '*.yaml' \) -print | wc -l | tr -d ' ') 个"
echo "   代码骨架（P3+P4）: $(find backend frontend tests -name '*.py' -o -name '*.ts' -o -name '*.tsx' -o -name '*.json' 2>/dev/null | wc -l | tr -d ' ') 个"
echo ""
echo "📌 下一步："
echo "   1. 提交骨架：git add . && git commit -m 'chore: bootstrap repository skeleton'"
echo "   2. 从 P0 开始逐文件填内容：README.md → .env.example → Makefile → docker-compose.yml → pyproject.toml"
echo "   3. P0 填完再进 P1（AGENTS.md → CONTRIBUTING.md → SECURITY.md → ...）"
echo ""
echo "🔍 校验骨架："
echo "   tree -L 3 -I '.git|node_modules|__pycache__' ."