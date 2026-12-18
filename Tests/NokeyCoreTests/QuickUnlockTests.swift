import CryptoKit
import Foundation
import XCTest

@testable import NokeyCore

/// Software stand-in for the Secure Enclave, for tests only. Each blob names a key that
/// exists only inside this object, like a key bound to one Mac.
private final class SoftwareGuard: KeyGuard {
    var available = true
    var marker: Data? = Data("enrolled fingerprints A".utf8)
    var answer: NokeyError?
    var prompts = 0
    var cancels = 0
    private var epoch = 0
    private var device: [Data: P256.KeyAgreement.PrivateKey] = [:]

    func enrollment() -> Data? { marker }
    func create() throws -> (blob: Data, publicKey: P256.KeyAgreement.PublicKey) {
        let key = P256.KeyAgreement.PrivateKey()
        let blob = Data("protected-\(UUID())".utf8)
        device[blob] = key
        return (blob, key.publicKey)
    }
    func ticket() -> Int { epoch }
    func agree(blob: Data, peer: P256.KeyAgreement.PublicKey, reason: String, ticket: Int) throws -> SharedSecret {
        guard ticket == epoch else { throw NokeyError.cancelled }  // overtaken by a lock: no sheet
        prompts += 1
        XCTAssertFalse(reason.isEmpty)
        if let answer { throw answer }
        guard let key = device[blob] else { throw NokeyError.touchIDFailed }
        return try key.sharedSecretFromKeyAgreement(with: peer)
    }
    func cancel() {
        cancels += 1
        epoch += 1
    }
}

