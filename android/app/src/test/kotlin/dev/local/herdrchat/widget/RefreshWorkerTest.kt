package dev.local.herdrchat.widget

import android.content.Context
import android.os.Looper
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import androidx.work.ListenableWorker
import androidx.work.testing.TestListenableWorkerBuilder
import dev.local.herdrchat.bridgePrefs
import dev.local.herdrchat.bridgeUrlKey
import dev.local.herdrchat.ui.AppViewModel
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * widget 刷新 Worker 与 app 在同一进程里共存：bridge 配置文件只能有一个 DataStore 实例，
 * app 开过之后 Worker 仍要能读配置（05 票：两个 delegate 撞同一个文件，后到的那个一读就抛）。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class RefreshWorkerTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `app 读过配置之后 刷新 Worker 仍能读配置`() = runBlocking {
        val url = "http://bridge.invalid:7790"
        // bridge 配置的 DataStore 是进程级单例：开头清一次（防别的测试漏进来），结束也清（别漏给别人）
        context.bridgePrefs.edit { it.clear() }
        context.bridgePrefs.edit { it[bridgeUrlKey] = url } // 只写 url 不写 token：app 起来后不会去连
        val vm = AppViewModel(context) // app 侧：一构造就订阅 bridge 配置
        try {
            awaitUntil("app 侧读到配置") {
                shadowOf(Looper.getMainLooper()).idle()
                vm.snapshot.value.url == url
            }

            val worker = TestListenableWorkerBuilder<RefreshWorker>(context).build()

            assertEquals(ListenableWorker.Result.success(), worker.doWork()) // token 为空 = 未配对：早退成功，不该抛
        } finally {
            vm.viewModelScope.cancel()
            context.bridgePrefs.edit { it.clear() }
        }
    }

    private fun awaitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 5_000
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) fail("等「$what」超时")
            Thread.sleep(20)
        }
    }
}
