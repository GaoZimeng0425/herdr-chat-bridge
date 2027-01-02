package dev.local.herdrchat.chat

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.local.herdrchat.net.ModelChoice
import io.grpc.Status
import kotlinx.coroutines.CancellationException

/** 切换弹窗要的两个请求（model-effort-picker 03）；失败抛 gRPC 异常。 */
interface ModelSwitching {
    suspend fun options(terminal: String): List<ModelChoice>

    /** bridge 确认换成才返回。 */
    suspend fun switchModel(terminal: String, alias: String)
}

/** 没换成的那一项与原因。 */
data class SwitchFailure(val alias: String, val reason: String)

/** 一条会话上正在进行的切换：哪一项在切、上次哪一项没成。当前值不在这里存——跟着 Agent 走，失败自然退回原值。 */
class ModelSwitchState {
    var pending by mutableStateOf<String?>(null)
        private set
    var failure by mutableStateOf<SwitchFailure?>(null)
        private set

    /** 换成 [alias]；上一次还没回来就不理。 */
    suspend fun switch(alias: String, send: suspend (String) -> Unit) {
        if (pending != null) return
        pending = alias
        failure = null
        try {
            send(alias)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = SwitchFailure(alias, switchFailureReason(e))
        } finally {
            pending = null
        }
    }
}

/** bridge 的错误说明是「机器前缀: 给人看的话」，只留后一半；没带前缀的（连不上、超时）按状态码说。 */
internal fun switchFailureReason(error: Throwable): String {
    val status = error.grpcStatus() ?: Status.UNAVAILABLE
    val description = status.description.orEmpty()
    BRIDGE_PREFIX.find(description)?.let { return description.substring(it.range.last + 1) }
    return status.plainReason(outdated = "不支持切换模型", failed = "没换成")
}

private val BRIDGE_PREFIX = Regex("^[a-z_]+: ")
