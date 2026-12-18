import Foundation
import XCTest

@testable import NokeyCore

final class VaultTests: XCTestCase {
    private let password = "demo vault passphrase \(UUID())"
    private let fixture = "fixture-key-\(UUID())"
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("keys.vault") }
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    func testRoundTripPrivateByDefaultAndRotation() throws {
        let handle = try Handle("kv://deepseek/personal")
        let vault = try Vault(folder: folder, password: password, create: true)
        try vault.save(handle, secret: fixture)
        XCTAssertThrowsError(try vault.save(handle, secret: fixture))
        XCTAssertThrowsError(try vault.request(for: handle, agent: true))
        XCTAssertThrowsError(try vault.request(for: Handle("kv://openai/personal"), agent: false))
        let clearListing = String(decoding: try JSONEncoder().encode(vault.list()), as: UTF8.self)
        XCTAssertFalse(clearListing.contains(fixture))
        XCTAssertTrue(clearListing.contains(handle.alias))
        try vault.setAgentAccess(handle, allowed: true)
        let reopened = try Vault(folder: folder, password: password)
        let request = try reopened.request(for: handle, agent: true)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + fixture)
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/user/balance")
        let bytes = try Data(contentsOf: file)
        for sensitive in [fixture, password, handle.alias, handle.provider.id] {
            XCTAssertNil(bytes.range(of: Data(sensitive.utf8)))
        }
        for (path, mode) in [(folder!, 0o700), (file, 0o600)] {
            XCTAssertEqual(
                try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int, mode)
        }
        try reopened.save(handle, secret: "rotated-" + fixture, replacing: true)
        XCTAssertThrowsError(try reopened.request(for: handle, agent: true))
        XCTAssertThrowsError(try vault.request(for: handle, agent: true))  // stale copy
        XCTAssertThrowsError(try vault.remove(handle))
        try reopened.remove(handle)
        XCTAssertTrue(try reopened.list().isEmpty)
    }

    /// The renamed app keeps using a vault from the KeyCarta era in place, and an
    /// empty nokey folder never hides it. Nothing is copied or moved.
    func testLegacyFolderIsUsedInPlace() throws {
        let fm = FileManager.default
        let current = folder.appendingPathComponent("nokey"), legacy = folder.appendingPathComponent("KeyCarta")
        XCTAssertEqual(Vault.folder(in: folder).lastPathComponent, "nokey")  // fresh install
        XCTAssertFalse(fm.fileExists(atPath: current.path))  // resolving never creates folders
        _ = try Vault(folder: legacy, password: password, create: true)
        let before = try Data(contentsOf: legacy.appendingPathComponent("keys.vault"))
        try fm.createDirectory(at: current, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])  // empty folder
        XCTAssertEqual(Vault.folder(in: folder).lastPathComponent, "KeyCarta")
        XCTAssertNoThrow(try Vault(folder: Vault.folder(in: folder), password: password))
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("keys.vault")), before)
        XCTAssertFalse(fm.fileExists(atPath: current.appendingPathComponent("keys.vault").path))
        XCTAssertThrowsError(try Vault(folder: legacy, password: password, create: true))  // never overwritten
        _ = try Vault(folder: current, password: password, create: true)
        XCTAssertEqual(Vault.folder(in: folder).lastPathComponent, "nokey")
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("keys.vault")), before)
    }

    func testTamperWrongPasswordAndNoOverwrite() throws {
        XCTAssertThrowsError(try Vault(folder: folder, password: "123", create: true))
        _ = try Vault(folder: folder, password: password, create: true)
        XCTAssertThrowsError(try Vault(folder: folder, password: password, create: true))
        XCTAssertThrowsError(try Vault(folder: folder, password: password + "."))
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 8] ^= 1
        try bytes.write(to: file)
        XCTAssertThrowsError(try Vault(folder: folder, password: password))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testInvalidSecretAndPrivateOnlyRecords() throws {
        let h = try Handle("kv://github/dev")
        let v = try Vault(folder: folder, password: password, create: true)
        for invalid in ["", "short", fixture + "\r\ninvalid", fixture + " ", String(repeating: "a", count: 1025)] {
            XCTAssertThrowsError(try v.save(h, secret: invalid))
        }
        try v.save(h, secret: fixture)
        XCTAssertThrowsError(try v.setAgentAccess(h, allowed: true))
        XCTAssertThrowsError(try v.request(for: h, agent: false))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try v.list())
    }

    func testCustomBookmarksAreNeverNetworkDestinations() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://custom/weather")
        let b = try Bookmark(
            docs: "https://docs.example.org/v2", base: "https://api.example.org", env: "WEATHER_API_KEY")
        for bad in [
            "", "http://example.org", "https://user@example.org", "https://example.org:443/",
            "https://example.org/?key=bad", "https://example.org/#foo", "file:///tmp/file",
            "https://example.org/../route", "https://example.org/sk-test", "https://example.org/\n",
        ] {
            XCTAssertThrowsError(try Bookmark(docs: bad, base: b.base, env: b.env))
        }
        XCTAssertThrowsError(try v.save(h, secret: fixture))
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/dev"), secret: fixture, bookmark: b))
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/dev"), secret: "sk-ant-" + fixture))
        try v.save(h, secret: fixture, bookmark: b)
        try v.save(h, secret: fixture + "-new", replacing: true)
        XCTAssertEqual(try v.list().first?.bookmark, b)
        XCTAssertThrowsError(try v.setAgentAccess(h, allowed: true))
        XCTAssertThrowsError(try v.request(for: h, agent: false))
        XCTAssertThrowsError(try v.request(for: h, agent: true))
        XCTAssertNil(try Data(contentsOf: file).range(of: Data(b.docs.utf8)))
    }
}

