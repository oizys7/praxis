/**
 * Praxis 三端统一的数据类型定义（TypeScript 侧）。
 *
 * 字段命名与以下两处严格对齐（JSON 层均为 camelCase）：
 * - src-tauri/src/commands.rs（serde rename_all = "camelCase"）
 * - agent-service/app/schemas.py（Pydantic alias_generator = to_camel）
 */

/** 当前水平 */
export type Level = "beginner" | "intermediate" | "advanced";

/** 学习计划生成请求（前端 -> Tauri invoke -> Rust -> Python） */
export interface PlanRequest {
  /** 学习目标 */
  goal: string;
  /** 当前水平 */
  level: Level;
  /** 每周可用小时数 */
  weeklyHours: number;
  /** 期望总周数 */
  weeks: number;
  /** 偏好方向（多选标签） */
  interests: string[];
  /** 已有基础描述 */
  background: string;
  /**
   * 每周学习日（1=周一..7=周日，需求 5）：缺省 = 全周；仅作日历分配元数据，
   * 不走 LLM 提示词。Rust 侧缺省/ null 归一为全周数组转发 Python。
   */
  studyDays?: number[];
}

/** 阶段收尾项目及其验收标准 */
export interface PhaseProject {
  name: string;
  description: string;
  /** 项目背景与动机（旧云端数据无此字段） */
  background?: string;
  /** 建议实施步骤（有序，旧云端数据无此字段） */
  steps?: string[];
  /** 预计投入学时（旧云端数据无此字段） */
  estimatedHours?: number;
  acceptanceCriteria: string[];
}

/**
 * 两级状态机的状态位（阶段级与章节级共用）：
 * - pending：目标行已置「生成中」（重生成刚发起——骨架章或重生成中）；
 * - complete：生成收尾完成（成功入库，写入侧由 contentMd 定价）；
 * - failed：生成失败终态。
 * undefined = 旧 plan_json / 缺省流式载荷（无徽标语义）。
 */
/** generating = 重生成中（2026-10-16 反馈①：落库持久，退出重进保持） */
export type PhaseStatus = "pending" | "generating" | "complete" | "failed";

/** 阶段内的学习章节：完整 markdown 正文（status 见 PhaseStatus；图示内联 ```mermaid 码块） */
export interface Chapter {
  title: string;
  summary: string;
  /** 章节 markdown 正文全文；空串表示有意义的空正文（骨架章 / 待按需生成 / 生成中） */
  contentMd: string;
  /** 章型：concept / practice / project / review（缺省或未知按 concept 渲染） */
  kind?: string;
  /** 本章核心术语（2-4 个）：全计划术语表的来源，不参与渲染判定 */
  keyTerms?: string[];
  /** 本章所在周（1..weeks，大纲分配；研读改版周时间线数据源；旧数据缺省 null） */
  week?: number | null;
  /** 本章预计投入学时（大纲分配；旧数据缺省 null） */
  estimatedHours?: number | null;
  /** 过程动画（至多一段）：只给状态序列，渲染器在前端预置 */
  visualizations?: Visualization[];
  /** 结构化自测题：与正文「自检清单」同一批题，带知识点归属 */
  exercises?: Exercise[];
  /** 只读派生：该章是否已打卡（由打卡记录聚合，前端不写） */
  done?: boolean | null;
  status?: PhaseStatus;
}

/**
 * 过程动画的一帧：一次状态快照 + 本帧强调的位置。
 * 只有数据没有「怎么画」——渲染由 VisualizationPlayer 统一负责。
 */
export interface VisualizationStep {
  /** 本帧每个格子的短文本 */
  state: string[];
  /** 本帧要高亮的格子下标 */
  highlight: number[];
  /** 这一步在做什么 */
  note: string;
}

/** 一段过程动画（执行轨迹 / 数据结构操作） */
export interface Visualization {
  /** 渲染器类型，当前只有 array */
  kind: string;
  title: string;
  steps: VisualizationStep[];
}

