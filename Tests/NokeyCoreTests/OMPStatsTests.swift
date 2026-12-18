import Foundation
import XCTest

@testable import NokeyCore

final class OMPStatsTests: XCTestCase {
    /// Synthetic snapshot shaped like OMP 19.8.1 `omp stats --json`. Every value is made up.
    static let sample = #"""
    {"overall":{"totalRequests":25,"failedRequests":3,"firstTimestamp":1797000000000},
     "byModel":[
      {"model":"PRIVATE-MODEL-A","provider":"siliconflow-cn","totalRequests":8,"successfulRequests":6,"failedRequests":2,"totalCost":1.5,"firstTimestamp":1797000000000},
      {"model":"opencode-model","provider":"opencode-go","totalRequests":6,"successfulRequests":6,"failedRequests":0},
      {"model":"PRIVATE-MODEL-B","provider":"siliconflow-cn","totalRequests":5,"successfulRequests":5,"failedRequests":0},
      {"model":"intl","provider":"siliconflow","totalRequests":3,"successfulRequests":3,"failedRequests":0},
      {"model":"chat","provider":"deepseek","totalRequests":2,"successfulRequests":1,"failedRequests":1},
      {"model":"x","provider":"my-own-unknown-provider","totalRequests":1,"successfulRequests":1,"failedRequests":0}],
     "byFolder":[{"folder":"/Users/PRIVATE-HOME/project","totalRequests":25}],
     "modelSeries":[{"timestamp":1797000000000,"model":"PRIVATE-MODEL-A","provider":"siliconflow-cn","requests":8}]}
    """#

    func testAggregatesByOMPIdAndMapsThroughCatalog() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let snap = try OMPSnapshot.parse(Data(Self.sample.utf8), now: now)
        XCTAssertEqual(snap.rows.map(\.omp), ["siliconflow-cn", "opencode-go", "siliconflow", "deepseek"])
        // OMP's siliconflow-cn is the China site (catalog `siliconflow`); OMP's siliconflow is the overseas site.
        XCTAssertEqual(snap.rows.map(\.provider), ["siliconflow", "opencode-go", "siliconflow-intl", "deepseek"])
        XCTAssertEqual(snap.rows.map(\.requests), [13, 6, 3, 2])
        XCTAssertEqual(snap.rows.map(\.failed), [2, 0, 0, 1])
        XCTAssertEqual(snap.rows.map(\.successful), [11, 6, 3, 1])
        XCTAssertEqual(snap.ignored, 1)
        XCTAssertEqual(snap.imported, 1_797_000_000)
        let kept = String(decoding: try JSONEncoder().encode(snap), as: UTF8.self)
        for secret in ["PRIVATE", "model", "folder", "Users", "Cost", "1797000000000", "my-own-unknown-provider"] {
            XCTAssertFalse(kept.contains(secret), secret)
        }
    }

    func testEveryOwnerComesFromTheCatalogOMPField() {
        XCTAssertEqual(Set(OMPSnapshot.owners.keys), CatalogTests.omp1981)
        XCTAssertEqual(OMPSnapshot.owners["google"], "gemini")
        XCTAssertEqual(OMPSnapshot.owners["gitlab-duo-agent"], "gitlab-duo")
        XCTAssertNil(OMPSnapshot.owners["siliconflow-intl"])  // a catalog id, not an OMP id
        XCTAssertNil(OMPSnapshot.owners["llama-cpp"])  // extra local engine, not an OMP provider
    }

    func testRejectsMalformedOrHostileInput() throws {
        func entry(_ provider: String, _ total: String, _ ok: String, _ failed: String) -> String {
            #"{"byModel":[{"provider":"\#(provider)","totalRequests":\#(total),"successfulRequests":\#(ok),"failedRequests":\#(failed)}]}"#
        }
        for bad in [
            "", "[]", "{}", #"{"byModel":{}}"#, "not json", #"{"byModel":[{"provider":"deepseek"}]}"#,
            entry("deepseek", "-1", "0", "0"), entry("deepseek", "2", "3", "0"), entry("deepseek", "2", "0", "3"),
            entry("deepseek", "3", "1", "1"), entry("deepseek", "2", "2", "1"),
            entry("deepseek", "1.5", "1", "0"), entry("deepseek", "\"3\"", "3", "0"), entry("deepseek", "true", "1", "0"),
            entry("deepseek", "1000000001", "0", "0"), entry("deepseek", "99999999999999999999", "0", "0"),
        ] {
            XCTAssertThrowsError(try OMPSnapshot.parse(Data(bad.utf8)), bad)
        }
        let many = "{\"byModel\":[" + Array(repeating: #"{"provider":"deepseek","totalRequests":1,"successfulRequests":1,"failedRequests":0}"#, count: OMPSnapshot.maxEntries + 1).joined(separator: ",") + "]}"
        XCTAssertThrowsError(try OMPSnapshot.parse(Data(many.utf8)))
        XCTAssertThrowsError(try OMPSnapshot.parse(Data(repeating: 32, count: OMPSnapshot.maxBytes + 1)))
        // Large but valid counts are summed without overflow up to the cap.
        let big = "{\"byModel\":[" + Array(repeating: #"{"provider":"deepseek","totalRequests":1000000000,"successfulRequests":999999999,"failedRequests":1}"#, count: 3).joined(separator: ",") + "]}"
        XCTAssertEqual(try OMPSnapshot.parse(Data(big.utf8)).rows.first?.requests, 3_000_000_000)
        // An empty or zero-only snapshot is valid and has no rows.
        XCTAssertEqual(try OMPSnapshot.parse(Data(#"{"byModel":[]}"#.utf8)).rows, [])
        XCTAssertEqual(try OMPSnapshot.parse(Data(entry("deepseek", "0", "0", "0").utf8)).rows, [])
    }

    func testReadsOnlyRegularCappedFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("snapshot.json")
        try Data(Self.sample.utf8).write(to: file)
        XCTAssertEqual(try OMPSnapshot.read(file).rows.count, 4)
        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        for bad in [link, folder, folder.appendingPathComponent("missing.json")] {
            XCTAssertThrowsError(try OMPSnapshot.read(bad)) { XCTAssertEqual($0 as? NokeyError, .invalidSnapshot) }
        }
        let locked = folder.appendingPathComponent("locked.json")
        try Data(Self.sample.utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        XCTAssertThrowsError(try OMPSnapshot.read(locked)) { XCTAssertEqual($0 as? NokeyError, .invalidSnapshot) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)
        let garbage = folder.appendingPathComponent("garbage.json")
        try Data("{".utf8).write(to: garbage)
        XCTAssertThrowsError(try OMPSnapshot.read(garbage)) { XCTAssertEqual($0 as? NokeyError, .invalidSnapshot) }
        let empty = folder.appendingPathComponent("empty.json")
        try Data().write(to: empty)
        XCTAssertThrowsError(try OMPSnapshot.read(empty))
        let huge = folder.appendingPathComponent("huge.json")
        try Data(repeating: 32, count: OMPSnapshot.maxBytes + 1).write(to: huge)
        XCTAssertThrowsError(try OMPSnapshot.read(huge))
        // Re-reading the same file replaces, never accumulates.
        XCTAssertEqual(try OMPSnapshot.read(file).rows.first?.requests, 13)
    }

    /// Optional: point NOKEY_OMP_FIXTURE at a synthetic export made in an empty HOME.
    func testOptionalExternalFixture() throws {
        guard let path = ProcessInfo.processInfo.environment["NOKEY_OMP_FIXTURE"] else { throw XCTSkip("no fixture") }
        let snap = try OMPSnapshot.read(URL(fileURLWithPath: path))
        XCTAssertEqual(snap.rows.map(\.omp), ["siliconflow-cn", "opencode-go", "siliconflow", "deepseek"])
        XCTAssertEqual(snap.rows.map(\.requests), [13, 6, 3, 2])
        XCTAssertEqual(snap.rows.map(\.failed), [2, 0, 0, 1])
        XCTAssertEqual(snap.ignored, 1)
    }
}
