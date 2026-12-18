import CryptoKit
import Foundation
import XCTest

@testable import NokeyCore

/// SSH project notes: validation, storage beside the server record, and what never leaks.
/// Synthetic hosts and projects only.
final class ProjectTests: XCTestCase {
    private let password = "demo vault passphrase \(UUID())"
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("keys.vault") }
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private let web = try! Server(host: "web.example.net", port: 2222, user: "deploy", identity: "~/.ssh/id_ed25519")
    private func shop(_ env: String = "prod", note: String? = "处理下单与支付回调") throws -> Project {
        try Project(name: "云店 API", env: env, path: "/srv/shop", service: "shop-api", port: 8080, note: note)
    }
    private func projects(_ v: Vault, _ raw: String) throws -> [Project] {
        try XCTUnwrap(v.list().first { $0.handle == raw }?.projects)
    }

    func testFieldsAreNormalisedAndChecked() throws {
        let p = try Project(name: "  云店   API ", env: "生产", path: " /srv/shop ", service: "shop-api", port: 8080, note: "下单\r\n支付回调 ")
        XCTAssertEqual(p.name, "云店 API")
        XCTAssertEqual(p.env, "prod")
        XCTAssertEqual(p.path, "/srv/shop")
        XCTAssertEqual(p.note, "下单\n支付回调")
        XCTAssertNil(p.updated)
        for (alias, env) in [("预发布", "staging"), ("UAT", "test"), ("开发", "dev"), ("未指定", "other"), ("", "other")] {
            XCTAssertEqual(try Project(name: "x", env: alias).env, env, alias)
        }
        XCTAssertEqual(try Project(name: "x").env, "other")
        XCTAssertEqual(try Project(name: "帮助中心", path: "~/apps/help").path, "~/apps/help")
        let bad: [() throws -> Project] = [
            { try Project(name: "") },
            { try Project(name: String(repeating: "长", count: 41)) },
            { try Project(name: "a\u{7}b") },
            { try Project(name: "a\u{202E}b") },  // direction override
            { try Project(name: "x", env: "production-eu") },
            { try Project(name: "x", path: "srv/shop") },
            { try Project(name: "x", path: "/srv/../etc") },
            { try Project(name: "x", path: "/home/deploy/.ssh") },
            { try Project(name: "x", path: "~/.ssh/id_ed25519") },
            { try Project(name: "x", path: "/srv/shop/.env.production") },
            { try Project(name: "x", path: "/etc/ssl/server.key") },
            { try Project(name: "x", path: "/srv/$(whoami)") },
            { try Project(name: "x", path: "/srv/a b") },
            { try Project(name: "x", service: "shop api") },
            { try Project(name: "x", port: 0) },
            { try Project(name: "x", port: 65536) },
            { try Project(name: "x", note: String(repeating: "注", count: 501)) },
            { try Project(name: "x", note: "a\tb") },
            { try Project(name: "x", updated: -1) },
        ]
        for (i, make) in bad.enumerated() { XCTAssertThrowsError(try make(), "case \(i)") }
    }

    func testSecretShapesAreRefusedWithoutEcho() throws {
        let secrets = [
            "-----BEGIN OPENSSH PRIVATE KEY-----", "key sk-fixtureFIXTUREfixture1234", "ghp_fixturefixturefixturefixture12",
            "AKIAFIXTUREFIXTURE12", "password=hunter2-fixture", "API_KEY: fixture", "数据库密码：fixture", "token = abc",
            "https://deploy:fixture@example.net/", "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8",
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJmaXh0dXJlIn0",
        ]
        for secret in secrets {
            XCTAssertThrowsError(try Project(name: "x", note: secret), secret) { error in
                XCTAssertEqual(error as? NokeyError, .invalidServer)
                XCTAssertFalse(String(describing: error).contains(secret))
            }
        }
        XCTAssertThrowsError(try Project(name: "sk-fixtureFIXTUREfixture1234"))
        XCTAssertThrowsError(try Project(name: "x", service: "ghp_fixturefixturefixturefixture12"))
        // Ordinary business text, paths and names pass.
        for fine in ["处理下单与支付回调，凌晨 3 点自动备份", "token 刷新失败时先看日志", "/srv/shop-api-production-blue-green/releases/current"] {
            XCTAssertNoThrow(try Project(name: "x", note: fine), fine)
        }
        XCTAssertNoThrow(try Project(name: "x", path: "/srv/shop-api-production-blue-green/releases/current"))
    }

    func testPageInputIsStrict() throws {
        let good: [Any] = [["name": "云店 API", "env": "prod", "path": "/srv/shop", "service": "shop-api", "port": 8080, "note": "下单"]]
        XCTAssertEqual(try Project.list(from: good), [try shop(note: "下单")])
        XCTAssertEqual(try Project.list(from: [["name": "x", "port": NSNull(), "note": NSNull()]]).first?.port, nil)
        let bad: [Any?] = [
            nil, "[]", [["env": "prod"]], [["name": "x", "host": "web.example.net"]], [["name": "x", "updated": 1]],
            [["name": "x", "port": "8080"]], [["name": "x", "port": 80.5]], [["name": "x", "port": true]],
            [["name": 7]], [["name": "x"], ["name": "X"]], [["name": "x"], ["name": "x", "env": "other"]],
            Array(repeating: ["name": "x"] as [String: Any], count: 33),
        ]
        for (i, value) in bad.enumerated() { XCTAssertThrowsError(try Project.list(from: value), "case \(i)") }
        // Same name in another environment, or on another host, is a different record.
        XCTAssertEqual(try Project.list(from: [["name": "x", "env": "prod"], ["name": "x", "env": "测试"]]).count, 2)
        XCTAssertEqual(try Project.list(from: (0..<32).map { ["name": "p\($0)"] }).count, 32)
    }

    /// A vault from 0.3.0 has no projects key: it opens, digests and lists exactly as before.
    func testOldVaultAndRoundTrip() throws {
        _ = try Vault(folder: folder, password: password, create: true)
        let old = #"[{"handle":"kv://ssh/web","secret":"","allowed":false,"server":{"host":"web.example.net","port":22,"user":"deploy"}},{"handle":"kv://deepseek/dev","secret":"fixture-old-secret-123","allowed":true,"rank":1}]"#
        try Vault.writeRaw(Data(old.utf8), folder: folder, password: password)
        let v = try Vault(folder: folder, password: password)
        XCTAssertTrue(try v.list().allSatisfy { $0.projects == nil })
        // Statistics from another session still do not conflict with an old-format vault.
        try Vault(folder: folder, password: password).record(Handle("kv://deepseek/dev"), .human)
        let h = try Handle("kv://ssh/web")
        v.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        try v.setProjects(h, [try shop(), try shop("test"), try Project(name: "帮助中心", env: "prod", path: "/srv/help", port: 3000)])
        let reopened = try Vault(folder: folder, password: password)
        let saved = try projects(reopened, h.raw)
        XCTAssertEqual(saved.map(\.name), ["云店 API", "云店 API", "帮助中心"])
        XCTAssertTrue(saved.allSatisfy { $0.updated == 1_800_000_000 })
        XCTAssertEqual(try reopened.list().first { $0.handle == h.raw }?.server?.host, "web.example.net")
        XCTAssertNil(try reopened.list().first { $0.handle == "kv://deepseek/dev" }?.projects)
        // Only records whose content changed get a new time.
        reopened.clock = { Date(timeIntervalSince1970: 1_800_100_000) }
        try reopened.setProjects(h, [try shop(note: "下单、退款与支付回调"), try shop("test"), saved[2]])
        let stamps = try projects(reopened, h.raw).map(\.updated)
        XCTAssertEqual(stamps, [1_800_100_000, 1_800_000_000, 1_800_000_000])
        // Clearing the list removes the key again.
        try reopened.setProjects(h, [])
        XCTAssertNil(try reopened.list().first { $0.handle == h.raw }?.projects)
    }

    func testOnlySSHAndNothingElseChanges() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let key = try Handle("kv://deepseek/dev")
        try v.save(key, secret: "fixture-deepseek-key-1")
        try v.setAgentAccess(key, allowed: true)
        XCTAssertThrowsError(try v.setProjects(key, [try shop()]))
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/b"), secret: "fixture-deepseek-key-2", projects: [try shop()]))
        XCTAssertThrowsError(try v.setProjects(Handle("kv://ssh/missing"), [try shop()]))
        let h = try Handle("kv://ssh/web")
        try v.save(h, secret: "a long login passphrase", server: web, projects: [try Project(name: "云店 API")])
        XCTAssertEqual(try projects(v, h.raw).map(\.name), ["云店 API"])
        XCTAssertNotNil(try projects(v, h.raw).first?.updated)
        try v.setOrder([h.raw, key.raw])
        try v.record(h, .human)
        let before = try v.list()
        try v.setProjects(h, [try shop(), try shop("staging")])
        let after = try v.list()
        for (a, b) in zip(before, after) {
            XCTAssertEqual(a.handle, b.handle)
            XCTAssertEqual(a.server, b.server)
            XCTAssertEqual(a.allowed, b.allowed)
            XCTAssertEqual(a.rank, b.rank)
            XCTAssertEqual(a.usage, b.usage)
            XCTAssertEqual(a.stored, b.stored)
            XCTAssertEqual(a.ident, b.ident)
        }
        XCTAssertEqual(try projects(v, h.raw).count, 2)
        // Replacing the login, clearing statistics and reopening keep the projects.
        try v.save(h, secret: "another long login passphrase", replacing: true)
        try v.clearUsage(h)
        try v.clearUsage()
        XCTAssertEqual(try projects(Vault(folder: folder, password: password), h.raw).count, 2)
        XCTAssertThrowsError(try v.setProjects(h, (0..<33).map { try! Project(name: "p\($0)") }))
        // Removing the host removes its projects with it.
        try v.remove(h)
        XCTAssertFalse(try v.list().contains { $0.handle == h.raw })
        XCTAssertThrowsError(try v.setProjects(h, [try shop()]))
    }

    func testStoredSecretsNeverEnterProjects() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://ssh/web")
        let login = "fixture login passphrase 42"
        try v.save(h, secret: login, server: web)
        try v.save(Handle("kv://deepseek/dev"), secret: "fixture-deepseek-key-9")
        XCTAssertThrowsError(try v.setProjects(h, [try Project(name: "x", note: "登录用 " + login)]))
        XCTAssertThrowsError(try v.setProjects(h, [try Project(name: "x", note: "备用 fixture-deepseek-key-9")]))
        let pem = fakeKeyFile("AAAAfixtureLINEfixtureLINEfixture")
        try v.save(Handle("kv://ssh/key"), secret: pem, server: web)
        XCTAssertThrowsError(try v.setProjects(h, [try Project(name: "x", note: "见 AAAAfixtureLINEfixtureLINEfixture")]))
        // Saving a secret that already appears in a note is refused too.
        let later = "fixture-later-" + UUID().uuidString.prefix(8)
        try v.setProjects(h, [try Project(name: "x", note: "旧备注 " + later)])
        XCTAssertThrowsError(try v.save(Handle("kv://deepseek/late"), secret: later)) { error in
            XCTAssertEqual(error as? NokeyError, .invalidKey)
        }
    }

    func testConflictsAndPrivacy() throws {
        let ui = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://ssh/web")
        try ui.save(h, secret: "", server: web)
        // A project change made elsewhere is a conflict for this session, like any other edit.
        try Vault(folder: folder, password: password).setProjects(h, [try shop()])
        XCTAssertThrowsError(try ui.setProjects(h, [try shop("test")])) { XCTAssertEqual($0 as? NokeyError, .conflict) }
        let fresh = try Vault(folder: folder, password: password)
        // Statistics written by another process (an approved MCP check) still do not conflict.
        try Vault(folder: folder, password: password).record(h, .human)
        XCTAssertNoThrow(try fresh.setProjects(h, [try shop(), try shop("test")]))
        // Encrypted at rest: no project text in the file.
        let bytes = try Data(contentsOf: file)
        for marker in ["云店", "shop-api", "/srv/shop", "支付回调", "8080"] {
            XCTAssertNil(bytes.range(of: Data(marker.utf8)), marker)
        }
    }
}

