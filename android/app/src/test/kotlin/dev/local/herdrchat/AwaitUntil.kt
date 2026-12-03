package dev.local.herdrchat

import org.junit.Assert.fail

/**
 * 轮询等待（上限 5 秒）。Robolectric 默认主线程 looper 是暂停的：等 ViewModel / 收集器推进时，
 * [condition] 里要自己 idle 主 looper（或 compose 规则的 waitForIdle），否则永远等不到。
 */
internal fun awaitUntil(what: String, condition: () -> Boolean) {
    val deadline = System.currentTimeMillis() + 5_000
    while (!condition()) {
        if (System.currentTimeMillis() > deadline) fail("等「$what」超时")
        Thread.sleep(20)
    }
}
