import Foundation

public enum NokeyError: String, Error {
    case invalidHandle, invalidKey, invalidPassword, locked, damaged, conflict, duplicate
    case absent, denied, cancelled, unsupported, unauthorized, forbidden, rateLimited
    case network, unexpected, server, tooLarge, storage, busy, invalidBookmark, wrongProvider
    case invalidServer, invalidCount, invalidSnapshot
    /// An agent draft that expired, was replaced or was already handled. Never part of the MCP vocabulary.
    case expired
    /// Touch ID quick unlock only. Never part of the MCP vocabulary.
    case touchIDFailed, touchIDInvalid
}

/// All network destinations and auth schemes live in the executable. No data
/// from a credential, user-facing view, or MCP argument can change a URL.
/// This table is the single source of truth: the web view, MCP schema, tests
/// and documentation all derive from it.
public struct Provider: Encodable {
    public enum Category: String, Encodable, CaseIterable {
        case global, china, router, coding, local
        case search, scrape, media, image, cloud, server, data, collab
        public var isModel: Bool { [.global, .china, .router, .coding, .local].contains(self) }
        public var label: String {
            switch self {
            case .global: "国际模型"
            case .china: "国内模型"
            case .router: "路由与推理云"
            case .coding: "编程订阅"
            case .local: "本地引擎"
            case .search: "联网搜索"
            case .scrape: "网页采集"
            case .media: "语音与音视频"
            case .image: "图像生成"
            case .cloud: "开发与云服务"
            case .server: "服务器与 SSH"
            case .data: "数据与存储"
            case .collab: "协作与通知"
            }
        }
    }
    /// key: one secret saved locally. oauth: login-only, listed for reference,
    /// never asks for a session token. local: keyless engine. server: SSH host.
    public enum Kind: String, Encodable { case key, oauth, local, server }
    /// official: links checked against the vendor's own site. omp: only the
    /// oh-my-pi provider reference could be verified; listed for search.
    public enum Source: String, Encodable { case official, omp }
    public enum Probe: String, Encodable {
        case deepseek, openrouter, firecrawl, tavily, moonshot, opencodeGo, elevenlabs, stability
        case models, togetherModels, fireworksModels, googleModels, claudeModels, cloudflareToken, digitalOcean, replicate, none
    }
    public enum Capability: String, Encodable { case quota, connection, console }

    public let id, name, env, docs, title: String
    public let zh, base, template, console, keys, endpoint, ident, unit: String?
    public let category: Category
    public let kind: Kind
    public let source: Source
    public let probe: Probe
    public let capability: Capability
    public let aliases, omp: [String]
    public let group: String
    public var supportsQuota: Bool { capability == .quota }
    public var saveable: Bool { kind == .key || kind == .server }

    static let ompReference = "https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md"

    init(
        _ id: String, _ name: String, _ category: Category, env: String = "", base: String? = nil,
        docs: String = ompReference, console: String? = nil, keys: String? = nil, zh: String? = nil,
        aliases: [String] = [], omp: [String] = [], kind: Kind = .key, source: Source = .official,
        probe: Probe = .none, endpoint: String? = nil, template: String? = nil, ident: String? = nil,
        title: String? = nil, unit: String? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.group = category.label
        self.env = env
        self.base = base
        self.docs = docs
        self.console = console
        self.keys = keys
        self.zh = zh
        self.aliases = aliases
        self.omp = omp
        self.kind = kind
        self.source = source
        self.probe = probe
        self.endpoint = endpoint
        self.template = template
        self.ident = ident
        self.unit = unit
        let quota: [Probe] = [.deepseek, .openrouter, .firecrawl, .tavily, .moonshot, .opencodeGo, .elevenlabs, .stability]
        capability = quota.contains(probe) ? .quota : endpoint != nil ? .connection : .console
        self.title = title ?? (capability == .connection ? "连接测试" : kind == .oauth ? "账号登录" : kind == .local ? "本地运行" : "本机保存")
    }

    public static func named(_ id: String) -> Provider? { index[id] }
    private static let index = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    // This sentinel has no endpoint or usable links and is never advertised
    // via MCP. Personal bookmarks are bound to records, not to this registry.
    static let bookmark = Provider("custom", "自定义服务", .cloud, docs: "")

    public var brief: [String: String] {
        var out = ["provider": id, "name": name, "env": env, "documentation": docs]
        if let base { out["base_url"] = base }
        if let template { out["base_url_template"] = template }
        if let console { out["console"] = console }
        return out
    }

    public static let all: [Provider] = global + china + router + coding + local + others
}

// MARK: - Model APIs

