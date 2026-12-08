# DevFlow AI 后端学习指南

FastAPI 接收前端请求，组织 GitHub、数据库、工作区和知识库中的证据，再交给单个 Agent 或多个任务分析。沿着请求追踪证据来源、执行决策和结果写入，就能把各层串起来。启动步骤见 [项目 README](README.md)，浏览器端的请求与事件见 [前端学习指南](FRONTEND_STUDY_GUIDE.md)。

## 项目结构

```text
backend/
├── requirements.txt
├── requirements-local-embedding.txt
└── app/
    ├── main.py          FastAPI 装配、启动和停机
    ├── api/routes/      HTTP、SSE、依赖注入与请求上下文
    ├── schemas/         Pydantic 请求、响应与 Agent 输出契约
    ├── core/            环境配置、安全与日志
    ├── db/              SQLAlchemy 模型、会话和并发辅助
    ├── services/        业务与外部服务集成
    │   ├── agents/      对话图、专项分析与多 Agent 调度
    │   ├── llm/         模型访问、提示和结构化输出
    │   ├── github/      GitHub API 客户端与数据读取
    │   ├── rag/         文档接入、索引、检索及问答
    │   ├── skills/      Skill 注册、匹配和运行时加载
    │   └── evals/       回归用例、隔离数据与 RAGAS 评分
    ├── mcp/             记忆与历史证据工具服务
    ├── skills/          项目内置 SKILL.md 及参考资料
    └── tests/           Agent、工作流、RAG 和业务回归
```

- **入口和存储**。[`main.py`](backend/app/main.py) 注册路由、CORS 和 `/health`，启动时建表并补齐旧数据库所需字段，也可以启动周期同步。[`core/config.py`](backend/app/core/config.py) 加载环境配置，[会话工厂](backend/app/db/session.py) 提供请求使用的数据库会话，[模型](backend/app/db/models.py) 定义仓库、Issue、PR、GitHub Actions 运行、消息、审查任务与草稿等数据。默认关系库是 PostgreSQL，Milvus 提供向量检索。
- **GitHub 数据入口**。[仓库路由](backend/app/api/routes/repos.py) 接入和管理仓库，[同步服务](backend/app/services/repos_sync.py) 拉取 Issue、PR、CI 及其明细，统一写入并记录覆盖范围。[互斥控制](backend/app/services/repo_sync_guard.py) 协调手动和定时同步，[健康检查](backend/app/services/repository_health.py) 将空数据、部分同步和过期数据反馈给分析和审查。
- **工作区和图谱**。[`code_search.py`](backend/app/services/code_search.py) 与 [`code_analysis.py`](backend/app/services/code_analysis.py) 用于当前代码检索和符号关系，[知识图谱](backend/app/services/knowledge_graph.py) 表达 Issue、PR、文档等业务实体之间的关系。它们的节点和边属于业务数据，Agent 执行图的节点和边描述执行步骤与流转条件。
- **RAG、会话与评测**。[RAG 路由](backend/app/api/routes/rag.py) 管理文档、召回测试与问答，[会话记忆](backend/app/services/chat_memory.py) 负责历史投影、证据装配和封存，[评测路由](backend/app/api/routes/evaluations.py) 驱动隔离运行和评分。固定评测数据及操作方式见 [评测数据 README](docs/datas/README.md)。

## 第一层图编排 · ChatAgent 的工具调用循环

从 [聊天路由](backend/app/api/routes/chat.py) 的 `_conversation_sse` 开始。它定位仓库和会话，检查长历史的上下文压力，将原始问题、服务端历史和预检索证据组装进本轮上下文，再注入服务端工具。普通 JSON 聊天也使用同一个 ChatAgent。流式接口会转发中间事件，并在发出 `final` 前保存助手消息、`AgentRun` 和封存记录。

[`chat_agent.py`](backend/app/services/agents/chat_agent.py) 中的 `_build_agent_graph` 用 LangGraph 的 `StateGraph(ConversationState)` 定义运行图。先看节点和条件边，再查看每个节点读写哪些状态。

```mermaid
flowchart TD
    Start(["START"]) --> Model["model_decision"]
    Model -->|"收到工具调用"| Tool["tool_action"]
    Model -->|"直接回答或循环停止"| End(["END"])
    Tool -->|"同批仍有待执行调用"| Tool
    Tool -->|"本批完成且仍有预算"| Model
    Tool -->|"达到决策轮数上限"| Limit["max_steps_stop"]
    Limit --> End
```

