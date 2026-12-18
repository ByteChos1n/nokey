import AppKit
import XCTest

@testable import NokeyCore

@MainActor
final class ClipboardTests: XCTestCase {
    func testMarkerAndExpirationOnPrivatePasteboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let lease = ClipboardLease(testBoard: board)
        try lease.place("dummy content only", seconds: 0.05)
        XCTAssertEqual(board.string(forType: .string), "dummy content only")
        XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
        XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.TransientType")) == true)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(board.string(forType: .string))
    }
    func testOnlyCleansOwnItem() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let lease = ClipboardLease(testBoard: board)
        try lease.place("dummy content only")
        board.clearContents()
        board.setString("later user copy", forType: .string)
        lease.clear()
        XCTAssertEqual(board.string(forType: .string), "later user copy")
        try lease.place("another dummy")
        lease.clear()
        XCTAssertNil(board.string(forType: .string))
    }
}