/// The plaintext layout inside the unchanged AES-GCM envelope.
final class ProjectFormatTests: XCTestCase {
    private let password = "demo vault passphrase \(UUID())"
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
    private func clear() throws -> Any {
        let bytes = try Data(contentsOf: folder.appendingPathComponent("keys.vault"))
        let n = Data("KeyCarta:v1:PBKDF2-SHA256:600000:AES256-GCM\n".utf8).count + 16
        XCTAssertTrue(bytes.starts(with: Data("KeyCarta:v1:".utf8)))  // same header, salt and algorithm
        let v = try Vault(folder: folder, password: password)
        return try v.withKey { key in
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(n))
            return try JSONSerialization.jsonObject(with: AES.GCM.open(box, using: key, authenticating: bytes.prefix(n)))
        }
    }

    func testArrayUntilProjectsThenVersionedThenArrayAgain() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://ssh/web")
        try v.save(h, secret: "", server: Server(host: "web.example.net", user: "deploy"))
        XCTAssertTrue(try clear() is [Any])  // what 0.3.0 reads
        try v.setProjects(h, [try Project(name: "云店 API", env: "prod")])
        let boxed = try XCTUnwrap(try clear() as? [String: Any])
        XCTAssertEqual(boxed["format"] as? Int, 2)
        XCTAssertEqual((boxed["items"] as? [Any])?.count, 1)
        XCTAssertEqual(try Vault(folder: folder, password: password).list().first?.projects?.count, 1)
        // Statistics and other edits keep the versioned layout while projects exist.
        try v.record(h, .human)
        XCTAssertNotNil(try clear() as? [String: Any])
        // Removing the last project writes the plain array again.
        try v.setProjects(h, [])
        XCTAssertTrue(try clear() is [Any])
    }

    func testUnknownOrBrokenLayoutsAreRefused() throws {
        _ = try Vault(folder: folder, password: password, create: true)
        let item = #"{"handle":"kv://ssh/web","secret":"","allowed":false,"server":{"host":"web.example.net","port":22,"user":"deploy"},"projects":[{"name":"x","env":"prod"}]}"#
        try Vault.writeRaw(Data(#"{"format":2,"items":[\#(item)]}"#.utf8), folder: folder, password: password)
        XCTAssertEqual(try Vault(folder: folder, password: password).list().first?.projects?.first?.name, "x")
        try Vault.writeRaw(Data(#"{"format":3,"items":[\#(item)]}"#.utf8), folder: folder, password: password)
        XCTAssertThrowsError(try Vault(folder: folder, password: password)) { XCTAssertEqual($0 as? NokeyError, .damaged) }
        try Vault.writeRaw(Data(#"{"items":[]}"#.utf8), folder: folder, password: password)
        XCTAssertThrowsError(try Vault(folder: folder, password: password))
        // A project that fails the rules does not open silently either.
        let bad = item.replacingOccurrences(of: #""env":"prod""#, with: #""env":"prod","note":"password=fixture""#)
        try Vault.writeRaw(Data(#"{"format":2,"items":[\#(bad)]}"#.utf8), folder: folder, password: password)
        XCTAssertThrowsError(try Vault(folder: folder, password: password))
        // Wrong passphrase still reads as locked, never as a format problem.
        try Vault.writeRaw(Data(#"[]"#.utf8), folder: folder, password: password)
        XCTAssertThrowsError(try Vault(folder: folder, password: "another passphrase 123")) { XCTAssertEqual($0 as? NokeyError, .locked) }
    }

    /// What a 0.3.0 build does: decode the plaintext as a plain array of records.
    func testOlderBuildsCannotDecodeAVaultWithProjects() throws {
        let v = try Vault(folder: folder, password: password, create: true)
        let h = try Handle("kv://ssh/web")
        try v.save(h, secret: "", server: Server(host: "web.example.net", user: "deploy"))
        try v.setProjects(h, [try Project(name: "云店 API")])
        let plain = try JSONSerialization.data(withJSONObject: try clear())
        struct OldRecord: Decodable { let handle: String }
        XCTAssertThrowsError(try JSONDecoder().decode([OldRecord].self, from: plain))
    }
}

/// A clearly fake key file built at run time, so the source holds no key-shaped literal.
func fakeKeyFile(_ body: String, newline: String = "\n") -> String {
    let label = ["OPENSSH", "PRIVATE", "KEY"].joined(separator: " ")
    return "-----BEGIN \(label)-----" + newline + body + newline + "-----END \(label)-----\n"
}
