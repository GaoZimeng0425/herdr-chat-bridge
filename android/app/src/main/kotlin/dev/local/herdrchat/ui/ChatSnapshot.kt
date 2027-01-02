package dev.local.herdrchat.ui

import dev.local.herdrchat.net.ProjectedCursor

/**
 * 会话页要画的快照：[terminal] 是路由 / 选中态给出的目标会话。
 *
 * 打开会话（`openChat`）要等页面画出第一帧才跑，那一帧的快照里仍是上一条会话（或一条都没有）——照它画，
 * 就会先闪一下上一条的正文或「空会话」再出骨架屏。对不上时按「正在打开 [terminal]」算，会话内容全清掉
 * （清哪些同 `ChatStore.open`；列表那几个计数它也不清，加载时不画）。
 * [entering] = 页面刚进来、`openChat` 还没跑：上次没打开成的那条会话也按正在打开算，不先闪「会话加载失败」。
 */
internal fun Snapshot.forChat(terminal: String, entering: Boolean = false): Snapshot {
    val reopeningFailed = entering && openFailed
    if (openTerminal == terminal && !reopeningFailed) return this
    return copy(
        openTerminal = terminal,
        loading = true,
        messages = emptyList(),
        liveBlocks = emptyList(),
        projectedCursor = ProjectedCursor(),
        prompt = null,
        promptAnswering = false,
        promptError = null,
        openFailed = false,
        openError = null,
        refreshing = false,
        refreshFailed = false,
        adapterState = null,
        moreHistory = false,
        loadingEarlier = false,
        historyCursor = "",
        earlierSaid = emptyList(),
        draft = "",
        commands = CommandCatalogUi.Idle,
    )
}
