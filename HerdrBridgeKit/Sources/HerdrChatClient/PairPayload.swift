import HerdrPairing

/// 配对码解码侧：与服务端共用 HerdrPairing 的一份定义（此前是两份手工镜像）。
public typealias PairPayload = HerdrPairing.PairPayload
public typealias PairParseOutcome = HerdrPairing.PairParseOutcome

public func parsePairPayload(_ string: String) -> PairParseOutcome {
  HerdrPairing.parsePairPayload(string)
}
