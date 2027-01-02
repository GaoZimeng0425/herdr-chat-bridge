package dev.local.herdrchat

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Looper
import android.view.ContextThemeWrapper
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 冷启动不白闪、不闪过引导页的行为守门：
 * - Theme.HerdrChat 窗口与系统栏为纯黑底，API 31+ SplashScreen 为纯黑底 + 透明图标；
 * - 偏好首次读盘完成前路由闸门保持 Pending（不挂载 NavHost，不先画 Onboarding 再切 Main）；
 * - 偏好读完后按配对状态直接落到 Onboarding 或 Main。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class StartupBehaviorTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `偏好未读完前路由停在 Pending 不会先闪引导页`() {
        assertEquals(StartGate.Pending, startGateFor(Snapshot(prefsLoaded = false)))
        assertEquals(
            StartGate.Pending,
            startGateFor(Snapshot(prefsLoaded = false, url = "http://127.0.0.1:7790", token = "tok")),
        )
    }

    @Test
    fun `偏好读完后按配对信息直达 Main 或 Onboarding`() {
        assertEquals(StartGate.Onboarding, startGateFor(Snapshot(prefsLoaded = true)))
        assertEquals(
            StartGate.Onboarding,
            startGateFor(Snapshot(prefsLoaded = true, url = "http://127.0.0.1:7790", token = "")),
        )
        assertEquals(
            StartGate.Main,
            startGateFor(Snapshot(prefsLoaded = true, url = "http://127.0.0.1:7790", token = "tok")),
        )
    }

    @Test
    fun `Theme_HerdrChat 在 API 31+ 下窗口与启动页均为纯黑底且启动图标透明`() {
        val themed = ContextThemeWrapper(context, R.style.Theme_HerdrChat)
        assertDarkWindowAttrs(themed)
        val splashAttrs = intArrayOf(
            android.R.attr.windowSplashScreenBackground,
            android.R.attr.windowSplashScreenAnimatedIcon,
        )
        val typed = themed.obtainStyledAttributes(splashAttrs)
        try {
            assertEquals(Color.BLACK, typed.getColor(0, Color.WHITE))
            val icon = typed.getDrawable(1)
            assertTrue("启动图标应为透明 ColorDrawable，实际=$icon", icon is ColorDrawable && icon.color == Color.TRANSPARENT)
        } finally {
            typed.recycle()
        }
    }

    @Test
    @Config(sdk = [30])
    fun `Theme_HerdrChat 在 API 30 下窗口与系统栏仍为纯黑底`() {
        assertDarkWindowAttrs(ContextThemeWrapper(context, R.style.Theme_HerdrChat))
    }

    @Test
    fun `AppViewModel 空偏好时落到 Onboarding`() = runBlocking {
        context.bridgePrefs.edit { it.clear() }
        val vm = AppViewModel(context)
        try {
            assertNotEquals(StartGate.Main, startGateFor(vm.snapshot.value))
            awaitUntil("偏好首次读盘完成") {
                shadowOf(Looper.getMainLooper()).idle()
                vm.snapshot.value.prefsLoaded
            }
            assertEquals(StartGate.Onboarding, startGateFor(vm.snapshot.value))
        } finally {
            vm.viewModelScope.cancel()
            context.bridgePrefs.edit { it.clear() }
        }
    }

    @Test
    fun `AppViewModel 已配对时直达 Main 不经过 Onboarding`() = runBlocking {
        val url = "http://bridge.invalid:7790"
        val token = "tok-startup"
        context.bridgePrefs.edit {
            it.clear()
            it[bridgeUrlKey] = url
            it[bridgeTokenKey] = token
        }
        try {
            // 偏好已经在内存里时（小部件刚在同一个进程里刷新过），读到它可能就在构造的半路上：多起几次才碰得到
            repeat(40) { round ->
                val vm = AppViewModel(context)
                try {
                    assertNotEquals("第 $round 次一上来就是引导页", StartGate.Onboarding, startGateFor(vm.snapshot.value))
                    awaitUntil("已配对偏好读盘完成") {
                        shadowOf(Looper.getMainLooper()).idle()
                        vm.snapshot.value.prefsLoaded
                    }
                    assertEquals("第 $round 次", StartGate.Main, startGateFor(vm.snapshot.value))
                    assertEquals(url, vm.snapshot.value.url)
                    assertEquals(token, vm.snapshot.value.token)
                } finally {
                    vm.viewModelScope.cancel()
                }
            }
        } finally {
            context.bridgePrefs.edit { it.clear() }
        }
    }

    /** 首页一画出来就得是「正在连」（骨架屏）：真去连在后台起，晚一步就会先闪一张「未连接」的报错卡 */
    @Test
    fun `AppViewModel 已配对时 首页从第一帧起就不是未连接`() = runBlocking {
        context.bridgePrefs.edit {
            it.clear()
            it[bridgeUrlKey] = "http://bridge.invalid:7790"
            it[bridgeTokenKey] = "tok-startup"
        }
        val vm = AppViewModel(context)
        val seen = CopyOnWriteArrayList<Snapshot>()
        val watching = CoroutineScope(Dispatchers.Unconfined).launch { vm.snapshot.collect { seen += it } }
        try {
            awaitUntil("进首页") {
                shadowOf(Looper.getMainLooper()).idle()
                seen.any { startGateFor(it) == StartGate.Main }
            }
            val home = seen.filter { startGateFor(it) == StartGate.Main }
            assertEquals(emptyList<Snapshot>(), home.filter { it.connState == BridgeState.Disconnected })
        } finally {
            watching.cancel()
            vm.viewModelScope.cancel()
            context.bridgePrefs.edit { it.clear() }
        }
    }

    private fun assertDarkWindowAttrs(themed: Context) {
        val attrs = intArrayOf(
            android.R.attr.windowBackground,
            android.R.attr.statusBarColor,
            android.R.attr.navigationBarColor,
            android.R.attr.windowLightStatusBar,
            android.R.attr.windowLightNavigationBar,
        )
        val typed = themed.obtainStyledAttributes(attrs)
        try {
            assertEquals(Color.BLACK, typed.getColor(0, Color.WHITE))
            assertEquals(Color.BLACK, typed.getColor(1, Color.WHITE))
            assertEquals(Color.BLACK, typed.getColor(2, Color.WHITE))
            assertFalse(typed.getBoolean(3, true))
            assertFalse(typed.getBoolean(4, true))
        } finally {
            typed.recycle()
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
