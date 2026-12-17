import Foundation
import HerdrBridgeKit
import Testing

/// 监听方案：绑哪些地址、每个地址按哪种网准入（技术方案 §7.2，multi-network）。
/// 有哪种网绑哪个，互不排斥；排在前面的优先（配对码里按这个顺序带出去）。
@Suite
struct ListenPlanTests {
  private func interface(_ name: String, _ address: String) -> InterfaceAddress {
    InterfaceAddress(name: name, address: address)
  }

  private func binding(_ network: BridgeNetwork?, _ host: String, _ kind: ListenBinding.Kind) -> ListenBinding {
    ListenBinding(network: network, host: host, kind: kind)
  }

  /// 这台 Mac 2026-12-17 的形状：没装 Tailscale，飞连的隧道地址在 utun4 上，局域网地址在 en0 上
  private let macOnFeilian = ListenFacts(
    tailscaleIPs: nil,
    local: [InterfaceAddress(name: "utun4", address: "192.168.56.114"), InterfaceAddress(name: "en0", address: "172.28.96.235")],
    defaultInterface: "en0")

  private let tunnel = ListenBinding(network: .feilian, host: "192.168.56.114", kind: .tunnel)
  private let lan = ListenBinding(network: .feilian, host: "172.28.96.235", kind: .lan)
  private let tailscale = ListenBinding(network: .tailscale, host: "100.119.43.15", kind: .tailscale)

  /// 连着飞连：隧道地址与局域网地址都绑，隧道在前——手机开着飞连时到 Mac 的局域网地址会超时，
  /// 没开时到不了隧道地址（2026-12-17 手机实测）
  @Test func feilianWithATunnelAlsoServesTheLan() {
    let plan = ListenPlan.resolve(configured: nil, macOnFeilian)
    #expect(plan == .success(ListenPlan(bindings: [tunnel, lan])))
    guard case .success(let it) = plan else { return }
    #expect(it.hosts == ["192.168.56.114", "172.28.96.235"])
  }

