import Foundation

public enum ConnTone: Equatable, Sendable {
  case ok
  case warn
  case err
}

/// 连接指示的文案 + 色调（Inbox 徽章与设置「状态」行共用；Android ConnIndicator.kt 镜像）。
public struct ConnIndicator: Equatable, Sendable {
  public let label: String
  public let tone: ConnTone

  public init(label: String, tone: ConnTone) {
    self.label = label
    self.tone = tone
  }
}

/// bridge 已连但 hc 未连 → 「hc 未连接」（stateless-bridge 07：区分「去 Mac 上查 Herdr」
/// 与「Mac 离线/网络」）。status 未到（nil）不误报；bridge 未连时 status 是陈值，不看。
public func connIndicator(state: BridgeState, status: BridgeStatus?) -> ConnIndicator {
  switch state {
  case .ready:
    status?.hcConnected == false
      ? ConnIndicator(label: "hc 未连接", tone: .warn)
      : ConnIndicator(label: "已连接", tone: .ok)
  case .connecting:
    ConnIndicator(label: "连接中", tone: .warn)
  case .disconnected:
    ConnIndicator(label: "未连接", tone: .err)
  }
}

/// 设置页版本行：hc 从未握手成功显示「—」。
public func versionsLine(_ status: BridgeStatus?) -> String {
  guard let status else { return "—" }
  return "bridge \(status.bridgeVersion) · hc \(status.hcVersion.isEmpty ? "—" : status.hcVersion)"
}