- **状态**。每个请求建立一份 `ConversationState`。重点字段是 `pending_tool_calls`、`observations`、`citations`、`step`、`stop_reason` 和 `agent_events`。这份图状态在运行期间传递，跨轮历史通过数据库和上下文装配器恢复。
- **模型决策**。`model_decision` 调用绑定工具的 `ChatOpenAI`，由模型返回正文或原生 `tool_calls`。LangChain 的 `StructuredTool` 提供参数 schema，`_build_conversation_tools` 提供实际执行函数。模型选择工具和入参，执行仍经过服务端的工具映射及校验。
- **执行与观察**。`tool_action` 每次消费一个待执行调用。同一模型响应提出多个调用时，逐个消费，然后携带相关观察回到模型。典型路径是先列工作区文件，再读取目标文件，最后生成引用证据的回答。这个循环属于 ReAct 风格的行动与观察模式。
- **停止和恢复**。默认最多 12 轮模型决策，相同工具与参数最多调用 2 次，可重试的工具错误最多补试 1 次。模型提示超窗时允许一次更紧的提示投影重试。图外还有近期历史直答、旧记录回读和项目概览预取等分支。未配置模型时可使用现有证据生成兜底回答。
- **流式观测**。`_stream_agent_graph` 消费 LangGraph 的 debug 流，在工具开始时对外发 `tool_use`，完成后转发节点产生的事件。接口把这些事件编码成 SSE，Dashboard 用调用 ID 将开始和结果对应起来。

## 第二层图编排 · 多 Agent 工程审查

第一层循环可以选择工具 `workflow.run_engineering_review`。它进入 [`WorkflowOrchestrator`](backend/app/services/agents/workflow_orchestrator.py)，该编排器用 Python 和 `asyncio` 调度依赖任务图。另一个入口是 `POST /api/chat/plan`，它先返回计划供页面预览，确认后 `POST /api/chat/plan/execute/stream` 直接用提交的 `WorkflowSpec` 调用 `run_spec`。两条入口都能生成工作流和任务记录。

```mermaid
flowchart TD
    Request["工程问题"] --> Planner["Planner 生成 WorkflowSpec"]
    Planner -->|"依赖与目标通过计划校验"| Run["Orchestrator 分批执行就绪任务"]
    Preview["已预览并确认的 WorkflowSpec"] --> Run
    Run --> Observer["Observer 核对覆盖、证据和门禁"]
    Observer -->|"有可补缺口且剩余预算"| Replan["Planner 追加补充任务"]
    Replan -->|"任务图有变化"| Run
    Replan -->|"任务图无变化"| Synthesis["Synthesis 综合报告"]
    Observer -->|"可收尾或预算用完"| Synthesis
    Synthesis --> Persist["保存 AgentWorkflowRun 和 AgentTaskRun"]
```

1. **Planner 把目标转成任务**。[`planner_agent.py`](backend/app/services/agents/planner_agent.py) 默认调用模型生成结构化提案。服务端校验任务类型和目标可用性，拒绝重复、缺失依赖及循环，并根据当前仓库的可用目标绑定 `WorkflowClaim`。Claim 描述目标、允许来源及写入意图。模型不可用或计划无效时采用关键词与上下文规则生成可执行计划。
2. **Orchestrator 负责执行机制**。`_run_task_graph` 维护待执行、成功和阻断集合。一个任务的所有依赖都成功才会就绪。编排器用 `asyncio.gather` 等待一批完成再挑下一批，`max_parallel_tasks` 默认 3、允许 1 至 8。单任务用 `asyncio.wait_for` 限时，默认 90 秒。失败或跳过会阻断依赖它的任务。路由中注册的任务类型包括仓库健康、Issue、PR、CI、RAG 和安全审查。
3. **Observer 先检查确定性条件**。[`observer_agent.py`](backend/app/services/agents/observer_agent.py) 核对任务覆盖、执行状态、证据缺口、合并门禁和人工确认。已有规则发现时直接使用规则结果。规则未发现问题且至少有两个可比较事实时，才调用模型做局部语义复核。模型发现须引用两个不同事实的原文，并通过事实 ID、任务 ID 和原文校验。模型复核默认限时 20 秒、最多 1800 个输出 token。复核失败会记录模型处理状态并要求人工复核。事实投影和校验实现见 [`workflow_models.py`](backend/app/services/agents/workflow_models.py)。
4. **Replan 有预算**。编排器默认最多重规划一次，硬上限为两次。Planner 先按规则补证或补安全任务，保留已有任务、claim 和工作流 ID，成功任务会复用结果。若开关 `WORKFLOW_REPLAN_MODEL_ENABLED` 开启且规则没有新增任务，才尝试模型补充。任务图无变化会提前收尾。
5. **Synthesis 保留硬门禁**。[`synthesis_agent.py`](backend/app/services/agents/synthesis_agent.py) 默认按规则汇总任务状态、证据、发现和下一步。遇到 blocker 或未完成任务时优先给出暂缓结论。开启 `WORKFLOW_SYNTHESIS_MODEL_ENABLED` 后可补充受引用与决策代码约束的模型叙述。
6. **保存流程和任务结果**。[`schemas/workflow.py`](backend/app/schemas/workflow.py) 定义 `WorkflowSpec → WorkflowTaskResult → WorkflowObservation → WorkflowReport` 的数据契约。路由将流程和任务分别写入 `AgentWorkflowRun` 与 `AgentTaskRun`。在 `/workflow-runs` 可查看结果。执行模式 `llm` 表示有效模型输出，`rules` 表示策略选用规则，`rules_fallback` 表示模型不可用或失败时的规则兜底。

### 用 PR 就绪度理解编排

