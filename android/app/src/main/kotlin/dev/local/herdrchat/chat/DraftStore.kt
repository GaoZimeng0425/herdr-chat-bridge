package dev.local.herdrchat.chat

/**
 * 会话草稿（chatv2 01 票）：per-terminal 隔离（两会话互不串）+ 可注入持久层
 * （DataStore 适配在生产装配点写，单测注内存实现——进程重启后 restore 捞回）。
 * [update] 只动内存（即时，非挂起）；[flush] 才落盘（调用方去抖）——去抖窗口内
 * 杀进程最多丢一次盘写，会话内体验与切会话不丢。
 */
class DraftStore(private val persist: Persist = Persist.NONE) {

    /** 持久化 seam：读 / 写 / 删（DataStore preferences 按 terminal 建 key）。 */
    interface Persist {
        suspend fun read(terminal: String): String?
        suspend fun write(terminal: String, draft: String)
        suspend fun remove(terminal: String)

        companion object {
            /** 无持久化（测试/降级）：纯内存。 */
            val NONE = object : Persist {
                override suspend fun read(terminal: String): String? = null
                override suspend fun write(terminal: String, draft: String) {}
                override suspend fun remove(terminal: String) {}
            }
        }
    }

    private val drafts = mutableMapOf<String, String>()

    /** 当前草稿（内存热值；进程刚起时为空串，restore 后才有）。 */
    fun draft(terminal: String): String = drafts[terminal] ?: ""

    /** 内存未命中 → 持久层捞回并热身（openChat 时调）。 */
    suspend fun restore(terminal: String): String {
        if (!drafts.containsKey(terminal)) {
            drafts[terminal] = persist.read(terminal) ?: ""
        }
        return drafts[terminal]!!
    }

    /** 更新草稿：只动内存（即时）；落盘走 [flush]。空串 = 清空语义。 */
    fun update(terminal: String, draft: String) {
        drafts[terminal] = draft
    }

    /** 把内存当前值落盘（去抖后调一次即可）；空草稿删键不写空串。 */
    suspend fun flush(terminal: String) {
        val draft = drafts[terminal] ?: ""
        if (draft.isEmpty()) persist.remove(terminal) else persist.write(terminal, draft)
    }

    /** 发送成功后清空（内存 + 持久层一起）。 */
    suspend fun clear(terminal: String) {
        drafts[terminal] = ""
        persist.remove(terminal)
    }
}
