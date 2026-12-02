package dev.local.herdrchat

import android.content.Context
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore

/** bridge 连接配置（url/token）。单一 delegate 定义点：AppViewModel 与 widget Worker 共用。 */
val Context.bridgePrefs by preferencesDataStore("bridge")

val bridgeUrlKey = stringPreferencesKey("url")
val bridgeTokenKey = stringPreferencesKey("token")
val fontScaleKey = stringPreferencesKey("fontScale")
