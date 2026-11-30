# AGENTS.md — AI 编码代理指南

本文件为 AI 编码代理（以及人类协作者）提供在本仓库工作的关键约定。动手改代码前请先读完。
项目开发时使用中文思考和回复

## 项目概述

Praxis 是一个学习路线规划 Agent 桌面应用：用户输入目标 / 水平 / 每周时长 / 周数 / 偏好方向，Agent 返回分阶段的学习计划（理论 / 实操 / 作业 / 项目）。

```text
┌──────────────────────────┐  Tauri IPC  ┌───────────────────┐   HTTP    ┌──────────────────────────┐
│  frontend/ (Vue 3 + TS)  │ ──────────> │  src-tauri/ (Rust)│ ────────> │ agent-service/ (Python)  │
│  表单 / 结果展示          │   invoke()  │  generate_plan    │  reqwest  │  FastAPI + LangGraph     │
└──────────────────────────┘             └───────────────────┘           └──────────────────────────┘
```

- 前端 → Rust：Tauri IPC（`invoke()`）
- Rust → Python：HTTP `POST http://127.0.0.1:8000/api/generate-plan`（`GET /health` 健康检查）
- Python 内部：LangGraph 工作流 `clarify → plan → review`（review 未通过时 plan 最多回炉一次）

## 目录结构

```text
frontend/              Vue 3 + TS + Tailwind（Vite，dev 端口 5173）
  src/types/agent.ts     三端协议的前端定义（权威来源之一）
  src/components/        业务组件（PlanForm/PlanResult/PhaseCard/ClarificationPanel）
  src/components/ui/     手写 shadcn 风格基础组件（不依赖 shadcn CLI）
  src/composables/       useAgent.ts（IPC 调用与错误归一封装）
src-tauri/             Tauri 2 Rust 壳
  src/commands.rs        IPC 命令 + 协议的 Rust 定义 + HTTP 转发与错误归一
  tauri.conf.json        注意：beforeDevCommand 路径相对【仓库根】，不是 src-tauri/
agent-service/         Python FastAPI + LangGraph
  app/schemas.py         Pydantic 模型（CamelModel 基类，camelCase 别名）
  app/nodes.py           clarify / plan / review 节点实现
  app/graph.py           StateGraph 装配（条件边 + 回炉上限）
  app/mock.py            离线 mock 计划（PRAXIS_ALLOW_MOCK_LLM=true）
  prompts/*.yaml         所有 LLM 提示词（改文案不需要动代码）
  agent_entry.py         PyInstaller 打包入口（sidecar 生产模式引导）
scripts/               仓库级脚本（dev / check / format / build / tauri 转发）
```

## 必须遵守的约定

### 1. 三端协议对齐（最重要）

wire 契约的单一真源是 `protocol/protocol.json`：它声明每个跨端类型的字段名、
必填项（`required`）与允许的端特有字段（`extra`，如数据库层的 `status` 只由
Rust/TS 携带）。字段全�� **camelCase**。

改动协议的流程：

1. 先改 `protocol/protocol.json`；
2. 同步三端实现（字段全部 camelCase）：
   - `frontend/src/types/agent.ts`
   - `src-tauri/src/protocol.rs`（设置相关结构在 `src-tauri/src/settings.rs`）
   - `agent-service/app/schemas.py`
3. 跑 `npm run check` —— 其中的「三端 wire 契约一致性」步骤会比对 TS 与 Python
   两侧（缺字段、真源未声明的多余字段都报错）；Rust 侧由 `protocol.rs` 内的
   wire 序列化测试保障（serde 类型化比正则可靠，不做代码生成）。

设置链路额外约定：应用设置（AgentSettings，十二个 LLM 字段 + 提供商 + mock 开关）
持久化在应用数据目录 `settings.json`（不入库），由设置页编辑、Rust 写盘并经
`POST /api/config` 热推给 Python；五家提供商（openai/anthropic/deepseek/glm/opencode）
各自独立的 Key 与模型名，切换互不覆盖。

统一响应包络：`{ status: "plan" | "clarification" | "error", plan?, clarifications?, error? }`。
业务错误走 HTTP 200 + `status=error`（不抛 4xx/5xx）；网络层错误才由 Rust 归一为 `{ code, message, hint }` 抛给前端。

### 2. 工具链

- **Python 一律用 uv，不要用 pip**：依赖定义在 `agent-service/pyproject.toml`（uv 项目模式，
  `[tool.uv] package = false` 应用不打包），安装/同步用 `cd agent-service && uv sync`
  （自动创建 .venv、生成 uv.lock）