/** 结构化自测题 */
export interface Exercise {
  question: string;
  /** 本题覆盖的知识点（逐字取自大纲） */
  targets: string[];
  /** recall = 有唯一答案的回忆题；scenario = 情景判断题 */
  kind: string;
}

/**
 * 术语表条目（只读）：由各章 keyTerms 去重汇总，随计划重新生成而变。
 * 刻意不提供编辑入口——它是「这份计划的术语索引」，用户自己的补充走笔记。
 */
export interface GlossaryEntry {
  term: string;
  /** 首次出现的章节标题 */
  chapterTitle: string;
}

/**
 * 大纲阶段载荷（outline 事件的 phases 载荷 / RegenOutline.phases 共用）：
 * 与 src-tauri/src/protocol.rs::OutlinePhasePayload 对齐；
 * seed_outline 按此播种骨架行。研读改版后携带章节级元数据并行数组
 * （与 chapterTitles 等长同序；旧 Python 载荷缺省为空），周时间线由
 * chapterWeeks 直接派生。
 */
export interface OutlinePhasePayload {
  name: string;
  weekRange: string;
  chapterTitles: string[];
  /** 项目简介仅 regenerate_chapter 的重建请求载荷携带；outline 事件恒缺省 */
  projectBrief?: string;
  /** 以下并行数组与 chapterTitles 等长同序；缺省为空 */
  objectives?: string[];
  chapterKinds?: string[];
  chapterKnowledgePoints?: string[][];
  chapterSummaries?: string[];
  chapterKeyTerms?: string[][];
  chapterWeeks?: number[];
  chapterEstimatedHours?: number[];
}

/** 学习计划中的一个阶段：章节 / 实操 / 作业 / 项目（status 见 PhaseStatus） */
export interface StudyPhase {
  name: string;
  weekRange: string;
  objectives: string[];
  /** 章节列表（章节化新结构） */
  chapters?: Chapter[];
  practice: string[];
  assignments: string[];
  project: PhaseProject;
  status?: PhaseStatus;
}

/**
 * Rust -> 前端的生成进度事件本体（payload）。
 * 与 src-tauri/src/protocol.rs 的 PlanProgressEvent serde 序列化逐字对齐
 * （tag = "type" + camelCase 字段，见该文件 progress_event_uses_type_tag 测试）；
 * outline 的 phases/overview 为大纲骨架载荷（渐进式骨架渲染，可缺省兼容旧载荷）。
 *
 * 两条消费路径（任务 22/23）同用该形状：
 * - generate 链路：全局事件 'plan-progress' 的 payload（见 PlanProgressEnvelope）；
 * - regenerate 双命令：仍经 invoke 的 tauri Channel 逐事件推送。
 */
export type PlanProgressEvent =
  | {
      type: "outline";
      phaseCount: number;
      title: string;
      overview?: string;
      phases?: OutlinePhasePayload[];
    }
  | { type: "phaseDone"; index: number; total: number }
  /** 章节开始生成（2026-10-16 反馈④逐章动画）：与 protocol.rs ChapterStart 逐字对齐 */
  | { type: "chapterStart"; phaseIndex: number; chapterIndex: number }
  /** 单章重生成完成（task-B）：与 protocol.rs ChapterDone 变体逐字对齐 */
  | { type: "chapterDone"; phaseIndex: number; chapterIndex: number }
  | { type: "storageIssue"; message: string };

/**
 * 全局进度事件 'plan-progress' 的载荷信封：与
 * src-tauri/src/protocol.rs::PlanProgressEnvelope 逐字对齐（camelCase wire，
 * 见该文件 plan_progress_envelope_wraps_payload 测试）。
 * planId 与 generate_plan 命令返回值一致；kind 恒 "plan"（regen 不走该事件）。
 */
export type PlanProgressEnvelope = {
  /** 归属计划 id（generate_plan 预置行 id） */
  planId: string;
  /** 链路种类：generate 恒 "plan" */
  kind: string;
  /** 进度事件本体（outline / phaseDone / chapterDone / storageIssue 四变体） */
  payload: PlanProgressEvent;
};

