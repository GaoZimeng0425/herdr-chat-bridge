package dev.local.herdrchat.ui

import dev.local.herdrchat.chat.PINNED_LABEL
import dev.local.herdrchat.chat.SessionMenu
import dev.local.herdrchat.chat.closeTabFailure
import dev.local.herdrchat.chat.sessionActionFailure
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionActionCalls
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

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

    /**
     * 点了一次置顶 / 取消。[turn] 分得开同一个终端上连着点的几次；[accepted] = hc 已经收下；[pushed] = 点了之后
     * Watch 推来的样子。收下了、推来的也对上了才作数：还没收下就对上的，是点之前的旧样子（刚置顶又取消），撤早了会闪回去。
     */
    private data class Pin(val turn: Int, val pinned: Boolean, val accepted: Boolean = false, val pushed: Boolean? = null) {
        val settled: Boolean get() = accepted && pushed == pinned
    }

    /** 点了、还没作数的。 */
    private var pins: Map<String, Pin> = emptyMap()
    private var turns = 0

    /** 终端 → 点成的样子。 */
    val pinOverrides: Map<String, Boolean>
        get() = pins.mapValues { it.value.pinned }

    fun open(terminal: String) {
        _menu.value = SessionMenu.Actions(terminal)
    }

    fun dismiss() {
        if ((_menu.value as? SessionMenu.Confirm)?.closing == true) return
        _menu.value = null
    }

    fun setPinned(terminal: String, pinned: Boolean) {
        _menu.value = null
        val turn = ++turns
        pins = pins + (terminal to Pin(turn, pinned))
        onChanged()
        scope.launch {
            try {
                calls.setLabel(terminal, PINNED_LABEL, if (pinned) "1" else "")
                pins = pins.mapValues { (_, pin) -> if (pin.turn == turn) pin.copy(accepted = true) else pin }
                    .filterValues { !it.settled }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                pins = pins.filterValues { it.turn != turn }
                say("没能${if (pinned) "置顶" else "取消置顶"}：${sessionActionFailure(e)}")
                onChanged()
            }
        }
    }

    /** Watch 推来了新的会话表：作数了的撤掉；全量快照之后，hc 收下过的一律以推来的为准。 */
    fun onAgents(agents: List<Agent>, snapshot: Boolean) {
        if (pins.isEmpty()) return
        val pushed = agents.associate { it.terminal to it.pinned }
        pins = pins.mapValues { (terminal, pin) -> pin.copy(pushed = pushed[terminal]) }
            .filterValues { !it.settled && !(snapshot && it.accepted) }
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
                // 已经关掉面板（可能又长按了别的会话）：不动它，也不再提
                if (_menu.value == SessionMenu.Looking(terminal)) {
                    _menu.value = null
                    say("关不了：${sessionActionFailure(e)}")
                }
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
                say(closeTabFailure(e))
            }
        }
    }
}
