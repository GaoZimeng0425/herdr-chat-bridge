package dev.local.herdrchat.widget

import android.content.Context
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.first

/** widget 快照落盘：独立 "widget" 文件，与 "bridge" 配置分开。
 *  写点：AppViewModel（app 前台，在线时节流写 / 连不上标离线）+ 刷新 Worker（拉取成功写 / 失败标离线）。 */
val Context.widgetStore by preferencesDataStore("widget")

internal val widgetStateKey = stringPreferencesKey("state")

suspend fun Context.writeWidgetState(s: WidgetState) {
    widgetStore.edit { it[widgetStateKey] = encodeWidgetState(s) }
}

/** 最后的快照；从没写过（未配对/未连过）→ null，widget 显示「未连接」。 */
suspend fun Context.readWidgetState(): WidgetState? =
    widgetStore.data.first()[widgetStateKey]?.let(::decodeWidgetState)

/** 标记小部件离线（app 前台连不上 / 刷新 Worker 拉取失败共用这一处）：清空行、报「连不上」，不留旧数据。
 *  已存快照的 snapshotAt 只在成功时才往前走，离线态原样带着它——顶栏靠它报「上次 HH:mm」。 */
suspend fun Context.markWidgetOffline() {
    writeWidgetState(offlineWidgetState(readWidgetState()?.snapshotAt ?: 0))
}
