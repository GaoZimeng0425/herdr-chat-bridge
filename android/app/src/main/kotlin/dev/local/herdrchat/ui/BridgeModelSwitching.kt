package dev.local.herdrchat.ui

import android.util.Log
import dev.local.herdrchat.chat.ModelSwitching
import dev.local.herdrchat.chat.SettingChange
import dev.local.herdrchat.net.GrpcBridgeClient
import kotlinx.coroutines.CancellationException

private const val TAG = "ModelSwitching"

/** [ModelSwitching] 的 bridge 实现：失败记日志后照样抛出，弹窗退回原值写原因。 */
internal class BridgeModelSwitching(private val client: GrpcBridgeClient) : ModelSwitching {
    override suspend fun options(terminal: String) = logged("switchOptions") { client.switchOptions(terminal) }

    override suspend fun switch(terminal: String, change: SettingChange) =
        logged("switchSetting") { client.switchSetting(terminal, change) }

    private suspend fun <T> logged(what: String, call: suspend () -> T): T = try {
        call()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "$what 失败: ${e.message}")
        throw e
    }
}