final class QuickUnlockTests: XCTestCase {
    private let password = "demo vault passphrase \(UUID())"
    private let fixture = "fixture-key-\(UUID())"
    private var folder: URL!
    private var binding: URL { folder.appendingPathComponent(QuickUnlock.fileName) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func makeVault() throws -> Vault {
        let vault = try Vault(folder: folder, password: password, create: true)
        try vault.save(Handle("kv://deepseek/dev"), secret: fixture)
        return vault
    }

    func testEnableUnlockAndDisableKeepThePassphrase() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        XCTAssertEqual(quick.status(), .off)
        XCTAssertFalse(FileManager.default.fileExists(atPath: binding.path))  // nothing until the user turns it on
        try quick.enable(vault, reason: "开启 Touch ID 解锁")
        XCTAssertEqual(keyGuard.prompts, 1)  // the protected key proved itself once before anything was written
        XCTAssertEqual(quick.status(), .on)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: binding.path)[.posixPermissions] as? Int, 0o600)
        let bytes = try Data(contentsOf: binding)
        let raw = vault.withKey { key in key.withUnsafeBytes { Data($0) } }
        for secret in [Data(password.utf8), Data(fixture.utf8), raw, raw.base64EncodedData()] {
            XCTAssertNil(bytes.range(of: secret), "the binding never holds the passphrase, a secret or the plain key")
        }
        let opened = try quick.unlock(reason: "解锁 nokey")
        XCTAssertEqual(try opened.list().map(\.handle), ["kv://deepseek/dev"])
        XCTAssertEqual(keyGuard.prompts, 2)
        try quick.disable()
        XCTAssertFalse(FileManager.default.fileExists(atPath: binding.path))
        XCTAssertEqual(quick.status(), .off)
        XCTAssertThrowsError(try quick.unlock(reason: "解锁 nokey")) { XCTAssertEqual($0 as? NokeyError, .touchIDInvalid) }
        XCTAssertEqual(try Vault(folder: folder, password: password).list().count, 1)  // the passphrase always works
        try quick.disable()  // removing twice is harmless
    }

    func testCancelAndFailureLeaveEverythingInPlace() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        try quick.enable(vault, reason: "开启")
        let before = try Data(contentsOf: binding)
        for answer in [NokeyError.cancelled, .touchIDFailed] {
            keyGuard.answer = answer
            XCTAssertThrowsError(try quick.unlock(reason: "解锁")) { XCTAssertEqual($0 as? NokeyError, answer) }
            XCTAssertEqual(quick.status(), .on)
            XCTAssertEqual(try Data(contentsOf: binding), before)
        }
        // A lock that overtakes an attempt refuses its old ticket before any sheet appears.
        keyGuard.answer = nil
        let stale = quick.ticket()
        quick.cancel()
        XCTAssertEqual(keyGuard.cancels, 1)
        let prompts = keyGuard.prompts
        XCTAssertThrowsError(try quick.unlock(reason: "解锁", ticket: stale)) { XCTAssertEqual($0 as? NokeyError, .cancelled) }
        XCTAssertEqual(keyGuard.prompts, prompts)
        let prepared = try quick.prepare(vault, reason: "开启", ticket: quick.ticket())
        quick.cancel()
        XCTAssertThrowsError(try quick.prepare(vault, reason: "开启", ticket: stale))
        XCTAssertEqual(try Data(contentsOf: binding), before, "preparing writes nothing")
        try quick.save(prepared)
        XCTAssertNotEqual(try Data(contentsOf: binding), before)
        XCTAssertNoThrow(try quick.unlock(reason: "解锁"))
    }

    func testEnableWritesNothingUnlessTheProtectedKeyAnswers() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        keyGuard.answer = .cancelled
        XCTAssertThrowsError(try quick.enable(vault, reason: "开启"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: binding.path))
        keyGuard.answer = nil
        try quick.enable(vault, reason: "开启")
        let before = try Data(contentsOf: binding)
        keyGuard.answer = .touchIDFailed  // a failed re-enable keeps the working binding
        XCTAssertThrowsError(try quick.enable(vault, reason: "开启"))
        XCTAssertEqual(try Data(contentsOf: binding), before)
        keyGuard.answer = nil
        XCTAssertNoThrow(try quick.unlock(reason: "解锁"))
        // Another vault's session can never bind this folder.
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let other = try Vault(folder: elsewhere, password: password, create: true)
        XCTAssertThrowsError(try quick.enable(other, reason: "开启")) { XCTAssertEqual($0 as? NokeyError, .conflict) }
    }

    func testChangedFingerprintsOrReplacedVaultInvalidateWithoutDeleting() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        try quick.enable(vault, reason: "开启")
        keyGuard.marker = Data("enrolled fingerprints B".utf8)
        XCTAssertEqual(quick.status(), .invalid)
        let prompts = keyGuard.prompts
        XCTAssertThrowsError(try quick.unlock(reason: "解锁")) { XCTAssertEqual($0 as? NokeyError, .touchIDInvalid) }
        XCTAssertEqual(keyGuard.prompts, prompts, "no sheet for a binding that cannot work")
        keyGuard.marker = Data("enrolled fingerprints A".utf8)
        XCTAssertEqual(quick.status(), .on)
        // A different vault file in the same place (a restored or foreign file) does not open.
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        _ = try Vault(folder: elsewhere, password: password, create: true)
        let vaultFile = folder.appendingPathComponent("keys.vault")
        try FileManager.default.removeItem(at: vaultFile)
        try FileManager.default.copyItem(at: elsewhere.appendingPathComponent("keys.vault"), to: vaultFile)
        XCTAssertEqual(quick.status(), .invalid)
        XCTAssertThrowsError(try quick.unlock(reason: "解锁")) { XCTAssertEqual($0 as? NokeyError, .touchIDInvalid) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: binding.path), "never deleted on its own")
        XCTAssertNoThrow(try Vault(folder: folder, password: password))
    }

    func testUnavailableHardwareAndPausedBinding() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        keyGuard.available = false
        XCTAssertEqual(quick.status(), .unavailable)
        XCTAssertThrowsError(try quick.enable(vault, reason: "开启")) { XCTAssertEqual($0 as? NokeyError, .unsupported) }
        keyGuard.available = true
        try quick.enable(vault, reason: "开启")
        keyGuard.available = false  // for example a closed lid without a Touch ID keyboard
        XCTAssertEqual(quick.status(), .paused)
        XCTAssertThrowsError(try quick.unlock(reason: "解锁")) { XCTAssertEqual($0 as? NokeyError, .unsupported) }
        keyGuard.available = true
        XCTAssertEqual(quick.status(), .on)
    }

    func testMaliciousOrDamagedBindingFiles() throws {
        let vault = try makeVault()
        let keyGuard = SoftwareGuard()
        let quick = QuickUnlock(folder: folder, guard: keyGuard)
        try quick.enable(vault, reason: "开启")
        let good = try Data(contentsOf: binding)
        func plant(_ bytes: Data, mode: Int = 0o600) throws {
            try? FileManager.default.removeItem(at: binding)
            try bytes.write(to: binding)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: binding.path)
        }
        var record = try JSONSerialization.jsonObject(with: good) as! [String: Any]
        record["box"] = Data(count: 60).base64EncodedString()
        let cases: [(String, () throws -> Void)] = [
            ("garbage", { try plant(Data("not json".utf8)) }),
            ("oversized", { try plant(Data(count: QuickUnlock.limit + 1)) }),
            ("readable by others", { try plant(good, mode: 0o644) }),
            ("forged box", { try plant(try JSONSerialization.data(withJSONObject: record)) }),
            ("symlink", {
                try? FileManager.default.removeItem(at: self.binding)
                let target = self.folder.appendingPathComponent("elsewhere")
                try good.write(to: target)
                try FileManager.default.createSymbolicLink(at: self.binding, withDestinationURL: target)
            }),
        ]
        for (name, setUp) in cases {
            try setUp()
            XCTAssertThrowsError(try quick.unlock(reason: "解锁"), name) {
                XCTAssertEqual($0 as? NokeyError, .touchIDInvalid, name)
            }
            // Damaged or unreadable bindings show as invalid (never as "never turned on") so the
            // user can remove or replace them. A forged box only shows when the key is used.
            XCTAssertEqual(quick.status(), name == "forged box" ? .on : .invalid, name)
            XCTAssertNoThrow(try Vault(folder: folder, password: password), name)
            XCTAssertNoThrow(try quick.disable(), name)  // the user can always remove it
            XCTAssertEqual(quick.status(), .off, name)
        }
    }

    func testPassphraseConfirmationAndKeyOpening() throws {
        let vault = try makeVault()
        XCTAssertTrue(vault.confirms(password))
        XCTAssertFalse(vault.confirms(password + "x"))
        XCTAssertFalse(vault.confirms(""))
        XCTAssertThrowsError(try Vault(folder: folder, key: SymmetricKey(size: .bits256))) {
            XCTAssertEqual($0 as? NokeyError, .locked)
        }
        let same = try vault.withKey { try Vault(folder: folder, key: $0) }
        XCTAssertEqual(try same.list().count, 1)
    }
}

