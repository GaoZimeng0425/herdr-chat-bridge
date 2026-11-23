import Testing
@testable import HerdrChatClient

/// 连接指示（stateless-bridge 07）：bridge 连上但 hc 未连 → 「hc 未连接」，与 Mac 离线区分开。
@Suite struct ConnIndicatorTests {
  func status(hc: Bool, hcVersion: String = "") -> BridgeStatus {
    BridgeStatus(hcConnected: hc, bridgeVersion: "0.2.0", hcVersion: hcVersion)
  }

  @Test func readyAndHcUpIsConnected() {
    #expect(connIndicator(state: .ready, status: status(hc: true)) == ConnIndicator(label: "已连接", tone: .ok))
  }

  @Test func readyButHcDownWarnsHc() {
    #expect(connIndicator(state: .ready, status: status(hc: false)) == ConnIndicator(label: "hc 未连接", tone: .warn))
  }

  @Test func unknownStatusDoesNotFalseAlarm() {
    #expect(connIndicator(state: .ready, status: nil) == ConnIndicator(label: "已连接", tone: .ok))
  }

  @Test func bridgeDownIgnoresStaleHcStatus() {
    #expect(connIndicator(state: .disconnected, status: status(hc: false)) == ConnIndicator(label: "未连接", tone: .err))
    #expect(connIndicator(state: .connecting, status: status(hc: true)) == ConnIndicator(label: "连接中", tone: .warn))
  }

  @Test func versionsLineShowsDashForUnknown() {
    #expect(versionsLine(status(hc: true, hcVersion: "0.1.21")) == "bridge 0.2.0 · hc 0.1.21")
    #expect(versionsLine(status(hc: false)) == "bridge 0.2.0 · hc —")
    #expect(versionsLine(nil) == "—")
  }
}
