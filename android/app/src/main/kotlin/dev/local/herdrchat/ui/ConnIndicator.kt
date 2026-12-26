package dev.local.herdrchat.ui

import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.BridgeStatus
import dev.local.herdrchat.ui.theme.C

enum class ConnTone { Ok, Warn, Err }

/** 连接指示的文案 + 色调（Inbox 头部胶囊与设置「连接状态」行共用）。 */
data class ConnIndicator(val label: String, val tone: ConnTone)

/**
 * bridge 已连但 hc 未连 → 「hc 未连接」（stateless-bridge 07：区分「去 Mac 上查 Herdr」
 * 与「Mac 离线/网络」）。status 未到（null）不误报；bridge 未连时 status 是陈值，不看。
 */
fun connIndicator(state: BridgeState, status: BridgeStatus?): ConnIndicator = when (state) {
    BridgeState.Ready ->
        if (status?.hcConnected == false) {
            ConnIndicator("hc 未连接", ConnTone.Warn)
        } else {
            ConnIndicator("已连接", ConnTone.Ok)
        }
    BridgeState.Connecting -> ConnIndicator("连接中", ConnTone.Warn)
    BridgeState.Disconnected -> ConnIndicator("未连接", ConnTone.Err)
    BridgeState.Unauthorized -> ConnIndicator("要重新配对", ConnTone.Err)
}

/** 设置页版本行：hc 从未握手成功显示「—」。 */
fun versionsLine(status: BridgeStatus?): String =
    if (status == null) {
        "—"
    } else {
        "bridge ${status.bridgeVersion} · hc ${status.hcVersion.ifBlank { "—" }}"
    }

/** 色调 → 状态点颜色（token 见 ui/theme/Theme.kt）。 */
fun ConnTone.color() = when (this) {
    ConnTone.Ok -> C.Ok
    ConnTone.Warn -> C.Warn
    ConnTone.Err -> C.Err
}
