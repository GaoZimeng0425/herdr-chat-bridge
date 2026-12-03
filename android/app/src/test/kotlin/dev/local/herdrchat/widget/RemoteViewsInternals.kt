package dev.local.herdrchat.widget

import android.content.Intent
import android.widget.RemoteViews

/**
 * Robolectric 的小部件宿主视图走不到真机的应用路径（remote adapter 接不上、点击模板挂不到宿主），
 * 小部件的接线只能从 RemoteViews 登记的动作里核。字段是框架私有的，反射读；测试钉在 sdk 35，字段名随框架版本。
 */
internal object RemoteViewsInternals {

    /** [views] 对 [viewId] 登记了哪些动作（类名）。 */
    fun actionNamesOn(views: RemoteViews, viewId: Int): Set<String> =
        actionsOf(views).filter { viewIdOf(it) == viewId }.map { it.javaClass.simpleName }.toSet()

    /** 挂在 [viewId] 上的 fill-in Intent（桌面点它时合进点击模板的 extras）。 */
    fun fillInIntentOn(views: RemoteViews, viewId: Int): Intent? {
        val response = actionsOf(views)
            .firstOrNull { it.javaClass.simpleName == "SetOnClickResponse" && viewIdOf(it) == viewId }
            ?.let { it.javaClass.getDeclaredField("mResponse").apply { isAccessible = true }.get(it) }
            ?: return null
        return response.javaClass.getDeclaredField("mFillIntent").apply { isAccessible = true }.get(response) as? Intent
    }

    @Suppress("UNCHECKED_CAST")
    private fun actionsOf(views: RemoteViews): List<Any> =
        (RemoteViews::class.java.getDeclaredField("mActions").apply { isAccessible = true }.get(views) as? List<Any>).orEmpty()

    /** 动作基类私有字段 mViewId：沿着类层级找声明它的那一层。 */
    private fun viewIdOf(action: Any): Int? {
        var klass: Class<*>? = action.javaClass
        while (klass != null) {
            val field = runCatching { klass.getDeclaredField("mViewId") }.getOrNull()
            if (field != null) return field.apply { isAccessible = true }.get(action) as? Int
            klass = klass.superclass
        }
        return null
    }
}
