# RepoDesk

RepoDesk 是面向 GitHub 仓库的 AI 研发工作台。它把 Issue、Pull Request、CI 日志、本地代码和项目文档放到同一套分析流程中，帮助你回答三个常见问题：这个 Issue 怎么分诊，这个 PR 是否具备合并条件，这次 CI 失败应该先查哪里。

分析结果可以带证据引用、工具轨迹和下一步建议。涉及评论、创建 Issue 等外部写入时，先生成操作草稿，再通过独立的确认接口执行支持的动作。

## 能做什么

- **同步仓库**。获取 Issue、PR、变更文件、Review 评论及 GitHub Actions 的运行、Job 和日志。同步结果会显示各数据源的覆盖情况和错误。
- **专项分析**。为 Issue 给出优先级和候选负责人，为 PR 汇总变更、风险和测试建议，为失败的 CI 提供可能原因和排查顺序。
- **对话与工程审查**。用自然语言查询仓库，或预览一份跨 Issue、PR、CI 的执行计划，确认后查看各任务的结果、阻塞项和最终建议。
- **项目知识与代码**。上传 Markdown、PDF 等文档，测试召回并查看问答引用。当前 checkout 的代码可以通过工作区搜索、文件读取和代码图谱查询。
- **团队与评测**。汇总单仓库或跨仓库的研发周报，保留操作草稿和审计记录，并通过固定用例回归 Agent 的工具使用和 RAG 答案质量。

## 本地启动

需要 Python 3.11 或更高版本，以及 Node.js 和 npm。使用 PostgreSQL 和 Milvus 的启动方式还需要 Docker 与 Compose。环境变量从 [`.env.example`](.env.example) 起步，已有的 `.env` 可以继续使用。

### Windows PowerShell

在仓库根目录执行：

```powershell
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
python -m venv backend/.venv
.\backend\.venv\Scripts\python.exe -m pip install -r backend/requirements.txt
npm ci --prefix frontend
```

安装完成后，按要体验的功能选择一个启动命令：

- **SQLite 演示**。`./scripts/start_rag.ps1` 会准备演示仓库、启动前后端，并默认关闭 Milvus 和模型调用。可以体验页面、专项规则分析、文档上传和关键词检索。向量检索会显示降级。已配置模型时可加 `-UseConfiguredLLM`。
- **PostgreSQL + Milvus**。`./scripts/start_repodesk.ps1` 会启动 Compose 基础设施和前后端。要使用默认的本地 Qwen Embedding，还需要安装 [`backend/requirements-local-embedding.txt`](backend/requirements-local-embedding.txt) 并准备对应模型。

### 手动启动

准备好根目录的 `.env` 后，在根目录启动基础设施：

```sh
docker compose up -d postgres etcd minio milvus
```

在 `backend/` 中创建并激活虚拟环境，安装依赖并启动 API：

```sh
python -m pip install -r requirements.txt
python -m uvicorn app.main:app --reload
```

另开终端，在 `frontend/` 中启动开发服务器：

```sh
npm ci
npm run dev
```

