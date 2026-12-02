package dev.local.herdrchat.net

/**
 * 会话流上的实时内容：Claude Code 里的 Mods 报上来的，不读会话文件。
 * 进行中的块还没写进会话文件，没有消息编号，用 bridge 定的临时块 id 标识（一轮之内唯一），
 * 落盘后被正式消息取代（[Commit]）。同一条流上按 bridge 产出的顺序到达，
 * [Commit] 一定排在它撤掉的临时块之后。
 */
sealed interface LiveEvent {
    /**
     * 一块进行中内容开始。[toolName] / [summary] 只有工具块才有；[queued] 只有用户输入块才可能为 true：
     * 回复进行中说的（排队，这一轮结束后才轮到它），重放同样带。
     */
    data class Started(
        val blockId: String,
        val kind: BlockKind,
        val toolName: String,
        val summary: String,
        val queued: Boolean = false,
    ) : LiveEvent

    /** 往一块追加文本（正文、思考、工具入参摘要都是它）。 */
    data class Delta(val blockId: String, val text: String) : LiveEvent

    /**
     * 落盘取代：先撤掉 [dropBlockIds] 里的临时块，再把正式消息并入——
     * [overwrite] 为 true = 列表里已有这条消息，整条覆盖；false = 这条消息第一次出现，追加。
     */
    data class Commit(val dropBlockIds: List<String>, val message: ChatMessage, val overwrite: Boolean) : LiveEvent

    /** 作废：撤掉这些临时块。 */
    data class Drop(val blockIds: List<String>) : LiveEvent

    /** 这一轮结束（包括被打断）。 */
    data object TurnDone : LiveEvent

    /** Mods 是否在为这条会话上报（变了才推）。 */
    data class ModsState(val connected: Boolean) : LiveEvent

    enum class BlockKind { TEXT, THINKING, TOOL, USER_INPUT }
}
