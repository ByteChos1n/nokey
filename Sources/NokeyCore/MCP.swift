import Foundation

public enum JSONValue {
    public static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}

/// A narrow MCP stdio server. It exposes neither a vault listing nor an
/// arbitrary HTTP request. Malformed input is never quoted into diagnostics.
@MainActor
public final class MCPServer {
    public typealias AuthorizeAndCheck = (Handle, Bool) async throws -> Receipt
    /// Hands a checked project draft to the running app. True only when the app took it for review.
    public typealias Propose = ([Project]) async -> Bool
    private let check: AuthorizeAndCheck
    private let propose: Propose
    private var initialized = false
    private var ready = false
    private var version = "2025-11-25"
    public static let limit = 64 * 1024
    private typealias Object = [String: Any]

    public init(check: @escaping AuthorizeAndCheck, propose: @escaping Propose = { _ in false }) {
        self.check = check
        self.propose = propose
    }

    /// Sent to every client at initialize. Agents should follow it; nokey cannot enforce it.
    public static let instructions = """
        nokey keeps API keys and SSH credentials encrypted on this Mac and never returns them to you. \
        Rules: never ask the user for an API key, password, private key or token, and never put one in a tool argument; \
        tool arguments may be shown in the conversation and in client logs. Do not read .env or key files, and do not print \
        environment variables, auth headers or logs to look for a key; at most check that a variable is set without expanding \
        its value (test -n "${VAR:+set}") with shell tracing off (no set -x). \
        Code you write should read keys from environment variables. propose_ssh_projects only sends a draft that the user \
        reviews, edits and saves in the nokey app on this Mac; describe projects only from material the user gave you, \
        with secrets removed, and do not connect to or scan servers to fill it in. If a call returns denied, unavailable \
        or invalid_input, tell the user and stop; do not retry on your own. Your own shell and file access are governed \
        by your client, not by nokey.
        """

