import Foundation

/// 手机上能换成的模型（model-effort-picker 03）：四个系列的最新版。换代时改这张表。
struct CatalogModel: Sendable {
  var alias: String
  var id: String
  var efforts: [String]
}

enum ModelCatalog {
  private static let allEfforts = ["low", "medium", "high", "xhigh", "max"]

  static let models = [
    CatalogModel(alias: "opus", id: "claude-opus-5-6", efforts: allEfforts),
    CatalogModel(alias: "sonnet", id: "claude-sonnet-5-6", efforts: allEfforts),
    CatalogModel(alias: "haiku", id: "claude-haiku-5-5", efforts: allEfforts),
    CatalogModel(alias: "fable", id: "claude-fable-5-2", efforts: allEfforts),
  ]
}
