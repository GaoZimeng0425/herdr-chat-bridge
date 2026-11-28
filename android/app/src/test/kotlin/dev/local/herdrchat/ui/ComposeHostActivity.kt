package dev.local.herdrchat.ui

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import androidx.activity.ComponentActivity
import org.junit.rules.TestRule
import org.junit.runners.model.Statement
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows

/**
 * 单测里让 compose rule 起得了 ComponentActivity：createComposeRule / createAndroidComposeRule 启动
 * 宿主 Activity 需要清单里有它，而单测读的是 debug 合并清单（不含测试依赖）——照 Roborazzi 预览
 * 测试的手法（RegisterActivityToRobolectric）补注册；它用的 MAIN+LAUNCHER intent 还要配一个
 * intent-filter。
 */
internal fun registerHostActivity() {
    val app = RuntimeEnvironment.getApplication()
    val host = ComponentName(app, ComponentActivity::class.java)
    val pm = Shadows.shadowOf(app.packageManager)
    pm.addActivityIfNotPresent(host)
    pm.addIntentFilterForActivity(
        host,
        IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
    )
}

/**
 * 把 [registerHostActivity] 接进 RuleChain 的规则。注册必须先于 compose rule 起 Activity
 * （@Before 晚于 @Rule，不行）——所以放在 `.outerRule(hostActivityRule())`。
 */
internal fun hostActivityRule(): TestRule = TestRule { base, _ ->
    object : Statement() {
        override fun evaluate() {
            registerHostActivity()
            base.evaluate()
        }
    }
}
