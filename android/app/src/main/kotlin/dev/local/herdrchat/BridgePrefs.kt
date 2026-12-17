package dev.local.herdrchat

import android.content.Context
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import dev.local.herdrchat.net.candidateOrder
import dev.local.herdrchat.net.decodeAddresses

/** bridge 连接配置（url/token/全部地址）。单一 delegate 定义点：AppViewModel 与 widget Worker 共用。 */
val Context.bridgePrefs by preferencesDataStore("bridge")

/** 上次连上的地址（设置页显示它、挨个试时排第一）；`urls` 是这台 Mac 全部能连的地址（multi-network），一行一个。 */
val bridgeUrlKey = stringPreferencesKey("url")
val bridgeTokenKey = stringPreferencesKey("token")
val bridgeUrlsKey = stringPreferencesKey("urls")

/**
 * 手机挨个试的地址（multi-network）：`urls` 是配对码按优先级给的名单，把上次连上的（`url`）挪到最前；
 * 老装机没存过名单，就只有 `url` 一个。没配对（url 为空）是空表。
 */
fun Preferences.bridgeAddresses(): List<String> {
    val last = this[bridgeUrlKey].orEmpty()
    if (last.isBlank()) return emptyList()
    val priority = decodeAddresses(this[bridgeUrlsKey].orEmpty()).ifEmpty { listOf(last) }
    return candidateOrder(priority, lastReady = last)
}

/** 设置「字体大小」档位（`ui.theme.FontScale` 的 name）；缺省 = 标准。 */
val fontScaleKey = stringPreferencesKey("fontScale")

/** 用量页「额度恢复时提醒我」（session-info 03）：缺省 = 关。本票只存设置。 */
val usageReminderKey = booleanPreferencesKey("usageReminder")
