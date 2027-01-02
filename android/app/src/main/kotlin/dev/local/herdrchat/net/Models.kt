package dev.local.herdrchat.net

/**
 * 渲染层模型（06 票从 WS 线上类型 Frame.kt 迁来，剥掉 @Serializable——
 * gRPC 路径上不再 JSON 序列化，字段与 UI/Grouping/Segments 既有用法逐一兼容）。
 * proto → 模型的映射见 ProtoMapping.kt（唯一换算点）。
 */

data class Agent(
    val terminal: String,
    val title: String = "",
    // "MEETING / 2"（space 名 / tab 号）
    val where: String = "",
    // herdr.space id
    val space: String = "",
    val cwd: String = "",
    val app: String = "",
    // "idle" | "working" | "done" | "blocked" | "error"；null = 无状态（proto UNSPECIFIED）
    val state: String? = null,
    val stateSince: Long = 0,
    val turn: Long = 0,
    val hasTranscript: Boolean = false,
    // herdr.pinned == "1"
    val pinned: Boolean = false,
    // 正在并行的事（subagent 与正在跑的命令；hc status.records 条数，原名 helpers）
    val tools: Long = 0,
    // herdr.seen 已读游标
    val seen: Long = 0,
    // 父会话的终端地址（这个会话是哪个会话起的）；空串 = 没有（parity-1-discover 00）
    val parent: String = "",
    // 会话记录里最近一条助手消息的模型短名（去掉 claude- 前缀，如 "opus-5-5"）；空串 = 取不到
    val model: String = "",
    // 推理强度（low / medium / high）；空串 = 取不到
    val effort: String = "",
    // Mods 最近一次看到 effort 的时刻（epoch 毫秒）；没报过为 0
    val effortReportedAt: Long = 0,
    // 会话目录所在 git 仓库的当前分支（分离 HEAD 为短提交号）；空串 = 不在仓库 / 取不到（session-info 01）
    val branch: String = "",
    // 上下文已用 token 数；0 = 取不到
    val contextUsedTokens: Long = 0,
    // 上下文窗口 token 数；0 = 查不到（客户端不显示进度条）
    val contextWindowTokens: Long = 0,
    // true = 上报过状态的 agent；false = 有 parent 的非 agent 子终端（普通程序）
    val isAgent: Boolean = true,
)

/**
 * 会话信息（session-info 02，proto SessionInfoReply）：只有会话文件算得出的几项，抽屉打开时取。
 * 零值 = 取不到，抽屉不显示那一行。
 */
data class SessionInfo(
    // 会话起点（epoch 毫秒，第一条带 timestamp 的记录）；0 = 取不到
    val startedAtMs: Long = 0,
    // 主线助手回复累计的 input + cache_creation + cache_read（同一回复只算一次）
    val inputTokens: Long = 0,
    // 同上口径里的 cache_read 累计；缓存命中 = cacheReadTokens / inputTokens
    val cacheReadTokens: Long = 0,
    // 最近一条权限模式记录原值（default / acceptEdits / plan / bypassPermissions …）；空串 = 取不到
    val permissionMode: String = "",
    // 用过的技能，去重按首次出现
    val skills: List<String> = emptyList(),
    // 主线助手回复累计的输出；总 token = inputTokens + outputTokens
    val outputTokens: Long = 0,
    // 压缩过几次上下文；0 = 没压缩过
    val compactions: Int = 0,
    // 提示缓存到期的时刻（epoch 毫秒）；0 = 取不到
    val cacheExpiresAtMs: Long = 0,
)

/**
 * 弹窗里能换成的一个模型（model-effort-picker 03，proto ModelChoice）。[alias] 是发给 bridge 的值，空 = 当前但不在可选之列；
 * [model] 与 Agent.model 同形，拿来认当前选中的是哪一条。
 */
data class ModelChoice(
    val alias: String,
    val model: String,
    val name: String,
    val efforts: List<String> = emptyList(),
    // 默认设置里存过的档位与没存过时的默认档；空串 = 没有
    val savedEffort: String = "",
    val defaultEffort: String = "",
)

data class ChatMessage(
    val id: String,
    val terminal: String = "",
    val role: String,
    val ts: String = "",
    val parts: List<Part> = emptyList(),
    // 提示行（message-model 06，role = "notice"）：已压缩上下文 / 打断 / API 出错；别的消息为 null
    val notice: Notice? = null,
)

/** 关标签页前问到的：这个终端所在的标签页里有什么。 */
data class TabInfo(
    val tab: String,
    val tabName: String = "",
    val spaceName: String = "",
    val terminals: List<TabTerminal> = emptyList(),
    val subAgents: Int = 0,
    val closesSpace: Boolean = false,
)

/** [app] 空串 = 普通程序。 */
data class TabTerminal(val terminal: String, val app: String = "", val status: String = "")

/** 提示行（message-model 06）：会话里发生过的事，画成一行居中小字，不是谁说的话。API 出错带原文，队友消息带发送者名，切换模型 / effort 带整句话。 */
data class Notice(val kind: Kind, val text: String = "") {
    enum class Kind { Compacted, Interrupted, ApiError, PeerMessage, Switched }
}

sealed interface Part {
    data class Text(val text: String) : Part

    data class Tool(
        val toolUseId: String,
        val name: String,
        val summary: String,
        val result: ToolResult? = null,
        // 只有 TaskCreate / TaskUpdate 的调用带，其余 null（parity-1-discover 00）
        val task: TaskChange? = null,
    ) : Part

    /** 思考块（Claude thinking；服务端已截 2000 字。05 票）。 */
    data class Reasoning(val text: String) : Part