    private static var proposal: Object {
        let text: (Int) -> Object = { ["type": "string", "maxLength": $0] }
        let item: Object = [
            "type": "object",
            "properties": [
                "name": ["type": "string", "minLength": 1, "maxLength": 40, "description": "Project name, for example 云店 API."],
                "env": ["type": "string", "enum": Project.environments, "description": "prod, staging, test, dev or other. Omit if unknown."],
                "path": text(200).merging(["description": "Absolute or ~/ directory on the server. Omit if unknown."]) { a, _ in a },
                "service": text(64).merging(["description": "Service, unit or container name. Omit if unknown."]) { a, _ in a },
                "port": ["type": "integer", "minimum": 1, "maximum": 65535, "description": "Main business port, not the SSH port. Omit if unknown."],
                "note": text(500).merging(["description": "What it does, in a sentence or two. No secrets."]) { a, _ in a },
            ] as Object,
            "required": ["name"], "additionalProperties": false,
        ]
        return [
            "name": "propose_ssh_projects",
            "description": "Send a draft of projects running on one of the user's SSH servers to the nokey app on this Mac. The user picks the server, reviews each change and saves it there; nothing is saved by this call. Records are matched by name and environment; missing fields keep what is saved and nothing is deleted. Returns only sent (delivered for review) or unavailable (nokey is not open or already has a draft waiting). Never include passwords, keys, tokens, hostnames or commands.",
            "inputSchema": [
                "type": "object",
                "properties": ["projects": ["type": "array", "minItems": 1, "maxItems": Project.limit, "items": item] as Object],
                "required": ["projects"], "additionalProperties": false,
            ] as Object,
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false],
        ]
    }

    private var tools: [Object] {
        func definition(
            _ name: String, _ description: String, _ parameter: String,
            _ choices: [String]
        ) -> Object {
            let spec: Object =
                parameter == "provider"
                ? ["type": "string", "enum": choices]
                : [
                    "type": "string", "maxLength": 64,
                    "pattern": "^kv://(" + choices.joined(separator: "|") + ")/[a-z][a-z0-9_-]{0,23}$",
                ]
            return [
                "name": name, "description": description,
                "inputSchema": [
                    "type": "object", "properties": [parameter: spec],
                    "required": [parameter], "additionalProperties": false,
                ] as Object,
                "annotations": [
                    "readOnlyHint": true, "destructiveHint": false,
                    "idempotentHint": true, "openWorldHint": parameter == "handle",
                ],
            ]
        }
        return [
            definition(
                "get_integration",
                "Public API base URL (or a template when it differs per account), documentation, console link and suggested environment variable name. Public data: no unlock or permission needed. Never ask for an API key.",
                "provider", Provider.all.filter { $0.kind != .server }.map(\.id)),
            definition(
                "get_quota",
                "Request one read, approved by the user on this Mac, of an account balance, a key spending limit, remaining team or account credits, credits used, characters used, or plan usage. Read scope and unit: key_used and characters_used are amounts used, not money remaining; plan_usage is a used percentage per window, not money; no_key_limit means the key has no limit of its own and still depends on the account balance. Use only a kv:// handle the user shared. A refusal returns denied without a reason.",
                "handle", Provider.all.filter(\.supportsQuota).map(\.id)),
            definition(
                "check_connection",
                "Connection test: ask the user to approve one fixed read-only GET made with this key. Returns only whether the response matched the expected format, and the time. A pass does not prove billing, long-term key validity or access to every model. A refusal returns denied without a reason.",
                "handle", Provider.all.filter { $0.endpoint != nil }.map(\.id)),
            Self.proposal,
        ]
    }

    public func respond(to line: Data) async -> Data? {
        var id: Any = NSNull()
        func encode(_ key: String, _ obj: Object) -> Data? {
            try? JSONSerialization.data(
                withJSONObject: ["jsonrpc": "2.0", "id": id, key: obj],
                options: [.sortedKeys, .withoutEscapingSlashes])
        }
        func fail(_ code: Int, _ text: String) -> Data? { encode("error", ["code": code, "message": text]) }
        func result(_ obj: Object) -> Data? { encode("result", obj) }
        func content(_ obj: Object, error: Bool = false) -> Data? {
            guard
                let data = try? JSONSerialization.data(
                    withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return fail(-32603, "Internal error") }
            var reply: Object = [
                "isError": error, "content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
            ]
            if version >= "2025-06-18" && !error { reply["structuredContent"] = obj }
            return result(reply)
        }

        guard line.count <= Self.limit,
            let json = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed)
        else { return fail(-32700, "Parse error") }
        guard let call = json as? Object, call["jsonrpc"] as? String == "2.0",
            let method = call["method"] as? String
        else { return fail(-32600, "Invalid request") }
        if call["id"] == nil {
            if method == "notifications/initialized" && initialized { ready = true }
            return nil
        }
        // A string id is echoed in the reply, so one shaped like a credential is refused unechoed.
        if let str = call["id"] as? String, str.utf8.count <= 128, !Project.looksSecret(str) {
            id = str
        } else if let num = call["id"] as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID(),
            num.doubleValue.rounded() == num.doubleValue
        {
            id = num
        } else {
            return fail(-32600, "Invalid request")
        }

        let params = call["params"] as? Object ?? [:]
        if method == "ping" { return result([:]) }
        if method == "initialize" {
            guard !initialized, let requested = params["protocolVersion"] as? String else {
                return fail(-32602, "Invalid initialization")
            }
            initialized = true
            if ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"].contains(requested) { version = requested }
            return result([
                "protocolVersion": version, "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "nokey", "version": "0.5.0"],
                "instructions": Self.instructions,
            ])
        }
        guard ready else { return fail(-32002, "Not initialized") }
        if method == "tools/list" { return result(["tools": tools]) }
        guard method == "tools/call" else { return fail(-32601, "Method not found") }
        guard let name = params["name"] as? String, let args = params["arguments"] as? Object,
            args.count == 1
        else { return fail(-32602, "Invalid tool input") }
        if name == "propose_ssh_projects" {
            // Checked here, before anything is handed over. The reply never says which item or why.
            guard let raw = args["projects"] as? [Any], (1...Project.limit).contains(raw.count),
                let projects = try? Project.list(from: raw)
            else { return content(["error": "invalid_input"], error: true) }
            return content(["status": await propose(projects) ? "sent" : "unavailable"])
        }
        if name == "get_integration", let value = args["provider"] as? String, let provider = Provider.named(value),
            provider.kind != .server
        {
            return content(provider.brief)
        }
        guard ["check_connection", "get_quota"].contains(name),
            let raw = args["handle"] as? String, raw.utf8.count <= 64, let handle = try? Handle(raw),
            Provider.named(handle.provider.id) != nil
        else {
            return fail(-32602, "Invalid tool or handle")
        }
        let quota = name == "get_quota"
        guard handle.provider.endpoint != nil, !quota || handle.provider.supportsQuota else {
            return content(["error": "unsupported", "console": handle.provider.console ?? handle.provider.docs], error: true)
        }
        do {
            let receipt = try await check(handle, quota)
            var output: Object = ["status": "ok", "checked_at": receipt.time]
            if quota { output["quota"] = try JSONValue.object(receipt) }
            return content(output)
        } catch {
            // Never distinguish an absent/locked vault, a private handle or refusal.
            let known: [NokeyError] = [
                .unauthorized, .forbidden, .rateLimited, .network, .unexpected, .server, .tooLarge,
            ]
            let code = (error as? NokeyError).flatMap { known.contains($0) ? $0 : nil } ?? .denied
            return content(["error": code.rawValue], error: true)
        }
    }
}
