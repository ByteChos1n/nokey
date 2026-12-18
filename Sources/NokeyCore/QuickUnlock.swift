import CryptoKit
import Darwin
import Foundation
import LocalAuthentication

/// The protected half of Touch ID quick unlock: a P-256 key-agreement key whose private
/// part only the Secure Enclave of this Mac can use, and only after a fingerprint of the
/// currently enrolled set. The app uses `SecureEnclaveGuard`; tests use a software stand-in.
public protocol KeyGuard: AnyObject {
    /// Capability only. Never prompts.
    var available: Bool { get }
    /// An opaque marker of the enrolled fingerprints, or nil when unknown. Never prompts.
    func enrollment() -> Data?
    /// A new protected key. Creating it never prompts.
    func create() throws -> (blob: Data, publicKey: P256.KeyAgreement.PublicKey)
    /// Uses the protected key: shows the system Touch ID sheet. Each call uses a new
    /// authentication context, and the device password never stands in for a fingerprint.
    /// A `ticket` older than the last `cancel()` is refused before any sheet appears.
    func agree(blob: Data, peer: P256.KeyAgreement.PublicKey, reason: String, ticket: Int) throws -> SharedSecret
    /// The current ticket. Taken on the main thread before work moves to the background.
    func ticket() -> Int
    /// Ends a sheet in progress and refuses every ticket issued before, for example on lock.
    func cancel()
}

public final class SecureEnclaveGuard: KeyGuard, @unchecked Sendable {
    private let lock = NSLock()
    private var context: LAContext?
    private var epoch = 0

    public init() {}

    public var available: Bool {
        guard SecureEnclave.isAvailable else { return false }
        let probe = LAContext()
        defer { probe.invalidate() }
        return probe.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            && probe.biometryType == .touchID
    }

    public func enrollment() -> Data? {
        let probe = LAContext()
        defer { probe.invalidate() }
        guard probe.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        return probe.evaluatedPolicyDomainState
    }

    public func create() throws -> (blob: Data, publicKey: P256.KeyAgreement.PublicKey) {
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else {
            error?.release()
            throw NokeyError.unsupported
        }
        do {
            let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
            return (key.dataRepresentation, key.publicKey)
        } catch { throw NokeyError.unsupported }
    }

    public func ticket() -> Int { lock.withLock { epoch } }

    public func agree(blob: Data, peer: P256.KeyAgreement.PublicKey, reason: String, ticket: Int) throws -> SharedSecret {
        let sheet = LAContext()
        sheet.localizedReason = reason
        // No system fallback button: the lock screen always offers the passphrase itself.
        sheet.localizedFallbackTitle = ""
        let current = lock.withLock { () -> Bool in
            guard ticket == epoch else { return false }
            context?.invalidate()
            context = sheet
            return true
        }
        guard current else {
            sheet.invalidate()
            throw NokeyError.cancelled
        }
        defer {
            lock.withLock { if context === sheet { context = nil } }
            sheet.invalidate()
        }
        do {
            let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: blob, authenticationContext: sheet)
            return try key.sharedSecretFromKeyAgreement(with: peer)
        } catch { throw Self.classify(error) }
    }

    public func cancel() {
        lock.withLock {
            epoch += 1
            context?.invalidate()
        }
    }

    /// Cancel, fallback and app cancel stay quiet; everything else is a failed attempt.
    static func classify(_ error: Error) -> NokeyError {
        var current: NSError? = error as NSError
        while let e = current {
            if e.domain == LAErrorDomain {
                switch LAError.Code(rawValue: e.code) {
                case .userCancel, .userFallback, .appCancel, .systemCancel, .notInteractive: return .cancelled
                case .biometryLockout, .biometryNotEnrolled, .biometryNotAvailable: return .touchIDInvalid
                default: return .touchIDFailed
                }
            }
            if e.domain == NSOSStatusErrorDomain, e.code == Int(errSecUserCanceled) { return .cancelled }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .touchIDFailed
    }
}

/// Touch ID quick unlock for the desktop app. The vault passphrase stays the only master
/// credential and always works. What is stored, in `touchid.v1` beside the vault, is the
/// vault's derived key sealed with a key that only the Secure Enclave can re-create after a
/// fingerprint. The passphrase and the plain key are never written anywhere.
public struct QuickUnlock {
    public enum Status: String { case unavailable, off, on, paused, invalid }

    public static let fileName = "touchid.v1"
    static let limit = 16 * 1024
    private static let info = Data("nokey touchid v1".utf8)

    private struct Record: Codable {
        let v: Int
        let salt: Data
        let enrollment: Data?
        let key: Data
        let peer: Data
        let box: Data
    }

    private let folder: URL
    private let keyGuard: KeyGuard

    public init(folder: URL = Vault.defaultFolder, guard keyGuard: KeyGuard = SecureEnclaveGuard()) {
        self.folder = folder
        self.keyGuard = keyGuard
    }

    /// Non-interactive. `paused`: a binding exists but Touch ID is not usable right now (for
    /// example a closed lid); `invalid`: fingerprints changed, the vault was replaced, or the
    /// binding file is damaged or unreadable. An invalid binding stays until the user removes
    /// or replaces it.
    public func status() -> Status {
        let available = keyGuard.available
        let record: Record
        do { record = try load() } catch NokeyError.absent {
            return available ? .off : .unavailable
        } catch { return .invalid }
        guard available else { return .paused }
        guard let salt = try? Vault.salt(in: folder), salt == record.salt else { return .invalid }
        if let stored = record.enrollment, let now = keyGuard.enrollment(), Self.hash(now) != stored { return .invalid }
        return .on
    }

