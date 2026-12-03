package dev.local.herdrchat

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Looper
import android.view.ContextThemeWrapper
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.Snapshot
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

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
        val attrs = intArrayOf(
            android.R.attr.windowBackground,
            android.R.attr.statusBarColor,
            android.R.attr.navigationBarColor,
            android.R.attr.windowLightStatusBar,
            android.R.attr.windowLightNavigationBar,
            android.R.attr.windowSplashScreenBackground,
            android.R.attr.windowSplashScreenAnimatedIcon,
        )
        val typed = themed.obtainStyledAttributes(attrs)
        try {
            assertEquals(Color.BLACK, typed.getColor(0, Color.WHITE))
            assertEquals(Color.BLACK, typed.getColor(1, Color.WHITE))
            assertEquals(Color.BLACK, typed.getColor(2, Color.WHITE))
            assertFalse(typed.getBoolean(3, true))
            assertFalse(typed.getBoolean(4, true))
            assertEquals(Color.BLACK, typed.getColor(5, Color.WHITE))
            val icon = typed.getDrawable(6)
            assertTrue("启动图标应为透明 ColorDrawable，实际=$icon", icon is ColorDrawable && icon.color == Color.TRANSPARENT)
        } finally {
            typed.recycle()
        }
    }

    @Test
    @Config(sdk = [30])
    fun `Theme_HerdrChat 在 API 30 下窗口与系统栏仍为纯黑底`() {
        val themed = ContextThemeWrapper(context, R.style.Theme_HerdrChat)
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

    @Test
    fun `AppViewModel 构造瞬间 prefsLoaded 为假，首次读盘后置真并进入正确闸门`() = runBlocking {
        context.bridgePrefs.edit { it.clear() }
        val vm = AppViewModel(context)
        try {
            assertFalse(vm.snapshot.value.prefsLoaded)
            assertEquals(StartGate.Pending, startGateFor(vm.snapshot.value))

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

    private fun awaitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 5_000
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) fail("等「$what」超时")
            Thread.sleep(20)
        }
    }
}
