import Foundation
import HerdrBridgeKit
import Testing

/// 监听方案：绑哪个地址、按哪种网准入（技术方案 §7.2）。取代原先「监听地址必须等于 tailscale ip -4」那一条。
@Suite
struct ListenPlanTests {
  private func interface(_ name: String, _ address: String) -> InterfaceAddress {
    InterfaceAddress(name: name, address: address)
  }

  /// 这台 Mac 2026-12-17 的形状：没装 Tailscale，飞连的隧道地址在 utun4 上，局域网地址在 en0 上
  private let macOnFeilian = ListenFacts(
    tailscaleIPs: nil,
    local: [InterfaceAddress(name: "utun4", address: "192.168.56.114"), InterfaceAddress(name: "en0", address: "172.28.96.235")],
    defaultInterface: "en0")

  /// tailscale 不可用、本机连着飞连 → 飞连：对外报隧道上的那个（手机开着飞连时到 Mac 的局域网地址会超时），
  /// 局域网地址一并监听——手机没开飞连、和 Mac 在同一个局域网时连它（2026-12-17 手机实测：没开飞连时隧道地址 ping 不通）
  @Test func feilianWithATunnelAlsoServesTheLan() {
    let plan = ListenPlan.resolve(configured: nil, macOnFeilian)
    #expect(plan == .success(ListenPlan(network: .feilian, host: "192.168.56.114", lanHost: "172.28.96.235", hostIsTunnel: true)))
    guard case .success(let it) = plan else { return }
    #expect(it.hosts == ["192.168.56.114", "172.28.96.235"])
  }