extension Provider {
    static let global: [Provider] = [
        .init(
            "openai", "OpenAI", .global, env: "OPENAI_API_KEY", base: "https://api.openai.com/v1",
            docs: "https://developers.openai.com/api/docs/",
            console: "https://platform.openai.com/settings/organization/billing/overview",
            keys: "https://platform.openai.com/api-keys", aliases: ["chatgpt", "gpt"], omp: ["openai"],
            probe: .models, endpoint: "https://api.openai.com/v1/models"),
        .init(
            "openai-codex", "OpenAI Codex 登录", .global, docs: "https://developers.openai.com/codex/",
            console: "https://chatgpt.com/codex", aliases: ["codex", "chatgpt"], omp: ["openai-codex"], kind: .oauth),
        .init(
            "anthropic", "Anthropic", .global, env: "ANTHROPIC_API_KEY", base: "https://api.anthropic.com",
            docs: "https://platform.claude.com/docs/en/api/overview",
            console: "https://platform.claude.com/settings/billing", keys: "https://platform.claude.com/settings/keys",
            zh: "Claude", aliases: ["claude", "克劳德"], omp: ["anthropic"],
            probe: .claudeModels, endpoint: "https://api.anthropic.com/v1/models"),
        .init(
            "gemini", "Gemini", .global, env: "GEMINI_API_KEY",
            base: "https://generativelanguage.googleapis.com/v1beta", docs: "https://aistudio.google.com/api-reference",
            console: "https://aistudio.google.com/billing", keys: "https://aistudio.google.com/apikey",
            zh: "谷歌 Gemini", aliases: ["google", "谷歌", "ai studio"], omp: ["google"],
            probe: .googleModels, endpoint: "https://generativelanguage.googleapis.com/v1beta/models"),
        .init(
            "google-ai-ultra", "Google AI Ultra 登录", .global, docs: "https://support.google.com/accounts/answer/16286513", aliases: ["google", "ultra"],
            omp: ["google-ai-ultra"], kind: .oauth, source: .omp),
        .init(
            "google-vertex", "Vertex AI", .global, env: "GOOGLE_CLOUD_API_KEY",
            docs: "https://cloud.google.com/vertex-ai/generative-ai/docs/start/api-keys",
            console: "https://console.cloud.google.com/vertex-ai", keys: "https://console.cloud.google.com/apis/credentials",
            zh: "谷歌云 Vertex", aliases: ["google cloud", "gcp"], omp: ["google-vertex"],
            template: "https://{location}-aiplatform.googleapis.com"),
        .init(
            "antigravity-cli", "Antigravity CLI 登录", .global, docs: "https://antigravity.google/docs",
            aliases: ["google", "agy"], omp: ["antigravity-cli"], kind: .oauth),
        .init(
            "mistral", "Mistral", .global, env: "MISTRAL_API_KEY", base: "https://api.mistral.ai/v1",
            docs: "https://docs.mistral.ai/", console: "https://console.mistral.ai/",
            keys: "https://console.mistral.ai/api-keys/", aliases: ["le chat"], omp: ["mistral"],
            probe: .models, endpoint: "https://api.mistral.ai/v1/models"),
        .init(
            "xai", "xAI", .global, env: "XAI_API_KEY", base: "https://api.x.ai/v1",
            docs: "https://docs.grok.com/developers/rest-api-reference/inference/models", console: "https://console.x.ai/", keys: "https://console.x.ai/",
            zh: "Grok", aliases: ["grok", "马斯克"], omp: ["xai"],
            probe: .models, endpoint: "https://api.x.ai/v1/models"),
        .init(
            "xai-oauth", "xAI SuperGrok 登录", .global, docs: "https://docs.x.ai/docs/overview",
            aliases: ["grok", "supergrok"], omp: ["xai-oauth"], kind: .oauth),
        .init(
            "azure-openai", "Azure OpenAI", .global, env: "AZURE_OPENAI_API_KEY",
            docs: "https://learn.microsoft.com/azure/ai-foundry/openai/overview", console: "https://ai.azure.com/",
            keys: "https://portal.azure.com/", zh: "微软 Azure", aliases: ["azure", "microsoft", "foundry"],
            omp: ["azure"], template: "https://{resource}.openai.azure.com/openai/v1"),
        .init(
            "bedrock", "Amazon Bedrock", .global, env: "AWS_BEARER_TOKEN_BEDROCK",
            docs: "https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html",
            console: "https://console.aws.amazon.com/bedrock/", zh: "亚马逊 Bedrock", aliases: ["aws", "amazon"],
            omp: ["amazon-bedrock"], template: "https://bedrock-runtime.{region}.amazonaws.com"),
        .init(
            "bedrock-mantle", "Bedrock Mantle", .global, env: "AWS_BEARER_TOKEN_BEDROCK",
            docs: "https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions.html", console: "https://console.aws.amazon.com/bedrock/", aliases: ["aws", "amazon", "bedrock"],
            omp: ["bedrock-mantle"], source: .omp, template: "https://bedrock-mantle.{region}.api.aws/openai/v1"),
        .init(
            "meta", "Meta Model API", .global, env: "MODEL_API_KEY", base: "https://api.meta.ai/v1",
            docs: "https://dev.meta.ai/docs/muse-spark-open/deploy", aliases: ["llama", "facebook"], omp: ["meta"], source: .omp),
        .init(
            "muse-code", "Meta Muse Code 登录", .global, aliases: ["meta", "muse"], omp: ["muse-code"],
            kind: .oauth, source: .omp),
        .init(
            "cohere", "Cohere", .global, env: "CO_API_KEY", base: "https://api.cohere.com/v2",
            docs: "https://docs.cohere.com/reference/about", console: "https://dashboard.cohere.com/",
            keys: "https://dashboard.cohere.com/api-keys", aliases: ["command", "rerank"]),
        .init(
            "sakana", "Sakana AI", .global, env: "SAKANA_API_KEY", base: "https://api.sakana.ai/v1",
            docs: "https://sakana.ai/fugu-release/",
            aliases: ["fugu"], omp: ["sakana"], source: .omp),
        .init(
            "inception", "Inception", .global, env: "INCEPTION_API_KEY", base: "https://api.inceptionlabs.ai/v1",
            docs: "https://docs.inceptionlabs.ai/", aliases: ["mercury"], omp: ["inception"], source: .omp),
        .init(
            "liquid", "Liquid AI", .global, env: "LIQUID_API_KEY", base: "https://api.liquid.ai",
            docs: "https://docs.liquid.ai/lfm/models/complete-library", aliases: ["lfm"], omp: ["liquid"], source: .omp),
    ]

