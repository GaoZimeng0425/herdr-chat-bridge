import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKitProto
import Testing

@testable import HerdrBridgeKit

/// 看 Mac 上的文件夹（folder-picker）：真 server + 临时目录里真的文件夹。
@Suite
struct FolderListerTests {

  /// 临时目录里摆好 [folders] 与 [files]，用完删掉。
  func withFolder<R: Sendable>(
    folders: [String], files: [String] = [], _ body: (String) async throws -> R
  ) async throws -> R {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("folder-lister-\(UUID().uuidString)").standardizedFileURL
    for folder in [""] + folders {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
    for file in files { try Data().write(to: root.appendingPathComponent(file)) }
    defer { try? FileManager.default.removeItem(at: root) }
    return try await body(root.path)
  }

  func listFolders(_ path: String) async throws -> Bridge_V1_ListFoldersReply {
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource())
    defer { server.stop() }
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { grpc in
      try await Bridge_V1_AgentsService.Client(wrapping: grpc)
        .listFolders(.with { $0.path = path }, options: options)
    }
  }

  func failure(_ path: String) async throws -> RPCError? {
    do {
      _ = try await listFolders(path)
      return nil
    } catch let error as RPCError {
      return error
    }
  }

  @Test func listsOnlyVisibleFoldersInFinderOrder() async throws {
    try await withFolder(
      folders: ["项目10", "项目2", ".git", "Some.app"], files: ["README.md"]
    ) { root in
      try FileManager.default.createSymbolicLink(atPath: root + "/链接", withDestinationPath: root + "/项目2")
      try FileManager.default.createSymbolicLink(
        atPath: root + "/应用链接", withDestinationPath: root + "/Some.app")
      let reply = try await listFolders(root)
      #expect(reply.path == root)
      #expect(reply.parent == (root as NSString).deletingLastPathComponent)
      #expect(Set(reply.folders) == ["项目2", "项目10", "链接"])
      #expect(reply.folders.firstIndex(of: "项目2")! < reply.folders.firstIndex(of: "项目10")!, "数字按大小排")
      #expect(!reply.truncated)
    }
  }

  @Test func emptyPathIsTheHomeFolder() async throws {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let reply = try await listFolders("")
    #expect(reply.path == home)
    #expect(reply.home == home)
    #expect(!reply.folders.contains("Library"), "系统标了隐藏的也不列")
    #expect(try await listFolders("~").path == home)
  }

  @Test func rootHasNoParent() async throws {
    let reply = try await listFolders("/")
    #expect(reply.path == "/")
    #expect(reply.parent.isEmpty)
    #expect(reply.folders.contains("Users"))
  }

  @Test func missingFolderAndPlainFileAreNotFound() async throws {
    try await withFolder(folders: [], files: ["a.txt"]) { root in
      for path in [root + "/没有", root + "/a.txt"] {
        let error = try await failure(path)
        #expect(error?.code == .notFound)
        #expect(error?.message.hasPrefix("no_folder: ") == true, "实际：\(error?.message ?? "没报错")")
      }
    }
  }

  @Test func unreadableFolderSaysSo() async throws {
    try await withFolder(folders: ["锁着"]) { root in
      let locked = root + "/锁着"
      try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
      defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
      let error = try await failure(locked)
      #expect(error?.code == .failedPrecondition)
      #expect(error?.message.hasPrefix("folder_unreadable: ") == true)
      let inside = try await failure(locked + "/里面")
      #expect(inside?.message.hasPrefix("folder_unreadable: ") == true, "上级不让看，不能说成没有这个文件夹")
    }
  }

  @Test func relativeOrOversizedPathIsInvalid() async throws {
    for path in ["code/x", "/" + String(repeating: "d", count: 4096)] {
      #expect(try await failure(path)?.code == .invalidArgument)
    }
  }

  @Test func tooManyFoldersAreCutOff() async throws {
    try await withFolder(folders: (0...FolderLister.limit).map { "f\($0)" }) { root in
      let reply = try await listFolders(root)
      #expect(reply.folders.count == FolderLister.limit)
      #expect(reply.truncated)
    }
  }

  /// 读目录卡住（Mac 正弹窗问权限）：到点就回，不跟着一起等。
  @Test func aStuckReadTimesOut() async throws {
    let release = DispatchSemaphore(value: 0)
    defer { release.signal() }
    let lister = FolderLister(timeout: 0.1) { _ in
      release.wait()
      return FolderListing(path: "/", parent: "", folders: [], truncated: false)
    }
    await #expect(throws: FolderListerError.timedOut) { try await lister.list("/") }
  }
}
