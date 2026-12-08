# DevFlow AI 前端学习指南

前端把仓库数据、Agent 对话、知识检索和工程工作流放在同一个界面里。建议先从小页面 `/issues` 学习一次完整的 JSON 请求，再用 `/chat` 理解流式响应，最后回到 Dashboard 对照真实交互。启动步骤见 [项目 README](README.md)，后端实现见 [后端学习指南](BACKEND_STUDY_GUIDE.md)。

## 项目结构

```text
frontend/
├── app/          Next.js App Router 页面、根布局和全局样式
├── components/   导航外壳、UI 基础组件、检索设置和反馈控件
├── lib/          HTTP 与 SSE 封装、共享类型及 RAG 辅助函数
├── next.config.js
├── tailwind.config.ts
├── tsconfig.json
└── package.json
```

- **入口与导航**。[`app/layout.tsx`](frontend/app/layout.tsx) 加载全局样式，将页面放进 [`AppShell`](frontend/components/layout/app-shell.tsx)。`app/xxx/page.tsx` 映射到 `/xxx`，`app/knowledge/[id]/page.tsx` 是带知识库 ID 的动态路由。有些独立页面可以直接访问，顶部菜单只列主要入口。
- **页面状态**。依赖清单中的 Next.js 15、React 19、TypeScript 和 Tailwind CSS 构成主体。业务页面通常以 `"use client"` 开头，用 `useState`、`useEffect` 和事件回调管理数据及界面。依赖清单也列有 React Query，当前页面主要通过原生 `fetch` 封装加载数据。参见 [`package.json`](frontend/package.json) 和 [仓库页](frontend/app/repos/page.tsx)。
- **请求与类型**。[`lib/api.ts`](frontend/lib/api.ts) 统一处理 JSON、文件上传、SSE 和 FastAPI 错误信息。[`lib/types.ts`](frontend/lib/types.ts) 提供仓库类型，[`lib/rag.ts`](frontend/lib/rag.ts) 提供知识库类型和格式化函数。各业务页也定义自己的接口类型，`apiGet<T>()` 等泛型提供编译期约束，运行时响应的字段含义可以对照后端 Pydantic schema。
- **共享组件**。[`components/ui/card.tsx`](frontend/components/ui/card.tsx) 提供卡片、标题和按钮，[检索设置](frontend/components/rag/retrieval-settings.tsx) 封装检索方式及配置表单，[反馈控件](frontend/components/feedback-controls.tsx) 将评价关联到已保存的助手消息。
- **运行配置**。[`next.config.js`](frontend/next.config.js) 读取 `NEXT_PUBLIC_API_BASE_URL`，默认请求 `http://localhost:8000`。浏览器直接向 FastAPI 发请求。调试时先在 Network 面板检查请求地址，再对照 [后端 CORS 配置](backend/app/main.py)。

## 页面各自负责什么

- **`/` Dashboard** 集中处理项目和会话、聊天、计划确认，以及 Issue、PR、CI、团队、记忆、Skill/MCP 与知识图谱。源码是一个大文件，按函数名或 API 路径定位。入口见 [`app/page.tsx`](frontend/app/page.tsx)。
- **`/repos`** 连接仓库、发起同步、显示来源完成情况，并切换或删除仓库。入口见 [仓库页](frontend/app/repos/page.tsx)。
- **`/issues`、`/pull-requests`、`/ci`** 都按仓库加载记录，选中一条后请求专项分析，适合练习列表、选中状态和分析结果渲染。分别见 [Issue 页](frontend/app/issues/page.tsx)、[PR 页](frontend/app/pull-requests/page.tsx) 和 [CI 页](frontend/app/ci/page.tsx)。
- **`/chat`** 是精简聊天入口，展示仓库选择、发送问题及回答增量，可用来先读懂流式请求。入口见 [聊天页](frontend/app/chat/page.tsx)。
- **`/knowledge`、`/knowledge/[id]`、`/rag`** 覆盖知识库列表、文档与分片、检索设置和召回测试，以及独立的 RAG 检索/问答工作室。分别见 [知识库列表](frontend/app/knowledge/page.tsx)、[知识库详情](frontend/app/knowledge/%5Bid%5D/page.tsx) 和 [RAG 工作室](frontend/app/rag/page.tsx)。
- **`/workflow-runs`、`/action-drafts`** 分别展示多 Agent 执行的任务、Observer 发现和最终结论，以及草稿、确认/取消和审计记录。前者读取 `GET /api/chat/workflow-runs`。CI 页显示的是 GitHub Actions 运行，两类运行记录使用不同的 API。分别见 [Agent 运行页](frontend/app/workflow-runs/page.tsx) 和 [草稿页](frontend/app/action-drafts/page.tsx)。
- **`/code-graph`、`/reports`、`/workspaces`** 分别用于代码符号与关系查询和 PR 快照、单仓库周报、跨仓库工作区与汇总报告。分别见 [代码图页](frontend/app/code-graph/page.tsx)、[周报页](frontend/app/reports/page.tsx) 和 [工作区页](frontend/app/workspaces/page.tsx)。
- **`/evals`** 提交固定 RAGAS 评测，轮询后台进度，展示逐题诊断、结果对比和异常评分重试。入口见 [评测页](frontend/app/evals/page.tsx)。