    static let china: [Provider] = [
        .init(
            "deepseek", "DeepSeek", .china, env: "DEEPSEEK_API_KEY", base: "https://api.deepseek.com",
            docs: "https://api-docs.deepseek.com/zh-cn/", console: "https://platform.deepseek.com/usage",
            keys: "https://platform.deepseek.com/api_keys", zh: "深度求索", aliases: ["深度求索"], omp: ["deepseek"],
            probe: .deepseek, endpoint: "https://api.deepseek.com/user/balance", title: "账户余额"),
        .init(
            "moonshot-cn", "Kimi 国内站", .china, env: "MOONSHOT_API_KEY", base: "https://api.moonshot.cn/v1",
            docs: "https://platform.kimi.com/docs/api/balance", console: "https://platform.kimi.com/console",
            keys: "https://platform.kimi.com/console/api-keys", zh: "月之暗面",
            aliases: ["moonshot", "kimi", "月之暗面", "国内"], probe: .moonshot,
            endpoint: "https://api.moonshot.cn/v1/users/me/balance", title: "账户余额", unit: "CNY"),
        .init(
            "moonshot", "Kimi 国际站", .china, env: "MOONSHOT_API_KEY", base: "https://api.moonshot.ai/v1",
            docs: "https://platform.kimi.ai/docs/api/balance", console: "https://platform.kimi.ai/console",
            keys: "https://platform.kimi.ai/console/api-keys", zh: "月之暗面 Global",
            aliases: ["moonshot", "kimi", "月之暗面", "international"], omp: ["moonshot"], probe: .moonshot,
            endpoint: "https://api.moonshot.ai/v1/users/me/balance", title: "账户余额", unit: "USD"),
        .init(
            "kimi-code", "Kimi Code 国内", .coding, env: "KIMI_API_KEY", base: "https://api.kimi.com/coding/v1",
            docs: "https://www.kimi.com/code/docs/", zh: "月之暗面编程", aliases: ["kimi", "moonshot", "月之暗面"], omp: ["kimi-code"], source: .omp),
        .init(
            "kimi-code-global", "Kimi Code 国际", .coding, env: "KIMI_CODE_GLOBAL_API_KEY",
            base: "https://api.kimi.ai/coding/v1", docs: "https://www.kimi.ai/help/kimi-code/faq", zh: "月之暗面编程 Global", aliases: ["kimi", "moonshot"],
            omp: ["kimi-code-global"], source: .omp),
        .init(
            "siliconflow", "硅基流动", .china, env: "SILICONFLOW_CN_API_KEY", base: "https://api.siliconflow.cn/v1",
            docs: "https://api-docs.siliconflow.cn/docs/api/models-get", console: "https://cloud.siliconflow.cn/",
            keys: "https://cloud.siliconflow.cn/me/account/ak", zh: "SiliconFlow 国内站",
            aliases: ["siliconflow", "siliconcloud", "硅基", "国内"], omp: ["siliconflow-cn"],
            probe: .models, endpoint: "https://api.siliconflow.cn/v1/models"),
        .init(
            "siliconflow-intl", "SiliconFlow", .router, env: "SILICONFLOW_API_KEY",
            base: "https://api.siliconflow.com/v1", docs: "https://docs.siliconflow.com/en/api-reference/models/get-model-list",
            console: "https://cloud.siliconflow.com/", zh: "硅基流动国际站",
            aliases: ["硅基流动", "siliconcloud", "international"], omp: ["siliconflow"],
            probe: .models, endpoint: "https://api.siliconflow.com/v1/models"),
        .init(
            "zhipu", "智谱 BigModel", .china, env: "ZHIPUAI_API_KEY", base: "https://open.bigmodel.cn/api/paas/v4",
            docs: "https://docs.bigmodel.cn/", console: "https://bigmodel.cn/console/overview",
            keys: "https://bigmodel.cn/usercenter/proj-mgmt/apikeys", zh: "智谱清言",
            aliases: ["glm", "chatglm", "zhipu", "清言"]),
        .init(
            "zhipu-coding-plan", "智谱 GLM Coding Plan", .coding, env: "ZHIPU_API_KEY",
            base: "https://open.bigmodel.cn/api/coding/paas/v4", docs: "https://docs.bigmodel.cn/",
            keys: "https://bigmodel.cn/usercenter/proj-mgmt/apikeys", zh: "智谱编程套餐",
            aliases: ["glm", "zhipu", "coding plan"], omp: ["zhipu-coding-plan"]),
        .init(
            "zai", "Z.ai", .china, env: "ZAI_API_KEY", base: "https://api.z.ai/api/coding/paas/v4",
            docs: "https://docs.z.ai/", console: "https://z.ai/manage-apikey/apikey-list",
            zh: "智谱国际", aliases: ["glm", "zhipu", "zai"], omp: ["zai"]),
        .init(
            "dashscope", "阿里云百炼", .china, env: "DASHSCOPE_API_KEY",
            base: "https://dashscope.aliyuncs.com/compatible-mode/v1", docs: "https://help.aliyun.com/zh/model-studio/",
            console: "https://bailian.console.aliyun.com/", zh: "通义千问",
            aliases: ["qwen", "通义", "千问", "bailian", "dashscope", "aliyun"]),
        .init(
            "dashscope-intl", "Alibaba Model Studio", .china, env: "DASHSCOPE_API_KEY",
            base: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
            docs: "https://www.alibabacloud.com/help/en/model-studio/",
            console: "https://modelstudio.console.alibabacloud.com/", zh: "百炼国际站",
            aliases: ["qwen", "通义", "千问", "alibaba cloud"]),
        .init(
            "alibaba-coding-plan", "Alibaba Coding Plan", .coding, env: "ALIBABA_CODING_PLAN_API_KEY",
            base: "https://coding-intl.dashscope.aliyuncs.com/v1", docs: "https://www.alibabacloud.com/help/en/model-studio/coding-plan", zh: "百炼编程套餐",
            aliases: ["qwen", "通义", "bailian"], omp: ["alibaba-coding-plan"], source: .omp),
        .init(
            "alibaba-token-plan", "QwenCloud Token Plan", .coding, env: "ALIBABA_TOKEN_PLAN_API_KEY",
            base: "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1", docs: "https://www.alibabacloud.com/help/en/model-studio/base-url", zh: "通义 Token 套餐",
            aliases: ["qwen", "bailian"], omp: ["alibaba-token-plan"], source: .omp),
        .init(
            "qwen-portal", "Qwen Portal 登录", .china, docs: "https://qwenlm.github.io/qwen-code-docs/en/users/configuration/auth/", zh: "通义千问门户", aliases: ["qwen", "通义"],
            omp: ["qwen-portal"], kind: .oauth, source: .omp),
        .init(
            "minimax-cn", "MiniMax 国内站", .china, env: "MINIMAX_CN_API_KEY", base: "https://api.minimaxi.com/v1",
            docs: "https://platform.minimaxi.com/docs", console: "https://platform.minimaxi.com/",
            zh: "稀宇科技", aliases: ["minimax", "海螺", "hailuo"], omp: ["minimax-cn"]),
        .init(
            "minimax", "MiniMax 国际站", .china, env: "MINIMAX_API_KEY", base: "https://api.minimax.io/v1",
            docs: "https://platform.minimax.io/docs", console: "https://platform.minimax.io/",
            zh: "稀宇科技 Global", aliases: ["minimax", "海螺", "hailuo"], omp: ["minimax"]),
        .init(
            "minimax-code-cn", "MiniMax Coding Plan 国内", .coding, env: "MINIMAX_CODE_CN_API_KEY",
            base: "https://api.minimaxi.com/anthropic", docs: "https://platform.minimax.cn/docs", console: "https://platform.minimaxi.com/",
            zh: "MiniMax 编程套餐", aliases: ["minimax"], omp: ["minimax-code-cn"], source: .omp),
        .init(
            "minimax-code", "MiniMax Coding Plan 国际", .coding, env: "MINIMAX_CODE_API_KEY",
            base: "https://api.minimax.io/anthropic", docs: "https://platform.minimax.io/docs/coding-plan/intro", console: "https://platform.minimax.io/",
            zh: "MiniMax 编程套餐 Global", aliases: ["minimax"], omp: ["minimax-code"], source: .omp),
        .init(
            "stepfun", "StepFun", .china, env: "STEPFUN_API_KEY", base: "https://api.stepfun.ai/v1",
            docs: "https://platform.stepfun.ai/docs", zh: "阶跃星辰国际", aliases: ["step", "阶跃"], omp: ["stepfun"], source: .omp),
        .init(
            "stepfun-cn", "阶跃星辰", .china, env: "STEPFUN_API_KEY", base: "https://api.stepfun.com/v1",
            docs: "https://platform.stepfun.com/docs", console: "https://platform.stepfun.com/",
            zh: "StepFun 国内站", aliases: ["step", "stepfun"]),
        .init(
            "xiaomi", "Xiaomi MiMo", .china, env: "XIAOMI_API_KEY", base: "https://api.xiaomimimo.com/v1",
            docs: "https://platform.xiaomimimo.com/docs/", console: "https://platform.xiaomimimo.com/", zh: "小米 MiMo", aliases: ["mimo", "小米"],
            omp: ["xiaomi"], source: .omp),
        .init(
            "xiaomi-token-plan-cn", "MiMo Token Plan 中国", .coding, env: "XIAOMI_TOKEN_PLAN_CN_API_KEY",
            base: "https://token-plan-cn.xiaomimimo.com/v1", docs: "https://platform.xiaomimimo.com/docs/", zh: "小米 MiMo 套餐", aliases: ["mimo", "小米"],
            omp: ["xiaomi-token-plan-cn"], source: .omp),
        .init(
            "xiaomi-token-plan-sgp", "MiMo Token Plan 新加坡", .coding, env: "XIAOMI_TOKEN_PLAN_SGP_API_KEY",
            base: "https://token-plan-sgp.xiaomimimo.com/v1", docs: "https://platform.xiaomimimo.com/docs/", zh: "小米 MiMo 套餐", aliases: ["mimo", "小米"],
            omp: ["xiaomi-token-plan-sgp"], source: .omp),
        .init(
            "xiaomi-token-plan-ams", "MiMo Token Plan 阿姆斯特丹", .coding, env: "XIAOMI_TOKEN_PLAN_AMS_API_KEY",
            base: "https://token-plan-ams.xiaomimimo.com/v1", docs: "https://platform.xiaomimimo.com/docs/", zh: "小米 MiMo 套餐", aliases: ["mimo", "小米"],
            omp: ["xiaomi-token-plan-ams"], source: .omp),
        .init(
            "qianfan", "百度千帆", .china, env: "QIANFAN_API_KEY", base: "https://qianfan.baidubce.com/v2",
            docs: "https://cloud.baidu.com/doc/qianfan/index.html", console: "https://console.bce.baidu.com/qianfan/",
            zh: "文心", aliases: ["baidu", "ernie", "文心一言", "qianfan"], omp: ["qianfan"]),
        .init(
            "ark", "火山方舟", .china, env: "ARK_API_KEY", base: "https://ark.cn-beijing.volces.com/api/v3",
            docs: "https://www.volcengine.com/docs/82379", console: "https://console.volcengine.com/ark",
            zh: "豆包", aliases: ["doubao", "volcengine", "火山引擎", "字节", "bytedance"]),
        .init(
            "hunyuan", "腾讯混元", .china, env: "HUNYUAN_API_KEY", base: "https://api.hunyuan.cloud.tencent.com/v1",
            docs: "https://cloud.tencent.com/document/product/1729", console: "https://console.cloud.tencent.com/hunyuan",
            zh: "Hunyuan", aliases: ["tencent", "腾讯", "元宝"]),
    ]