final class UsageTests: XCTestCase {
    private let password = "usage vault passphrase \(UUID())"
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("keys.vault") }
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
    private func today(_ v: Vault) -> String { v.day(v.clock()) }
    private func usage(_ v: Vault, _ h: Handle) throws -> Usage.Day? {
        try v.list().first { $0.handle == h.raw }?.usage?.days[today(v)]
    }

    func testOldVaultOpensWithoutNewFields() throws {
        _ = try Vault(folder: folder, password: password, create: true)
        let old = #"[{"handle":"kv://siliconflow/lab","secret":"fixture-old-secret-123","allowed":true},{"handle":"kv://github/dev","secret":"fixture-old-secret-456","allowed":false}]"#
        try Vault.writeRaw(Data(old.utf8), folder: folder, password: password)
        let v = try Vault(folder: folder, password: password)
        let rows = try v.list()
        XCTAssertEqual(rows.map(\.handle), ["kv://siliconflow/lab", "kv://github/dev"])
        XCTAssertTrue(rows.allSatisfy { $0.usage == nil && $0.rank == nil && $0.server == nil && $0.stored })
        // The original id still means the China site.
        let request = try v.request(for: Handle("kv://siliconflow/lab"), agent: true)
        XCTAssertEqual(request.url?.host, "api.siliconflow.cn")
        // Storage-only kinds are never authorised, even with a stale flag.
        let stale = #"[{"handle":"kv://github/dev","secret":"fixture-old-secret-456","allowed":true}]"#
        try Vault.writeRaw(Data(stale.utf8), folder: folder, password: password)
        let reopened = try Vault(folder: folder, password: password)
        XCTAssertThrowsError(try reopened.request(for: Handle("kv://github/dev"), agent: true))
        XCTAssertThrowsError(try reopened.request(for: Handle("kv://github/dev"), agent: false))
        try reopened.record(Handle("kv://github/dev"), .human)
        XCTAssertEqual(try usage(reopened, Handle("kv://github/dev"))?.human, 1)
    }

    func testCountsBusinessOrderAndClearing() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let a = try Handle("kv://deepseek/dev"), b = try Handle("kv://openrouter/dev")
        try v.save(a, secret: "fixture-usage-a-123")
        try v.save(b, secret: "fixture-usage-b-123")
        try v.record(a, .human)
        try v.record(a, .human)
        try v.record(a, .app)
        try v.record(a, .agent)
        XCTAssertEqual(try usage(v, a), Usage.Day(human: 2, app: 1, agent: 1, business: nil))
        XCTAssertNotNil(try v.list().first { $0.handle == a.raw }?.usage?.last)
        XCTAssertNil(try v.list().first { $0.handle == b.raw }?.usage)
        try v.setBusinessCalls(a, count: 120)
        try v.setBusinessCalls(a, count: 45)
        XCTAssertEqual(try usage(v, a)?.business, 45)
        for bad in [-1, 1_000_000_001] { XCTAssertThrowsError(try v.setBusinessCalls(a, count: bad)) }
        try v.setBusinessCalls(a, count: 0)
        XCTAssertNil(try usage(v, a)?.business)
        XCTAssertThrowsError(try v.setBusinessCalls(Handle("kv://tavily/none"), count: 3))
        // Counting an absent record is ignored, never invented.
        try v.record(Handle("kv://tavily/none"), .human)
        XCTAssertEqual(try v.list().count, 2)

        try v.setOrder([b.raw, a.raw])
        XCTAssertEqual(try v.list().map(\.rank), [1, 0])
        for bad in [[a.raw], [a.raw, a.raw], [a.raw, b.raw, "kv://tavily/x"], [a.raw, "kv://tavily/x"]] {
            XCTAssertThrowsError(try v.setOrder(bad))
        }
        // Statistics, order and aliases are encrypted.
        let bytes = try Data(contentsOf: file)
        for marker in ["human", "business", "rank", "dev", today(v)] {
            XCTAssertNil(bytes.range(of: Data(marker.utf8)), marker)
        }
        try v.clearUsage(a)
        XCTAssertNil(try v.list().first { $0.handle == a.raw }?.usage)
        try v.record(b, .human)
        try v.clearUsage()
        XCTAssertTrue(try v.list().allSatisfy { $0.usage == nil })
        XCTAssertEqual(try v.list().map(\.rank), [1, 0])
    }

    func testDaysUseLocalCalendarAndPrune() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://deepseek/dev")
        try v.save(h, secret: "fixture-usage-day-123")
        let start = Date()
        v.clock = { start.addingTimeInterval(-40 * 86_400) }
        try v.record(h, .human)
        v.clock = { start.addingTimeInterval(-2 * 86_400) }
        try v.record(h, .human)
        v.clock = { start }
        try v.record(h, .human)
        let days = try XCTUnwrap(v.list().first?.usage?.days)
        XCTAssertEqual(days.count, 2)
        XCTAssertNotNil(days[v.day(start)])
        XCTAssertNil(days[v.day(start.addingTimeInterval(-40 * 86_400))])
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = .current
        format.dateFormat = "yyyy-MM-dd"
        XCTAssertEqual(v.day(start), format.string(from: start))
    }

    func testRotationAndConflictModel() throws {
        let ui = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://deepseek/dev")
        try ui.save(h, secret: "fixture-before-rotate-1")
        try ui.setAgentAccess(h, allowed: true)
        let mcp = try Vault(folder: folder, password: password)
        // A check made with the old secret, finishing after a rotation, must not count.
        let (_, oldTag) = try mcp.authorized(for: h, agent: true)
        try ui.save(h, secret: "fixture-after-rotate-2", replacing: true)
        XCTAssertThrowsError(try mcp.record(h, .agent, tag: oldTag))  // stale session: secret changed
        try Vault(folder: folder, password: password).record(h, .agent, tag: oldTag)  // current session, old tag
        XCTAssertNil(try ui.list().first?.usage)
        // Statistics from another process never invalidate this session...
        try ui.setAgentAccess(h, allowed: true)
        let fresh = try Vault(folder: folder, password: password)
        let (_, tag) = try fresh.authorized(for: h, agent: true)
        try fresh.record(h, .agent, tag: tag)
        try fresh.record(h, .human)
        XCTAssertNoThrow(try ui.setBusinessCalls(h, count: 7))
        XCTAssertNoThrow(try ui.setOrder([h.raw]))
        let day = try XCTUnwrap(ui.list().first?.usage?.days[today(ui)])
        XCTAssertEqual(day, Usage.Day(human: 1, app: nil, agent: 1, business: 7))
        // ...but a secret, permission or order change still does.
        try Vault(folder: folder, password: password).setAgentAccess(h, allowed: false)
        XCTAssertThrowsError(try ui.setAgentAccess(h, allowed: true))
        XCTAssertThrowsError(try ui.setBusinessCalls(h, count: 1))
        XCTAssertThrowsError(try ui.record(h, .human))
        XCTAssertThrowsError(try mcp.authorized(for: h, agent: false))
    }

    func testParallelRecordsAreNeverLost() throws {
        let setup = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://deepseek/dev")
        try setup.save(h, secret: "fixture-parallel-123")
        let writers = try (0..<4).map { _ in try Vault(folder: folder, password: password) }
        let failures = NSLock()
        var failed = 0
        DispatchQueue.concurrentPerform(iterations: writers.count) { index in
            for _ in 0..<20 {
                do { try writers[index].record(h, .human) } catch {
                    failures.lock(); failed += 1; failures.unlock()
                }
                usleep(5_000)
            }
        }
        XCTAssertEqual(failed, 0)
        XCTAssertEqual(try setup.list().first?.usage?.days[today(setup)]?.human, 80)
    }

    func testServerRecordsAndIdentifiers() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let host = try Server(host: "web.example.net", port: 2222, user: "deploy", identity: "~/.ssh/id_ed25519")
        let meta = try Handle("kv://ssh/meta")
        try v.save(meta, secret: "", server: host)
        XCTAssertThrowsError(try v.save(Handle("kv://ssh/none"), secret: "a long passphrase"))
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/dev"), secret: "fixture-ssh-mixup-1", server: host))
        let pem = fakeKeyFile("AAAAfixturefixturefixture", newline: "\r\n")
        try v.save(Handle("kv://ssh/key"), secret: pem, server: host)
        try v.save(Handle("kv://ssh/pass"), secret: "a long login passphrase", server: host)
        for bad in ["-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----\n", "line\u{7}bell", String(repeating: "x", count: 1025)] {
            XCTAssertThrowsError(try v.save(Handle("kv://ssh/bad"), secret: bad, server: host))
        }
        XCTAssertThrowsError(try v.save(Handle("kv://ssh/leak"), secret: "deploy", server: host))
        let rows = try v.list()
        XCTAssertEqual(rows.first { $0.handle == meta.raw }?.stored, false)
        XCTAssertEqual(rows.first { $0.handle == "kv://ssh/key" }?.stored, true)
        XCTAssertEqual(rows.first { $0.handle == meta.raw }?.server, host)
        XCTAssertThrowsError(try v.setAgentAccess(meta, allowed: true))
        XCTAssertThrowsError(try v.request(for: Handle("kv://ssh/key"), agent: false))
        let bytes = try Data(contentsOf: file)
        for marker in ["web.example.net", "deploy", "PRIVATE KEY", "id_ed25519"] {
            XCTAssertNil(bytes.range(of: Data(marker.utf8)), marker)
        }
        let cf = try Handle("kv://cloudflare/edge")
        try v.save(cf, secret: "fixture-cloudflare-token-1", ident: "0123456789abcdef")
        XCTAssertEqual(try v.list().first { $0.handle == cf.raw }?.ident, "0123456789abcdef")
        XCTAssertThrowsError(try v.save(Handle("kv://cloudflare/b"), secret: "fixture-cloudflare-token-2", ident: "fixture-cloudflare-token-2"))
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/x"), secret: "fixture-deepseek-key-1", ident: "acct"))
        XCTAssertThrowsError(try v.save(Handle("kv://cloudflare/c"), secret: "fixture-cloudflare-token-3", ident: "has space"))
    }
}
