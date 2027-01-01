package dev.local.herdrchat

import android.content.Context
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import dev.local.herdrchat.net.parseTarget
import dev.local.remotelink.core.Pairing

/** bridge 连接配置（url/token/全部地址）。单一 delegate 定义点：AppViewModel 与 widget Worker 共用。 */
val Context.bridgePrefs by preferencesDataStore("bridge")

/** 上次连上的地址（设置页显示它、下次先试它）；`urls` 是这台 Mac 全部能连的地址（multi-network），一行一个。 */
val bridgeUrlKey = stringPreferencesKey("url")
val bridgeTokenKey = stringPreferencesKey("token")
val bridgeUrlsKey = stringPreferencesKey("urls")

/**
 * 存着的配对（multi-network）：`urls` 是配对码按优先级给的名单，把上次连上的（`url`）挪到最前；
 * 老装机没存过名单，就只有 `url` 一个。没配对、或地址一个都认不出来是 null。
 */
fun Preferences.bridgePairing(): Pairing? {
    val last = parseTarget(this[bridgeUrlKey].orEmpty())
    val listed = this[bridgeUrlsKey].orEmpty().lines().mapNotNull(::parseTarget)
    val pairing = Pairing.of(this[bridgeTokenKey].orEmpty(), listed.ifEmpty { listOfNotNull(last) }) ?: return null
    return if (last == null) pairing else pairing.preferring(last)
}

/** 设置「字体大小」档位（`ui.theme.FontScale` 的 name）；缺省 = 标准。 */
val fontScaleKey = stringPreferencesKey("fontScale")

/** 用量页「额度恢复时提醒我」（session-info 03）：缺省 = 关。本票只存设置。 */
val usageReminderKey = booleanPreferencesKey("usageReminder")

/** 设置页「保持屏幕常亮」（moshi-parity 01）：开着时列表页与会话页不熄屏，手机当状态板用；缺省 = 关。 */
val keepScreenOnKey = booleanPreferencesKey("keepScreenOn")