    static let router: [Provider] = [
        .init(
            "openrouter", "OpenRouter", .router, env: "OPENROUTER_API_KEY", base: "https://openrouter.ai/api/v1",
            docs: "https://openrouter.ai/docs", console: "https://openrouter.ai/settings/credits",
            keys: "https://openrouter.ai/settings/keys", aliases: ["路由"], omp: ["openrouter"],
            probe: .openrouter, endpoint: "https://openrouter.ai/api/v1/key", title: "密钥限额"),
        .init(
            "together", "Together AI", .router, env: "TOGETHER_API_KEY", base: "https://api.together.ai/v1",
            docs: "https://docs.together.ai/docs/inference/openai-compatibility", console: "https://api.together.ai/",
            keys: "https://api.together.ai/settings/projects/~current/api-keys",
            aliases: ["together"], omp: ["together"], probe: .togetherModels, endpoint: "https://api.together.ai/v1/models"),
        .init(
            "fireworks", "Fireworks AI", .router, env: "FIREWORKS_API_KEY", base: "https://api.fireworks.ai/inference/v1",
            docs: "https://docs.fireworks.ai/", console: "https://app.fireworks.ai/", omp: ["fireworks"],
            // /inference/v1/models answers 500 for a valid key with no deployment (OMP compat rules).
            probe: .fireworksModels, endpoint: "https://api.fireworks.ai/v1/accounts/fireworks/models"),
        .init(
            "groq", "Groq", .router, env: "GROQ_API_KEY", base: "https://api.groq.com/openai/v1",
            docs: "https://console.groq.com/docs/models", console: "https://console.groq.com/",
            keys: "https://console.groq.com/keys", aliases: ["lpu"], omp: ["groq"],
            probe: .models, endpoint: "https://api.groq.com/openai/v1/models"),
        .init(
            "cerebras", "Cerebras", .router, env: "CEREBRAS_API_KEY", base: "https://api.cerebras.ai/v1",
            docs: "https://inference-docs.cerebras.ai/api-reference/models/list-models", console: "https://cloud.cerebras.ai/", omp: ["cerebras"],
            probe: .models, endpoint: "https://api.cerebras.ai/v1/models"),
        .init(
            "deepinfra", "DeepInfra", .router, env: "DEEPINFRA_API_KEY", base: "https://api.deepinfra.com/v1/openai",
            docs: "https://deepinfra.com/docs", console: "https://deepinfra.com/dash", omp: ["deepinfra"]),
        .init(
            "sambanova", "SambaNova", .router, env: "SAMBANOVA_API_KEY", base: "https://api.sambanova.ai/v1",
            docs: "https://docs.sambanova.ai/", console: "https://cloud.sambanova.ai/", omp: ["sambanova"]),
        .init(
            "nvidia", "NVIDIA NIM", .router, env: "NVIDIA_API_KEY", base: "https://integrate.api.nvidia.com/v1",
            docs: "https://docs.api.nvidia.com/", console: "https://build.nvidia.com/", zh: "英伟达",
            aliases: ["nim", "英伟达"], omp: ["nvidia"]),
        .init(
            "huggingface", "Hugging Face", .router, env: "HF_TOKEN", base: "https://router.huggingface.co/v1",
            docs: "https://huggingface.co/docs/inference-providers/index", console: "https://huggingface.co/settings/billing",
            keys: "https://huggingface.co/settings/tokens", zh: "抱抱脸", aliases: ["hf", "抱抱脸"], omp: ["huggingface"]),
        .init(
            "vercel-ai-gateway", "Vercel AI Gateway", .router, env: "AI_GATEWAY_API_KEY",
            base: "https://ai-gateway.vercel.sh/v1", docs: "https://vercel.com/docs/ai-gateway",
            console: "https://vercel.com/dashboard", aliases: ["vercel"], omp: ["vercel-ai-gateway"]),
        .init(
            "cloudflare-ai-gateway", "Cloudflare AI Gateway", .router, env: "CLOUDFLARE_AI_GATEWAY_API_KEY",
            docs: "https://developers.cloudflare.com/ai-gateway/", console: "https://dash.cloudflare.com/",
            aliases: ["cloudflare", "cf"], omp: ["cloudflare-ai-gateway"],
            template: "https://gateway.ai.cloudflare.com/v1/{account}/{gateway}", ident: "CLOUDFLARE_ACCOUNT_ID"),
        .init(
            "cloudflare-workers-ai", "Cloudflare Workers AI", .router, env: "CLOUDFLARE_API_TOKEN",
            docs: "https://developers.cloudflare.com/workers-ai/", console: "https://dash.cloudflare.com/",
            keys: "https://dash.cloudflare.com/profile/api-tokens", aliases: ["cloudflare", "cf"],
            omp: ["cloudflare-workers-ai"], template: "https://api.cloudflare.com/client/v4/accounts/{account}/ai/run",
            ident: "CLOUDFLARE_ACCOUNT_ID"),
        .init(
            "novita", "Novita AI", .router, env: "NOVITA_API_KEY", base: "https://api.novita.ai/openai/v1",
            docs: "https://novita.ai/docs", console: "https://novita.ai/settings/key-management", omp: ["novita"]),
        .init(
            "venice", "Venice AI", .router, env: "VENICE_API_KEY", base: "https://api.venice.ai/api/v1",
            docs: "https://docs.venice.ai/", console: "https://venice.ai/settings/api", omp: ["venice"]),
        .init(
            "nanogpt", "NanoGPT", .router, env: "NANO_GPT_API_KEY", base: "https://nano-gpt.com/api/v1",
            docs: "https://docs.nano-gpt.com/", console: "https://nano-gpt.com/api", omp: ["nanogpt"], source: .omp),
        .init(
            "zenmux", "ZenMux", .router, env: "ZENMUX_API_KEY", base: "https://zenmux.ai/api/v1",
            docs: "https://zenmux.ai/docs/", console: "https://zenmux.ai/", omp: ["zenmux"], source: .omp),
        .init(
            "kilo", "Kilo Gateway", .router, env: "KILO_API_KEY", base: "https://api.kilo.ai/api/gateway",
            docs: "https://kilo.ai/docs/gateway", console: "https://app.kilo.ai/", aliases: ["kilo code"], omp: ["kilo"], source: .omp),
        .init(
            "ollama-cloud", "Ollama Cloud", .router, env: "OLLAMA_CLOUD_API_KEY", base: "https://ollama.com",
            docs: "https://docs.ollama.com/cloud", keys: "https://ollama.com/settings/keys", aliases: ["ollama"],
            omp: ["ollama-cloud"]),
        .init(
            "scaleway", "Scaleway Generative APIs", .router, env: "SCW_SECRET_KEY", base: "https://api.scaleway.ai/v1",
            docs: "https://www.scaleway.com/en/docs/generative-apis/", console: "https://console.scaleway.com/",
            omp: ["scaleway"]),
        .init(
            "baseten", "Baseten", .router, env: "BASETEN_API_KEY", base: "https://inference.baseten.co/v1",
            docs: "https://docs.baseten.co/", console: "https://app.baseten.co/", omp: ["baseten"]),
        .init(
            "chutes", "Chutes", .router, env: "CHUTES_API_KEY", base: "https://llm.chutes.ai/v1",
            docs: "https://chutes.ai/docs/getting-started/authentication/", console: "https://chutes.ai/", omp: ["chutes"], source: .omp),
        .init(
            "coreweave", "CoreWeave Inference", .router, env: "COREWEAVE_API_KEY",
            base: "https://api.inference.wandb.ai/v1", docs: "https://docs.coreweave.com/products/inference", aliases: ["wandb", "weights & biases"], omp: ["coreweave"],
            source: .omp),
        .init(
            "gmi-cloud", "GMI Cloud", .router, env: "GMI_API_KEY", base: "https://api.gmi-serving.com/v1",
            docs: "https://docs.gmicloud.ai/quickstart", omp: ["gmi-cloud"], source: .omp),
        .init(
            "modular", "Modular", .router, env: "MODULAR_API_KEY", base: "https://api.modular.com/v1",
            docs: "https://docs.modular.com/",
            aliases: ["max", "mojo"], omp: ["modular"], source: .omp),
        .init(
            "aimlapi", "AIML API", .router, env: "AIMLAPI_API_KEY", base: "https://api.aimlapi.com/v1",
            docs: "https://docs.aimlapi.com/", omp: ["aimlapi"], source: .omp),
        .init(
            "aiand", "ai&", .router, env: "AIAND_API_KEY", base: "https://api.aiand.com/v1",
            docs: "https://docs.aiand.com/authentication/", aliases: ["aiand"], omp: ["aiand"], source: .omp),
        .init(
            "coralbricks", "CoralBricks", .router, env: "CORAL_API_KEY", base: "https://inference.coralbricks.ai/v1",
            docs: "https://www.coralbricks.ai/docs", omp: ["coralbricks"], source: .omp),
        .init(
            "coralbricks-subscription", "CoralBricks 订阅", .coding, env: "CORAL_SUBSCRIPTION_KEY",
            base: "https://inference.coralbricks.ai/v1", docs: "https://www.coralbricks.ai/docs", aliases: ["coralbricks"],
            omp: ["coralbricks-subscription"], source: .omp),
        .init(
            "verda", "Verda Inference", .router, env: "VERDA_INFERENCE_API_KEY", base: "https://inference.verda.com/v1",
            docs: "https://docs.verda.com/inference/", omp: ["verda"], source: .omp),
        .init("otari", "Otari", .router, env: "OTARI_API_KEY", docs: "https://github.com/mozilla-ai/otari/blob/main/docs/api-reference.md", omp: ["otari"], source: .omp),
        .init(
            "arkanecloud", "ArkaneCloud", .router, env: "ARKANECLOUD_API_KEY",
            base: "https://console.arkanecloud.com/api/v2", docs: "https://docs.arkanecloud.com/arkane-cloud/inference/api/authentication-in-the-arkane-cloud-api", omp: ["arkanecloud"], source: .omp),
        .init(
            "helmcode", "Helmcode", .router, env: "HELMCODE_API_KEY", base: "https://api.helmcode.com/v1",
            docs: "https://helmcode.com/docs", omp: ["helmcode"], source: .omp),
        .init(
            "wafer-serverless", "Wafer Serverless", .router, env: "WAFER_SERVERLESS_API_KEY",
            base: "https://pass.wafer.ai/v1", omp: ["wafer-serverless"], source: .omp),
        .init(
            "litellm", "LiteLLM Proxy", .router, env: "LITELLM_API_KEY", docs: "https://docs.litellm.ai/",
            aliases: ["proxy", "自建网关"], omp: ["litellm"], template: "https://{your-litellm-proxy}"),
        .init(
            "bifrost", "Bifrost Gateway", .router, env: "BIFROST_API_KEY", docs: "https://docs.getbifrost.ai/", aliases: ["gateway"], omp: ["bifrost"],
            source: .omp, template: "https://{your-bifrost-gateway}"),
        .init(
            "modal", "Modal", .router, env: "MODAL_PROXY_TOKEN", docs: "https://modal.com/docs",
            console: "https://modal.com/settings", omp: ["modal"], template: "https://{workspace}--{app}.modal.run"),
        .init(
            "snowflake", "Snowflake Cortex", .router, env: "SNOWFLAKE_PAT",
            docs: "https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-rest-api",
            omp: ["snowflake"], template: "https://{account}.snowflakecomputing.com/api/v2/cortex",
            ident: "SNOWFLAKE_ACCOUNT"),
        .init(
            "nace", "Nace", .router, env: "NACE_API_KEY", base: "https://console.nace.ai", docs: "https://console.nace.ai/docs/drex/guides/authentication", omp: ["nace"],
            source: .omp),
        .init(
            "typesafe", "TypeSafe", .router, env: "TYPESAFE_API_KEY", base: "https://api.typesafe.ai",
            docs: "https://api.typesafe.ai/docs", omp: ["typesafe"], source: .omp),
        .init(
            "stencil", "Stencil", .router, env: "STENCIL_API_KEY", base: "https://cloud.stencil.so/v1",
            omp: ["stencil"], source: .omp),
        .init(
            "singularityapi-dev", "SingularityAPI Dev", .router, env: "SINGULARITYAPI_DEV_API_KEY",
            docs: "https://docs.singularityapi.dev/get-started/quickstart", aliases: ["singularity"], omp: ["singularityapi-dev"], source: .omp),
        .init(
            "singularityapi-tech", "SingularityAPI Tech", .router, env: "SINGULARITYAPI_TECH_API_KEY",
            aliases: ["singularity"], omp: ["singularityapi-tech"], source: .omp),
        .init(
            "yolo-auto", "Yolo-Auto", .router, env: "YOLO_AUTO_API_KEY", base: "https://yolo-auto.com/v1",
            omp: ["yolo-auto"], source: .omp),
        .init(
            "refuseless", "Refuseless", .router, env: "REFUSELESS_API_KEY", base: "https://api.refuseless.com/v1",
            omp: ["refuseless"], source: .omp),
        .init(
            "abliteration", "Abliteration", .router, env: "ABLITERATION_API_KEY",
            base: "https://api.abliteration.ai/v1", docs: "https://abliteration.ai/docs/openai-compatibility", omp: ["abliteration"], source: .omp),
        .init(
            "synthetic", "Synthetic", .router, env: "SYNTHETIC_API_KEY", base: "https://api.synthetic.new/openai/v1",
            docs: "https://dev.synthetic.new/docs/api/getting-started", omp: ["synthetic"], source: .omp),
    ]

