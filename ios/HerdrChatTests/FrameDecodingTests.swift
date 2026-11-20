import XCTest
@testable import HerdrChat

/// 消费仓库根目录 protocol/fixtures/ 的样本帧，与 Android 端测试、bridge 侧共用同一份文件。
final class FrameDecodingTests: XCTestCase {
    private var fixturesURL: URL {
        URL(fileURLWithPath: #filePath)   // ios/HerdrChatTests/FrameDecodingTests.swift
            .deletingLastPathComponent()  // ios/HerdrChatTests/
            .deletingLastPathComponent()  // ios/
            .deletingLastPathComponent()  // 仓库根
            .appendingPathComponent("protocol/fixtures")
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixturesURL.appendingPathComponent(name))
    }

    private func decode(_ name: String) throws -> ServerFrame {
        try JSONDecoder().decode(ServerFrame.self, from: fixture(name))
    }

    func testDecodeAuthOk() throws {
        guard case let .authOk(bridgeVersion, hcVersion) = try decode("auth.ok.json") else {
            return XCTFail("期望 auth.ok 帧")
        }
        XCTAssertEqual(bridgeVersion, "0.1.0")
        XCTAssertEqual(hcVersion, "0.1.21")
    }

    func testDecodeAgents() throws {
        guard case let .agents(_, agents) = try decode("agents.json") else {
            return XCTFail("期望 agents 帧")
        }
        XCTAssertEqual(agents.count, 2)
        XCTAssertEqual(agents.first?.terminal, "t16y")
        XCTAssertEqual(agents.first?.state, "working")
        XCTAssertEqual(agents.first?.location, "MEETING / 2")
        XCTAssertEqual(agents.first?.hasTranscript, true)
    }

    func testDecodeChatAppend() throws {
        guard case let .chatAppend(_, message) = try decode("chat.append.json") else {
            return XCTFail("期望 chat.append 帧")
        }
        XCTAssertEqual(message.role, "user")
        guard case let .text(text)? = message.parts?.first else {
            return XCTFail("期望 text part")
        }
        XCTAssertEqual(text, "把登录页的按钮改成 loading 态")
    }

    func testDecodeChatUpdateWithToolPart() throws {
        guard case let .chatUpdate(_, message) = try decode("chat.update.json") else {
            return XCTFail("期望 chat.update 帧")
        }
        guard case let .tool(_, name, _, result)? = message.parts?.last else {
            return XCTFail("期望 tool part")
        }
        XCTAssertEqual(name, "Edit")
        XCTAssertEqual(result?.ok, true)
    }

    func testDecodePrompt() throws {
        guard case let .prompt(_, screen, options) = try decode("prompt.json") else {
            return XCTFail("期望 prompt 帧")
        }
        XCTAssertFalse(screen.isEmpty)
        XCTAssertEqual(options.count, 3)
        XCTAssertEqual(options.first?.keys, ["1", "enter"])
    }

    func testDecodeAck() throws {
        guard case let .ack(rid, ok, error) = try decode("ack.json") else {
            return XCTFail("期望 ack 帧")
        }
        XCTAssertEqual(rid, 7)
        XCTAssertTrue(ok)
        XCTAssertNil(error)
    }
}
