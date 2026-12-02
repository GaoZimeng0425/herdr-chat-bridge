package dev.local.herdrchat.ui

import android.content.Context
import android.widget.Toast

/**
 * 全局单点 Toast：新提示到来前先 cancel 上一条，避免 Android 系统把连续触发的多条
 * Toast 串行排队播十几秒。所有 UI 层提示统一走这里，不裸调 Toast.makeText。
 */
internal object AppToast {
    internal interface Handle {
        fun show()
        fun cancel()
    }

    private val defaultFactory: (Context, CharSequence, Int) -> Handle = { context, text, duration ->
        val toast = Toast.makeText(context, text, duration)
        object : Handle {
            override fun show() = toast.show()
            override fun cancel() = toast.cancel()
        }
    }

    // 测试替身入口：单测换成计数实现，不真弹 Toast
    internal var factory: (Context, CharSequence, Int) -> Handle = defaultFactory

    private var current: Handle? = null

    @Synchronized
    fun show(context: Context, text: CharSequence, duration: Int = Toast.LENGTH_SHORT) {
        current?.cancel()
        val appContext = context.applicationContext ?: context
        val next = factory(appContext, text, duration)
        current = next
        next.show()
    }

    @Synchronized
    internal fun reset() {
        current = null
        factory = defaultFactory
    }
}