final class LockPolicyTests: XCTestCase {
    // Seconds on a monotonic clock, like system uptime.
    private let t0: TimeInterval = 1000
    private func at(_ s: TimeInterval) -> TimeInterval { t0 + s }

    func testDefaultsAndChoices() {
        let policy = LockPolicy(idle: 42, away: 7, now: t0)
        XCTAssertEqual(policy.idle, 300)
        XCTAssertEqual(policy.away, 60)
        XCTAssertNil(policy.deadline())  // nothing to lock while locked
    }

    func testIdleLocksAndOnlyRealInputResets() {
        var p = LockPolicy(idle: 60, away: 60, now: t0)
        XCTAssertEqual(p.unlock(at: t0), [])
        XCTAssertEqual(p.tick(at: at(59)), [])
        XCTAssertEqual(p.input(at: at(50)), [])
        XCTAssertEqual(p.deadline(), at(110))
        XCTAssertEqual(p.tick(at: at(109)), [])
        XCTAssertEqual(p.tick(at: at(110)), [.lock(.idle)])
        XCTAssertFalse(p.unlocked)
        XCTAssertEqual(p.tick(at: at(999)), [])
    }

    func testLateInputNeverExtendsAPassedDeadline() {
        var p = LockPolicy(idle: 60, away: 60, now: t0)
        _ = p.unlock(at: t0)
        // The timer was late (a busy main thread); the next click must lock, not extend.
        XCTAssertEqual(p.input(at: at(61)), [.lock(.idle)])
        XCTAssertEqual(p.input(at: at(62)), [])
    }

    func testSwitchingAwayCoversThenLocksAfterGrace() {
        var p = LockPolicy(idle: 300, away: 60, now: t0)
        _ = p.unlock(at: t0)
        XCTAssertEqual(p.resignActive(at: at(10)), [.cover])
        XCTAssertEqual(p.input(at: at(30)), [])  // nothing from elsewhere moves the clock
        XCTAssertEqual(p.deadline(), at(70))
        XCTAssertEqual(p.becomeActive(at: at(40)), [.uncover])
        XCTAssertTrue(p.unlocked)
        XCTAssertEqual(p.resignActive(at: at(100)), [.cover])
        XCTAssertEqual(p.tick(at: at(160)), [.lock(.away)])
        XCTAssertEqual(p.becomeActive(at: at(200)), [.uncover])  // the app shows the lock page before uncovering
    }

