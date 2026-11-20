package dev.local.herdrchat.widget

import android.content.Context
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore

/** widget 快照落盘：独立 "widget" 文件，与 "bridge" 配置分开。
 *  写点：AppViewModel（app 前台，节流）+ 刷新 Worker（短连接拉取后）。 */
val Context.widgetStore by preferencesDataStore("widget")

private val stateKey = stringPreferencesKey("state")

suspend fun Context.writeWidgetState(s: WidgetState) {
    widgetStore.edit { it[stateKey] = encodeWidgetState(s) }
}
