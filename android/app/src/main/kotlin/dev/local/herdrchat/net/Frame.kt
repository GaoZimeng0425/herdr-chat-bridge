package dev.local.herdrchat.net

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonClassDiscriminator

/**
 * bridge ↔ 手机 协议 v1 的线上类型，契约见仓库 docs/protocol.md。
 * fixtures 在 protocol/fixtures/，两端测试 + bridge 共用同一份样本。
 */

@OptIn(ExperimentalSerializationApi::class)
@JsonClassDiscriminator("t")
@Serializable
sealed interface ServerFrame {
    @Serializable
    @SerialName("auth.ok")
    data class AuthOk(val bridgeVersion: String, val hcVersion: String) : ServerFrame

    @Serializable
    @SerialName("agents")
    data class Agents(val rid: Long? = null, val agents: List<Agent> = emptyList()) : ServerFrame

    @Serializable
    @SerialName("agent.update")
    data class AgentUpdate(val agent: Agent) : ServerFrame

    @Serializable
    @SerialName("spaces")
    data class Spaces(val rid: Long? = null, val spaces: List<Space> = emptyList()) : ServerFrame

    @Serializable
    @SerialName("agent.gone")
    data class AgentGone(val terminal: String) : ServerFrame

    @Serializable
    @SerialName("chat.messages")
    data class ChatMessages(
        val rid: Long,
        val terminal: String,
        val messages: List<ChatMessage> = emptyList(),
        val hasMore: Boolean = false,
    ) : ServerFrame

    @Serializable
    @SerialName("chat.append")
    data class ChatAppend(val terminal: String, val message: ChatMessage) : ServerFrame

    @Serializable
    @SerialName("chat.update")
    data class ChatUpdate(val terminal: String, val message: ChatMessage) : ServerFrame

    @Serializable
    @SerialName("chat.reset")
    data class ChatReset(val terminal: String) : ServerFrame

    @Serializable
    @SerialName("prompt")
    data class Prompt(
        val terminal: String,
        val screen: String = "",
        val options: List<PromptOption> = emptyList(),
    ) : ServerFrame

    @Serializable
    @SerialName("ack")
    data class Ack(val rid: Long, val ok: Boolean, val error: AckError? = null) : ServerFrame
}

@OptIn(ExperimentalSerializationApi::class)
@JsonClassDiscriminator("t")
@Serializable
sealed interface ClientFrame {
    @Serializable
    @SerialName("auth")
    data class Auth(val token: String, val client: String) : ClientFrame

    @Serializable
    @SerialName("agents.list")
    data class AgentsList(val rid: Long) : ClientFrame

    @Serializable
    @SerialName("spaces.list")
    data class SpacesList(val rid: Long) : ClientFrame

    @Serializable
    @SerialName("chat.open")
    data class ChatOpen(val rid: Long, val terminal: String, val limit: Long? = null) : ClientFrame

    @Serializable
    @SerialName("chat.history")
    data class ChatHistory(val rid: Long, val terminal: String, val before: String, val limit: Long) : ClientFrame

    @Serializable
    @SerialName("chat.close")
    data class ChatClose(val terminal: String) : ClientFrame

    @Serializable
    @SerialName("chat.send")
    data class ChatSend(val rid: Long, val terminal: String, val text: String) : ClientFrame

    /** 自定义 label（看板分类用 index 键）；value 空串 = 删除（与 hc `key=` 语义一致）。 */
    @Serializable
    @SerialName("agent.label")
    data class AgentLabel(val rid: Long, val terminal: String, val labels: Map<String, String>) : ClientFrame

    @Serializable
    @SerialName("agent.interrupt")
    data class AgentInterrupt(val rid: Long, val terminal: String) : ClientFrame

    @Serializable
    @SerialName("prompt.answer")
    data class PromptAnswer(val rid: Long, val terminal: String, val keys: List<String>) : ClientFrame

    @Serializable
    @SerialName("screen.read")
    data class ScreenRead(val rid: Long, val terminal: String, val lines: Long? = null) : ClientFrame
}

@Serializable
data class Agent(
    val terminal: String,
    val title: String = "",
    val where: String = "",       // "MEETING / 2"（space 名 / tab 号）
    val space: String = "",       // herdr.space id
    val cwd: String = "",
    val app: String = "",
    val state: String? = null,
    val stateSince: Long = 0,
    val turn: Long = 0,
    val hasTranscript: Boolean = false,
    val pinned: Boolean = false,  // herdr.pinned == "1"
    val helpers: Long = 0,        // 子 agent 数（hc status.records）
    val seen: Long = 0,           // herdr.seen 已读游标
    val index: String? = null,    // 自定义看板分类（labels.index）
)

@Serializable
data class ChatMessage(
    val id: String,
    val terminal: String = "",
    val role: String,
    val ts: String = "",
    val parts: List<Part> = emptyList(),
)

@OptIn(ExperimentalSerializationApi::class)
@JsonClassDiscriminator("kind")
@Serializable
sealed interface Part {
    @Serializable
    @SerialName("text")
    data class Text(val text: String) : Part

    @Serializable
    @SerialName("tool")
    data class Tool(
        val toolUseId: String,
        val name: String,
        val summary: String,
        val result: ToolResult? = null,
    ) : Part
}

@Serializable
data class Space(
    val name: String,
    val terminals: Long = 0,   // 该空间全部终端（含普通终端）
    val agents: Long = 0,      // 其中可聊天的（上报过状态）
    val hottest: String? = null,
)

@Serializable
data class ToolResult(val ok: Boolean, val preview: String = "")

@Serializable
data class PromptOption(val label: String, val keys: List<String> = emptyList())

@Serializable
data class AckError(val code: String, val message: String? = null)