- tauri-cli 必须从仓库根运行：统一走 `npm run tauri -- <子命令>`（`scripts/tauri.mjs` 已处理 cwd 与 `.bin` 解析）
- Python 服务用 `.venv` 解释器启动；手动方式：`cd agent-service && uv run uvicorn app.main:app --reload`（`uv run` 自动发现 `.venv`，无需 activate）

### 3. 提示词与 LLM

- 提示词只写在 `agent-service/prompts/*.yaml`，模板变量用 `{{ var }}` 渲染；**禁止把提示词硬编码进 Python**
- LLM 配置主入口是应用「设置」页（保存即热加载）；基础设施冷启动统一走
  `config.json`（Python / Rust 共用，缺失时从 `config.example.json` 复制模板，
  查找顺序见模板头注）；LLM API Key 不入 config.json，仅在设置页配置
- 五家提供商的接入差异封装在 `app/llm.py`：anthropic / deepseek 走官方 SDK，glm / opencode 走 OpenAI 兼容端点（baseUrl 常量 `ZHIPU_BASE_URL` / `OPENCODE_BASE_URL`）
- 配置热更新后必须调用 `reset_chat_model_cache()` 重建 LLM 客户端（已封装在 `/api/config` 端点内）
- 无 Key 开发/联调：设置页勾选离线演示模式，或 `config.json` 置 `agent.mockMode=true`，走 mock 全链路可跑
- `config.json` 不入库（.gitignore 已覆盖）；`config.example.json` 是唯一可提交的配置模板

### 4. 代码风格

- 注释、文档、commit message 用中文；标识符/代码用英文
- 前端格式化用 `npm run format`（Prettier）；Python 兼容 ruff
- JSON 配置文件（`tauri.conf.json` / `capabilities/*.json`）**不能写注释**，说明写进 README

## 常用命令

| 命令                     | 作用                                                           |
| ------------------------ | -------------------------------------------------------------- |
| `npm run dev`            | 一键启动开发环境（uvicorn + tauri dev，tauri 会自动带起 Vite） |
| `npm run check`          | 自检：Python 语法编译 + 提示词 YAML 校验 + vue-tsc 类型检查    |
| `npm run format`         | Prettier 格式化（前端 / 脚本 / Markdown）                      |
| `npm run build`          | 生产构建（前端构建 + tauri build）                             |
| `npm run tauri -- <cmd>` | 任意 tauri 子命令（icon / dev / build），**必须走这个入口**    |

## 提交前验证（缺一不可）

1. `npm run check` 全绿（三端已内置：Python 语法 + ruff lint、Rust cargo check/clippy、前端 vue-tsc）
2. 改了 Python 运行时：`cd agent-service && uv run python -c "import app.main"` 烟测导入
3. 警告也要清零：防御性保留的代码用 `#[allow(dead_code)]` + 注释说明意图，而不是放任警告

## 已知陷阱

- `.vue` 文件的 "Cannot find module" LSP 报错是误报，以 `npx vue-tsc --noEmit` 为权威判据
- `tauri.conf.json` 的 `beforeDevCommand` / `beforeBuildCommand` 路径相对**仓库根**（调用 tauri-cli 的 cwd），不是相对 `src-tauri/`
- tauri-cli 只在 cwd 子树内查找 `tauri.conf.json`——在 `frontend/` 里直接跑 `tauri dev` 会 panic（找不到兄弟目录 `src-tauri/`）
- `src-tauri/icons/` 被误删后：`npm run tauri -- icon app-icon.png` 从根目录源图重新生成全套
- reqwest 默认无全局超时，本项目按请求单独设置（ping 3s / plan 180s），新增 HTTP 调用记得带超时
- PyInstaller 不支持交叉编译：Windows 安装包只能在 Windows 上构建，macOS/Linux 需在对应系统执行 `npm run build`
- PyInstaller onedir 产物必须整目录分发（`praxis-agent.exe` 依赖同目录 `_internal/`），tauri resources 已按目录映射，勿只取 exe
- sidecar 动态端口经环境变量 `AGENT_SERVICE_PORT` 传给子进程，仅 release 生效；开发模式仍走固定 8000（dev.mjs）

## Git 约定

