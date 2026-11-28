package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent

/** 已读游标的 label 键：Herdr 的概念原样透传，Mac 桌面端读写的是同一个键（跨设备共用）。 */
const val SEEN_LABEL = "herdr.seen"

/**
 * 写已读的决策（parity-1-discover 01）：正开着的会话要不要发一次 `herdr.seen = turn`。
 * 进入会话页、开着期间每次推来该会话的更新、页面重新可见，各问一次。
 *
 * - **只认「在眼前」**：会话页可见且 app 在前台才写。「开着」不等于在看——手机按返回、pad 右栏
 *   切到设置、退到后台，会话仍是打开的，但这时完成的一轮要留给未读白点（重新可见时再补）。
 * - `turn` 为 0 不写（还没有可记的轮）；`seen` 已追上 `turn` 不写（没东西可记）。
 * - 同一轮只发一次：写出去到 hc 把新值推回来之间有几百毫秒，这段时间里别的字段变化
 *   （标题、状态）也会推 updated，不能每次都再发一遍；写失败则放开，下一次再试。
 * - 不看会话状态：开着回复中的会话，上一轮的完成也要记上。
 *
 * 界面只认 Watch 流推回来的 `seen`，这里不做乐观修改。
 */
class SeenMarker {
    private var sentTurn: Long? = null
    private var visible = false

    /** 换了会话：忘掉上一轮发过的记录。可见性不变——pad 右栏换会话时页面并不离开。 */
    fun reset() {
        sentTurn = null
    }

    /** 会话页此刻是否在用户眼前（页面可见且 app 在前台）。 */
    fun setVisible(visible: Boolean) {
        this.visible = visible
    }

    /** 返回 true = 该发一次写已读，值取 [Agent.turn]。 */
    fun shouldMark(agent: Agent): Boolean {
        val turn = agent.turn
        if (!visible || turn <= 0 || agent.seen >= turn || sentTurn == turn) return false
        sentTurn = turn
        return true
    }

    /** 写入失败：放开这一轮，下一次更新再试。 */
    fun onWriteFailed() {
        sentTurn = null
    }
}
