package dev.local.herdrchat.chat

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.local.herdrchat.net.ModelChoice
import io.grpc.Status
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** 切换弹窗要的几个请求（model-effort-picker 03 / 04）；失败抛 gRPC 异常。 */
interface ModelSwitching {
    suspend fun options(terminal: String): List<ModelChoice>

    /** bridge 换成（或确定没法确认）才返回。 */
    suspend fun switch(terminal: String, change: SettingChange): SwitchResult
}

/** [confirmed] = false：命令已发出、还没法确认；[sentAtMs] = bridge 发出的时刻，与 Agent.effortReportedAt 同一口钟。 */
data class SwitchResult(val confirmed: Boolean, val sentAtMs: Long = 0)

/** 一次切换要换的那一项。 */
sealed interface SettingChange {
    data class Model(val alias: String) : SettingChange

    data class Effort(val level: String) : SettingChange
}

/** 没换成的那一项与原因。 */
data class SwitchFailure(val change: SettingChange, val reason: String)

/** 发出去了、还没法确认的那一项。 */
data class Unconfirmed(val change: SettingChange, val sentAtMs: Long)

/** 一条会话上正在进行的切换：哪一项在切、上次哪一项没成。当前值不在这里存——跟着 Agent 走，失败自然退回原值。 */
class ModelSwitchState {
    var pending by mutableStateOf<SettingChange?>(null)
        private set
    var failure by mutableStateOf<SwitchFailure?>(null)
        private set
    var unconfirmed by mutableStateOf<Unconfirmed?>(null)
        private set

    /** 换成 [change]；上一次还没回来就不理。 */
    suspend fun switch(change: SettingChange, send: suspend (SettingChange) -> SwitchResult) {
        if (pending != null) return
        pending = change
        failure = null
        unconfirmed = null
        try {
            val result = send(change)
            if (!result.confirmed) unconfirmed = Unconfirmed(change, result.sentAtMs)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = SwitchFailure(change, switchFailureReason(e))
        } finally {
            pending = null
        }
    }

    /**
     * 会话此刻的档位：追上未确认的那一档就算确认了；发出之后的请求（[reportedAtMs]）用的是别的档，就是没换成。
     * 模型的「未确认」没有可对的信号，留到下一次切换。
     */
    fun effortIs(level: String, reportedAtMs: Long) {
        val waiting = unconfirmed ?: return
        val wanted = (waiting.change as? SettingChange.Effort)?.level ?: return
        if (level != wanted && reportedAtMs <= waiting.sentAtMs) return
        if (level != wanted) failure = SwitchFailure(waiting.change, "没有换成 $wanted，实际是 $level")
        unconfirmed = null
    }
}

/**
 * 切换请求与各会话的进行状态。活得比会话页长（[scope] 给 ViewModel 的）：离开页面不取消请求，回来还看得到它在切。
 */
class ModelSwitchController(private val models: ModelSwitching, private val scope: CoroutineScope) {
    private val states = mutableMapOf<String, ModelSwitchState>()

    fun state(terminal: String): ModelSwitchState = states.getOrPut(terminal) { ModelSwitchState() }

    suspend fun options(terminal: String): List<ModelChoice> = models.options(terminal)

    fun switch(terminal: String, change: SettingChange) {
        scope.launch { state(terminal).switch(change) { models.switch(terminal, it) } }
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
