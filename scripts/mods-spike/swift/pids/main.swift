// 临时命令行工具：用产品里同一个反查函数 `pids(forSession:)` 查真实环境，
// 供票 00 前提 3 与实验台里的 Python 镜像互相印证。编译方式见 spike.py 的 `build_pids_cli`。
//
//   pids <会话号>...      每行输出「<会话号> <pid,pid,…>」（没有就是空）

import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
  FileHandle.standardError.write("用法: pids <sessionId>...".data(using: .utf8)!)
  exit(2)
}
for sid in args.dropFirst() {
  print("\(sid) \(pids(forSession: sid).map(String.init).joined(separator: ","))")
}