  /// 连着飞连、但本机没有局域网地址：只有隧道这一个
  @Test func feilianWithATunnelAndNoLanServesTheTunnelOnly() {
    let facts = ListenFacts(tailscaleIPs: nil, local: [interface("utun4", "192.168.56.114")], defaultInterface: nil)
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [tunnel])))
  }

  /// 隧道网卡上没有私网地址（比如 Tailscale 的 100.x）、只有局域网地址：绑的是局域网的
  @Test func aLanAddressWithoutATunnelIsNotViaTunnel() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("utun3", "100.100.1.1"), interface("en0", "192.168.1.2")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [binding(.feilian, "192.168.1.2", .lan)])))
  }

  /// 隧道与局域网上是同一个地址时只算一个（留排在前面的隧道那个）
  @Test func theSameAddressOnTunnelAndLanCountsOnce() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("utun5", "192.168.1.9"), interface("en0", "192.168.1.9")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [binding(.feilian, "192.168.1.9", .tunnel)])))
  }

  /// Tailscale、飞连、局域网都有：三口都绑，Tailscale 排第一（multi-network：不再二选一）
  @Test func tailscaleFeilianAndTheLanAreAllBound() {
    let facts = ListenFacts(tailscaleIPs: ["100.119.43.15"], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [tailscale, tunnel, lan])))
  }

  /// 只有 Tailscale（别的网卡上没有私网地址）：只绑它
  @Test func tailscaleAloneBindsOnlyItself() {
    let facts = ListenFacts(
      tailscaleIPs: ["100.119.43.15"],
      local: [interface("utun3", "100.100.1.1"), interface("en0", "203.0.113.9")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [tailscale])))
  }

  /// 没连飞连、只在局域网里 → 也是飞连，绑默认网卡上的私网地址
  @Test func aLanAddressAloneServes() {
    let facts = ListenFacts(
      tailscaleIPs: nil,
      local: [interface("en7", "10.63.199.49"), interface("en0", "172.28.96.60")],
      defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, facts) == .success(ListenPlan(bindings: [binding(.feilian, "172.28.96.60", .lan)])))
  }

  /// tailscale 读得到地址 → Tailscale 排第一，绑它的第一个 IPv4；装着但没连（读不出来）不算
  @Test func tailscaleIsFirstWheneverItHasAnAddress() {
    let onTailscale = ListenFacts(
      tailscaleIPs: ["100.119.43.15", "100.64.0.1"], local: macOnFeilian.local, defaultInterface: "en0")
    guard case .success(let plan) = ListenPlan.resolve(configured: nil, onTailscale) else {
      Issue.record("应判出监听方案")
      return
    }
    #expect(plan.host == "100.119.43.15")
    let installedButDown = ListenFacts(tailscaleIPs: [], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: nil, installedButDown) == .success(ListenPlan(bindings: [tunnel, lan])))
  }

  /// 每个地址认得自己在哪种网上：鉴权按它走（Tailscale 另有 whois，飞连与局域网只认令牌与私网来源）
  @Test func everyAddressKnowsItsOwnNetwork() {
    let facts = ListenFacts(tailscaleIPs: ["100.119.43.15"], local: macOnFeilian.local, defaultInterface: "en0")
    guard case .success(let plan) = ListenPlan.resolve(configured: nil, facts) else {
      Issue.record("应判出监听方案")
      return
    }
    #expect(plan.network(of: "100.119.43.15") == .tailscale)
    #expect(plan.network(of: "192.168.56.114") == .feilian)
    #expect(plan.network(of: "172.28.96.235") == .feilian)
    #expect(plan.network(of: "10.0.0.5") == nil)
  }

  /// 菜单与配对码的说明里用的叫法
  @Test func theNamesShownInTheMenu() {
    #expect(ListenBinding.Kind.tailscale.title == "Tailscale")
    #expect(ListenBinding.Kind.tunnel.title == "飞连")
    #expect(ListenBinding.Kind.lan.title == "局域网")
    #expect(ListenBinding.Kind.loopback.title == "只监听回环")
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
    #expect(ListenPlan.resolve(configured: configured, offline) == .success(ListenPlan(bindings: [binding(nil, host, .loopback)])))
  }

  /// 写死的地址得是本机在当前这种网上的地址：Tailscale 的几个 IPv4 之一；写死的只监听它一个
  @Test func aConfiguredTailscaleAddressIsOneOfTheMachinesOwn() {
    let onTailscale = ListenFacts(
      tailscaleIPs: ["100.119.43.15", "100.64.0.1"], local: macOnFeilian.local, defaultInterface: "en0")
    #expect(ListenPlan.resolve(configured: "100.64.0.1", onTailscale) == .success(ListenPlan(bindings: [binding(.tailscale, "100.64.0.1", .tailscale)])))
  }

  /// 写死的地址得是本机在当前这种网上的地址：飞连下可以是局域网的那个（不想走隧道时）
  @Test func aConfiguredLanAddressPicksFeilianOnTheLan() {
    #expect(ListenPlan.resolve(configured: "172.28.96.235", macOnFeilian) == .success(ListenPlan(bindings: [lan])))
  }

  /// 写法不同也算同一个地址，绑的时候用网卡上的规范写法
  @Test func aConfiguredAddressIsComparedInCanonicalForm() {
    #expect(ListenPlan.resolve(configured: "172.28.096.235", macOnFeilian) == .success(ListenPlan(bindings: [lan])))
  }

  /// 写死的正好是飞连的隧道地址：按隧道那个绑
  @Test func aConfiguredTunnelAddressIsMarkedAsTheTunnel() {
    #expect(ListenPlan.resolve(configured: "192.168.56.114", macOnFeilian) == .success(ListenPlan(bindings: [tunnel])))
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

  /// 自动判定到的就是不写监听地址时判出来的
  @Test func autoDetectionIsWhatAnUnconfiguredListenResolvesTo() {
    let auto = ListenPlan.detect(macOnFeilian)
    #expect(auto == ListenPlan(bindings: [tunnel, lan]))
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
