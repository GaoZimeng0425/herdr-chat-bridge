import Foundation

/// 两个安装器共说的「装到哪一步了」：登记式的 ``ModsInstaller``（mods-live-channel 04）与目录发现式的 ``ProbeInstaller``
/// （agent-adapters 05）。两家的落点各查各的，报出来的形状是这一份，菜单那一层不用再手写一遍转换。
public enum ProbeInstallOutcome: Sendable, Equatable {
  /// 之前没装，这次装上了。
  case installed
  /// 已经装着，这次把文件更新到了打进 app 的版本。
  case updated
  /// 什么都不用做。
  case unchanged
}

public struct ProbeInstallStatus: Sendable, Equatable {
  /// agent 那边认得这份探头：Mods 看 Claude Code 的登记，目录发现式的看落点上的清单。
  public var installed: Bool
  /// 落盘的那份的版本（`plugin.json` / `probe.json`）；没落盘为 nil。
  public var version: String?
  /// 落盘的文件与打进 app 的那份不一致（上一次启动没更新完）；没装着时恒为 false。
  public var filesStale: Bool
  public var bundledVersion: String?

  public init(installed: Bool, version: String?, filesStale: Bool, bundledVersion: String?) {
    self.installed = installed
    self.version = version
    self.filesStale = filesStale
    self.bundledVersion = bundledVersion
  }
}
