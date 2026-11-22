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
    // "claude" | "zcode"（proto Source；UNSPECIFIED 按 claude 处理——zcode 06 票）
    val source: String = "claude",
    // "idle" | "working" | "done" | "blocked" | "error"；null = 无状态（proto UNSPECIFIED）
    val state: String? = null,
    val stateSince: Long = 0,
    val turn: Long = 0,
    val hasTranscript: Boolean = false,
    // herdr.pinned == "1"
    val pinned: Boolean = false,
    // 子 agent 数（hc status.records）
    val helpers: Long = 0,
    // herdr.seen 已读游标
    val seen: Long = 0,
    // 自定义看板分类（labels.index）
    val index: String? = null,
)

data class ChatMessage(
    val id: String,
    val terminal: String = "",
    val role: String,
    val ts: String = "",
    val parts: List<Part> = emptyList(),
    // 排队输入（chatv2 00 票 proto optional queued；「queued && working」→ 气泡排队小标）
    val queued: Boolean = false,
)

sealed interface Part {
    data class Text(val text: String) : Part

    data class Tool(
        val toolUseId: String,
        val name: String,
        val summary: String,
        val result: ToolResult? = null,
        // MCP/外部 provider 执行标识（ZCode metadata.providerExecuted；false=内置。06 票）
        val providerExecuted: Boolean = false,
    ) : Part

    /** 思考块（Claude thinking / ZCode reasoning；服务端已截 2000 字。05 票）。 */
    data class Reasoning(val text: String, val durationMs: Long? = null) : Part
}

data class Space(
    val name: String,
    // 该空间全部终端（含普通终端）
    val terminals: Long = 0,
    // 其中可聊天的（上报过状态）
    val agents: Long = 0,
    val hottest: String? = null,
)

data class ToolResult(val ok: Boolean, val preview: String = "")

data class PromptOption(val label: String, val keys: List<String> = emptyList())

/** 确认卡片（agent blocked 时的屏幕原文 + 选项）。 */
data class Prompt(
    val terminal: String,
    val screen: String = "",
    val options: List<PromptOption> = emptyList(),
)
