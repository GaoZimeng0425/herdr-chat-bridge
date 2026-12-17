#if os(macOS)
import Foundation
import SystemConfiguration

/// 网卡的 IPv4 地址变了（飞连重连、换 Wi-Fi、Tailscale 起停）时叫一声（技术方案 §7.2）。
/// 盯着系统里每张网卡的 IPv4 状态和默认网卡，回调在 watcher 自己的串行队列上。
/// `start` / `stop` 在同一个线程上调；用完要 `stop`（通知源的上下文抓着它，不 stop 不会释放）。
/// 整套 SCDynamicStore 的 API 只在 macOS 上有。
public final class NetworkAddressWatcher: @unchecked Sendable {
  private static let keys: [String] = [
    "State:/Network/Interface/[^/]+/IPv4",
    "State:/Network/Global/IPv4",
  ]
  private static let callback: SCDynamicStoreCallBack = { _, _, info in
    guard let info else { return }
    Unmanaged<NetworkAddressWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
  }

  private let queue = DispatchQueue(label: "herdr-chat-bridge.network-addresses")
  private let onChange: @Sendable () -> Void
  private var store: SCDynamicStore?
  /// `start` 时为自己留的那一份引用，交给通知源当上下文；`stop` 时在队列上还回去
  private var retained: Unmanaged<NetworkAddressWatcher>?

  public init(onChange: @escaping @Sendable () -> Void) {
    self.onChange = onChange
  }

  public func start() {
    guard store == nil else { return }
    let retained = Unmanaged.passRetained(self)
    var context = SCDynamicStoreContext(
      version: 0, info: retained.toOpaque(),
      retain: nil, release: nil, copyDescription: nil)
    guard let store = SCDynamicStoreCreate(
      nil, "HerdrChatBridge.network-addresses" as CFString, Self.callback, &context)
    else {
      retained.release()
      return
    }
    SCDynamicStoreSetNotificationKeys(store, [] as CFArray, Self.keys as CFArray)
    SCDynamicStoreSetDispatchQueue(store, queue)
    self.store = store
    self.retained = retained
  }

  public func stop() {
    guard let store, let retained else { return }
    SCDynamicStoreSetDispatchQueue(store, nil)
    self.store = nil
    self.retained = nil
    // 回调在 queue 上派发：排在前面的回调跑完才放手
    queue.async { retained.release() }
  }
}
#endif
