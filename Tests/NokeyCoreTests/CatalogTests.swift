import XCTest

@testable import NokeyCore

final class CatalogTests: XCTestCase {
    /// Every provider id built into oh-my-pi 19.8.1 (docs/providers.md and the
    /// compat rules). Copied by hand so a catalog edit cannot silently drop one.
    static let omp1981: Set<String> = [
        "abliteration", "aiand", "aimlapi", "alibaba-coding-plan", "alibaba-token-plan", "amazon-bedrock",
        "anthropic", "antigravity-cli", "apple", "arkanecloud", "azure", "baseten", "bedrock-mantle", "bifrost",
        "cerebras", "charm-hyper", "chutes", "cline-pass", "cloudflare-ai-gateway", "cloudflare-workers-ai",
        "commandcode", "coralbricks", "coralbricks-subscription", "coreweave", "cursor", "deepinfra", "deepseek",
        "devin", "factory-droid", "firepass", "fireworks", "github-copilot", "gitlab-duo", "gitlab-duo-agent",
        "gmi-cloud", "google", "google-ai-ultra", "google-vertex", "groq", "helmcode", "huggingface", "inception",
        "kilo", "kimi-code", "kimi-code-global", "kiro", "liquid", "litellm", "lm-studio", "local", "meta",
        "minimax", "minimax-cn", "minimax-code", "minimax-code-cn", "mistral", "modal", "modular", "moonshot",
        "muse-code", "nace", "nanogpt", "novita", "nvidia", "ollama", "ollama-cloud", "openai", "openai-codex",
        "opencode-go", "opencode-zen", "openrouter", "otari", "qianfan", "qwen-portal", "refuseless", "sakana",
        "sambanova", "scaleway", "siliconflow", "siliconflow-cn", "singularityapi-dev", "singularityapi-tech",
        "snowflake", "stencil", "stepfun", "synthetic", "together", "typesafe", "umans", "venice",
        "vercel-ai-gateway", "verda", "vllm", "wafer-serverless", "web", "xai", "xai-oauth", "xiaomi",
        "xiaomi-token-plan-ams", "xiaomi-token-plan-cn", "xiaomi-token-plan-sgp", "yolo-auto", "zai", "zenmux",
        "zhipu-coding-plan",
    ]

    func testCanonicalHandles() throws {
        XCTAssertEqual(try Handle("kv://deepseek/dev-2").provider.name, "DeepSeek")
        for bad in [
            "", "kv://deepseek/", "kv://evil/demo", "kv://openai/Prod", "kv://openrouter/a/b",
            "kv://deepseek/%64ev", "kv://openai/dev?test=1", "kv://openai/../dev", "kv://github/x\n",
            "kv://deepseek/sk-example", "kv://deepseek/main#abc", "kv://anthropic/a b",
            "kv://deepseek/\u{0430}", "kv://openai/" + String(repeating: "a", count: 25),
            // Login-only and keyless entries are directory items, never storage.
            "kv://openai-codex/dev", "kv://github-copilot/dev", "kv://local/dev", "kv://sglang/dev",
        ] {
            XCTAssertThrowsError(try Handle(bad), bad)
        }
        XCTAssertNoThrow(try Handle("kv://ssh/web-prod"))
    }

