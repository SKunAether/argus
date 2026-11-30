# ============================================================
# Argus · 智御 — Makefile
#
# 所有命令从仓库根目录执行。CI 与本地用同一套命令，避免“本地能跑 CI 挂”。
# 注意：缩进必须是 Tab，不是空格。
# ============================================================

SHELL := /bin/bash
.DEFAULT_GOAL := help

# ---------- 工具链 ----------
PYTHON       := python3.12
UV           := uv
PYTEST       := $(UV) run pytest
RUFF         := $(UV) run ruff
MYPY         := $(UV) run mypy
ALEMBIC      := $(UV) run alembic
BANDIT       := $(UV) run bandit
PIP_AUDIT    := $(UV) run pip-audit
DOCKER       := docker
DOCKER_COMPOSE := docker compose

# ---------- 路径 ----------
BACKEND      := backend
FRONTEND     := frontend
TESTS        := backend/tests
ARCH_TESTS   := tests/architecture
COVERAGE_MIN := 80

# ---------- 颜色 ----------
CYAN  := \033[36m
GREEN := \033[32m
RESET := \033[0m

# ============================================================
# 帮助
# ============================================================
.PHONY: help
help: ## 显示所有可用命令
	@echo "Argus · 智御 — Makefile targets:"
	@echo ""
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| sort \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-24s$(RESET) %s\n", $$1, $$2}'
	@echo ""

# ============================================================
# 安装
# ============================================================
.PHONY: install install-backend install-frontend
install: install-backend install-frontend ## 安装后端 + 前端依赖

install-backend: ## 用 uv 安装后端依赖（含 dev）
	$(UV) sync --dev

install-frontend: ## 安装前端依赖
	cd $(FRONTEND) && npm ci

# ============================================================
# 开发环境
# ============================================================
.PHONY: dev dev-frontend dev-ollama dev-down dev-logs
dev: ## 启动 API + Worker + Redis + Postgres
	$(DOCKER_COMPOSE) up -d --build
	@echo ""
	@echo "$(GREEN)✓ 开发环境已启动$(RESET)"
	@echo "  API:      http://localhost:8000"
	@echo "  OpenAPI:  http://localhost:8000/docs"
	@echo "  前端:     make dev-frontend 后访问 http://localhost:5173"
	@echo "  日志:     make dev-logs"

dev-frontend: ## 启动前端（需先 make dev）
	$(DOCKER_COMPOSE) --profile frontend up -d frontend
	@echo "$(GREEN)✓ 前端已启动$(RESET)  http://localhost:5173"

dev-ollama: ## 启动本地 Ollama（可选，无 API Key 时用）
	$(DOCKER_COMPOSE) --profile ollama up -d ollama
	@echo "$(GREEN)✓ Ollama 已启动$(RESET)  http://localhost:11434"

dev-down: ## 停止开发环境（保留数据卷）
	$(DOCKER_COMPOSE) down

dev-logs: ## 跟踪所有服务日志
	$(DOCKER_COMPOSE) logs -f --tail=100

# ============================================================
# 测试
# ============================================================
.PHONY: test test-unit test-contract test-integration test-e2e test-prompt test-arch
test: test-unit test-contract test-integration ## 跑全部测试（不含 e2e）

test-unit: ## 单元测试（无需 Docker）
	$(PYTEST) $(TESTS)/unit -x -q

test-contract: ## 契约测试（mock 下游，无需 Docker）
	$(PYTEST) $(TESTS)/contract -x -q

test-integration: ## 集成测试（需 Docker daemon）
	$(PYTEST) $(TESTS)/integration -x -q -m integration

test-e2e: ## 端到端测试（需 Docker + 真实 LLM API Key）
	$(PYTEST) $(TESTS)/e2e -x -q -m e2e

test-prompt: ## prompt 快照测试
	$(PYTEST) $(TESTS)/prompts -x -q

test-arch: ## 架构规则自测（验证 .ci/architecture_check.py 本身）
	$(PYTEST) $(ARCH_TESTS) -x -q

# ============================================================
# 代码质量
# ============================================================
.PHONY: lint fmt lint-fix arch-check sec-scan check
lint: ## Ruff check + format check + mypy strict
	$(RUFF) check $(BACKEND) tests .ci
	$(RUFF) format --check $(BACKEND) tests .ci
	$(MYPY) --strict $(BACKEND)

fmt: ## 自动格式化（Ruff format + fix）
	$(RUFF) format $(BACKEND) tests .ci
	$(RUFF) check --fix $(BACKEND) tests .ci

arch-check: ## 架构静态检查（ARCHITECTURE.md §6 的 A001–A010）
	$(PYTHON) .ci/architecture_check.py --root . --strict
	$(PYTEST) $(ARCH_TESTS) -x -q

sec-scan: ## 安全扫描：pip-audit + bandit + gitleaks
	$(PIP_AUDIT) --desc --strict
	$(BANDIT) -r $(BACKEND) -ll -x $(TESTS)
	@if command -v gitleaks >/dev/null 2>&1; then \
		gitleaks detect --source . --no-git --verbose; \
	else \
		echo "gitleaks 未安装，跳过（CI 会跑）"; \
	fi

check: lint arch-check test-unit test-contract ## 提交前必跑：lint + 架构 + 单元 + 契约

# ============================================================
# 数据库
# ============================================================
.PHONY: db-migrate db-upgrade db-downgrade db-reset
db-migrate: ## 生成 Alembic 迁移（用法：make db-migrate MSG="add verdict table"）
	@if [ -z "$(MSG)" ]; then echo "用法：make db-migrate MSG=\"描述\""; exit 1; fi
	$(ALEMBIC) revision --autogenerate -m "$(MSG)"

db-upgrade: ## 应用所有迁移
	$(ALEMBIC) upgrade head

db-downgrade: ## 回滚一个迁移
	$(ALEMBIC) downgrade -1

db-reset: ## 重建数据库（危险：清空数据）
	$(DOCKER_COMPOSE) down -v postgres
	$(DOCKER_COMPOSE) up -d postgres
	@sleep 3
	$(ALEMBIC) upgrade head
	@echo "$(GREEN)✓ 数据库已重建$(RESET)"

# ============================================================
# 构建
# ============================================================
.PHONY: build build-sandbox build-frontend
build: ## 构建所有镜像
	$(DOCKER_COMPOSE) build

build-sandbox: ## 构建沙箱基础镜像（PoC 执行环境的根镜像）
	$(DOCKER) build \
		-t argus-sandbox:latest \
		-f $(BACKEND)/worker/sandbox/Dockerfile.sandbox \
		$(BACKEND)/worker/sandbox
	@echo "$(GREEN)✓ 沙箱镜像已构建$(RESET)"

build-frontend: ## 构建前端生产包
	cd $(FRONTEND) && npm run build

# ============================================================
# 清理
# ============================================================
.PHONY: clean clean-pyc clean-test clean-docker
clean: clean-pyc clean-test ## 清理 Python 缓存与测试产物
	rm -rf .pytest_cache .mypy_cache .ruff_cache htmlcov coverage.xml .coverage

clean-pyc: ## 清理 __pycache__
	find . -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
	find . -type f -name "*.pyc" -delete

clean-test: ## 清理测试产物
	rm -rf .pytest_cache htmlcov coverage.xml .coverage

clean-docker: ## 清理容器与数据卷（危险：清空数据）
	$(DOCKER_COMPOSE) down -v
	@echo "$(GREEN)✓ 容器与数据卷已清理$(RESET)"

# ============================================================
# 发布
# ============================================================
.PHONY: release-check
release-check: check sec-scan ## 发布前检查：lint + 架构 + 测试 + 安全扫描
	@echo ""
	@echo "$(GREEN)✓ 发布前检查全部通过$(RESET)"