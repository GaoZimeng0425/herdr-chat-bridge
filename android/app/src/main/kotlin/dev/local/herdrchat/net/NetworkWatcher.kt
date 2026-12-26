package dev.local.herdrchat.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities

/**
 * 手机换了网就叫 [onChange]：默认网络换成了另一条，或者开着 VPN 时底下从 Wi-Fi 换到了流量
 * （那时默认网络一直是 VPN 那条，只有传输方式在变）。登记时也会叫一次。在系统的线程上叫；由 [close] 停。
 */
internal class NetworkWatcher(context: Context, private val onChange: () -> Unit) : AutoCloseable {
    private val manager = context.getSystemService(ConnectivityManager::class.java)

    private val callback = object : ConnectivityManager.NetworkCallback() {
        private var seen: Pair<Network, List<Int>>? = null

        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
            // 信号强弱这类变化也会走到这里，只认换了网的
            val now = network to TRANSPORTS.filter(networkCapabilities::hasTransport)
            if (now == seen) return
            seen = now
            onChange()
        }
    }

    init {
        manager.registerDefaultNetworkCallback(callback)
    }

    override fun close() = manager.unregisterNetworkCallback(callback)

    private companion object {
        val TRANSPORTS = listOf(
            NetworkCapabilities.TRANSPORT_WIFI,
            NetworkCapabilities.TRANSPORT_CELLULAR,
            NetworkCapabilities.TRANSPORT_ETHERNET,
            NetworkCapabilities.TRANSPORT_VPN,
        )
    }
}