    func testOMPCoverageAndSiteMapping() throws {
        let mapped = Provider.all.flatMap(\.omp)
        XCTAssertEqual(Set(mapped), Self.omp1981)
        XCTAssertEqual(mapped.count, Set(mapped).count, "each OMP id maps to one entry")
        func owner(_ omp: String) -> Provider? { Provider.all.first { $0.omp.contains(omp) } }
        // The original id stays on the China site. The overseas site has its own id.
        let cn = try XCTUnwrap(Provider.named("siliconflow"))
        XCTAssertEqual(cn.env, "SILICONFLOW_CN_API_KEY")
        XCTAssertEqual(cn.base, "https://api.siliconflow.cn/v1")
        XCTAssertTrue(cn.name.contains("硅基流动") || (cn.zh ?? "").contains("硅基流动"))
        XCTAssertEqual(owner("siliconflow-cn")?.id, "siliconflow")
        XCTAssertEqual(owner("siliconflow")?.id, "siliconflow-intl")
        XCTAssertEqual(Provider.named("siliconflow-intl")?.env, "SILICONFLOW_API_KEY")
        XCTAssertEqual(Provider.named("siliconflow-intl")?.base, "https://api.siliconflow.com/v1")
        XCTAssertEqual(owner("google")?.id, "gemini")
        let go = try XCTUnwrap(Provider.named("opencode-go"))
        XCTAssertEqual(go.env, "OPENCODE_API_KEY")
        XCTAssertEqual(go.base, "https://opencode.ai/inference/go")
        XCTAssertEqual(go.endpoint, "https://opencode.ai/inference/go/v1/usage")
        XCTAssertEqual(go.console, "https://opencode.ai/console")
        XCTAssertEqual(Provider.named("moonshot-cn")?.unit, "CNY")
        XCTAssertEqual(Provider.named("moonshot")?.unit, "USD")
        XCTAssertEqual(Provider.named("moonshot-cn")?.endpoint, "https://api.moonshot.cn/v1/users/me/balance")
        XCTAssertEqual(Provider.named("moonshot")?.endpoint, "https://api.moonshot.ai/v1/users/me/balance")
        XCTAssertEqual(Provider.named("elevenlabs")?.endpoint, "https://api.elevenlabs.io/v1/user/subscription")
        // SiliconFlow's /user/info is deprecated: never a probe.
        XCTAssertFalse(Provider.all.contains { ($0.endpoint ?? "").contains("/user/info") })
    }