## 两条请求链路

### 普通 JSON 请求

以 `/issues` 为例，先调用 `GET /api/repos` 取得本地仓库 UUID，再调用 `GET /api/repos/{repo_id}/issues` 加载 Issue。用户选择一条记录后，`POST /api/issues/{issue_id}/analyze` 使用本地 Issue UUID 启动分析，页面把返回值写入状态并显示。浏览器 Network 面板能直接看到这三步的参数和响应。后端对应 [Issue 路由](backend/app/api/routes/issues.py)。

### Dashboard 的聊天、计划与 SSE

1. **发送**。在 [Dashboard](frontend/app/page.tsx) 搜索 `askAgent`。页面确认当前仓库和会话，先插入用户消息和临时助手占位，再向 `POST /api/chat/stream` 提交 `repo_id`、`conversation_id`、问题和客户端上下文。
2. **拆帧**。[`apiPostStream`](frontend/lib/api.ts) 使用 `fetch` 发送 JSON POST，通过 `TextDecoder` 解码响应字节流，以空行分隔 SSE 帧。缓冲区保留半帧，所以下一个网络块可以补齐前一个块切开的中文字符或 JSON。
3. **更新状态**。页面将 `thought` 显示为公开进度说明，`tool_use` 创建工具轨迹，`tool_result` 按调用 ID 回填，`delta` 追加正文。收到 `final` 后用服务端答案校准并保存引用、诊断、真实 `message_id` 等字段。持久消息 ID 还用于关联反馈以及刷新后的历史恢复。浏览器的 `AbortController` 负责取消本端读取。
4. **计划模式**。搜索 `createWorkflowPlan` 和 `executeWorkflowPlan`。前者用 `POST /api/chat/plan` 获取结构化计划，在 `WorkflowPlanCard` 展示。用户确认后，后者将计划提交到 `POST /api/chat/plan/execute/stream`，继续用 SSE 显示工具轨迹、文本和结果。后端协议见 [聊天路由](backend/app/api/routes/chat.py)。

## 建议学习顺序

1. **先认识路由与页面结构**。按 README 启动应用，打开默认的 `http://localhost:3000`。依次读根布局、导航组件和 Issue 页，找到从文件路径到菜单及 URL 的映射。
2. **走一遍同步 JSON**。从 Issue 页跟到 `apiGet`、`apiPost`，再读仓库页的连接、同步和刷新逻辑。用 Network 面板核对每次请求的仓库 ID 和资源 ID。
3. **读最小流式页面，再读 Dashboard**。先在 `/chat` 跟踪 `delta` 与 `final`，再对照 Dashboard 的 `askAgent`、`loadChatHistory` 和计划模式，观察临时消息 ID、工具调用 ID 与持久消息 ID 分别出现在哪里。
4. **用知识库页面练习异步状态**。从详情页的 `FormData` 上传跟到文档状态和切片预览，再在 RAG 工作室对照 `/search` 的召回结果与 `/ask` 的回答及引用。源码读完后，可以按 README 使用 Windows 本地演示脚本观察关键词召回与页面交互，其中向量服务会显示降级。
5. **用 Runs 和 Evals 理解可观测性**。在 Runs 中对照计划依赖、任务结果和 Observer 发现。在 Evals 中阅读提交、轮询、终态及评分展示逻辑，区分一次请求的返回与后台任务的最终结果。

读完后的自测：给定浏览器里一条带工具轨迹和反馈按钮的回答，能否从 `message_id` 找到历史接口，并从 `tool_use`、`tool_result` 找到前端更新的同一条轨迹？