    /// A binding that has proved itself with a fingerprint but is not written yet.
    public struct Prepared {
        fileprivate let bytes: Data
        fileprivate let salt: Data
    }

    /// Binds the open vault: `prepare` then `save`.
    public func enable(_ vault: Vault, reason: String) throws {
        try save(try prepare(vault, reason: reason, ticket: ticket()))
    }

    public func ticket() -> Int { keyGuard.ticket() }

    /// The caller has already confirmed the passphrase again. The new protected key must open
    /// the sealed copy once, with a real fingerprint, before anything can be written. Nothing
    /// is written here, so an attempt that a lock overtook can simply be dropped.
    public func prepare(_ vault: Vault, reason: String, ticket: Int) throws -> Prepared {
        guard vault.location.standardizedFileURL == folder.standardizedFileURL else { throw NokeyError.conflict }
        guard keyGuard.available else { throw NokeyError.unsupported }
        let (blob, publicKey) = try keyGuard.create()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let salt = vault.saltData
        let aad = Self.aad(vault.binding)
        let sealing = Self.wrapping(try ephemeral.sharedSecretFromKeyAgreement(with: publicKey), salt: salt)
        var plain = vault.withKey { key in key.withUnsafeBytes { Data($0) } }
        defer { plain.resetBytes(in: 0..<plain.count) }
        guard let box = try AES.GCM.seal(plain, using: sealing, authenticating: aad).combined else {
            throw NokeyError.storage
        }
        let proof = Self.wrapping(
            try keyGuard.agree(blob: blob, peer: ephemeral.publicKey, reason: reason, ticket: ticket), salt: salt)
        var opened = try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: proof, authenticating: aad)
        defer { opened.resetBytes(in: 0..<opened.count) }
        guard opened.count == plain.count,
            opened.withUnsafeBytes({ a in plain.withUnsafeBytes { b in timingsafe_bcmp(a.baseAddress, b.baseAddress, a.count) } }) == 0
        else { throw NokeyError.touchIDFailed }
        let record = Record(
            v: 1, salt: salt, enrollment: keyGuard.enrollment().map(Self.hash), key: blob,
            peer: ephemeral.publicKey.x963Representation, box: box)
        return Prepared(bytes: try JSONEncoder().encode(record), salt: salt)
    }

    /// Writes a prepared binding, replacing any earlier one, if the vault is still the same file.
    public func save(_ prepared: Prepared) throws {
        try Vault.coordinated(folder) {
            guard try Vault.salt(in: folder, held: true) == prepared.salt else { throw NokeyError.conflict }
            try Vault.write(prepared.bytes, to: folder, name: Self.fileName)
        }
    }

    /// Opens the vault after a fingerprint. Cancelling throws `cancelled`; a binding that no
    /// longer fits this vault or these fingerprints throws `touchIDInvalid` and is kept for the
    /// user to remove or replace. The passphrase path is unaffected either way.
    public func unlock(reason: String) throws -> Vault { try unlock(reason: reason, ticket: ticket()) }

    public func unlock(reason: String, ticket: Int) throws -> Vault {
        guard let record = try? load() else { throw NokeyError.touchIDInvalid }
        guard keyGuard.available else { throw NokeyError.unsupported }
        guard let salt = try? Vault.salt(in: folder), salt == record.salt else { throw NokeyError.touchIDInvalid }
        if let stored = record.enrollment, let now = keyGuard.enrollment(), Self.hash(now) != stored {
            throw NokeyError.touchIDInvalid
        }
        guard let peer = try? P256.KeyAgreement.PublicKey(x963Representation: record.peer) else {
            throw NokeyError.touchIDInvalid
        }
        let shared = try keyGuard.agree(blob: record.key, peer: peer, reason: reason, ticket: ticket)
        let wrapping = Self.wrapping(shared, salt: salt)
        var plain: Data
        do {
            plain = try AES.GCM.open(
                AES.GCM.SealedBox(combined: record.box), using: wrapping,
                authenticating: Self.aad(Vault.magicBinding(salt)))
        } catch { throw NokeyError.touchIDInvalid }
        defer { plain.resetBytes(in: 0..<plain.count) }
        guard plain.count == 32 else { throw NokeyError.touchIDInvalid }
        do { return try Vault(folder: folder, key: SymmetricKey(data: plain)) } catch NokeyError.locked {
            throw NokeyError.touchIDInvalid
        }
    }

    /// Removes this Mac's binding. Copies inside older backups are not affected.
    public func disable() throws {
        try Vault.coordinated(folder) {
            let path = folder.appendingPathComponent(Self.fileName).path
            guard unlink(path) == 0 || errno == ENOENT else { throw NokeyError.storage }
        }
    }

    public func cancel() { keyGuard.cancel() }

    private func load() throws -> Record {
        let bytes = try Vault.coordinated(folder) { try Vault.read(folder, name: Self.fileName, limit: Self.limit) }
        let record = try JSONDecoder().decode(Record.self, from: bytes)
        guard record.v == 1, record.salt.count == 16, record.key.count <= 4096, record.peer.count == 65,
            record.box.count == 32 + 28, record.enrollment.map({ $0.count == 32 }) ?? true
        else { throw NokeyError.damaged }
        return record
    }

    private static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    private static func aad(_ binding: Data) -> Data { Data("nokey-touchid-v1\n".utf8) + binding }
    private static func wrapping(_ secret: SharedSecret, salt: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: info, outputByteCount: 32)
    }
}
