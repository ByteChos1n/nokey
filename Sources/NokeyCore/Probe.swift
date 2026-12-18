import Foundation

public struct Measurement: Encodable, Equatable {
    public let unit: String
    public let value: String
    public let limit: String?
    /// For plan meters: rolling (5 hours), weekly or monthly.
    public let window: String?
    /// For plan meters: ok or rate-limited.
    public let state: String?
    /// Reset time, seconds since 1970.
    public let resets: Int?

    init(unit: String, value: String, limit: String?, window: String? = nil, state: String? = nil, resets: Int? = nil) {
        self.unit = unit
        self.value = value
        self.limit = limit
        self.window = window
        self.state = state
        self.resets = resets
    }
}

public struct Receipt: Encodable, Equatable {
    public let scope: String
    public let values: [Measurement]
    public let available: Bool?
    public let time: Int

    init(_ scope: String, _ values: [Measurement] = [], available: Bool? = nil) {
        self.scope = scope
        self.values = values
        self.available = available
        self.time = Int(Date().timeIntervalSince1970)
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public enum ProbeClient {
    static let maximum = 2 * 1024 * 1024

    static func makeRequest(provider: Provider, secret: String) throws -> URLRequest {
        guard let endpoint = provider.endpoint, let url = URL(string: endpoint), let base = provider.base,
            url.scheme == "https", url.user == nil, url.query == nil,
            url.host == URL(string: base)?.host
        else { throw NokeyError.unsupported }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        switch provider.probe {
        case .googleModels: request.setValue(secret, forHTTPHeaderField: "x-goog-api-key")
        case .elevenlabs: request.setValue(secret, forHTTPHeaderField: "xi-api-key")
        case .claudeModels:
            request.setValue(secret, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .none: throw NokeyError.unsupported
        default: request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func status(_ code: Int) throws {
        switch code {
        case 200: return
        case 401: throw NokeyError.unauthorized
        case 403: throw NokeyError.forbidden
        case 429: throw NokeyError.rateLimited
        case 500...599: throw NokeyError.server
        default: throw NokeyError.unexpected
        }
    }

    static func fetch(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else {
                throw NokeyError.unexpected
            }
            try status(http.statusCode)
            guard http.expectedContentLength <= maximum else { throw NokeyError.tooLarge }
            var data = Data()
            for try await byte in stream {
                guard data.count < maximum else { throw NokeyError.tooLarge }
                data.append(byte)
            }
            return data
        } catch let error as NokeyError { throw error } catch { throw NokeyError.network }
    }

    public static func check(_ handle: Handle, in vault: Vault, agent: Bool, quota: Bool) async throws -> Receipt {
        try await perform(handle, in: vault, agent: agent, quota: quota, using: fetch).0
    }

    /// Same as `check`, and also says whether the local count was written.
    /// A failed count never repeats the network request.
    public static func checkCounting(_ handle: Handle, in vault: Vault, quota: Bool) async throws -> (Receipt, Bool) {
        try await perform(handle, in: vault, agent: false, quota: quota, using: fetch)
    }

    static func perform(
        _ handle: Handle, in vault: Vault, agent: Bool, quota: Bool,
        using send: (URLRequest) async throws -> Data
    ) async throws -> (Receipt, Bool) {
        guard !quota || handle.provider.supportsQuota else { throw NokeyError.unsupported }
        let (request, tag) = try vault.authorized(for: handle, agent: agent)
        let data = try await send(request)
        let receipt = try parse(data, provider: handle.provider)
        // Count only a parsed success, and only for the secret actually used.
        var counted = true
        do { try vault.record(handle, agent ? .agent : .app, tag: tag) } catch { counted = false }
        return (quota ? receipt : Receipt("connection"), counted)
    }

    // Whitelist numeric fields. Do not return raw JSON, provider error messages,
    // model names, key labels, user IDs or strings supplied by the service.
    static func parse(_ data: Data, provider: Provider) throws -> Receipt {
        guard data.count <= maximum else { throw NokeyError.tooLarge }
        typealias Object = [String: Any]
        let json = try? JSONSerialization.jsonObject(with: data)
        // Together's model list is a bare array of model objects. Only that
        // probe accepts one; each entry must carry a string id.
        if provider.probe == .togetherModels, let list = json as? [Object] {
            guard list.allSatisfy({ $0["id"] is String }) else { throw NokeyError.unexpected }
            return Receipt("connection")
        }
        guard let body = json as? Object else {
            throw NokeyError.unexpected
        }
        func amount(_ item: Any?, allowString: Bool = false) throws -> String {
            let str: String
            if let n = item as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                let numeric = n.stringValue
                if numeric.lowercased().contains("e"),
                    let decimal = Decimal(string: numeric, locale: Locale(identifier: "en_US_POSIX"))
                {
                    str = NSDecimalNumber(decimal: decimal).stringValue
                } else {
                    str = numeric
                }
            } else if allowString, let s = item as? String {
                str = s
            } else {
                throw NokeyError.unexpected
            }
            guard str.count <= 28,
                str.range(of: #"\A-?[0-9]{1,16}(\.[0-9]{1,10})?\z"#, options: .regularExpression) != nil
            else { throw NokeyError.unexpected }
            return str
        }
        func optional(_ item: Any?) throws -> String? {
            if item == nil || item is NSNull { return nil }
            return try amount(item)
        }
        func whole(_ item: Any?, _ range: ClosedRange<Int>) throws -> Int {
            guard let n = item as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                n.doubleValue.rounded() == n.doubleValue, range.contains(n.intValue)
            else { throw NokeyError.unexpected }
            return n.intValue
        }
        func instant(_ item: Any?) throws -> Int {
            guard let text = item as? String, text.utf8.count <= 30,
                text.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\z"#, options: .regularExpression) != nil
            else { throw NokeyError.unexpected }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
            guard let date = formatter.date(from: text) else { throw NokeyError.unexpected }
            return Int(date.timeIntervalSince1970)
        }
        func flag(_ item: Any?) throws -> Bool {
            guard let n = item as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
                throw NokeyError.unexpected
            }
            return n.boolValue
        }
        switch provider.probe {
        case .deepseek:
            guard let entries = body["balance_infos"] as? [Object], (1...2).contains(entries.count) else {
                throw NokeyError.unexpected
            }
            var seen = Set<String>()
            let values = try entries.map { entry -> Measurement in
                guard let symbol = entry["currency"] as? String, ["CNY", "USD"].contains(symbol),
                    seen.insert(symbol).inserted
                else { throw NokeyError.unexpected }
                return Measurement(
                    unit: symbol, value: try amount(entry["total_balance"], allowString: true), limit: nil)
            }
            return Receipt("account_balance", values, available: try flag(body["is_available"]))
        case .openrouter:
            guard let result = body["data"] as? Object, result["limit_remaining"] != nil else {
                throw NokeyError.unexpected
            }
            let limit = try optional(result["limit"])
            if let remaining = try optional(result["limit_remaining"]) {
                return Receipt("key_remaining", [Measurement(unit: "USD", value: remaining, limit: limit)])
            }
            guard result["limit"] is NSNull else { throw NokeyError.unexpected }
            return Receipt("no_key_limit")
        case .firecrawl:
            guard try flag(body["success"]), let result = body["data"] as? Object else {
                throw NokeyError.unexpected
            }
            let credit = try amount(result["remainingCredits"])
            return Receipt("team_remaining", [Measurement(unit: "credits", value: credit, limit: nil)])
        case .tavily:
            guard let info = body["key"] as? Object else { throw NokeyError.unexpected }
            let usage = try amount(info["usage"])
            return Receipt(
                "key_used", [Measurement(unit: "credits", value: usage, limit: try optional(info["limit"]))])
        case .moonshot:
            guard try whole(body["code"], 0...0) == 0, try flag(body["status"]),
                let data = body["data"] as? Object, let unit = provider.unit
            else { throw NokeyError.unexpected }
            let available = try amount(data["available_balance"])
            _ = try amount(data["voucher_balance"])
            _ = try amount(data["cash_balance"])
            return Receipt(
                "account_balance", [Measurement(unit: unit, value: available, limit: nil)],
                available: !(Decimal(string: available).map { $0 <= 0 } ?? true))
        case .opencodeGo:
            guard let usage = body["usage"] as? Object, usage.count <= 8 else { throw NokeyError.unexpected }
            let meters = try ["rolling", "weekly", "monthly"].map { window -> Measurement in
                guard let meter = usage[window] as? Object, let state = meter["status"] as? String,
                    ["ok", "rate-limited"].contains(state)
                else { throw NokeyError.unexpected }
                let percent = try whole(meter["percent"], 0...100)
                return Measurement(
                    unit: "percent", value: String(percent), limit: "100", window: window, state: state,
                    resets: try instant(meter["resetsAt"]))
            }
            return Receipt("plan_usage", meters, available: !meters.contains { $0.state == "rate-limited" })
        case .elevenlabs:
            let used = try whole(body["character_count"], 0...Int(Int32.max))
            let limit = try whole(body["character_limit"], 0...Int(Int32.max))
            return Receipt(
                "characters_used", [Measurement(unit: "characters", value: String(used), limit: String(limit))])
        case .stability:
            return Receipt("account_credits", [Measurement(unit: "credits", value: try amount(body["credits"]), limit: nil)])
        case .cloudflareToken:
            guard try flag(body["success"]), let result = body["result"] as? Object,
                result["status"] as? String == "active"
            else { throw NokeyError.unexpected }
            return Receipt("connection")
        case .digitalOcean:
            guard body["account"] is Object else { throw NokeyError.unexpected }
            return Receipt("connection")
        case .replicate:
            guard let kind = body["type"] as? String, ["user", "organization"].contains(kind) else {
                throw NokeyError.unexpected
            }
            return Receipt("connection")
        case .togetherModels:
            guard let list = body["data"] as? [Object], list.allSatisfy({ $0["id"] is String }) else {
                throw NokeyError.unexpected
            }
            return Receipt("connection")
        case .fireworksModels:
            guard let list = body["models"] as? [Object], list.allSatisfy({ $0["name"] is String }) else {
                throw NokeyError.unexpected
            }
            return Receipt("connection")
        case .models, .googleModels, .claudeModels:
            let field = provider.probe == .googleModels ? "models" : "data"
            guard body[field] is [Object] else { throw NokeyError.unexpected }
            return Receipt("connection")
        case .none: throw NokeyError.unsupported
        }
    }
}
