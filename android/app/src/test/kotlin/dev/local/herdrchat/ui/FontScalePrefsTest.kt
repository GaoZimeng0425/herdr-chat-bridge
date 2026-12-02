package dev.local.herdrchat.ui

import android.content.Context
import android.os.Looper
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import dev.local.herdrchat.bridgePrefs
import dev.local.herdrchat.fontScaleKey
import dev.local.herdrchat.ui.theme.FontScale
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 字体档位的持久化：切档即落盘，app 重启（新 ViewModel）自动读回同一档位。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class FontScalePrefsTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `切档落盘 重建后读回同一档位`() {
        runBlocking {
            // bridge 配置的 DataStore 是进程级单例：开头清一次（防别的测试漏进来），结束也清（别漏给别人）
            context.bridgePrefs.edit { it.clear() }
            val vm = AppViewModel(context)
            try {
                vm.setFontScale(FontScale.Large)
                awaitUntil("app 侧快照反映新档位") {
                    shadowOf(Looper.getMainLooper()).idle()
                    vm.snapshot.value.fontScale == FontScale.Large
                }
                assertEquals(FontScale.Large.name, context.bridgePrefs.data.first()[fontScaleKey])
            } finally {
                vm.viewModelScope.cancel()
            }

            // 模拟进程重启：新的 ViewModel 没有内存里的旧值，只能从盘上读回
            val restored = AppViewModel(context)
            try {
                awaitUntil("重建后读回落盘的档位") {
                    shadowOf(Looper.getMainLooper()).idle()
                    restored.snapshot.value.fontScale == FontScale.Large
                }
            } finally {
                restored.viewModelScope.cancel()
                context.bridgePrefs.edit { it.clear() }
            }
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
