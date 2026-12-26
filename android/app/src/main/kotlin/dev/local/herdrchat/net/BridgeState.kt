package dev.local.herdrchat.net

import dev.local.remotelink.core.Endpoint

/** 桥接连接状态。Ready = Watch 的首条快照到了，见 [BridgeConnection]。 */
enum class BridgeState {
    Disconnected,
    Connecting,
    Ready,

    /** bridge 不认这个令牌：不再重试，要重新配对 */
    Unauthorized,
}

/**
 * prefs 里存的、手输的地址。兼容两种历史形态：
 * - 旧 WS 地址 `ws://100.119.43.15:7790/v1`（老装机迁移零改动）
 * - 新裸地址 `100.119.43.15:7790`
 * 无端口/解析不出 → null（调用方给配置错误态）。
 */
fun parseTarget(url: String): Endpoint? =
    // 旧 WS 路径尾巴（/v1 或裸 /）剥掉
    Endpoint.parse(url.trim().removePrefix("ws://").removePrefix("http://").substringBefore("/"))
