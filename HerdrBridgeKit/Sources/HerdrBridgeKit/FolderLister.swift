import Foundation

/// 一个文件夹里的子文件夹（folder-picker）。
struct FolderListing: Equatable, Sendable {
  var path: String
  /// 上一级；空 = 已经是最上面。
  var parent: String
  /// 子文件夹的名字，按访达的顺序。
  var folders: [String]
  /// 太多了，只留了前 ``FolderLister/limit`` 个。
  var truncated: Bool
}

enum FolderListerError: Error, Equatable, CustomStringConvertible {
  case notFound
  case unreadable
  case timedOut

  var description: String {
    switch self {
    case .notFound: "Mac 上没有这个文件夹"
    case .unreadable: "Mac 不让看这个文件夹（系统设置 › 隐私与安全性 › 文件与文件夹）"
    case .timedOut: "Mac 一直没回，可能正弹窗问你能不能访问这个文件夹，去 Mac 上看一眼"
    }
  }
}

/// 看 Mac 上一个文件夹里有哪些子文件夹。
///
/// 系统第一次让 bridge 看「文稿」「桌面」这类文件夹时会弹窗，答之前读目录的调用一直不返回：
/// 所以每次读都单开一条线程（不占公用的线程池，卡住几条也不耽误计时和别的请求），到点就先回 ``FolderListerError/timedOut``（那次读等答了弹窗自己结束）。
struct FolderLister: Sendable {
  static let limit = 1000

  var timeout: TimeInterval = 8
  var read: @Sendable (String) throws -> FolderListing = { try FolderLister.readFolder($0) }

  func list(_ path: String) async throws -> FolderListing {
    try await withCheckedThrowingContinuation { continuation in
      let reply = FirstReply(continuation)
      Thread.detachNewThread {
        reply.settle(Result { try read(path) })
      }
      DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
        reply.settle(.failure(FolderListerError.timedOut))
      }
    }
  }

  static func readFolder(_ path: String) throws -> FolderListing {
    let files = FileManager.default
    let url = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
    let folder = url.path(percentEncoded: false)
    guard isFolder(folder) else {
      throw isForbidden(folder) ? FolderListerError.unreadable : FolderListerError.notFound
    }
    let names: [String]
    do {
      names = try files.contentsOfDirectory(atPath: folder)
    } catch {
      throw FolderListerError.unreadable
    }
    let shown = names
      .filter { !$0.hasPrefix(".") && isListed(url.appending(path: $0, directoryHint: .isDirectory)) }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    let normalized = folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : folder
    return FolderListing(
      path: normalized,
      parent: normalized == "/" ? "" : (normalized as NSString).deletingLastPathComponent,
      folders: Array(shown.prefix(limit)),
      truncated: shown.count > limit)
  }

  /// 是文件夹（指向文件夹的链接也算），没被系统标成隐藏，也不是 .app 这类包。
  private static func isListed(_ url: URL) -> Bool {
    guard isFolder(url.path(percentEncoded: false)) else { return false }
    let isHidden = try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden
    // 是不是包要看链接指向的那个：系统不替我们跟过去
    let isPackage = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]).isPackage
    return isHidden != true && isPackage != true
  }

  /// 看不到是因为没权限（上级锁着），不是不存在。
  private static func isForbidden(_ path: String) -> Bool {
    var info = stat()
    return stat(path, &info) != 0 && (errno == EACCES || errno == EPERM)
  }

  private static func isFolder(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
  }
}

/// 读完与到点哪个先到算哪个，后到的丢掉。
private final class FirstReply: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<FolderListing, any Error>?

  init(_ continuation: CheckedContinuation<FolderListing, any Error>) {
    self.continuation = continuation
  }

  func settle(_ result: Result<FolderListing, any Error>) {
    lock.lock()
    let waiting = continuation
    continuation = nil
    lock.unlock()
    waiting?.resume(with: result)
  }
}