/**
 * generate_plan 命令的返回值：提交即返（不等终态），字段与
 * src-tauri/src/commands.rs::PlanSubmitResult 对齐（camelCase wire）。
 * 生成进度经 'plan-progress' 全局事件异步推送（见 PlanProgressEnvelope）。
 */
export type PlanSubmitResult = {
  planId: string;
};

// ---------------------------------------------------------------------------
// 研读页（2026-11 功能包1）：聊天 / 标注 / 笔记 / 事件载荷
// 跨端契约见 protocol/protocol.json（fields/extra 机制）；与
// src-tauri/src/protocol.rs 的 *Def 结构、agent-service/app/schemas.py 对齐。
// ---------------------------------------------------------------------------

/** 研读聊天消息（role/content 跨端字段；id/createdAt 为端特有 extra） */
export interface ChatMessage {
  /** user | assistant */
  role: "user" | "assistant";
  content: string;
  /** 落库后由 Rust 生成（chat-done 事件与 list_chat_messages 读回携带） */
  id?: string;
  /** ISO 8601 时间戳 */
  createdAt?: string;
}

/** 章节选区标注（quote 必填；comment 可选 = 纯划线；端特有字段见 extra） */
export interface ChapterAnnotation {
  id: string;
  phaseIndex: number;
  chapterIndex: number;
  /** 选中的原文片段（展示用，固定长度截取，不参与定位） */
  quote: string;
  comment: string;
  /** ISO 8601 创建时间 */
  createdAt?: string;
  /** 位置锚点：正文块索引（渲染后块元素文档序）；旧数据/跨块选区缺省，回退 quote 文本匹配 */
  anchorBlock?: number;
  /** 位置锚点：块内去空白字符起点偏移 */
  anchorStart?: number;
  /** 位置锚点：去空白字符长度 */
  anchorLength?: number;
}

/** 章节级 markdown 笔记（一章至多一行；contentMd 空串 = 清空） */
export interface ChapterNote {
  contentMd: string;
  /** ISO 8601 最后更新时间 */
  updatedAt?: string;
}

/** 'chapter-delta' 全局事件载荷：章节正文 token 级增量（打字机效果数据源）。
 * 仅重生成链出现，不落库——最终以 chapter 事件 / DB 回读的完整正文为准。 */
export interface ChapterDeltaEvent {
  planId: string;
  phaseIndex: number;
  chapterIndex: number;
  text: string;
}

/** 'chat-delta' 全局事件载荷：研读聊天回答文本增量 */
export interface ChatDeltaEvent {
  planId: string;
  phaseIndex: number;
  chapterIndex: number;
  text: string;
}

/** 'chat-done' 全局事件载荷：聊天正常终态（message 已由 Rust 落库） */
export interface ChatDoneEvent {
  planId: string;
  phaseIndex: number;
  chapterIndex: number;
  message: ChatMessage;
}

/** 'chat-error' 全局事件载荷：聊天失败终态（code：service | validation | internal） */
export interface ChatErrorEvent {
  planId: string;
  phaseIndex: number;
  chapterIndex: number;
  code: string;
  message: string;
}

/** 推荐学习资源 */
export interface StudyResource {
  title: string;
  /** book | course | docs | video | other */
  type: string;
  note: string;
  /** 资源真实地址；空串表示模型没有给出（禁止编造路径） */
  url?: string;
  /** 可达性：reachable（真实探测可达）/ unverified（未核实） */
  verification?: string;
}

/** 完整学习计划 */
export interface StudyPlan {
  title: string;
  overview: string;
  estimatedTotalHours: number;
  phases: StudyPhase[];
  resources: StudyResource[];
  reviewNotes: string;
  /** 全计划术语表（只读）；旧计划可能缺省 */
  glossary?: GlossaryEntry[];
}

/** 错误详情 */
export interface AgentError {
  code: string;
  message: string;
}

/**
 * 三端统一的响应包络：
 * - "plan"：生成成功，plan 非空
 * - "clarification"：输入信息不完整，clarifications 为澄清问题列表
 * - "error"：失败，error 非空
 */
