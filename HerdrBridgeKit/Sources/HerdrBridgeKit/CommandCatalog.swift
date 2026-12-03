import Foundation

// 命令面板的数据模型与来源契约：清单直接由 Claude Code Mods（`$.command.list()`）上报并保存在
// ``LiveSessions``，不再扫描磁盘目录（2026-12-03 切换）。

/// 面板命令条目（proto CommandInfo 的 kit 侧形态）。
public struct CatalogCommand: Equatable, Sendable {
  public var name: String
  public var description: String
  /// Mods `source`："builtin" | "plugin" | "user" | "mcp"
  public var scope: String?

  public init(name: String, description: String, scope: String? = nil) {
    self.name = name
    self.description = description
    self.scope = scope
  }
}

/// 按终端提供当前会话的斜杠命令清单（生产由 ``LiveSessions`` 实现；保留 Claude 原生顺序）。
public protocol CommandSource: Sendable {
  func commands(for terminal: String) async throws -> [CatalogCommand]
}
