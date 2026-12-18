import Foundation

/// What runs on an SSH host, as the user records it: a project, its environment, where it
/// lives and one line on what it is for. Plain text the user wrote, or pasted from an agent
/// after reviewing it. nokey never connects to the host to check any of it. Stored with the
/// server record inside the encrypted vault; shown only in the unlocked app, never in the
/// setup card, MCP, preferences or logs.
public struct Project: Codable, Equatable, Sendable {
    public static let environments = ["prod", "staging", "test", "dev", "other"]
    /// Records per host.
    public static let limit = 32
    /// The only keys a page or a pasted draft may send. `updated` is nokey's own.
    public static let fields: Set<String> = ["name", "env", "path", "service", "port", "note"]

    public let name: String
    public let env: String
    /// Directory on the server: absolute or under the login's home.
    public let path: String?
    /// Service, unit or container name.
    public let service: String?
    /// Port the project itself listens on. Unrelated to the SSH port.
    public let port: Int?
    public let note: String?
    /// Last change, seconds since 1970. Set by nokey for records that actually changed.
    public let updated: Int?

    public init(
        name: String, env: String? = nil, path: String? = nil, service: String? = nil, port: Int? = nil,
        note: String? = nil, updated: Int? = nil
    ) throws {
        func blank(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        let name = (blank(name) ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let note = blank(note?.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        let path = blank(path), service = blank(service)
        guard let env = Self.environment(blank(env)),
            (1...40).contains(name.count), Self.plain(name, lines: false),
            path.map(Self.validPath) ?? true,
            service.map({ $0.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._@:/+-]{0,63}\z"#, options: .regularExpression) != nil }) ?? true,
            port.map({ (1...65535).contains($0) }) ?? true,
            note.map({ $0.count <= 500 && Self.plain($0, lines: true) && $0.split(separator: "\n").count <= 20 }) ?? true,
            updated.map({ (0...4_102_444_800).contains($0) }) ?? true,
            ![name, path ?? "", service ?? "", note ?? ""].contains(where: Self.looksSecret)
        else { throw NokeyError.invalidServer }
        self.name = name
        self.env = env
        self.path = path
        self.service = service
        self.port = port
        self.note = note
        self.updated = updated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: c.decode(String.self, forKey: .name), env: c.decodeIfPresent(String.self, forKey: .env),
            path: c.decodeIfPresent(String.self, forKey: .path), service: c.decodeIfPresent(String.self, forKey: .service),
            port: c.decodeIfPresent(Int.self, forKey: .port), note: c.decodeIfPresent(String.self, forKey: .note),
            updated: c.decodeIfPresent(Int.self, forKey: .updated))
    }

    /// Canonical environment for a stored id or a common name for it. Missing means unspecified.
    static func environment(_ raw: String?) -> String? {
        guard let raw else { return "other" }
        let names: [String: [String]] = [
            "prod": ["prod", "production", "live", "生产", "线上", "正式"],
            "staging": ["staging", "stage", "pre", "preprod", "预发布", "预发", "预生产"],
            "test": ["test", "testing", "qa", "uat", "测试"],
            "dev": ["dev", "development", "开发"],
            "other": ["other", "未指定", "其他", "其它"],
        ]
        let key = raw.lowercased()
        return names.first { $0.value.contains(key) }?.key
    }

    /// Same project on the same host: name compared without case or width, plus environment.
    public var key: String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil) + "\u{0}" + env
    }

    /// Everything except the time stamp.
    func sameContent(_ other: Project) -> Bool {
        name == other.name && env == other.env && path == other.path && service == other.service
            && port == other.port && note == other.note
    }

    func stamped(_ time: Int) -> Project {
        // Already validated; only the stamp changes.
        (try? Project(name: name, env: env, path: path, service: service, port: port, note: note, updated: time)) ?? self
    }

    var texts: [String] { [name, path, service, note].compactMap { $0 } }

    /// Whether any field contains a stored secret, or a long line of one (private keys).
    /// Very short passwords cannot be told apart from ordinary words and are not matched.
    func exposes(_ secret: String) -> Bool {
        let pieces = secret.contains("\n")
            ? secret.split(separator: "\n").map(String.init).filter { $0.count >= 16 && !$0.hasPrefix("-----") }
            : (secret.count >= 8 ? [secret] : [])
        return texts.contains { text in pieces.contains { text.contains($0) } }
    }

    /// Checks a whole list for one host: size and one record per project and environment.
    public static func checked(_ list: [Project]) throws -> [Project] {
        guard list.count <= limit, Set(list.map(\.key)).count == list.count else { throw NokeyError.invalidServer }
        return list
    }

    /// Reads records sent by the page. Unknown keys, wrong types or bad values reject the whole list.
    public static func list(from value: Any?) throws -> [Project] {
        guard let items = value as? [Any], items.count <= limit else { throw NokeyError.invalidServer }
        return try checked(
            items.map { item in
                guard let d = item as? [String: Any], Set(d.keys).isSubset(of: fields) else { throw NokeyError.invalidServer }
                func text(_ key: String) throws -> String? {
                    switch d[key] {
                    case nil, is NSNull: return nil
                    case let s as String where s.utf8.count <= 2000: return s
                    default: throw NokeyError.invalidServer
                    }
                }
                var port: Int?
                if let raw = d["port"], !(raw is NSNull) {
                    guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                        n.doubleValue == Double(n.intValue)
                    else { throw NokeyError.invalidServer }
                    port = n.intValue
                }
                guard let name = try text("name") else { throw NokeyError.invalidServer }
                return try Project(
                    name: name, env: text("env"), path: text("path"), service: text("service"), port: port,
                    note: text("note"))
            })
    }

    // MARK: Text rules (mirrored in Web/app.js)

    /// No control characters except line breaks in notes; no invisible direction or width marks.
    static func plain(_ s: String, lines: Bool) -> Bool {
        s.unicodeScalars.allSatisfy { u in
            if u == "\n" { return lines }
            if u.properties.generalCategory == .control || u.properties.generalCategory == .format { return false }
            return !(0x2028...0x2029).contains(u.value)
        }
    }

    static func validPath(_ path: String) -> Bool {
        guard path.count <= 200, plain(path, lines: false),
            path.range(of: #"\A(?:/|~/)[^\s\\"'`$;|&<>*?]*\z"#, options: .regularExpression) != nil
        else { return false }
        let parts = path.split(separator: "/").map { $0.lowercased() }
        if parts.contains("..") { return false }
        // A place where a project runs, not where credentials are kept.
        let private_ = [".ssh", ".gnupg", ".aws", ".kube", ".docker", ".netrc", ".pgpass", "shadow", "credentials"]
        return !parts.contains { part in
            private_.contains(part) || part.hasPrefix(".env") || part.hasPrefix("id_rsa") || part.hasPrefix("id_dsa")
                || part.hasPrefix("id_ecdsa") || part.hasPrefix("id_ed25519")
                || [".pem", ".key", ".p12", ".pfx", ".kdbx"].contains { part.hasSuffix($0) }
        }
    }

    /// Common shapes of secrets: private keys, well-known token prefixes, assignments of a
    /// password or token, credentials in a URL, and long opaque strings. A safety net, not a scanner.
    static func looksSecret(_ s: String) -> Bool {
        let patterns = [
            #"-----BEGIN|PRIVATE KEY"#,
            #"(?i)(?:^|[^A-Za-z0-9])(sk-[A-Za-z0-9_-]{16,}|sk_(live|test)_[A-Za-z0-9]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|xox[abprs]-[A-Za-z0-9-]{10,}|A[KS]IA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|hf_[A-Za-z0-9]{20,}|tvly-[A-Za-z0-9-]{16,}|gsk_[A-Za-z0-9]{20,}|xai-[A-Za-z0-9]{20,}|pcsk_[A-Za-z0-9_]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})"#,
            #"(?i)(password|passwd|passphrase|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|client[_-]?secret)["']?\s*[:=]\s*\S"#,
            #"(密码|口令|密钥|令牌|私钥)\s*[:=：]\s*\S"#,
            #"[A-Za-z][A-Za-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@"#,
        ]
        if patterns.contains(where: { s.range(of: $0, options: .regularExpression) != nil }) { return true }
        // Long runs without separators that mix letters and digits: keys, hashes, tokens.
        var run = ""
        for ch in s + " " {
            if ch.isASCII, ch.isLetter || ch.isNumber || "+=_".contains(ch) { run.append(ch); continue }
            if run.count >= 32, run.contains(where: \.isLetter), run.contains(where: \.isNumber) { return true }
            run = ""
        }
        return false
    }
}