假设用户问“评估 PR #42 的合并就绪度，检查 CI 阻塞”。若计划让 PR 和 CI 都依赖仓库健康任务，两项检查会在健康任务成功后并行。当 PR diff 审查建议合并，而 CI 分析确认存在阻塞时，两项任务可以都返回 `success`，Observer 仍会记录 CI 门禁和结论冲突，Synthesis 给出暂缓合并。任务状态表示分析是否成功完成，合并建议取决于分析出的事实。可以对照 [并发与门禁回归用例](backend/app/tests/test_workflow_orchestrator.py) 中的 `test_orchestrator_runs_ready_tasks_in_parallel_and_observer_blocks_merge`。

## Agent 如何获得证据和受控能力

- **专项分析**。[`issue_agent.py`](backend/app/services/agents/issue_agent.py)、[`pr_review_agent.py`](backend/app/services/agents/pr_review_agent.py) 和 [`ci_debug_agent.py`](backend/app/services/agents/ci_debug_agent.py) 分别负责分诊、diff 审查和失败日志分析。它们先准备规则结果，再尝试模型 JSON 增强，并用 [`schemas/analysis.py`](backend/app/schemas/analysis.py) 校验输出。Dashboard 的专项分析和工作流 runner 都可复用这些能力。[`ReportAgent`](backend/app/services/agents/report_agent.py) 生成周报，[`RecommendationAgent`](backend/app/services/agents/recommendation_agent.py) 给聊天界面提供建议提问。
- **RAG 与权威数据源**。[`ContextAssembler`](backend/app/services/chat_memory.py) 先用原始问题装配证据，模型进入循环后可以调用 `rag.search_similar_documents` 改写查询或补查。知识库检索另有向量、全文和混合召回方式，可接重排。项目文档、Issue/PR 描述及讨论、失败日志和批准过的记忆可以参与语义检索。当前代码通过工作区工具读取，状态和成员等结构化事实从数据库或相应 API 查询。参见 [来源策略](backend/app/services/rag/source_policy.py) 和 [知识库检索实现](backend/app/services/rag/knowledge_base.py)。
- **上下文、记忆与 MCP**。[`MessageStore.context_projection`](backend/app/services/chat_memory.py) 把持久消息及工具结果投影到当前会话。预算紧张时先微压缩符合条件的较早工具结果，保留来源、摘录和回读信息，再分配近期历史预算。更高压力可触发摘要边界。[`SessionSealer`](backend/app/services/chat_memory.py) 在轮次完成时封存记录，[`memory_server.py`](backend/app/mcp/memory_server.py) 提供证据搜索、线程上下文与旧会话事件回读。
- **Skill Runtime**。[`registry.py`](backend/app/services/skills/registry.py) 读取 [`app/skills/`](backend/app/skills) 的 `SKILL.md`，按显式指定或触发条件加载指令和受限参考资料。显式 Skill 路径会校验允许的工具，专项任务可以激活对应 Skill，并记录版本、激活原因及执行校验。
- **外部写入边界**。聊天中的 `SafetyAgent` 路径将写入意图转成待确认草稿，工作流的安全任务评估风险。独立的 [草稿确认接口](backend/app/api/routes/action_drafts.py) 才会检查 `draft:approve` 和草稿状态，执行代码支持的 GitHub 操作并保存审计。[权限模块](backend/app/services/permissions.py) 使用演示用户和角色。

## 建议学习顺序

1. **读通一次普通请求**。从 `main.py` 看路由注册，再沿 `GET /api/repos/{repo_id}/issues` 找 Issue 路由、响应 schema 和 ORM 模型。搞清仓库与 Issue 的本地 UUID 如何对应 GitHub 编号。
2. **追踪一次仓库同步或专项分析**。读 `repos_sync.py` 的拉取、覆盖状态和事务边界。挑一个 Issue 或 CI 分析，比较规则兜底和模型结构化输出使用的同一份契约。
3. **跟踪 ChatAgent 图**。沿 `_conversation_sse → _build_conversation_tools → _build_agent_graph`，读 [`test_chat_agent.py`](backend/app/tests/test_chat_agent.py) 中的列文件后读文件、提前发送 `tool_use`、重复调用停止用例。在纸上记录每次节点切换时的 `pending_tool_calls` 和 `observations`。
4. **跟踪工程审查图**。先读工作流 schema，再按 Planner、`_run_task_graph`、Observer、重规划、Synthesis 的顺序跟进。用测试里的并行、依赖失败、超时和补查场景检查自己能否预判任务状态和最终建议。
5. **最后拆解 RAG 与记忆**。将普通 RAG 问答的检索链和聊天的预取/二次检索对照，再读 [`test_history_microcompact.py`](backend/app/tests/test_history_microcompact.py) 与 [评测数据说明](docs/datas/README.md)，理解上下文控制、证据追溯和回答质量如何分别验证。

在 `backend/` 中使用已安装依赖的 Python 运行这些离线回归，观察上述路径：

```powershell
python -m pytest app/tests/test_chat_agent.py app/tests/test_history_microcompact.py -q
python -m pytest app/tests/test_workflow_models.py app/tests/test_workflow_orchestrator.py app/tests/test_workflow_policy.py -q
```