    func testComingBackChecksDeadlinesFirst() {
        var p = LockPolicy(idle: 300, away: 60, now: t0)
        _ = p.unlock(at: t0)
        _ = p.resignActive(at: at(10))
        // The timer never fired: returning still locks before anything is shown.
        XCTAssertEqual(p.becomeActive(at: at(500)), [.lock(.away), .uncover])
        var q = LockPolicy(idle: 60, away: 60, now: t0)
        _ = q.unlock(at: t0)
        XCTAssertEqual(q.becomeActive(at: at(61)), [.lock(.idle)])
    }

    func testImmediateAwayAndHardEvents() {
        var p = LockPolicy(idle: 300, away: 0, now: t0)
        _ = p.unlock(at: t0)
        XCTAssertEqual(p.resignActive(at: at(1)), [.cover, .lock(.away)])
        _ = p.unlock(at: at(2))
        XCTAssertEqual(p.hardLock(.minimized), [.cover, .lock(.minimized)])  // covered before the Dock snapshot
        _ = p.unlock(at: at(3))
        XCTAssertEqual(p.hardLock(.screen), [.cover, .lock(.screen)])  // covered before WebKit redraws
        XCTAssertEqual(p.hardLock(.sleep), [], "already locked")
        XCTAssertEqual(p.becomeActive(at: at(4)), [.uncover])  // returning (wake, unhide, restore) uncovers
        _ = p.unlock(at: at(5))
        XCTAssertEqual(p.hardLock(.manual), [.lock(.manual)])
    }

    func testTouchIDSheetIsNotLeavingButIdleAndHardEventsStillApply() {
        var p = LockPolicy(idle: 60, away: 60, now: t0)
        _ = p.unlock(at: t0)
        p.beginAuthentication()
        XCTAssertEqual(p.resignActive(at: at(5)), [])  // the system sheet took focus
        XCTAssertEqual(p.deadline(), at(60), "the idle clock keeps running: no unlimited exposure")
        XCTAssertEqual(p.endAuthentication(at: at(20), active: true), [])
        p.beginAuthentication()
        XCTAssertEqual(p.endAuthentication(at: at(30), active: false), [.cover])  // the user left during the sheet
        XCTAssertEqual(p.tick(at: at(60)), [.lock(.idle)])
        _ = p.unlock(at: at(100))
        p.beginAuthentication()
        XCTAssertEqual(p.tick(at: at(160)), [.lock(.idle)])  // a sheet left open does not keep the vault open
        _ = p.unlock(at: at(200))
        XCTAssertTrue(p.authenticating)
        XCTAssertEqual(p.hardLock(.screen), [.cover, .lock(.screen)])
        XCTAssertEqual(p.endAuthentication(at: at(201), active: false), [])
    }

    func testExternalLockClearsAway() {
        var p = LockPolicy(idle: 300, away: 60, now: t0)
        _ = p.unlock(at: t0)
        _ = p.resignActive(at: at(1))
        p.locked()
        XCTAssertNil(p.deadline())
        XCTAssertEqual(p.becomeActive(at: at(2)), [.uncover])
    }

    func testImmediateAwayUncoversOnReturn() {
        var p = LockPolicy(idle: 300, away: 0)
        _ = p.unlock(at: at(0))
        XCTAssertEqual(p.resignActive(at: at(1)), [.cover, .lock(.away)])
        XCTAssertEqual(p.becomeActive(at: at(2)), [.uncover], "back on the lock screen without an extra click")
        XCTAssertEqual(p.becomeActive(at: at(3)), [])
        // A Touch ID sheet ends while the user is already in another app: covered and locked at once.
        _ = p.unlock(at: at(10))
        p.beginAuthentication()
        XCTAssertEqual(p.resignActive(at: at(11)), [], "the sheet itself is not leaving")
        XCTAssertEqual(p.endAuthentication(at: at(12), active: false), [.cover, .lock(.away)])
        XCTAssertEqual(p.becomeActive(at: at(13)), [.uncover])
        // With the one-minute grace the same return uncovers without locking.
        var g = LockPolicy(idle: 300, away: 60)
        _ = g.unlock(at: at(0))
        g.beginAuthentication()
        XCTAssertEqual(g.endAuthentication(at: at(1), active: false), [.cover])
        XCTAssertEqual(g.becomeActive(at: at(30)), [.uncover])
    }
}