    static let coding: [Provider] = [
        .init(
            "opencode-go", "OpenCode Go", .coding, env: "OPENCODE_API_KEY", base: "https://opencode.ai/inference/go",
            docs: "https://opencode.ai/docs/console/go/", console: "https://opencode.ai/console",
            keys: "https://opencode.ai/console", zh: "编程订阅",
            aliases: ["open go", "opengo", "opencode go", "opencode", "sst"], omp: ["opencode-go"],
            probe: .opencodeGo, endpoint: "https://opencode.ai/inference/go/v1/usage", title: "套餐用量",
            unit: "percent"),
        .init(
            "opencode-zen", "OpenCode Zen", .coding, env: "OPENCODE_API_KEY", base: "https://opencode.ai/inference",
            docs: "https://opencode.ai/docs/", console: "https://opencode.ai/console",
            aliases: ["opencode", "zen"], omp: ["opencode-zen"]),
        .init(
            "github-copilot", "GitHub Copilot 登录", .coding, docs: "https://docs.github.com/copilot",
            console: "https://github.com/settings/copilot", aliases: ["copilot", "github"],
            omp: ["github-copilot"], kind: .oauth),
        .init(
            "cursor", "Cursor 登录", .coding, docs: "https://docs.cursor.com/", console: "https://cursor.com/dashboard",
            omp: ["cursor"], kind: .oauth),
        .init(
            "devin", "Devin", .coding, env: "DEVIN_API_KEY", docs: "https://docs.devin.ai/",
            console: "https://app.devin.ai/", aliases: ["windsurf", "cognition"], omp: ["devin"],
            template: "https://server.codeium.com"),
        .init(
            "factory-droid", "Factory Droid 登录", .coding, docs: "https://docs.factory.ai/",
            console: "https://app.factory.ai/", aliases: ["factory", "droid"], omp: ["factory-droid"], kind: .oauth),
        .init(
            "kiro", "Kiro", .coding, env: "KIRO_API_KEY", docs: "https://kiro.dev/docs/", console: "https://kiro.dev/",
            omp: ["kiro"]),
        .init(
            "cline-pass", "ClinePass", .coding, env: "CLINE_API_KEY", base: "https://api.cline.bot/api/v1",
            docs: "https://docs.cline.bot/", console: "https://app.cline.bot/", aliases: ["cline"],
            omp: ["cline-pass"]),
        .init(
            "commandcode", "Command Code", .coding, env: "COMMAND_CODE_API_KEY",
            base: "https://api.commandcode.ai/provider", docs: "https://commandcode.ai/blog/introducing-the-command-code-provider-api", omp: ["commandcode"], source: .omp),
        .init(
            "charm-hyper", "Charm Hyper", .coding, env: "CHARM_HYPER_API_KEY", docs: "https://hyper-docs.charm.land/docs/api/authentication/", aliases: ["charm", "crush"],
            omp: ["charm-hyper"], source: .omp),
        .init(
            "firepass", "Fireworks FirePass", .coding, env: "FIREPASS_API_KEY",
            base: "https://api.fireworks.ai/inference/v1", docs: "https://docs.fireworks.ai/", aliases: ["fireworks"], omp: ["firepass"], source: .omp),
        .init(
            "umans", "Umans AI Coding Plan", .coding, env: "UMANS_AI_CODING_PLAN_API_KEY",
            base: "https://api.code.umans.ai", omp: ["umans"], source: .omp),
        .init(
            "gitlab-duo", "GitLab Duo", .coding, env: "GITLAB_TOKEN",
            base: "https://cloud.gitlab.com/ai/v1/proxy/openai/v1", docs: "https://docs.gitlab.com/user/gitlab_duo/",
            keys: "https://gitlab.com/-/user_settings/personal_access_tokens", aliases: ["gitlab", "duo agent"],
            omp: ["gitlab-duo", "gitlab-duo-agent"]),
    ]

