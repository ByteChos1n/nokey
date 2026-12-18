import Foundation
import XCTest

@testable import NokeyCore

@MainActor
final class MCPTests: XCTestCase {
    func request(
        _ server: MCPServer, _ method: String, _ params: [String: Any] = [:],
        notification: Bool = false
    ) async throws -> String {
        var input: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if !notification { input["id"] = 3 }
        let reply = await server.respond(to: try JSONSerialization.data(withJSONObject: input))
        return String(decoding: reply ?? Data(), as: UTF8.self)
    }
    func start(_ server: MCPServer) async throws {
        let first = try await request(server, "initialize", ["protocolVersion": "2025-11-25"])
        XCTAssertTrue(first.contains("\"nokey\"") && first.contains("0.5.0"))
        let ack = try await request(server, "notifications/initialized", notification: true)
        XCTAssertTrue(ack.isEmpty)
    }
    func call(_ server: MCPServer, _ name: String, _ args: [String: String]) async throws -> String {
        try await request(server, "tools/call", ["name": name, "arguments": args])
    }
    func testNarrowSurface() async throws {
        var invoked = 0
        let server = MCPServer { _, _ in
            invoked += 1
            throw NokeyError.cancelled
        }
        let before = try await request(server, "tools/list")
        XCTAssertTrue(before.contains("Not initialized"))
        try await start(server)
        let tools = try await request(server, "tools/list")
        for name in ["get_quota", "check_connection", "get_integration"] { XCTAssertTrue(tools.contains(name)) }
        XCTAssertFalse(tools.contains("\"ssh\""))
        XCTAssertTrue(tools.contains("opencode-go"))
        let go = try await call(server, "get_integration", ["provider": "opencode-go"])
        XCTAssertTrue(go.contains("OPENCODE_API_KEY"))
        XCTAssertFalse(go.contains("usage") || go.contains("rank"))
        let docs = try await call(server, "get_integration", ["provider": "deepseek"])
        XCTAssertTrue(docs.contains("DEEPSEEK_API_KEY"))
        XCTAssertTrue(docs.contains("structuredContent"))
        for (name, args) in [
            ("get_secret", ["handle": "kv://openai/dev"]),
            ("temporaryCopy", ["handle": "kv://github/dev"]),
            ("check_connection", ["handle": "kv://custom/test"]),
            ("get_quota", ["handle": "kv://deepseek/dev", "url": "https://example.invalid/PRIVATE"]),
            ("get_quota", ["handle": "kv://deepseek/PRIVATE?data"]),
            ("get_quota", ["handle": "kv://github/dev"]),
            ("get_quota", ["handle": "kv://openai/dev"]),
            ("check_connection", ["handle": "kv://deepseek/dev", "secret": "PRIVATE"]),
            ("get_integration", ["provider": "unknown"]),
            ("get_integration", ["provider": "ssh"]),
            ("check_connection", ["handle": "kv://ssh/web"]),
            ("get_quota", ["handle": "kv://siliconflow/dev"]),
        ] {
            let denied = try await call(server, name, args)
            XCTAssertTrue(denied.contains("error"))
            XCTAssertFalse(denied.contains("PRIVATE"))
        }
        XCTAssertEqual(invoked, 0)
        let permitted = try await call(server, "get_quota", ["handle": "kv://deepseek/dev"])
        XCTAssertTrue(permitted.contains("denied"))
        XCTAssertEqual(invoked, 1)
    }

    func testSeparateResultsAndGenericErrors() async throws {
        let server = MCPServer { handle, _ in
            if handle.alias == "broken" { throw NSError(domain: "SENSITIVE", code: -9) }
            return Receipt("key_remaining", [Measurement(unit: "USD", value: "76.54", limit: nil)])
        }
        try await start(server)
        let status = try await call(server, "check_connection", ["handle": "kv://openrouter/dev"])
        XCTAssertTrue(status.contains("checked_at"))
        XCTAssertFalse(status.contains("76.54"))
        let quota = try await call(server, "get_quota", ["handle": "kv://openrouter/dev"])
        XCTAssertTrue(quota.contains("76.54"))
        let broken = try await call(server, "get_quota", ["handle": "kv://openrouter/broken"])
        XCTAssertTrue(broken.contains("denied"))
        XCTAssertFalse(broken.contains("SENSITIVE"))
        let tooBig = await server.respond(to: Data(repeating: 65, count: MCPServer.limit + 1))
        XCTAssertTrue(String(decoding: try XCTUnwrap(tooBig), as: UTF8.self).contains("Parse error"))
    }

    func testMCPToVaultToMockProviderAndBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = try Vault(folder: folder, password: "test passphrase " + UUID().uuidString, create: true)
        let h = try Handle("kv://openrouter/demo")
        let dummy = "fixture-" + UUID().uuidString
        try vault.save(h, secret: dummy)
        var requests = 0
        let server = MCPServer { handle, quota in
            try await ProbeClient.perform(handle, in: vault, agent: true, quota: quota) { request -> Data in
                requests += 1
                XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/key")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + dummy)
                return try JSONSerialization.data(withJSONObject: [
                    "data": ["limit_remaining": 7.25, "limit": 10, "label": dummy]
                ])
            }.0
        }
        try await start(server)
        let input = ["handle": h.raw]
        let first = try await call(server, "get_quota", input)
        XCTAssertTrue(first.contains("denied"))
        XCTAssertEqual(requests, 0)
        try vault.setAgentAccess(h, allowed: true)
        let approved = try await call(server, "get_quota", input)
        XCTAssertTrue(approved.contains("7.25"))
        XCTAssertFalse(approved.contains(dummy))
        XCTAssertEqual(requests, 1)
        try vault.setAgentAccess(h, allowed: false)
        let last = try await call(server, "get_quota", input)
        XCTAssertTrue(last.contains("denied"))
        XCTAssertEqual(requests, 1)
    }
}