默认地址为 [前端工作台](http://localhost:3000)、[FastAPI 接口文档](http://localhost:8000/docs) 和 [后端健康检查](http://localhost:8000/health)。

### 常用配置

- `LLM_API_KEY`、`LLM_BASE_URL`、`LLM_MODEL` 配置 OpenAI 兼容的模型 API。未配置时，专项分析和部分问答可使用规则或已有证据兜底。
- `GITHUB_TOKEN` 用于需要授权的 GitHub 读取。也可以在连接仓库时输入仓库专用 Token。密钥放在本地配置中。
- `DATABASE_URL`、`MILVUS_URI` 指向存储服务。若从旧版 DevFlow AI 继续使用原有 Docker 命名卷，可在 `.env` 中设置 `COMPOSE_PROJECT_NAME=devflow-ai` 与 `REPODESK_VOLUME_PREFIX=devflow-ai_devflow`，并保留原数据库连接和 Milvus 集合配置。
- `NEXT_PUBLIC_API_BASE_URL` 是浏览器访问后端的地址。手动改 API 端口时，在启动前端的环境中同步设置它。前端来源变更时检查后端的 `CORS_ORIGINS`。

## 第一次体验

1. 在 **仓库管理** 连接一个仓库并同步，或在 SQLite 演示中选中预置仓库。同步后先确认 PR、CI 等所需来源已有数据。
2. 在首页选择一个 PR，查看变更摘要、风险和测试建议。也可以在对话里提问，例如「评估 PR #42 的合并就绪度，指出 CI 阻塞和待补证据」，将编号替换成当前仓库中的 PR。
3. 在计划模式预览任务并确认执行，到 **工作流运行** 查看任务结果、Observer 的发现和最终建议。
4. 在 **项目知识** 管理文档，在 **RAG 工作室** 分别试一次检索和问答，对照召回片段与回答里的引用。

## 架构与 Agent 编排

前端使用 Next.js App Router、React、TypeScript 和 Tailwind CSS。FastAPI 提供 JSON 接口和 SSE 流，Pydantic 定义数据契约，SQLAlchemy 管理关系数据。PostgreSQL 保存仓库、会话、执行记录和文档元数据，Milvus 支持语义向量检索。

```mermaid
flowchart LR
    UI["Next.js 工作台"] -->|"JSON / SSE"| API["FastAPI"]
    API --> DB[("PostgreSQL")]
    API --> Sync["GitHub 仓库同步"]
    API --> Chat["ChatAgent · LangGraph"]
    Chat --> Tools["工作区、记忆、RAG 与专项工具"]
    Tools -->|"向量检索"| Vector[("Milvus")]
    Chat --> Workflow["工程审查 · WorkflowOrchestrator"]
    API -->|"计划确认后执行"| Workflow
```

**ChatAgent** 通过 LangGraph 在模型决策与工具执行之间循环。模型可以先检索问题相关的证据，再决定是否读文件、查历史或调用专项分析。每轮保留工具结果和引用，并受调用预算与重复调用保护约束。

**WorkflowOrchestrator** 调度由 Planner 生成的结构化任务图。服务端校验目标和依赖，使用 `asyncio` 分批并发执行就绪任务。Observer 先检查数据覆盖、证据缺口和 CI 门禁，满足条件时再做模型语义复核。可补救的问题会触发有限重规划，已成功的任务复用结果。Synthesis 默认按规则汇总，因此 PR 审查给出正向建议时，失败的 CI 仍可以阻止推进。流程和单项任务都会留运行记录。详见 [Agent 工作流设计](docs/architecture/agent_workflow.md)。

**检索与记忆** 根据问题选择数据源。聊天会先检索并装配证据，工具循环还可以改写查询并补查资料。文档、历史讨论、失败日志适合语义召回。当前代码从 checkout 读取，PR 和 CI 状态从结构化记录读取。长会话会压缩可回读的旧工具结果，保留定位信息供后续追溯。

## 从哪里读源码

- **界面与请求**。从 [`frontend/app/page.tsx`](frontend/app/page.tsx) 看首页，到 [`frontend/lib/api.ts`](frontend/lib/api.ts) 看 JSON 和 SSE 封装。
- **接口与数据**。从 [`backend/app/main.py`](backend/app/main.py) 看应用装配，再读 [聊天路由](backend/app/api/routes/chat.py) 和 [数据库模型](backend/app/db/models.py)。
- **对话与执行**。先读 [ChatAgent](backend/app/services/agents/chat_agent.py) 的条件边，再读 [WorkflowOrchestrator](backend/app/services/agents/workflow_orchestrator.py) 的任务依赖、并发和停止条件。
- **知识检索**。从 [RAG 路由](backend/app/api/routes/rag.py) 进入 [知识库检索](backend/app/services/rag/knowledge_base.py)，再读 [聊天上下文装配](backend/app/services/chat_memory.py)。

## 测试与固定评测

安装后端依赖后，可在 `backend/` 运行离线 Agent 回归：

```sh
python -m pytest app/tests/test_chat_agent.py app/tests/test_workflow_orchestrator.py app/tests/test_workflow_policy.py -q
```

在项目根目录运行 `python scripts/prepare_eval_data.py --check`，检查包内的 5 条固定题目和 4 份配套知识文档。要测完整的语义检索与评分，先准备模型、Embedding 和 Milvus，再将配套知识导入仓库，在 **评测** 页运行固定 RAGAS 套件。结果可查看逐题证据、工具轨迹和质量指标。详见 [固定评测集操作说明](docs/datas/README.md)。