    static let local: [Provider] = [
        .init(
            // Optional keys (OMP docs): keyless by default, a key can be stored when the server requires one.
            "ollama", "Ollama 本地", .local, env: "OLLAMA_API_KEY", base: "http://127.0.0.1:11434",
            docs: "https://docs.ollama.com/", aliases: ["llama"], omp: ["ollama"]),
        .init(
            "lm-studio", "LM Studio", .local, env: "LM_STUDIO_API_KEY", base: "http://127.0.0.1:1234/v1",
            docs: "https://lmstudio.ai/docs", aliases: ["lmstudio"], omp: ["lm-studio"]),
        .init(
            "vllm", "vLLM", .local, env: "VLLM_API_KEY", base: "http://127.0.0.1:8000/v1", docs: "https://docs.vllm.ai/",
            omp: ["vllm"]),
        .init(
            "apple", "Apple 端侧模型", .local, docs: "https://developer.apple.com/documentation/foundationmodels",
            aliases: ["foundation models", "苹果"], omp: ["apple"], kind: .local),
        .init("local", "OMP 本地推理", .local, docs: "https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/local-models.md", aliases: ["omp"], omp: ["local"], kind: .local, source: .omp),
        .init("web", "OMP 网页搜索", .local, docs: "https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/tools/web_search.md", aliases: ["omp", "search"], omp: ["web"], kind: .local, source: .omp),
        // OMP endpoint types for local engines. Not OMP provider ids, so `omp` stays empty.
        .init(
            "llama-cpp", "llama.cpp", .local, env: "LLAMA_CPP_API_KEY", base: "http://127.0.0.1:8080", docs: "https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md",
            aliases: ["llama.cpp", "llamacpp", "llama-server", "gguf", "omp 本地引擎"]),
        .init("dynamo", "NVIDIA Dynamo", .local, docs: "https://docs.nvidia.com/dynamo/latest/cli/getting-started/quickstart", aliases: ["nvidia dynamo", "omp 本地引擎"], kind: .local),
        .init("koboldcpp", "KoboldCpp", .local, docs: "https://github.com/LostRuins/koboldcpp", aliases: ["kobold", "omp 本地引擎"], kind: .local),
        .init("lmdeploy", "LMDeploy", .local, docs: "https://lmdeploy.readthedocs.io/en/stable/get_started/get_started.html", aliases: ["internlm", "omp 本地引擎"], kind: .local),
        .init("localai", "LocalAI", .local, docs: "https://localai.io/docs/", aliases: ["local ai", "omp 本地引擎"], kind: .local),
        .init("mistral-rs", "mistral.rs", .local, docs: "https://github.com/EricLBuehler/mistral.rs", aliases: ["mistral.rs", "mistralrs", "omp 本地引擎"], kind: .local),
        .init("mlx-lm", "MLX LM", .local, docs: "https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/SERVER.md", aliases: ["mlx", "mlx_lm", "apple silicon", "omp 本地引擎"], kind: .local),
        .init("sglang", "SGLang", .local, docs: "https://github.com/sgl-project/sglang", aliases: ["sgl", "omp 本地引擎"], kind: .local),
        .init("tabbyapi", "TabbyAPI", .local, docs: "https://github.com/theroyallab/tabbyAPI", aliases: ["tabby", "exllama", "omp 本地引擎"], kind: .local),
        .init("tensorrt-llm", "TensorRT-LLM", .local, docs: "https://nvidia.github.io/TensorRT-LLM/commands/trtllm-serve.html", aliases: ["trtllm", "tensorrt", "omp 本地引擎"], kind: .local),
        .init("xinference", "Xinference", .local, docs: "https://inference.readthedocs.io/en/stable/user_guide/auth_system.html", aliases: ["xorbits", "omp 本地引擎"], kind: .local),
    ]
}

// MARK: - Other credentials

