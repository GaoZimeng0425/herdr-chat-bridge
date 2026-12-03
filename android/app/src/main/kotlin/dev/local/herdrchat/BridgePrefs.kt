package dev.local.herdrchat

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore

/** bridge 连接配置（url/token）。单一 delegate 定义点：AppViewModel 与 widget Worker 共用。 */
val Context.bridgePrefs by preferencesDataStore("bridge")

val bridgeUrlKey = stringPreferencesKey("url")
val bridgeTokenKey = stringPreferencesKey("token")

/** 设置「字体大小」档位（`ui.theme.FontScale` 的 name）；缺省 = 标准。 */
val fontScaleKey = stringPreferencesKey("fontScale")

/** 设置「新消息模型（试验）」（message-model 02）：缺省 = 关。 */
val newMessageModelKey = booleanPreferencesKey("newMessageModel")

/** 用量页「额度恢复时提醒我」（session-info 03）：缺省 = 关。本票只存设置。 */
val usageReminderKey = booleanPreferencesKey("usageReminder")