- 分支：`main`；远程：`github.com/oizys7/praxis`
- commit message 用中文，首行 `类型: 摘要`（如 `init:` / `fix:` / `feat:` / `docs:`）
- 协议：MIT（见 LICENSE）

## AOCI 本地集成

本仓库已集成 AOCI（AI-Oriented Cognition Infrastructure，仓库级认知索引层）。本机集成事实：

- 二进制：`C:\package\aoci\aoci.exe`，版本 `0.2.0-rc3`（commit `0a00a2b952ca6f6c40556b0fc37d4230baac98ae`）；来源 GitHub Release `v0.2.0-rc3`，安装包已通过 SHA256SUMS 校验（基础级验证）；二进制 SHA256 `d5e74716568be5644e5a72dfbdc0f1753d69372e6fa47f9b403881ad4ffaa21a`
- MCP 接入：pi host 不在 `aoci init --agent` 支持列表（claude/codex/cursor/opencode/qoder）内，按官方文档「Other MCP hosts」手动接入；项目级配置在 `.pi/mcp.json`（stdio：`C:/package/aoci/aoci.exe --repo C:/code/rs-app/praxis mcp`，共 9 个工具，含 `aoci_rules` / `aoci_overview` / `aoci_maintain` / `aoci_update_entry` / `aoci_report`）
- 当前状态：`aoci init` 与 `aoci scan` 已完成（Baseline 覆盖 271 个文件）；**首次索引尚未构建**（193 个 Entry 待建，约 5 轮 Maintain，等待用户指示后继续）
- 常用命令：`aoci status` 看对齐状态；`aoci verify` 验证治理状态；`aoci --repo C:\code\rs-app\praxis doctor` 诊断集成环境

<!-- aoci:begin -->

## AOCI Repository Cognition

AOCI 维护仓库级认知索引 `aoci.txt`：每个受管文件/表/对象一个 Entry，用标签与 F/R/A/S 语义描述职责、关系、外部契约与关键约束。受管内容变化时通常只需维护受影响 Entry，无需重建全索引。详细机器协议以 `aoci_rules` 与 live Guide 为准，本文件不重复手册。

### 入口工具

- `aoci_rules`：当前版本的会话级运行契约。
- `aoci_overview`：建立/恢复本仓库完整认知。
- `aoci_maintain`：受管对象到达最终稳定态后检查是否需维护。
- `aoci_update_entry`：提交绑定当前证据与源摘要的完整语义更新批。
- `aoci_report`：证据不足时记录待办，不猜测。

### 认知使用原则

1. 新 Run 先判断是否已有可用完整索引、当前上下文认知是否可靠匹配（仓库根/索引版本/服务）。
2. 有索引但认知不可靠时先 `aoci_rules` 再 `aoci_overview`；可靠认知直接复用，按需只读当前任务直接涉及的源码/测试/配置/契约——AOCI 不替代被改对象的直接源码证据。
3. 已知上下文压缩（含注入的压缩摘要）后视旧认知为不可靠：以 `refresh_reasons=["context_compaction"]` 做一次完整 `aoci_overview`，按 `next_cursor` 取完并完成 Attestation；chunk/attestation/容量停止/状态投影等细节遵循 `aoci_rules` 与 Guide。
4. 无可用完整索引时取 `aoci_rules` 进入 Guide 建立；`aoci_maintain` 不替代建立流程，不在本文件硬编码生成状态机。

### 任务收尾与维护

5. 纯只读/不改受管对象的任务无需维护调用。
6. 受管对象变化后在最终稳定态调一次 `aoci_maintain`（不要逐次中间编辑都维护）；返回语义候选时由模型据证据独立撰写完整标签/F-R-A-S，一次 `aoci_update_entry` 提交整批；`remaining` 非零则 Apply 后再 Maintain 续做。证据不足用 `aoci_report`。
7. 遵守工具安全态（`repair_required`/`stopped` 等）与冲突/审批/权限信号；对齐后不重复维护。维护后若受管对象再变，旧结果失效，从新稳定态重新收尾。
8. 用户仅限业务文件范围时，可在收尾更新 AOCI 受管资产以保持一致（审计/提交中与业务文件区分）；用户明确禁止改 `aoci.txt`/`.aoci`/元数据时遵守并如实报告残留不一致。

### 专门流程

初始化、全索引/Header/Entry 生成、数据库结构索引、Curation、人工评审、失败恢复等只遵循当前 Guide/工具在该阶段返回的指令与安全停止；不预载、不猜测、不在本文件重建。
<!-- aoci:end -->