extension Provider {
    static let others: [Provider] = [
        .init(
            "tavily", "Tavily", .search, env: "TAVILY_API_KEY", base: "https://api.tavily.com",
            docs: "https://docs.tavily.com/", console: "https://app.tavily.com/", keys: "https://app.tavily.com/",
            probe: .tavily, endpoint: "https://api.tavily.com/usage", title: "积分用量"),
        .init(
            "tinyfish", "TinyFish", .search, env: "TINYFISH_API_KEY", base: "https://api.search.tinyfish.ai",
            docs: "https://docs.tinyfish.ai/"),
        .init(
            "keenable", "Keenable", .search, env: "KEENABLE_API_KEY", base: "https://api.keenable.ai/v1",
            docs: "https://docs.keenable.ai/api-reference/search"),
        .init(
            "sofya", "Sofya", .search, env: "SOFYA_API_KEY", base: "https://sofya.co/v1", docs: "https://sofya.co/docs#search"),
        .init(
            "exa", "Exa", .search, env: "EXA_API_KEY", base: "https://api.exa.ai", docs: "https://docs.exa.ai/",
            console: "https://dashboard.exa.ai/", keys: "https://dashboard.exa.ai/api-keys"),
        .init(
            "brave", "Brave Search API", .search, env: "BRAVE_API_KEY", base: "https://api.search.brave.com/res/v1",
            docs: "https://api-dashboard.search.brave.com/app/documentation",
            console: "https://api-dashboard.search.brave.com/", keys: "https://api-dashboard.search.brave.com/app/keys",
            aliases: ["brave"]),
        .init(
            "perplexity", "Perplexity", .search, env: "PERPLEXITY_API_KEY", base: "https://api.perplexity.ai",
            docs: "https://docs.perplexity.ai/", console: "https://www.perplexity.ai/account/api",
            aliases: ["sonar"]),
        .init(
            "serpapi", "SerpApi", .search, env: "SERPAPI_API_KEY", base: "https://serpapi.com",
            docs: "https://serpapi.com/search-api", console: "https://serpapi.com/dashboard",
            keys: "https://serpapi.com/manage-api-key", aliases: ["google search", "serp"]),
        .init(
            "kagi", "Kagi Search", .search, env: "KAGI_API_KEY", base: "https://kagi.com/api/v0",
            docs: "https://help.kagi.com/kagi/api/overview.html"),
        .init(
            "parallel", "Parallel", .search, env: "PARALLEL_API_KEY", base: "https://api.parallel.ai",
            docs: "https://docs.parallel.ai/", console: "https://platform.parallel.ai/"),
        .init(
            "firecrawl", "Firecrawl", .scrape, env: "FIRECRAWL_API_KEY", base: "https://api.firecrawl.dev/v2",
            docs: "https://docs.firecrawl.dev/", console: "https://www.firecrawl.dev/app",
            keys: "https://www.firecrawl.dev/app/api-keys", aliases: ["爬虫", "crawl"],
            probe: .firecrawl, endpoint: "https://api.firecrawl.dev/v2/team/credit-usage", title: "团队积分"),
        .init(
            "jina", "Jina AI", .scrape, env: "JINA_API_KEY", base: "https://r.jina.ai",
            docs: "https://jina.ai/reader/", console: "https://jina.ai/api-dashboard/",
            aliases: ["reader", "embeddings", "爬虫"]),
        .init(
            "apify", "Apify", .scrape, env: "APIFY_TOKEN", base: "https://api.apify.com/v2",
            docs: "https://docs.apify.com/api/v2", console: "https://console.apify.com/",
            keys: "https://console.apify.com/settings/integrations", aliases: ["爬虫", "actor"]),
        .init(
            "browserbase", "Browserbase", .scrape, env: "BROWSERBASE_API_KEY", base: "https://api.browserbase.com/v1",
            docs: "https://docs.browserbase.com/", console: "https://www.browserbase.com/settings",
            aliases: ["browser", "浏览器"]),
        .init(
            "elevenlabs", "ElevenLabs", .media, env: "ELEVENLABS_API_KEY", base: "https://api.elevenlabs.io/v1",
            docs: "https://elevenlabs.io/docs/api-reference/user/subscription/get",
            console: "https://elevenlabs.io/app/subscription", keys: "https://elevenlabs.io/app/settings/api-keys",
            zh: "语音合成", aliases: ["tts", "语音", "11labs"], probe: .elevenlabs,
            endpoint: "https://api.elevenlabs.io/v1/user/subscription", title: "字符用量", unit: "characters"),
        .init(
            "deepgram", "Deepgram", .media, env: "DEEPGRAM_API_KEY", base: "https://api.deepgram.com/v1",
            docs: "https://developers.deepgram.com/docs", console: "https://console.deepgram.com/",
            aliases: ["stt", "语音识别"]),
        .init(
            "assemblyai", "AssemblyAI", .media, env: "ASSEMBLYAI_API_KEY", base: "https://api.assemblyai.com",
            docs: "https://www.assemblyai.com/docs", console: "https://www.assemblyai.com/dashboard",
            aliases: ["stt", "转写"]),
        .init(
            "fal", "fal", .image, env: "FAL_KEY", base: "https://fal.run", docs: "https://docs.fal.ai/",
            console: "https://fal.ai/dashboard", keys: "https://fal.ai/dashboard/keys", aliases: ["flux", "生图"]),
        .init(
            "replicate", "Replicate", .image, env: "REPLICATE_API_TOKEN", base: "https://api.replicate.com/v1",
            docs: "https://replicate.com/docs/reference/http", console: "https://replicate.com/account",
            keys: "https://replicate.com/account/api-tokens", aliases: ["生图"],
            probe: .replicate, endpoint: "https://api.replicate.com/v1/account"),
        .init(
            "stability", "Stability AI", .image, env: "STABILITY_API_KEY", base: "https://api.stability.ai",
            docs: "https://platform.stability.ai/docs/api-reference", console: "https://platform.stability.ai/account/credits",
            keys: "https://platform.stability.ai/account/keys", aliases: ["stable diffusion", "sd", "生图"],
            probe: .stability, endpoint: "https://api.stability.ai/v1/user/balance", title: "账户积分",
            unit: "credits"),
        .init(
            "github", "GitHub", .cloud, env: "GITHUB_TOKEN", base: "https://api.github.com",
            docs: "https://docs.github.com/zh/rest", console: "https://github.com/settings/billing",
            keys: "https://github.com/settings/tokens", aliases: ["gh", "pat"]),
        .init(
            "gitlab", "GitLab", .cloud, env: "GITLAB_TOKEN", base: "https://gitlab.com/api/v4",
            docs: "https://docs.gitlab.com/api/rest/", console: "https://gitlab.com/",
            keys: "https://gitlab.com/-/user_settings/personal_access_tokens", aliases: ["pat", "极狐"]),
        .init(
            "cloudflare", "Cloudflare", .cloud, env: "CLOUDFLARE_API_TOKEN", base: "https://api.cloudflare.com/client/v4",
            docs: "https://developers.cloudflare.com/fundamentals/api/get-started/create-token/", console: "https://dash.cloudflare.com/",
            keys: "https://dash.cloudflare.com/profile/api-tokens", aliases: ["cf", "dns", "workers", "r2"],
            probe: .cloudflareToken, endpoint: "https://api.cloudflare.com/client/v4/user/tokens/verify",
            ident: "CLOUDFLARE_ACCOUNT_ID"),
        .init(
            "vercel", "Vercel", .cloud, env: "VERCEL_TOKEN", base: "https://api.vercel.com",
            docs: "https://vercel.com/docs/rest-api", console: "https://vercel.com/dashboard",
            keys: "https://vercel.com/account/settings/tokens", aliases: ["部署"]),
        .init(
            "netlify", "Netlify", .cloud, env: "NETLIFY_AUTH_TOKEN", base: "https://api.netlify.com/api/v1",
            docs: "https://docs.netlify.com/api-and-cli-guides/api-guides/get-started-with-api/",
            console: "https://app.netlify.com/", keys: "https://app.netlify.com/user/applications", aliases: ["部署"]),
        .init(
            "digitalocean", "DigitalOcean", .cloud, env: "DIGITALOCEAN_TOKEN", base: "https://api.digitalocean.com/v2",
            docs: "https://docs.digitalocean.com/reference/api/reference/account/", console: "https://cloud.digitalocean.com/",
            keys: "https://cloud.digitalocean.com/account/api/tokens", aliases: ["do", "vps", "服务器"],
            probe: .digitalOcean, endpoint: "https://api.digitalocean.com/v2/account"),
        .init(
            "aws", "AWS 访问密钥", .cloud, env: "AWS_SECRET_ACCESS_KEY",
            docs: "https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_access-keys.html",
            console: "https://console.aws.amazon.com/iam/", zh: "亚马逊云", aliases: ["amazon", "s3", "iam", "亚马逊"],
            template: "https://{service}.{region}.amazonaws.com", ident: "AWS_ACCESS_KEY_ID"),
        .init(
            "aliyun", "阿里云 AccessKey", .cloud, env: "ALIBABA_CLOUD_ACCESS_KEY_SECRET",
            docs: "https://help.aliyun.com/zh/ram/user-guide/create-an-accesskey-pair",
            console: "https://ram.console.aliyun.com/manage/ak", zh: "Alibaba Cloud", aliases: ["alibaba", "oss", "ram"],
            template: "https://{product}.{region}.aliyuncs.com", ident: "ALIBABA_CLOUD_ACCESS_KEY_ID"),
        .init(
            "tencentcloud", "腾讯云 API 密钥", .cloud, env: "TENCENTCLOUD_SECRET_KEY",
            docs: "https://cloud.tencent.com/document/product/598/40488",
            console: "https://console.cloud.tencent.com/cam/capi", zh: "Tencent Cloud", aliases: ["tencent", "cos", "腾讯"],
            template: "https://{service}.tencentcloudapi.com", ident: "TENCENTCLOUD_SECRET_ID"),
        .init(
            "npm", "npm", .cloud, env: "NPM_TOKEN", base: "https://registry.npmjs.org",
            docs: "https://docs.npmjs.com/about-access-tokens", console: "https://www.npmjs.com/",
            aliases: ["node", "registry"]),
        .init(
            "amap", "高德地图", .cloud, env: "AMAP_KEY", base: "https://restapi.amap.com/v3",
            docs: "https://lbs.amap.com/api/webservice/summary", console: "https://console.amap.com/dev/key/app",
            zh: "AMap", aliases: ["gaode", "地图", "高德"]),
        .init(
            "ssh", "SSH 服务器", .server, docs: "https://man.openbsd.org/ssh_config",
            zh: "远程主机", aliases: ["server", "vps", "主机", "服务器", "openssh"], kind: .server, title: "连接信息"),
        .init(
            "supabase", "Supabase", .data, env: "SUPABASE_ACCESS_TOKEN", base: "https://api.supabase.com/v1",
            docs: "https://supabase.com/docs/reference/api/introduction", console: "https://supabase.com/dashboard",
            keys: "https://supabase.com/dashboard/account/tokens", aliases: ["postgres", "数据库"]),
        .init(
            "neon", "Neon", .data, env: "NEON_API_KEY", base: "https://console.neon.tech/api/v2",
            docs: "https://api-docs.neon.tech/reference/getting-started-with-neon-api",
            console: "https://console.neon.tech/", aliases: ["postgres", "数据库"]),
        .init(
            "pinecone", "Pinecone", .data, env: "PINECONE_API_KEY", base: "https://api.pinecone.io",
            docs: "https://docs.pinecone.io/", console: "https://app.pinecone.io/", aliases: ["vector", "向量"]),
        .init(
            "notion", "Notion", .collab, env: "NOTION_TOKEN", base: "https://api.notion.com/v1",
            docs: "https://developers.notion.com/", console: "https://www.notion.so/profile/integrations",
            aliases: ["笔记"]),
        .init(
            "slack", "Slack", .collab, env: "SLACK_BOT_TOKEN", base: "https://slack.com/api",
            docs: "https://docs.slack.dev/", console: "https://api.slack.com/apps", aliases: ["bot", "消息"]),
        .init(
            "sentry", "Sentry", .collab, env: "SENTRY_AUTH_TOKEN", base: "https://sentry.io/api/0",
            docs: "https://docs.sentry.io/api/", console: "https://sentry.io/",
            keys: "https://sentry.io/settings/account/api/auth-tokens/", aliases: ["监控", "error"]),
        .init(
            "figma", "Figma", .collab, env: "FIGMA_TOKEN", base: "https://api.figma.com/v1",
            docs: "https://developers.figma.com/docs/rest-api/", console: "https://www.figma.com/settings",
            aliases: ["设计"]),
        .init(
            "resend", "Resend", .collab, env: "RESEND_API_KEY", base: "https://api.resend.com",
            docs: "https://resend.com/docs", console: "https://resend.com/overview", keys: "https://resend.com/api-keys",
            aliases: ["email", "邮件"]),
        .init(
            "sendgrid", "SendGrid", .collab, env: "SENDGRID_API_KEY", base: "https://api.sendgrid.com/v3",
            docs: "https://www.twilio.com/docs/sendgrid/api-reference", console: "https://app.sendgrid.com/",
            aliases: ["twilio", "email", "邮件"]),
    ]
}

