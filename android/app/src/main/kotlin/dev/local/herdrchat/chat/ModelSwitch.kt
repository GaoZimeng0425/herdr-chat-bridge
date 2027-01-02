package dev.local.herdrchat.chat

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.local.herdrchat.net.ModelChoice
import io.grpc.Status
import kotlinx.coroutines.CancellationException

/** 切换弹窗要的几个请求（model-effort-picker 03 / 04）；失败抛 gRPC 异常。 */
interface ModelSwitching {
    suspend fun options(terminal: String): List<ModelChoice>

    /** bridge 确认换成才返回。 */
    suspend fun switchModel(terminal: String, alias: String)

    /** false = 命令已发出、还没法确认（回复中切 max）。 */
    suspend fun switchEffort(terminal: String, level: String): Boolean
}

/** 发出这一项；false = 还没法确认。 */
suspend fun ModelSwitching.send(terminal: String, change: SettingChange): Boolean = when (change) {
    is SettingChange.Model -> {
        switchModel(terminal, change.alias)
        true
    }
    is SettingChange.Effort -> switchEffort(terminal, change.level)
}

/** 一次切换要换的那一项。 */
sealed interface SettingChange {
    data class Model(val alias: String) : SettingChange

    data class Effort(val level: String) : SettingChange
}

/** 没换成的那一项与原因。 */
data class SwitchFailure(val change: SettingChange, val reason: String)

/** 一条会话上正在进行的切换：哪一项在切、上次哪一项没成。当前值不在这里存——跟着 Agent 走，失败自然退回原值。 */
class ModelSwitchState {
    var pending by mutableStateOf<SettingChange?>(null)
        private set
    var failure by mutableStateOf<SwitchFailure?>(null)
        private set

    /** 发出去了、还没法确认的档位。 */
    var unconfirmed by mutableStateOf<String?>(null)
        private set

    /** 换成 [change]；上一次还没回来就不理。[send] 回 false = 发出了但还没确认。 */
    suspend fun switch(change: SettingChange, send: suspend (SettingChange) -> Boolean) {
        if (pending != null) return
        pending = change
        failure = null
        unconfirmed = null
        try {
            if (!send(change) && change is SettingChange.Effort) unconfirmed = change.level
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = SwitchFailure(change, switchFailureReason(e))
        } finally {
            pending = null
        }
    }

    /** 会话此刻的档位变了：追上未确认的那一档就算确认了。 */
    fun effortIs(level: String) {
        if (level == unconfirmed) unconfirmed = null
    }
}

/** bridge 的错误说明是「机器前缀: 给人看的话」，只留后一半；没带前缀的（连不上、超时）按状态码说。 */
internal fun switchFailureReason(error: Throwable): String {
    val status = error.grpcStatus() ?: Status.UNAVAILABLE
    val description = status.description.orEmpty()
    BRIDGE_PREFIX.find(description)?.let { return description.substring(it.range.last + 1) }
    return status.plainReason(outdated = "不支持在手机上切换", failed = "没换成")
}

private val BRIDGE_PREFIX = Regex("^[a-z_]+: ")
