import Darwin
import Foundation
import XCTest

@testable import NokeyCore

/// Agent drafts: the in-memory slot, the local socket (in a temporary directory, never the real
/// one), the reviewed save and the MCP tool. Synthetic data only; no real app is ever reached.
@MainActor
final class AgentTests: XCTestCase {
    private var folder: URL!
    /// Short private directory for the socket, separate from the vault folder.
    private var inbox: URL!
    private let password = "agent fixture passphrase \(UUID())"
    private let web = try! Server(host: "web.example.net", port: 22, user: "deploy")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        inbox = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nk-\(UUID().uuidString.prefix(8))")
    }
    override func tearDownWithError() throws {
        for url in [folder, inbox] where FileManager.default.fileExists(atPath: url!.path) {
            try FileManager.default.removeItem(at: url!)
        }
    }

    private func project(_ name: String, env: String = "prod", port: Int? = nil, note: String? = nil) throws -> Project {
        try Project(name: name, env: env, port: port, note: note)
    }

    /// Sends from a background thread while the main run loop keeps turning, as in the app.
    private func send(_ projects: [Project], verify: @escaping @Sendable (pid_t) -> Bool = { AgentChannel.sameProgram($0) })
        -> Bool
    {
        let done = expectation(description: "sent")
        let box = Result()
        let directory = inbox!
        DispatchQueue.global().async {
            box.value = AgentChannel.send(projects, directory: directory, verify: verify)
            done.fulfill()
        }
        wait(for: [done], timeout: 8)
        return box.value
    }
    private final class Result: @unchecked Sendable { var value = false }

    // MARK: Slot

    func testSlotKeepsOneDraftAndExpires() throws {
        var slot = DraftSlot()
        let one = [try project("云店 API")]
        XCTAssertEqual(slot.offer(one, at: 100), .pending)
        let id = try XCTUnwrap(slot.draft?.id)
        // An unreviewed draft is never pushed out by the next one.
        XCTAssertEqual(slot.offer([try project("帮助中心")], at: 101), .busy)
        XCTAssertEqual(slot.draft?.projects, one)
        XCTAssertNotNil(slot.valid(id, at: 100 + DraftSlot.lifetime - 1))
        XCTAssertNil(slot.valid("other", at: 101))
        XCTAssertNil(slot.valid(id, at: 100 + DraftSlot.lifetime))
        XCTAssertTrue(slot.expire(at: 100 + DraftSlot.lifetime))
        XCTAssertNil(slot.draft)
        XCTAssertEqual(slot.offer(one, at: 2000), .pending)
        let second = try XCTUnwrap(slot.draft?.id)
        XCTAssertNotEqual(second, id)
        slot.drop("not-this-one")
        XCTAssertNotNil(slot.draft)
        slot.drop(second)
        XCTAssertNil(slot.draft)
    }

    func testTestWindowCountsOnlyAndNeverStores() throws {
        var slot = DraftSlot()
        slot.arm(at: 10)
        XCTAssertEqual(slot.offer([try project("接入测试"), try project("b")], at: 11), .test(2))
        XCTAssertNil(slot.draft)
        XCTAssertEqual(slot.testCount, 2)
        XCTAssertNil(slot.testUntil)  // one test draft per window
        XCTAssertEqual(slot.offer([try project("真实")], at: 12), .pending)
        slot.clear()
        XCTAssertNil(slot.draft)
        XCTAssertNil(slot.testCount)
        slot.arm(at: 20)
        XCTAssertTrue(slot.expire(at: 20 + DraftSlot.testWindow))
        XCTAssertEqual(slot.offer([try project("迟到")], at: 20 + DraftSlot.testWindow + 1), .pending)
    }

    // MARK: Socket

    func testSocketDeliversToTheAppOnly() throws {
        var got: [[Project]] = []
        var taking = true
        let listener = try XCTUnwrap(
            AgentChannel.Listener(directory: inbox) { projects in
                got.append(projects)
                return taking
            })
        defer { listener.stop() }
        let path = inbox.appendingPathComponent("agent.sock").path
        var info = stat()
        XCTAssertEqual(lstat(inbox.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        let draft = [try project("云店 API", port: 8080, note: "处理下单")]
        XCTAssertTrue(send(draft))
        XCTAssertEqual(got, [draft])
        taking = false  // the app's slot is full
        XCTAssertFalse(send(draft))
        XCTAssertEqual(got.count, 2)
        // A peer that is not this program gets nothing, in either direction.
        XCTAssertFalse(send(draft, verify: { _ in false }))
        XCTAssertEqual(got.count, 2)
        // A second app finds the live socket and does not take it over.
        XCTAssertNil(AgentChannel.Listener(directory: inbox) { _ in true })
        listener.stop()
        listener.stop()  // idempotent
        XCTAssertNotEqual(lstat(path, &info), 0)
        XCTAssertFalse(send(draft))
    }

    func testForeignPeerAndBadFramesAreDropped() throws {
        var got = 0
        let listener = try XCTUnwrap(AgentChannel.Listener(directory: inbox, verify: { _ in false }) { _ in
            got += 1
            return true
        })
        defer { listener.stop() }
        XCTAssertFalse(send([try project("x")]))
        XCTAssertEqual(got, 0)
        listener.stop()
        let open = try XCTUnwrap(AgentChannel.Listener(directory: inbox) { _ in
            got += 1
            return true
        })
        defer { open.stop() }
        // Raw frames: garbage, an unknown field, an oversized length. None is delivered, none answered.
        for body in [Data("not json".utf8), Data(#"{"v":1,"projects":[{"name":"x","host":"db"}]}"#.utf8),
                     Data(#"{"v":2,"projects":[{"name":"x"}]}"#.utf8), Data(#"{"v":1,"projects":[]}"#.utf8)] {
            XCTAssertNil(raw(body, length: UInt32(body.count)))
        }
        XCTAssertNil(raw(Data(), length: UInt32(AgentChannel.maxFrame + 1)))
        XCTAssertEqual(got, 0)
    }

    /// Writes one raw frame and returns the reply byte, if any.
    private func raw(_ body: Data, length: UInt32) -> UInt8? {
        let done = expectation(description: "raw")
        let box = Reply()
        let path = inbox.appendingPathComponent("agent.sock").path
        DispatchQueue.global().async {
            defer { done.fulfill() }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(fd) }
            guard let addr = AgentChannel.address(path), AgentChannel.connect(fd, addr) == 0 else { return }
            AgentChannel.timeouts(fd, seconds: 3)
            var size = length.bigEndian
            _ = AgentChannel.write(fd, Data(bytes: &size, count: 4) + body)
            box.value = AgentChannel.read(fd, 1)?.first
        }
        wait(for: [done], timeout: 8)
        return box.value
    }
    private final class Reply: @unchecked Sendable { var value: UInt8? }

    func testLateMainThreadNeverFillsTheSlot() throws {
        var got = 0
        let listener = try XCTUnwrap(AgentChannel.Listener(directory: inbox) { _ in
            got += 1
            return true
        })
        defer { listener.stop() }
        let done = expectation(description: "late")
        let box = Result()
        let directory = inbox!
        let draft = [try project("迟到的草稿")]
        DispatchQueue.global().async {
            box.value = AgentChannel.send(draft, directory: directory)
            done.fulfill()
        }
        // The main thread is busy past the reader's patience, then runs again.
        Thread.sleep(forTimeInterval: AgentChannel.Listener.patience + 0.8)
        wait(for: [done], timeout: 8)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(box.value)
        XCTAssertEqual(got, 0)
    }

    func testPrivateDirectoryAndLeftovers() throws {
        // A directory others can read is refused on both ends.
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        chmod(inbox.path, 0o755)
        XCTAssertNil(AgentChannel.Listener(directory: inbox) { _ in true })
        XCTAssertFalse(send([try project("x")]))
        chmod(inbox.path, 0o700)
        // A leftover socket nobody listens on is replaced.
        let path = inbox.appendingPathComponent("agent.sock").path
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = try XCTUnwrap(AgentChannel.address(path))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(bound, 0)
        close(stale)
        let listener = try XCTUnwrap(AgentChannel.Listener(directory: inbox) { _ in true })
        defer { listener.stop() }
        XCTAssertTrue(send([try project("x")]))
        // A path too long for a socket address fails closed.
        let deep = inbox.appendingPathComponent(String(repeating: "d", count: 120))
        XCTAssertNil(AgentChannel.address(AgentChannel.socketPath(deep)))
        XCTAssertFalse(AgentChannel.send([try project("x")], directory: deep))
        XCTAssertNotNil(AgentChannel.defaultDirectory)
        XCTAssertNotNil(AgentChannel.address(AgentChannel.socketPath(try XCTUnwrap(AgentChannel.defaultDirectory))))
    }

    // MARK: Reviewed save

    func testReviewedSaveAddsAndUpdatesOnly() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://ssh/web")
        try v.save(h, secret: "", server: web)
        let api = try Project(name: "云店 API", env: "prod", path: "/srv/shop", port: 8080, note: "处理下单")
        let help = try Project(name: "帮助中心", env: "prod", service: "help-web", port: 3000)
        try v.setProjects(h, [api, help])
        let draft = [try Project(name: "云店 API", env: "prod", port: 8081), try Project(name: "云店后台", env: "prod")]
        let changedPort = try Project(name: "云店 API", env: "prod", path: "/srv/shop", port: 8081, note: "处理下单")
        // Nothing removed, nothing outside the draft changed, no saved field emptied.
        XCTAssertThrowsError(try v.applyAgentDraft(h, draft: draft, result: [api])) { XCTAssertEqual($0 as? NokeyError, .invalidServer) }
        let edited = try Project(name: "帮助中心", env: "prod", service: "help-web", port: 3001)
        XCTAssertThrowsError(try v.applyAgentDraft(h, draft: draft, result: [api, edited]))
        let emptied = try Project(name: "云店 API", env: "prod", path: "/srv/shop", port: 8081)
        XCTAssertThrowsError(try v.applyAgentDraft(h, draft: draft, result: [emptied, help]))
        XCTAssertThrowsError(try v.applyAgentDraft(h, draft: draft, result: [api, help, try Project(name: "别的", env: "dev")]))
        XCTAssertThrowsError(try v.applyAgentDraft(try Handle("kv://ssh/none"), draft: draft, result: [api]))
        XCTAssertEqual(try v.list().first?.projects?.count, 2)
        // The user's choice: take the port, add the new record, keep the other one as it was.
        try v.applyAgentDraft(h, draft: draft, result: [changedPort, help, try Project(name: "云店后台", env: "prod")])
        let saved = try XCTUnwrap(try v.list().first?.projects)
        XCTAssertEqual(saved.map(\.name), ["云店 API", "帮助中心", "云店后台"])
        XCTAssertEqual(saved[0].port, 8081)
        XCTAssertEqual(saved[0].note, "处理下单")
        XCTAssertEqual(saved[1].service, "help-web")
        XCTAssertEqual(try v.list().first?.server, web)
    }

    func testScreenRefusesStoredSecrets() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let key = "fixture-" + UUID().uuidString.prefix(12)
        try v.save(Handle("kv://deepseek/dev"), secret: key)
        try v.save(Handle("kv://ssh/web"), secret: "", server: web)
        XCTAssertNoThrow(try v.screen([try project("云店 API", note: "处理下单")]))
        XCTAssertThrowsError(try v.screen([try project("云店 API", note: "备用 " + key)])) {
            XCTAssertEqual($0 as? NokeyError, .invalidServer)
        }
    }

    // MARK: MCP tool

    private func rpc(_ server: MCPServer, _ method: String, _ params: [String: Any] = [:], id: Any = 7) async throws
        -> String
    {
        var input: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if !(id is NSNull) { input["id"] = id }
        let reply = await server.respond(to: try JSONSerialization.data(withJSONObject: input))
        return String(decoding: reply ?? Data(), as: UTF8.self)
    }

    func testProposeToolSendsOnlyCheckedDrafts() async throws {
        var handed: [[Project]] = []
        var open = true
        let server = MCPServer(check: { _, _ in throw NokeyError.denied }, propose: { projects in
            handed.append(projects)
            return open
        })
        let hello = try await rpc(server, "initialize", ["protocolVersion": "2025-11-25"])
        XCTAssertTrue(hello.contains("0.5.0") && hello.contains("instructions") && hello.contains("never put one in a tool argument"))
        _ = try await rpc(server, "notifications/initialized", id: NSNull())
        let tools = try await rpc(server, "tools/list")
        XCTAssertTrue(tools.contains("propose_ssh_projects") && tools.contains("\"maxItems\":32"))
        for name in ["get_integration", "get_quota", "check_connection"] { XCTAssertTrue(tools.contains(name)) }
        func propose(_ args: [String: Any]) async throws -> String {
            try await rpc(server, "tools/call", ["name": "propose_ssh_projects", "arguments": args])
        }
        let ok = try await propose(["projects": [["name": "云店 API", "env": "prod", "port": 8080, "note": "处理下单"]]])
        XCTAssertTrue(ok.contains(#""status":"sent""#))
        XCTAssertFalse(ok.contains("云店"))
        open = false
        let busy = try await propose(["projects": [["name": "云店 API"]]])
        XCTAssertTrue(busy.contains(#""status":"unavailable""#))
        XCTAssertEqual(handed.count, 2)
        let secret = "sk-fixture" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let bad: [[String: Any]] = [
            ["projects": []],
            ["projects": [["name": "x", "host": "db.example.net"]]],
            ["projects": [["name": "x", "handle": "kv://ssh/web"]]],
            ["projects": [["name": "x", "note": "token: " + secret]]],
            ["projects": [["name": "x", "path": "~/.ssh/id_ed25519"]]],
            ["projects": [["name": "x"], ["name": "X"]]],
            ["projects": [["name": "x", "port": 70000]]],
            ["projects": Array(repeating: ["name": "x"], count: 33)],
            ["projects": "云店"],
            ["target": "kv://ssh/web"],
            ["projects": [["name": "x"]], "approved": true],
        ]
        for args in bad {
            let reply = try await propose(args)
            XCTAssertTrue(reply.contains("invalid_input") || reply.contains("-32602"), reply)
            for word in [secret, "db.example.net", "kv://ssh", "id_ed25519", "云店"] { XCTAssertFalse(reply.contains(word), reply) }
        }
        XCTAssertEqual(handed.count, 2)
        // A credential-shaped request id is never echoed; ordinary ids still work.
        let leaked = try await rpc(server, "ping", id: secret)
        XCTAssertFalse(leaked.contains(secret))
        XCTAssertTrue(leaked.contains("Invalid request"))
        let uuid = UUID().uuidString
        let fine = try await rpc(server, "ping", id: uuid)
        XCTAssertTrue(fine.contains(uuid) && fine.contains("result"))
        let numbered = try await rpc(server, "ping", id: 42)
        XCTAssertTrue(numbered.contains("42"))
    }
}