    func testBreadthAndCapabilities() throws {
        XCTAssertGreaterThanOrEqual(Provider.all.count, 40)
        XCTAssertGreaterThanOrEqual(Set(Provider.all.map(\.category)).count, 8)
        XCTAssertGreaterThanOrEqual(Provider.all.filter { !$0.category.isModel }.count, 30)
        // OMP's 11 local engine endpoint types are listed but never counted as OMP providers.
        let engines = ["llama-cpp", "dynamo", "koboldcpp", "lmdeploy", "localai", "mistral-rs", "mlx-lm", "sglang",
                       "tabbyapi", "tensorrt-llm", "xinference"]
        for id in engines {
            let p = try XCTUnwrap(Provider.named(id), id)
            XCTAssertEqual(p.category, .local)
            XCTAssertTrue(p.omp.isEmpty, id)
            XCTAssertEqual(p.kind, id == "llama-cpp" ? .key : .local, id)
        }
        // OMP documents optional keys for these local servers; saving one is allowed, never required.
        for id in ["llama-cpp", "ollama", "lm-studio", "vllm"] {
            let p = try XCTUnwrap(Provider.named(id))
            XCTAssertEqual(p.kind, .key, id)
            XCTAssertNil(p.endpoint, id)  // never contacted
            XCTAssertTrue(p.base?.hasPrefix("http://127.0.0.1:") == true, id)
        }
        XCTAssertEqual(Provider.named("llama-cpp")?.env, "LLAMA_CPP_API_KEY")
        XCTAssertTrue(Provider.named("llama-cpp")?.aliases.contains("llama.cpp") == true)
        XCTAssertTrue(Provider.named("mistral-rs")?.aliases.contains("mistral.rs") == true)
        for id in ["tinyfish", "keenable", "sofya"] { XCTAssertEqual(Provider.named(id)?.kind, .key, id) }
        for id in ["cloudflare", "github", "aws", "supabase", "ssh", "tavily", "elevenlabs"] {
            XCTAssertNotNil(Provider.named(id), id)
        }
        XCTAssertEqual(Provider.named("ssh")?.kind, .server)
        XCTAssertEqual(
            Set(Provider.all.filter(\.supportsQuota).map(\.id)),
            ["deepseek", "openrouter", "firecrawl", "tavily", "moonshot", "moonshot-cn", "opencode-go",
             "elevenlabs", "stability"])
        for p in Provider.all {
            switch p.capability {
            case .quota: XCTAssertNotNil(p.endpoint, p.id)
            case .connection: XCTAssertNotNil(p.endpoint, p.id); XCTAssertFalse(p.supportsQuota)
            case .console: XCTAssertNil(p.endpoint, p.id)
            }
            if p.kind == .oauth || p.kind == .local || p.kind == .server { XCTAssertNil(p.endpoint, p.id) }
            XCTAssertNotNil(p.id.range(of: #"^[a-z][a-z0-9-]*$"#, options: .regularExpression), p.id)
            XCTAssertEqual(p.group, p.category.label)
        }
        let catalog = String(decoding: try JSONEncoder().encode(Provider.all), as: UTF8.self)
        XCTAssertTrue(catalog.contains("\"capability\":\"quota\""))
    }

    func testKnownDestinations() throws {
        XCTAssertEqual(Provider.all.count, Set(Provider.all.map(\.id)).count)
        for p in Provider.all {
            if p.kind == .key || p.kind == .server {
                let label = try Handle("kv://\(p.id)/dev")
                XCTAssertEqual(label.provider.id, p.id)
            }
            XCTAssertFalse(p.docs.isEmpty, p.id)
            for address in [p.base, p.docs, p.console, p.keys].compactMap({ $0 }) {
                let url = try XCTUnwrap(URL(string: address), address)
                if p.category == .local, address == p.base, url.scheme == "http" {
                    XCTAssertEqual(url.scheme, "http", address)
                    XCTAssertTrue(["127.0.0.1", "localhost"].contains(url.host ?? ""), address)
                } else {
                    XCTAssertEqual(url.scheme, "https", address)
                }
                XCTAssertNotNil(url.host, address)
                XCTAssertNil(url.user, address)
                XCTAssertNil(url.query, address)
            }
            if let template = p.template {
                let local = template.hasPrefix("http://127.0.0.1:") || template.hasPrefix("http://localhost:")
                XCTAssertTrue(template.hasPrefix("https://") || (p.kind == .local && local), p.id)
            }
            let sample = "test-only-123456789"
            if let endpoint = p.endpoint {
                let request = try ProbeClient.makeRequest(provider: p, secret: sample)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.absoluteString, endpoint)
                XCTAssertNil(request.httpBody)
                XCTAssertFalse(endpoint.contains(sample))
                XCTAssertEqual(request.allHTTPHeaderFields?.values.filter({ $0.contains(sample) }).count, 1)
                XCTAssertEqual(request.url?.host, URL(string: try XCTUnwrap(p.base))?.host)
            } else {
                XCTAssertThrowsError(try ProbeClient.makeRequest(provider: p, secret: sample))
            }
        }
        let eleven = try ProbeClient.makeRequest(provider: XCTUnwrap(Provider.named("elevenlabs")), secret: "test-only-123456789")
        XCTAssertEqual(eleven.value(forHTTPHeaderField: "xi-api-key"), "test-only-123456789")
        XCTAssertNil(eleven.value(forHTTPHeaderField: "Authorization"))
    }

    func testServerMetadata() throws {
        XCTAssertNoThrow(try Server(host: "web.example.net", user: "deploy"))
        XCTAssertNoThrow(try Server(host: "2001:db8::1", port: 2222, user: "ops", identity: "~/.ssh/id_ed25519", jump: "ops@bastion.example.net:22"))
        for bad in [
            { try Server(host: "", user: "deploy") }, { try Server(host: "a b", user: "deploy") },
            { try Server(host: "web.example.net", port: 0, user: "deploy") },
            { try Server(host: "web.example.net", port: 70000, user: "deploy") },
            { try Server(host: "web.example.net", user: "-oProxyCommand=x") },
            { try Server(host: "web.example.net", user: "deploy", identity: "~/.ssh/id_ed25519.pub") },
            { try Server(host: "web.example.net", user: "deploy", identity: "~/.ssh/../../etc/passwd") },
            { try Server(host: "web.example.net", user: "deploy", identity: "relative/key") },
            { try Server(host: "-oProxyCommand=evil", user: "deploy") },
        ] as [() throws -> Server] {
            XCTAssertThrowsError(try bad())
        }
        let tampered = #"{"host":"web.example.net","port":22,"user":"-oX"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Server.self, from: Data(tampered.utf8)))
    }
}