    /** 图片引用（message-model 08，只在新消息模型里出现）：滑到时按引用向 bridge 取图。 */
    data class Image(val ref: ImageRef) : Part
}

/**
 * 图片引用（message-model 08）：图在会话文件的哪一行（[rowId]）、第几块（[block]；工具结果里面一层时 [inner] 是内层下标，
 * 粘贴的图为 null），格式（如 image/png）与约略字节数——占位框上显示用。原样带回 bridge 取图。
 */
data class ImageRef(val rowId: String, val block: Int, val inner: Int?, val mediaType: String, val bytes: Long)

/**
 * 工具调用详情（tool-detail，proto ProjectedToolDetailReply）：点开一张已落盘的工具卡时按调用号向 bridge 取，
 * bridge 从会话文件里拼好、按「怎么画」分段。先「它干了什么」（命令 / 文件 / 参数），后结果；[ok] 为 null = 结果还没到。
 */
data class ToolDetail(val name: String, val ok: Boolean?, val sections: List<ToolDetailSection>)

/** 详情的一段：[kind] 决定怎么画，标题与正文是 bridge 给的（正文超长时 bridge 已留头尾、在正文里写明省略了多少）。 */
data class ToolDetailSection(val kind: Kind, val title: String, val text: String) {
    enum class Kind {
        /** 等宽正文（命令、文件路径、参数、输出、内容、结果）。 */
        Text,

        /** 改动：统一差异（带 @@ 行头），逐行按 + / - 着色。 */
        Diff,

        /** 失败原因：小标题用失败色。 */
        Failure,

        /** 说明：次级色的一两行。 */
        Note,
    }
}

/**
 * 任务变更（parity-1-discover 00）：TaskCreate / TaskUpdate 两个工具调用的结构化形态，
 * 客户端据此重建任务清单。编号不连续（从 TaskCreate 的结果文本读），不能数第几个。
 */
sealed interface TaskChange {
    data class Created(val id: Int, val title: String, val description: String) : TaskChange

    /** status 原样透传：pending / in_progress / completed。 */
    data class Status(val id: Int, val status: String) : TaskChange
}

data class Space(
    val name: String,
    // 该空间全部终端（含普通终端）
    val terminals: Long = 0,
    // 其中可聊天的（上报过状态）
    val agents: Long = 0,
    val hottest: String? = null,
    // 空间的身份（Herdr 的 herdr.space 标签）；没有的为空串——客户端按它寻址，为空时退回按名字
    val id: String = "",
    // 空间里第一条终端的目录；取不到为空串
    val folder: String = "",
)

data class ToolResult(val ok: Boolean, val preview: String = "")

/** 确认卡片的内容（stateless-bridge 10 工具权限、11 选择题；agent-adapters 09 omp 的提问）。 */
sealed interface PromptContent {
    /** Claude 要执行某个工具，等批准。summary = 服务端算好的入参摘要（命令 / 路径…）。 */
    data class Permission(val toolName: String, val summary: String, val description: String = "") : PromptContent

    /** 选择题（Claude 的 AskUserQuestion 可多题；omp 的提问收成一道题）：每题单选或多选，也可直接输入文字；
     *  没有选项的题是填空（omp 的文本框），只答文字。 */
    data class Questions(val questions: List<Question>) : PromptContent

    /** 认不出的内容（对端更新的类型）：只提示去电脑上处理。 */
    data object Unsupported : PromptContent

    /** 手机上答不了的提问（omp 的提问是一张表单：多道题、卡片这类只收恰好一道题的）：`raw` 是表单的纯文字，只读显示、去电脑上答。 */
    data class MacOnly(val raw: String) : PromptContent
}

/** 选择题里的一题。`context` = 问题之外的说明（omp 让模型写进表单的决策依据，段落之间空一行；没有为空串）。 */
data class Question(
    val question: String,
    val header: String,
    val options: List<QuestionOption>,
    val multiSelect: Boolean,
    val context: String = "",
)

data class QuestionOption(val label: String, val description: String)

/** 一题的作答：所选 labels（按选项顺序）或自由文本，二选一。 */
data class QuestionResponse(val index: Int, val labels: List<String>, val text: String)

/** 一个待确认（服务端挂起审批表里的一条，按 requestId 作答与撤卡）。 */
data class Prompt(
    val terminal: String,
    val requestId: String,
    val content: PromptContent,
    /** 挂起产生时刻（epoch 毫秒）。 */
    val createdAt: Long = 0,
)

/**
 * bridge 连接状态（Watch 第二条 + hc 迁移推送，stateless-bridge 07）：bridge 已连但
 * hc 未连时提示「hc 未连接」（该去 Mac 上查 Herdr，而不是网络）；版本给设置页排障。
 * hcVersion 空串 = 从未与 hc 握手成功。
 */
data class BridgeStatus(
    val hcConnected: Boolean,
    val bridgeVersion: String,
    val hcVersion: String,
)

/**
 * 账户的一个限额窗口（session-info 03）：bridge 转来的 Claude Code 状态栏同一份数。
 * [kind] = five_hour / seven_day / spend_limit（原样，只显示认得的）；[resetsAtMs] = 0 表示未知。
 */
data class UsageWindow(val kind: String, val percentUsed: Double, val resetsAtMs: Long)

/** 账户用量的最新一份读数（Watch 流 usage 事件，整份替换）；[measuredAtMs] = Mods 测得它的时刻。 */
data class AccountUsage(val windows: List<UsageWindow>, val measuredAtMs: Long)
