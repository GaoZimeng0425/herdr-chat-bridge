package dev.local.herdrchat.ui

import dev.local.herdrchat.chat.PINNED_LABEL
import dev.local.herdrchat.chat.SessionMenu
import dev.local.herdrchat.chat.sessionActionFailure
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.TabInfo
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** 长按会话卡片能做的两件事要用到的下游调用（测试换假的）。 */
interface SessionActionCalls {
    suspend fun setLabel(terminal: String, key: String, value: String)
    suspend fun inspectTab(terminal: String): TabInfo
    suspend fun closeTab(terminal: String, seen: TabInfo)
}

/**
 * 长按会话卡片的面板、置顶的即时反馈、关标签页的两步（先问里面有什么，确认后才关）。
 * [onChanged] = 置顶的临时样子变了，调用方重发快照；[onClosed] = 这些终端的标签页关掉了。
 */
class SessionActionsController(
    private val scope: CoroutineScope,
    private val calls: SessionActionCalls,
    private val say: (String) -> Unit,
    private val onChanged: () -> Unit,
    private val onClosed: (Set<String>) -> Unit,
) {
    private val _menu = MutableStateFlow<SessionMenu?>(null)
    val menu: StateFlow<SessionMenu?> = _menu

    /** 点了置顶、Watch 还没推回来的：终端 → 点成的样子。 */
    var pinOverrides: Map<String, Boolean> = emptyMap()
        private set

    /** hc 已经收下的那几条：下一份全量快照就是定论。 */
    private var accepted: Set<String> = emptySet()

    fun open(terminal: String) {
        _menu.value = SessionMenu.Actions(terminal)
    }

    fun dismiss() {
        if ((_menu.value as? SessionMenu.Confirm)?.closing == true) return
        _menu.value = null
    }

    fun setPinned(terminal: String, pinned: Boolean) {
        _menu.value = null
        pinOverrides = pinOverrides + (terminal to pinned)
        accepted = accepted - terminal
        onChanged()
        scope.launch {
            try {
                calls.setLabel(terminal, PINNED_LABEL, if (pinned) "1" else "")
                accepted = accepted + terminal
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                pinOverrides = pinOverrides - terminal
                say("没能${if (pinned) "置顶" else "取消置顶"}：${sessionActionFailure(e)}")
                onChanged()
            }
        }
    }

    /** Watch 推来了新的会话表：对上了的临时样子撤掉；全量快照之后，收下过的一律以推来的为准。 */
    fun onAgents(agents: List<Agent>, snapshot: Boolean) {
        if (pinOverrides.isEmpty()) return
        val settled = agents.filter { pinOverrides[it.terminal] == it.pinned }.map { it.terminal }.toSet()
        pinOverrides = pinOverrides - settled - (if (snapshot) accepted else emptySet())
    }

    fun askClose(terminal: String) {
        _menu.value = SessionMenu.Looking(terminal)
        scope.launch {
            try {
                val tab = calls.inspectTab(terminal)
                // 用户已经把面板关了就不再弹出来
                if (_menu.value == SessionMenu.Looking(terminal)) _menu.value = SessionMenu.Confirm(terminal, tab)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _menu.value = null
                say("关不了：${sessionActionFailure(e)}")
            }
        }
    }

    fun confirmClose() {
        val confirm = _menu.value as? SessionMenu.Confirm ?: return
        if (confirm.closing) return
        _menu.value = confirm.copy(closing = true)
        scope.launch {
            try {
                calls.closeTab(confirm.terminal, confirm.tab)
                _menu.value = null
                onClosed(confirm.tab.terminals.map { it.terminal }.toSet() + confirm.terminal)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _menu.value = null
                say("没关成：${sessionActionFailure(e)}")
            }
        }
    }
}
