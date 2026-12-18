import CommonCrypto
import CryptoKit
import Darwin
import Foundation

public struct Usage: Codable, Equatable {
    /// One bucket per local calendar day, `yyyy-MM-dd`, last 31 days only.
    public struct Day: Codable, Equatable {
        /// Successful manual copies of a reference, setup card or the secret.
        public var human: Int?
        /// Successful nokey read-only checks from the app.
        public var app: Int?
        /// Successful nokey read-only checks approved for an MCP agent.
        public var agent: Int?
        /// Business calls the user entered for that day. Overwritten, never added.
        public var business: Int?
        public init(human: Int? = nil, app: Int? = nil, agent: Int? = nil, business: Int? = nil) {
            self.human = human
            self.app = app
            self.agent = agent
            self.business = business
        }
        var isEmpty: Bool { human == nil && app == nil && agent == nil && business == nil }
    }
    public var days: [String: Day]
    /// Last successful manual use, seconds since 1970.
    public var last: Int?
    public init(days: [String: Day] = [:], last: Int? = nil) {
        self.days = days
        self.last = last
    }
}

public enum UsageEvent { case human, app, agent }

public struct Listing: Codable, Equatable {
    public let handle: String
    public let allowed: Bool
    public let bookmark: Bookmark?
    public let server: Server?
    public let ident: String?
    public let rank: Int?
    public let usage: Usage?
    /// Whether a secret is stored. An SSH record may hold connection data only.
    public let stored: Bool
    /// SSH records only: what runs on the host, as the user recorded it.
    public let projects: [Project]?
}

private struct Credential: Codable {
    let handle: String
    var secret: String
    var allowed: Bool
    let bookmark: Bookmark?
    var server: Server?
    var ident: String?
    var rank: Int?
    var usage: Usage?
    /// SSH records only. Optional, so a vault without it opens and digests exactly as before.
    var projects: [Project]?

    /// Everything except statistics. Another process may update counts
    /// without invalidating this session; any other change is a conflict.
    struct Core: Encodable {
        let handle, secret: String
        let allowed: Bool
        let bookmark: Bookmark?
        let server: Server?
        let ident: String?
        let rank: Int?
        let projects: [Project]?
    }
    var core: Core {
        Core(
            handle: handle, secret: secret, allowed: allowed, bookmark: bookmark, server: server, ident: ident, rank: rank,
            projects: projects)
    }
}

/// The session retains a derived key, never a plaintext registry. UI and MCP
/// have separate lifetimes. MCP must open a fresh session for every request.
public final class Vault {
    private let folder: URL
    private let salt: Data
    private let key: SymmetricKey
    private var version: SHA256.Digest
    /// Historical format name. It is authenticated data for AES-GCM, so it never
    /// follows the product name: changing it would make every existing vault unreadable.
    private static let magic = Data("KeyCarta:v1:PBKDF2-SHA256:600000:AES256-GCM\n".utf8)
    private static let maxSize = 4 * 1024 * 1024
    static let lockBudget: useconds_t = 220_000

    public static let folderName = "nokey"
    /// Folder used before the rename. A vault already there keeps working in place.
    public static let legacyFolderName = "KeyCarta"

    /// Picks the vault folder inside Application Support. Only an existing vault file
    /// counts, never an empty folder: nokey/keys.vault, then KeyCarta/keys.vault,
    /// otherwise nokey for a new vault. Nothing is copied, moved or overwritten.
    public static func folder(in support: URL) -> URL {
        let current = support.appendingPathComponent(folderName, isDirectory: true)
        let legacy = support.appendingPathComponent(legacyFolderName, isDirectory: true)
        if exists(at: current) { return current }
        if exists(at: legacy) { return legacy }
        return current
    }