export type PlanResponse =
  | { status: "plan"; plan: StudyPlan; clarifications: null; error: null }
  | {
      status: "clarification";
      plan: null;
      clarifications: string[];
      error: null;
    }
  | { status: "error"; plan: null; clarifications: null; error: AgentError };

/** Tauri command 抛出的错误（Rust 侧序列化为 { code, message, hint }） */
export interface CommandError {
  code: string;
  message: string;
  hint?: string;
}

/** 下拉框选项 */
export const LEVEL_OPTIONS: Array<{ value: Level; label: string }> = [
  { value: "beginner", label: "零基础入门" },
  { value: "intermediate", label: "有一定基础" },
  { value: "advanced", label: "进阶提升" },
];

/** 偏好方向的可选标签（预设，用户点选切换） */
export const INTEREST_PRESETS = [
  "Web 全栈",
  "后端 / 系统",
  "数据 / AI",
  "移动端",
  "DevOps",
  "安全",
  "游戏",
  "嵌入式",
] as const;

// ---------------------------------------------------------------------------
// 应用设置（AgentSettings）：三端协议对齐 settings.rs / schemas.py
// ---------------------------------------------------------------------------

/** LLM 提供商：五家独立 Key / 模型名，切换互不覆盖 */
export type LlmProvider =
  "openai" | "anthropic" | "deepseek" | "glm" | "opencode";

/** Agent 运行配置：设置页读写的载体，Rust 持久化到 settings.json 并热推给 Python */
export interface AgentSettings {
  llmProvider: LlmProvider;
  openaiApiKey: string;
  openaiModel: string;
  anthropicApiKey: string;
  anthropicModel: string;
  deepseekApiKey: string;
  deepseekModel: string;
  glmApiKey: string;
  glmModel: string;
  opencodeApiKey: string;
  opencodeModel: string;
  allowMockLlm: boolean;
}

/** 提供商展示元数据（设置页下拉与表单渲染） */
export interface ProviderMeta {
  id: LlmProvider;
  label: string;
  keyPlaceholder: string;
  modelPlaceholder: string;
  /** 接入方式说明 */
  endpointNote: string;
}

/** 提供商下拉选项（顺序即展示顺序） */
export const PROVIDER_OPTIONS: ProviderMeta[] = [
  {
    id: "openai",
    label: "通用 OpenAI",
    keyPlaceholder: "sk-…",
    modelPlaceholder: "gpt-4o-mini",
    endpointNote: "官方 OpenAI API",
  },
  {
    id: "deepseek",
    label: "DeepSeek",
    keyPlaceholder: "sk-…",
    modelPlaceholder: "deepseek-chat",
    endpointNote: "官方 SDK · api.deepseek.com",
  },
  {
    id: "glm",
    label: "智谱 GLM",
    keyPlaceholder: "…",
    modelPlaceholder: "glm-5.3-flash",
    endpointNote: "官方集成 · open.bigmodel.cn",
  },
  {
    id: "opencode",
    label: "OpenCode Go",
    keyPlaceholder: "订阅 API Key…",
    modelPlaceholder: "grok-4.7",
    endpointNote: "OpenAI 兼容 · opencode.ai/zen/go",
  },
  {
    id: "anthropic",
    label: "Anthropic Claude",
    keyPlaceholder: "sk-ant-…",
    modelPlaceholder: "claude-3-5-sonnet-latest",
    endpointNote: "官方 SDK",
  },
];

/** 空白设置（默认值，与 Rust with_defaults / Python Settings 默认对齐） */
export function defaultAgentSettings(): AgentSettings {
  return {
    llmProvider: "openai",
    openaiApiKey: "",
    openaiModel: "gpt-4o-mini",
    anthropicApiKey: "",
    anthropicModel: "claude-3-5-sonnet-latest",
    deepseekApiKey: "",
    deepseekModel: "deepseek-chat",
    glmApiKey: "",
    glmModel: "glm-5.3-flash",
    opencodeApiKey: "",
    opencodeModel: "grok-4.7",
    allowMockLlm: false,
  };
}

// ---------------------------------------------------------------------------
// 学习计划历史（云端持久化）：仅 Rust <-> 前端两端，不涉及 Python
// ---------------------------------------------------------------------------

