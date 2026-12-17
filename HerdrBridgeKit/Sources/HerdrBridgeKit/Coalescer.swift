import Foundation

/// 把重叠的调用排成一次一件：正在处理时又来的调用立刻返回、只留一笔「处理完再处理一次」。
/// 给「事件一来一串、每件都要跑子进程 / 起服务端」的场合用（地址变了重判监听方案）——两件同时处理会
/// 各起一个服务端。只是个 actor 不够：它在 await 处让出，后面的调用照样进来。
public actor Coalescer {
  private var busy = false
  private var pending = false

  public init() {}

  public func run(_ work: @Sendable () async -> Void) async {
    if busy {
      pending = true
      return
    }
    busy = true
    defer { busy = false }
    repeat {
      pending = false
      await work()
    } while pending
  }
}
