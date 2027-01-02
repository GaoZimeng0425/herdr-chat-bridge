package dev.local.herdrchat.ui

import dev.local.herdrchat.net.ProjectedCursor

/**
 * 会话页要画的快照：[terminal] 是路由 / 选中态给出的目标会话。
 *
 * 打开会话（`openChat`）要等页面画出第一帧才跑，那一帧的快照里仍是上一条会话（或一条都没有）——照它画，
 * 就会先闪一下上一条的正文或「空会话」再出骨架屏。对不上时按「正在打开 [terminal]」算：只留与会话无关的部分。
 */
internal fun Snapshot.forChat(terminal: String): Snapshot {
    if (openTerminal == terminal) return this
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