/** 学习计划历史记录（完整行：元数据 + 整份计划）。生成成功即由 Rust 自动入库，前端不再手动保存 */
export interface PlanRecord {
  id: string;
  title: string;
  goal: string;
  /**
   * 行级生成状态：generating | complete | failed（数据库字面量原样透传，
   * 无 camel 歧义不加 rename；与 src-tauri/src/protocol.rs::PlanRecord.status
   * 逐字对齐——wire 单测 plan_summary_and_record_carry_row_status_verbatim
   * 为权威；旧 wire 缺该字段时 Rust 侧 serde default 补空串，前端按未知值
   * 不加标处理）
   */
  status: string;
  overview: string;
  level: string;
  weeks: number;
  /**
   * 每周学习日（1=周一..7=周日，Task E）：列默认全周，读回恒为数组；
   * 旧 wire 缺省空数组（前端按全周兑底）
   */
  studyDays: number[];
  favorite: boolean;
  createdAt: string;
  plan: StudyPlan;
}

/** 计划列表行（不含整份计划，列表页轻量加载） */
/** 用户自定义计划分组（列表页分区展示） */
export interface PlanGroup {
  id: string;
  name: string;
  /** 组内计划数 */
  planCount: number;
}

export interface PlanSummary {
  id: string;
  title: string;
  goal: string;
  /** 行级生成状态（同 PlanRecord.status，数据库字面量原样透传，wire 单测为权威） */
  status: string;
  overview: string;
  level: string;
  weeks: number;
  /** 所属自定义分组 id（null = 未分组） */
  groupId: string | null;
  /** 每周学习日（1=周一..7=周日，Task E，同 PlanRecord.studyDays） */
  studyDays: number[];
  /** 学习状态三分类：not_started | active | completed（与 Rust 常量逐字对齐） */
  learningStatus: string;
  /** 开始学习日期（'YYYY-MM-DD'；未开始为 null） */
  learningStartedAt: string | null;
  /** 章节总数 / 已完成章节数（列表页完成度，免 get_plan；生成口径，非学习进度） */
  chapterTotal: number;
  chapterDone: number;
  /** 已排日程总数（plans 冗余计数列，应用层事务内维护；打卡页专用） */
  studyTotal: number;
  /** 已打卡章数（打卡/取消打卡时增量维护；存量数据为 0） */
  studyDone: number;
  favorite: boolean;
  createdAt: string;
}

// ---------------------------------------------------------------------------
// 学习日程（打卡日历真数据）：与 src-tauri/src/protocol.rs 逐字段对齐
// ---------------------------------------------------------------------------

/** 日程条目：某计划某天的单章安排（行级打卡 done 独立存 study_schedule） */
export interface ScheduleItem {
  planId: string;
  planTitle: string;
  phaseIdx: number;
  phaseName: string;
  chapterIdx: number;
  chapterTitle: string;
  done: boolean;
}

/** 月历单日：该天全部计划的安排（查询接口按天组织，只含有数据的天） */
export interface MonthCalendarDay {
  date: string;
  items: ScheduleItem[];
  total: number;
  doneCount: number;
}

/** 年热力图单日强度（total/done 由前端映射色阶） */
export interface YearHeatmapDay {
  date: string;
  total: number;
  done: number;
}

/** 启动序列状态（对应 Rust startup.rs 的 StartupStatus；仅本地 IPC，不入云端协议） */
export interface StartupStatus {
  /** 是否已可进入主界面（成功或降级都算就绪——库故障不该锁死应用） */
  ready: boolean;
  /** 阶段标识：config | database | agent | ready */
  phase: string;
  /** 后端给的真实阶段文案（启动页用于读屏播报） */
  message: string;
  /** 0-100 估算进度（阶段边界固定，阶段内不假装精确） */
  progress: number;
  /** 降级原因；非空表示部分功能不可用（库未配置/连不上、Agent 起不来） */
  degraded: string | null;
  /** 启动耗时（毫秒），ready 后有意义 */
  elapsedMs: number;
}