public struct Handle: Equatable {
    public let provider: Provider
    public let alias: String
    public var raw: String { "kv://\(provider.id)/\(alias)" }

    public init(_ raw: String) throws {
        let parts = raw.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
        guard raw.hasPrefix("kv://"), parts.count == 2 else { throw NokeyError.invalidHandle }
        let id = String(parts[0])
        guard let service = id == "custom" ? Provider.bookmark : Provider.named(id), service.saveable || id == "custom"
        else { throw NokeyError.invalidHandle }
        let value = String(parts[1])
        guard (1...24).contains(value.utf8.count), let first = value.utf8.first,
            (97...122).contains(first),
            value.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
            !["sk-", "ghp_", "github_pat_", "tvly-", "fc-", "aiza", "token-"].contains(where: value.hasPrefix)
        else { throw NokeyError.invalidHandle }
        provider = service
        alias = value
    }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.raw == rhs.raw }
}

/// User-supplied URLs are bookmarks. They cannot be turned into a probe.
public struct Bookmark: Codable, Equatable {
    public let docs, base, env: String

    public init(docs: String, base: String, env: String) throws {
        guard Self.publicLink(docs), Self.publicLink(base),
            env.range(of: #"\A[A-Z][A-Z0-9_]{1,47}\z"#, options: .regularExpression) != nil
        else { throw NokeyError.invalidBookmark }
        self.docs = docs
        self.base = base
        self.env = env
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            docs: c.decode(String.self, forKey: .docs), base: c.decode(String.self, forKey: .base),
            env: c.decode(String.self, forKey: .env))
    }

    static func publicLink(_ text: String) -> Bool {
        let pattern = #"\Ahttps://(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}(?:/[a-zA-Z0-9._~/-]*)?\z"#
        guard text.utf8.count <= 200, !text.contains("/../"), !text.contains("/./"),
            text.range(of: pattern, options: .regularExpression) != nil,
            let url = URL(string: text), url.host != nil, url.user == nil, url.query == nil,
            url.fragment == nil, url.port == nil
        else { return false }
        return !["sk-", "ghp_", "github_pat_", "tvly-", "aiza"].contains(where: text.lowercased().contains)
    }
}

/// SSH connection metadata. Never a network destination for nokey itself:
/// the app only renders a command and a config block for the user to copy.
public struct Server: Codable, Equatable {
    public let host: String
    public let port: Int
    public let user: String
    public let identity: String?
    public let jump: String?

    public init(host: String, port: Int = 22, user: String, identity: String? = nil, jump: String? = nil) throws {
        let hostname = #"\A(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*\z"#
        let ipv6 = #"\A[0-9A-Fa-f:.]{2,45}\z"#
        let login = #"\A[A-Za-z_][A-Za-z0-9._-]{0,31}\z"#
        let path = #"\A~?/[A-Za-z0-9._@/-]{1,200}\z"#
        let hop = #"\A(?:[A-Za-z_][A-Za-z0-9._-]{0,31}@)?[A-Za-z0-9.-]{1,253}(?::[0-9]{1,5})?\z"#
        func matches(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        guard host.utf8.count <= 253, matches(host, hostname) || (host.contains(":") && matches(host, ipv6)),
            (1...65535).contains(port), matches(user, login),
            identity.map({ matches($0, path) && !$0.contains("/../") && !$0.hasSuffix(".pub") }) ?? true,
            jump.map({ matches($0, hop) }) ?? true
        else { throw NokeyError.invalidServer }
        self.host = host
        self.port = port
        self.user = user
        self.identity = identity
        self.jump = jump
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            host: c.decode(String.self, forKey: .host), port: c.decode(Int.self, forKey: .port),
            user: c.decode(String.self, forKey: .user), identity: c.decodeIfPresent(String.self, forKey: .identity),
            jump: c.decodeIfPresent(String.self, forKey: .jump))
    }
}