  /// 连着飞连、但本机没有局域网地址：只有隧道这一个
  @Test func feilianWithATunnelAndNoLanServesTheTunnelOnly() {
    let facts = ListenFacts(tailscaleIPs: nil, local: [interface("utun4", "192.168.56.114")], defaultInterface: nil)
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(network: .feilian, host: "192.168.56.114", hostIsTunnel: true)))
  }

  /// 隧道网卡上没有私网地址（比如 Tailscale 的 100.x）、只有局域网地址：对外报的就是局域网的，不是隧道
  @Test func aLanAddressWithoutATunnelIsNotViaTunnel() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("utun3", "100.100.1.1"), interface("en0", "192.168.1.2")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(network: .feilian, host: "192.168.1.2")))
  }

  /// 隧道与局域网上是同一个地址时只算一个
  @Test func theSameAddressOnTunnelAndLanCountsOnce() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("utun5", "192.168.1.9"), interface("en0", "192.168.1.9")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(network: .feilian, host: "192.168.1.9", hostIsTunnel: true)))
  }

  /// Tailscale 下不带上局域网地址：行为和原来一样
  @Test func tailscaleNeverAddsTheLanAddress() {
    let onTailscale = ListenFacts(
      tailscaleIPs: ["100.119.43.15"], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, onTailscale) == .success(ListenPlan(network: .tailscale, host: "100.119.43.15")))
  }

  /// 没连飞连、只在局域网里 → 也是飞连，绑默认网卡上的私网地址
  @Test func aLanAddressAloneServes() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("en7", "10.63.199.49"), interface("en0", "172.28.96.60")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(network: .feilian, host: "172.28.96.60")))
  }

  /// tailscale 读得到地址 → Tailscale，绑它的第一个 IPv4；装着但没连（读不出来）不算
  @Test func tailscaleWinsWheneverItHasAnAddress() {
    let onTailscale = ListenFacts(
      tailscaleIPs: ["100.119.43.15", "fd7a::1"], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, onTailscale) == .success(ListenPlan(network: .tailscale, host: "100.119.43.15")))
  }

  /// 两样都没有：不给启动，说法写明该怎么办
  @Test func nothingToBindOnIsRefusedWithWhatToDo() {
    let offline = ListenFacts(
      tailscaleIPs: nil, local: [interface("lo0", "127.0.0.1")], defaultInterface: nil)
    let plan = ListenPlan.resolve(configured: nil, offline)
    guard case .failure(let refusal) = plan else {
      Issue.record("没有可用地址时应拒绝启动，实际：\(plan)")
      return
    }
    #expect(refusal.message.contains("拒绝启动"))
    #expect(refusal.message.contains("Tailscale"))
    #expect(refusal.message.contains("飞连"))
  }

  /// 绝不监听所有网卡
  @Test(arguments: ["0.0.0.0", "::"])
  func allInterfacesIsNeverBound(host: String) {
    let plan = ListenPlan.resolve(configured: host, macOnFeilian)
    guard case .failure = plan else {
      Issue.record("监听所有网卡应被拒，实际：\(plan)")
      return
    }
  }

  /// 写死回环：只给本机自测，不看有没有网
  @Test(arguments: [("127.0.0.1", "127.0.0.1"), ("localhost", "localhost")])
  func aConfiguredLoopbackHostNeedsNoNetwork(configured: String, host: String) {
    let offline = ListenFacts(tailscaleIPs: nil, local: [], defaultInterface: nil)
    #expect(ListenPlan.resolve(configured: configured, offline) == .success(ListenPlan(network: nil, host: host)))
  }

  /// 写死的地址得是本机在当前这种网上的地址：Tailscale 的几个 IPv4 之一
  @Test func aConfiguredTailscaleAddressIsOneOfTheMachinesOwn() {
    let onTailscale = ListenFacts(
      tailscaleIPs: ["100.119.43.15", "100.64.0.1"], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: "100.64.0.1", onTailscale) == .success(ListenPlan(network: .tailscale, host: "100.64.0.1")))
  }

  /// 写死的地址得是本机在当前这种网上的地址：飞连下可以是局域网的那个（不想走隧道时）
  @Test func aConfiguredLanAddressPicksFeilianOnTheLan() {
    #expect(ListenPlan.resolve(configured: "172.28.96.235", macOnFeilian) == .success(ListenPlan(network: .feilian, host: "172.28.96.235")))
  }

  /// 写法不同也算同一个地址，绑的时候用网卡上的规范写法
  @Test func aConfiguredAddressIsComparedInCanonicalForm() {
    #expect(ListenPlan.resolve(configured: "172.28.096.235", macOnFeilian) == .success(ListenPlan(network: .feilian, host: "172.28.96.235")))
  }

  /// 写死的正好是飞连的隧道地址：标成隧道，配对二维码的说明照旧要手机开飞连
  @Test func aConfiguredTunnelAddressIsMarkedAsTheTunnel() {
    #expect(ListenPlan.resolve(configured: "192.168.56.114", macOnFeilian) == .success(ListenPlan(network: .feilian, host: "192.168.56.114", hostIsTunnel: true)))
  }

  /// 写死的地址不是本机的（飞连上次分的、别人的）→ 拒绝启动，说法里教怎么回到自动
  @Test(arguments: ["192.168.58.204", "10.0.0.5", "100.119.43.15"])
  func anAddressThisMachineDoesNotHaveIsRefused(host: String) {
    let plan = ListenPlan.resolve(configured: host, macOnFeilian)
    guard case .failure(let refusal) = plan else {
      Issue.record("不是本机的地址应被拒，实际：\(plan)")
      return
    }
    #expect(refusal.message.contains(host))
    #expect(refusal.message.contains("拒绝启动"))
  }

  /// 自动判定到的地址与写死的一致时，等于写死（写死的只监听那一个地址）
  @Test func autoDetectionIsWhatAnUnconfiguredListenResolvesTo() {
    let auto = ListenPlan.detect(macOnFeilian)
    #expect(auto == ListenPlan(network: .feilian, host: "192.168.56.114", lanHost: "172.28.96.235", hostIsTunnel: true))
    #expect(ListenPlan.detect(ListenFacts(tailscaleIPs: nil, local: [interface("lo0", "127.0.0.1")], defaultInterface: nil)) == nil)
  }

  /// 现读一遍：tailscale 命令跑不起来按「没有」算，不抛
  @Test func probingSwallowsATailscaleThatCannotRun() async {
    let facts = await ListenFacts.probe(tailscaleIPv4: { throw WhoisError(message: "tailscale down") })
    #expect(facts.tailscaleIPs == nil)
    #expect(facts.local.contains { $0.name == "lo0" && $0.address == "127.0.0.1" })
  }

  @Test func probingReadsWhatTheTailscaleCommandPrints() async {
    let facts = await ListenFacts.probe(tailscaleIPv4: { ["100.119.43.15"] })
    #expect(facts.tailscaleIPs == ["100.119.43.15"])
  }
}