    public static var defaultFolder: URL {
        folder(in: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true))
    }

    static let fileName = "keys.vault"
    private static func path(_ folder: URL) -> URL { folder.appendingPathComponent(fileName) }
    public static func exists(at folder: URL = Vault.defaultFolder) -> Bool {
        FileManager.default.fileExists(atPath: path(folder).path)
    }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        guard !password.isEmpty, password.utf8.count <= 1024 else { throw NokeyError.invalidPassword }
        var bytes = [UInt8](repeating: 0, count: 32)
        defer { bytes.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
        let status = password.withCString { p in
            salt.withUnsafeBytes { s in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), p, password.utf8.count,
                    s.bindMemory(to: UInt8.self).baseAddress!, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
            }
        }
        guard status == kCCSuccess else { throw NokeyError.storage }
        return SymmetricKey(data: bytes)
    }

    /// Plaintext layout inside the unchanged AES-GCM envelope. Without projects it stays the
    /// array every earlier version reads. Once any SSH record carries projects it becomes
    /// `{"format":2,"items":[...]}`: 0.3.0 and older cannot decode it, so they refuse to open
    /// the vault instead of rewriting it without the projects.
    private struct Versioned: Codable {
        let format: Int
        let items: [Credential]
    }
    static let currentFormat = 2

    private static func encode(_ items: [Credential]) throws -> Data {
        items.contains(where: { $0.projects != nil })
            ? try JSONEncoder().encode(Versioned(format: currentFormat, items: items))
            : try JSONEncoder().encode(items)
    }

    /// Accepts the plain array and known versions only. An unknown version is never guessed at.
    private static func decode(_ clear: Data) throws -> [Credential] {
        if clear.first(where: { ![0x20, 0x0a, 0x0d, 0x09].contains($0) }) == UInt8(ascii: "[") {
            return try JSONDecoder().decode([Credential].self, from: clear)
        }
        let box = try JSONDecoder().decode(Versioned.self, from: clear)
        guard box.format == currentFormat else { throw NokeyError.damaged }
        return box.items
    }

    private static func seal(_ items: [Credential], salt: Data, key: SymmetricKey) throws -> Data {
        let header = magic + salt
        var clear = try encode(items)
        defer { clear.resetBytes(in: 0..<clear.count) }
        let box = try AES.GCM.seal(clear, using: key, authenticating: header)
        guard let combined = box.combined, header.count + combined.count <= maxSize else {
            throw NokeyError.tooLarge
        }
        return header + combined
    }

    #if DEBUG
    /// Test support only: seals raw JSON exactly as an older build wrote it.
    static func writeRaw(_ json: Data, folder: URL, password: String) throws {
        let bytes = try coordinated(folder) { try read(folder) }
        let salt = Data(bytes.dropFirst(magic.count).prefix(16))
        let header = magic + salt
        let box = try AES.GCM.seal(json, using: try derive(password, salt: salt), authenticating: header)
        guard let combined = box.combined else { throw NokeyError.storage }
        try coordinated(folder) { try write(header + combined, to: folder) }
    }
    #endif

    private static func unseal(_ bytes: Data, key: SymmetricKey) throws -> [Credential] {
        let n = magic.count + 16
        guard bytes.starts(with: magic), bytes.count >= n + 28 else { throw NokeyError.damaged }
        do {
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(n))
            var clear = try AES.GCM.open(box, using: key, authenticating: bytes.prefix(n))
            defer { clear.resetBytes(in: 0..<clear.count) }
            return try decode(clear)
        } catch let error as NokeyError where error == .damaged {
            // Opened with the right key, but written by a newer nokey: say so instead of 「wrong passphrase」.
            throw error
        } catch { throw NokeyError.locked }
    }

    static func coordinated<T>(_ folder: URL, _ operation: () throws -> T) throws -> T {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw NokeyError.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), (info.st_mode & 0o077) == 0 else {
            throw NokeyError.storage
        }
        // Exclusive lock, bounded wait. Another process (the app, or an MCP
        // check recording a count) holds it for a few milliseconds at most.
        // Retry with short backoff instead of failing, but never block the
        // main thread for more than about 220 ms.
        var waited: useconds_t = 0
        var pause: useconds_t = 2_000
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, waited < lockBudget else { throw NokeyError.busy }
            usleep(pause)
            waited += pause
            pause = min(pause * 2, 32_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try operation()
    }

    private static func read(_ folder: URL) throws -> Data { try read(folder, name: fileName, limit: maxSize) }

    /// A regular file of this user inside the vault folder, private to them, never through a link.
    static func read(_ folder: URL, name: String, limit: Int) throws -> Data {
        let fd = open(folder.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        // A missing vault stays a storage error as before; only optional files report absence.
        guard fd >= 0 else { throw errno == ENOENT && name != fileName ? NokeyError.absent : NokeyError.storage }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(),
            info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
            info.st_mode & 0o077 == 0
        else { throw NokeyError.storage }
        guard let bytes = try file.read(upToCount: limit + 1),
            bytes.count == info.st_size
        else { throw NokeyError.damaged }
        return bytes
    }

    private static func write(_ data: Data, to folder: URL) throws { try write(data, to: folder, name: fileName) }

    static func write(_ data: Data, to folder: URL, name: String) throws {
        let url = folder.appendingPathComponent(name)
        let tmp = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw NokeyError.storage }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? file.close()
            unlink(tmp.path)
        }
        try file.write(contentsOf: data)
        try file.synchronize()
        guard rename(tmp.path, url.path) == 0 else { throw NokeyError.storage }
    }

    public init(folder: URL = Vault.defaultFolder, password: String, create: Bool = false) throws {
        self.folder = folder
        if create {
            guard password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12 else {
                throw NokeyError.invalidPassword
            }
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            var random = Data(count: 16)
            guard
                random.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) })
                    == errSecSuccess
            else { throw NokeyError.storage }
            let derived = try Self.derive(password, salt: random)
            let initial = try Self.seal([], salt: random, key: derived)
            try Self.coordinated(folder) {
                var info = stat()
                guard lstat(Self.path(folder).path, &info) != 0, errno == ENOENT else { throw NokeyError.conflict }
                try Self.write(initial, to: folder)
            }
            salt = random
            key = derived
            version = try Self.digest([])
        } else {
            let bytes = try Self.coordinated(folder) { try Self.read(folder) }
            guard bytes.count >= Self.magic.count + 16 + 28, bytes.starts(with: Self.magic) else {
                throw NokeyError.damaged
            }
            let salt = Data(bytes.dropFirst(Self.magic.count).prefix(16))
            let derived = try Self.derive(password, salt: salt)
            let items = try Self.unseal(bytes, key: derived)
            self.salt = salt
            key = derived
            version = try Self.digest(items)
        }
    }

    /// Opens the vault with a key that was unwrapped elsewhere (Touch ID). AES-GCM still
    /// authenticates every byte: a wrong key or a replaced file never opens.
    init(folder: URL, key: SymmetricKey) throws {
        self.folder = folder
        let bytes = try Self.coordinated(folder) { try Self.read(folder) }
        guard bytes.count >= Self.magic.count + 16 + 28, bytes.starts(with: Self.magic) else {
            throw NokeyError.damaged
        }
        salt = Data(bytes.dropFirst(Self.magic.count).prefix(16))
        let items = try Self.unseal(bytes, key: key)
        self.key = key
        version = try Self.digest(items)
    }

    /// The salt of the vault file on disk, read without decrypting anything.
    /// `held`: the caller already holds the folder lock.
    static func salt(in folder: URL, held: Bool = false) throws -> Data {
        let bytes = held ? try read(folder) : try coordinated(folder) { try read(folder) }
        guard bytes.count >= magic.count + 16 + 28, bytes.starts(with: magic) else { throw NokeyError.damaged }
        return Data(bytes.dropFirst(magic.count).prefix(16))
    }

    /// Format and salt of this vault: authenticated context for anything bound to it.
    var binding: Data { Self.magicBinding(salt) }
    static func magicBinding(_ salt: Data) -> Data { magic + salt }
    var location: URL { folder }
    var saltData: Data { salt }
    func withKey<T>(_ body: (SymmetricKey) throws -> T) rethrows -> T { try body(key) }

    /// Whether this passphrase derives the key of the open session. Constant-time comparison.
    public func confirms(_ password: String) -> Bool {
        guard let derived = try? Self.derive(password, salt: salt) else { return false }
        return derived.withUnsafeBytes { a in key.withUnsafeBytes { b in
            a.count == b.count && timingsafe_bcmp(a.baseAddress, b.baseAddress, a.count) == 0
        } }
    }

    /// Clock for day buckets. Tests replace it; the app uses local time.
    var clock: () -> Date = Date.init

    private static func digest(_ items: [Credential]) throws -> SHA256.Digest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(items.map(\.core))
        defer { data.resetBytes(in: 0..<data.count) }
        return SHA256.hash(data: data)
    }

    private static func tag(_ secret: String) -> Data { Data(SHA256.hash(data: Data(secret.utf8))) }

    // Must run inside `coordinated`. Statistics written by another process
    // (for example an approved MCP check) do not count as a conflict.
    private func current() throws -> [Credential] {
        let items = try Self.unseal(try Self.read(folder), key: key)
        guard try Self.digest(items) == version else { throw NokeyError.conflict }
        return items
    }

    private func commit(_ items: [Credential]) throws {
        try Self.write(try Self.seal(items, salt: salt, key: key), to: folder)
        version = try Self.digest(items)
    }

    private func change(_ edit: (inout [Credential]) throws -> Void) throws {
        try Self.coordinated(folder) {
            var entries = try current()
            try edit(&entries)
            try commit(entries)
        }
    }

    public func list() throws -> [Listing] {
        try Self.coordinated(folder) {
            let today = day(clock())
            return try current().map {
                Listing(
                    handle: $0.handle, allowed: $0.allowed, bookmark: $0.bookmark, server: $0.server,
                    ident: $0.ident, rank: $0.rank, usage: $0.usage.map { pruned($0, today: today) },
                    stored: !$0.secret.isEmpty, projects: $0.projects)
            }
        }
    }

    // MARK: Validation

    private static func validSecret(_ secret: String, for handle: Handle) -> Bool {
        let bytes = secret.utf8
        if handle.provider.kind == .server {
            if secret.isEmpty { return true }
            if secret.hasPrefix("-----BEGIN ") {
                return bytes.count <= 16384 && secret.contains("PRIVATE KEY-----")
                    && bytes.allSatisfy { (32...126).contains($0) || $0 == 10 }
            }
            return (1...1024).contains(bytes.count) && bytes.allSatisfy { (32...126).contains($0) }
        }
        return (12...1024).contains(bytes.count) && bytes.allSatisfy { (33...126).contains($0) }
            && (!secret.localizedCaseInsensitiveContains(handle.alias) || handle.alias.count < 8)
            && secret != handle.alias
    }

    private static func validIdent(_ ident: String?, for handle: Handle, secret: String) -> Bool {
        guard let ident else { return true }
        guard handle.provider.ident != nil, (1...128).contains(ident.utf8.count),
            ident.utf8.allSatisfy({ (33...126).contains($0) })
        else { return false }
        return secret.isEmpty || (!ident.contains(secret) && !secret.contains(ident))
    }

    public func save(
        _ handle: Handle, secret input: String, replacing: Bool = false, bookmark: Bookmark? = nil,
        server: Server? = nil, ident: String? = nil, projects: [Project]? = nil
    ) throws {
        // Projects come with a new SSH record only; later changes go through setProjects.
        if let projects {
            guard handle.provider.kind == .server, !replacing else { throw NokeyError.invalidServer }
            _ = try Project.checked(projects)
        }
        let secret = handle.provider.kind == .server ? input.replacingOccurrences(of: "\r\n", with: "\n") : input
        guard Self.validSecret(secret, for: handle) else { throw NokeyError.invalidKey }
        guard Self.validIdent(ident, for: handle, secret: secret) else { throw NokeyError.invalidKey }
        // This catches common mixups only. Many providers use the same prefix.
        let known = [
            "sk-or-": "openrouter", "sk-ant-": "anthropic", "sk-proj-": "openai",
            "tvly-": "tavily", "fc-": "firecrawl", "AIza": "gemini", "ghp_": "github", "github_pat_": "github",
            "glpat-": "gitlab", "hf_": "huggingface", "gsk_": "groq", "xai-": "xai", "r8_": "replicate",
            "pcsk_": "pinecone", "re_": "resend", "SG.": "sendgrid", "pplx-": "perplexity",
        ]
        let families = ["github": ["github"], "gitlab": ["gitlab", "gitlab-duo"], "gemini": ["gemini"]]
        if handle.provider.kind == .key, handle.provider.id != "custom",
            let expected = known.first(where: { secret.hasPrefix($0.key) })?.value,
            !(families[expected] ?? [expected]).contains(handle.provider.id)
        {
            throw NokeyError.wrongProvider
        }
        try change { items in
            let old = items.first(where: { $0.handle == handle.raw })
            let links = replacing ? old?.bookmark : bookmark
            let host = replacing ? old?.server : server
            guard (handle.provider.id == "custom") == (links != nil) else { throw NokeyError.invalidBookmark }
            guard (handle.provider.kind == .server) == (host != nil) else { throw NokeyError.invalidServer }
            if !secret.isEmpty, let links {
                guard ![links.base, links.docs, links.env].contains(where: { $0.contains(secret) }) else {
                    throw NokeyError.invalidBookmark
                }
            }
            if !secret.isEmpty, let host {
                guard ![host.host, host.user, host.identity ?? "", host.jump ?? ""].contains(where: { $0.contains(secret) })
                else { throw NokeyError.invalidServer }
            }
            // A saved secret never sits in plain sight inside a project note.
            if !secret.isEmpty, (items.flatMap { $0.projects ?? [] } + (projects ?? [])).contains(where: { $0.exposes(secret) }) {
                throw NokeyError.invalidKey
            }
            if let index = items.firstIndex(where: { $0.handle == handle.raw }) {
                guard replacing else { throw NokeyError.duplicate }
                // Rotating a secret also revokes MCP visibility. Statistics and
                // order stay with the reference; old requests cannot count.
                items[index].secret = secret
                items[index].allowed = false
                items[index].ident = ident
            } else {
                guard !replacing else { throw NokeyError.absent }
                let stamp = Int(clock().timeIntervalSince1970)
                guard !(projects ?? []).contains(where: { p in items.contains { !$0.secret.isEmpty && p.exposes($0.secret) } })
                else { throw NokeyError.invalidServer }
                items.append(
                    Credential(
                        handle: handle.raw, secret: secret, allowed: false, bookmark: links, server: host,
                        ident: ident, rank: nil, usage: nil,
                        projects: projects.flatMap { $0.isEmpty ? nil : $0.map { $0.stamped(stamp) } }))
            }
        }
    }

    public func remove(_ handle: Handle) throws {
        try change { items in
            guard let index = items.firstIndex(where: { $0.handle == handle.raw }) else { throw NokeyError.absent }
            items.remove(at: index)
        }
    }

    /// Replaces what the user recorded about one SSH host. Login data, secrets, permission,
    /// order and statistics stay as they are. Only records whose content changed get a new time.
    public func setProjects(_ handle: Handle, _ projects: [Project]) throws {
        try setProjects(handle, projects) { _ in }
    }

    /// `allow` sees the saved list first and may refuse the change, inside the same locked write.
    private func setProjects(_ handle: Handle, _ projects: [Project], allow: ([Project]) throws -> Void) throws {
        guard handle.provider.kind == .server else { throw NokeyError.invalidServer }
        let list = try Project.checked(projects)
        try change { items in
            guard let index = items.firstIndex(where: { $0.handle == handle.raw }), items[index].server != nil else {
                throw NokeyError.absent
            }
            try allow(items[index].projects ?? [])
            guard !list.contains(where: { p in items.contains { !$0.secret.isEmpty && p.exposes($0.secret) } }) else {
                throw NokeyError.invalidServer
            }
            let old = items[index].projects ?? []
            let stamp = Int(clock().timeIntervalSince1970)
            let next = list.map { p in
                old.first(where: { $0.key == p.key && $0.sameContent(p) }) ?? p.stamped(stamp)
            }
            items[index].projects = next.isEmpty ? nil : next
        }
    }

    /// Refuses a draft in which any stored secret appears. Checked before the page sees its text.
    public func screen(_ projects: [Project]) throws {
        let secrets = try Self.coordinated(folder) { try current() }.map(\.secret).filter { !$0.isEmpty }
        guard !projects.contains(where: { p in secrets.contains { p.exposes($0) } }) else {
            throw NokeyError.invalidServer
        }
    }

    /// Saves the user's reviewed choice from an agent draft. Only records named in the draft may be
    /// added or changed (by name and environment); no record is removed and no saved field is emptied.
    public func applyAgentDraft(_ handle: Handle, draft: [Project], result: [Project]) throws {
        let wanted = Set(draft.map(\.key))
        try setProjects(handle, result) { old in
            let next = Dictionary(result.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            for o in old {
                guard let n = next[o.key] else { throw NokeyError.invalidServer }
                if n.sameContent(o) { continue }
                guard wanted.contains(o.key),
                    o.path == nil || n.path != nil, o.service == nil || n.service != nil,
                    o.port == nil || n.port != nil, o.note == nil || n.note != nil
                else { throw NokeyError.invalidServer }
            }
            let known = Set(old.map(\.key))
            guard result.allSatisfy({ known.contains($0.key) || wanted.contains($0.key) }) else {
                throw NokeyError.invalidServer
            }
        }
    }

    public func setAgentAccess(_ handle: Handle, allowed: Bool) throws {
        guard handle.provider.endpoint != nil || !allowed else { throw NokeyError.unsupported }
        try change { items in
            guard let index = items.firstIndex(where: { $0.handle == handle.raw }) else { throw NokeyError.absent }
            items[index].allowed = allowed
        }
    }

    // MARK: Order and statistics

    /// Accepts every stored reference exactly once and stores it as the custom order.
    public func setOrder(_ handles: [String]) throws {
        try change { items in
            guard handles.count == items.count, Set(handles).count == handles.count,
                Set(handles) == Set(items.map(\.handle))
            else { throw NokeyError.conflict }
            for (rank, handle) in handles.enumerated() {
                items[items.firstIndex(where: { $0.handle == handle })!].rank = rank
            }
        }
    }

    func day(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func pruned(_ usage: Usage, today: String) -> Usage {
        // Calendar days, so a daylight-saving change never drops or adds a day.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.startOfDay(for: clock())
        let cutoff = day(calendar.date(byAdding: .day, value: -30, to: start) ?? start)
        var copy = usage
        copy.days = usage.days.filter { $0.key >= cutoff && $0.key <= today && !$0.value.isEmpty }
        return copy
    }

    private func bump(_ items: inout [Credential], _ handle: Handle, _ event: UsageEvent, tag: Data?) -> Bool {
        guard let index = items.firstIndex(where: { $0.handle == handle.raw }) else { return false }
        if let tag, Self.tag(items[index].secret) != tag { return false }  // rotated in the meantime
        let now = clock()
        let today = day(now)
        var usage = pruned(items[index].usage ?? Usage(), today: today)
        var bucket = usage.days[today] ?? Usage.Day()
        func plus(_ value: Int?) -> Int { min((value ?? 0) + 1, 1_000_000_000) }
        switch event {
        case .human:
            bucket.human = plus(bucket.human)
            usage.last = Int(now.timeIntervalSince1970)
        case .app: bucket.app = plus(bucket.app)
        case .agent: bucket.agent = plus(bucket.agent)
        }
        usage.days[today] = bucket
        items[index].usage = usage
        return true
    }

    /// Counts one successful action. Failures, refusals and plain browsing
    /// never reach this call. A tag ties a network check to the secret it used.
    public func record(_ handle: Handle, _ event: UsageEvent, tag: Data? = nil) throws {
        try Self.coordinated(folder) {
            var items = try current()
            guard bump(&items, handle, event, tag: tag) else { return }
            try commit(items)
        }
    }

    /// Replaces today's business call total. Zero clears it.
    public func setBusinessCalls(_ handle: Handle, count: Int) throws {
        guard (0...1_000_000_000).contains(count) else { throw NokeyError.invalidCount }
        try change { items in
            guard let index = items.firstIndex(where: { $0.handle == handle.raw }) else { throw NokeyError.absent }
            let today = day(clock())
            var usage = pruned(items[index].usage ?? Usage(), today: today)
            var bucket = usage.days[today] ?? Usage.Day()
            bucket.business = count == 0 ? nil : count
            usage.days[today] = bucket.isEmpty ? nil : bucket
            items[index].usage = usage.days.isEmpty && usage.last == nil ? nil : usage
        }
    }

    public func clearUsage(_ handle: Handle? = nil) throws {
        try change { items in
            for index in items.indices where handle == nil || items[index].handle == handle?.raw {
                items[index].usage = nil
            }
        }
    }

    // Native-only transfer. The plaintext is delivered to the short-lived
    // pasteboard lease directly and never crosses the WebKit or MCP bridge.
    @MainActor
    public func copyForHuman(_ handle: Handle, lease: ClipboardLease) async throws {
        try await lease.authenticate(handle.raw)
        try Self.coordinated(folder) {
            var items = try current()
            guard let item = items.first(where: { $0.handle == handle.raw }) else {
                throw NokeyError.absent
            }
            guard !item.secret.isEmpty else { throw NokeyError.absent }
            try lease.place(item.secret)
            if bump(&items, handle, .human, tag: Self.tag(item.secret)) { try? commit(items) }
        }
    }

    // Programmatic access produces only a request to the hard-coded destination.
    func request(for handle: Handle, agent: Bool) throws -> URLRequest {
        try authorized(for: handle, agent: agent).0
    }

    func authorized(for handle: Handle, agent: Bool) throws -> (URLRequest, Data) {
        try Self.coordinated(folder) {
            guard let row = try current().first(where: { $0.handle == handle.raw }),
                !agent || row.allowed, try Handle(row.handle) == handle
            else { throw NokeyError.denied }
            return (try ProbeClient.makeRequest(provider: handle.provider, secret: row.secret), Self.tag(row.secret))
        }
    }
}
