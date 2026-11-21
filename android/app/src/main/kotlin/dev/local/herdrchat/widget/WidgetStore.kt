package dev.local.herdrchat.widget

import android.content.Context
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.first

/** widget 快照落盘：独立 "widget" 文件，与 "bridge" 配置分开。
 *  写点：AppViewModel（app 前台，节流）+ 刷新 Worker（短连接拉取后）。 */
val Context.widgetStore by preferencesDataStore("widget")

internal val widgetStateKey = stringPreferencesKey("state")

suspend fun Context.writeWidgetState(s: WidgetState) {
    widgetStore.edit { it[widgetStateKey] = encodeWidgetState(s) }
}

/** 最后已知快照；从没写过（未配对/未连过）→ null，widget 显示空态。 */
suspend fun Context.readWidgetState(): WidgetState? =
    widgetStore.data.first()[widgetStateKey]?.let(::decodeWidgetState)
