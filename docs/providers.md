# 平台能力与官方接口依据

核对日期为 2026-12-18。公开文档可访问、模拟响应解析和账户实测是三种不同的验证。当前没有使用真实凭据实测。目录、端点和变量名只有一个来源，就是 [Catalog.swift](../Sources/NokeyCore/Catalog.swift)。界面、MCP 和下表都从它生成。表格用 `python3 tools/providers_doc.py .build/release/nokey` 重新生成。

## 可存密钥的条目：三种用法

| 功能 | nokey 做什么 | 是否外发密钥 |
|---|---|---|
| 余额与用量 | 「查询余额 / 限额 / 积分 / 用量」：一次固定的只读 GET，显示账户余额、密钥限额、积分、字符或套餐用量。单位按各家原样保留，不同口径不混算 | 只在你点击查询、测试，或在本机批准 Agent 请求时，发往该服务的固定主机 |
| 连接测试 | 「测试连接」：一次固定的只读 GET（一般是模型列表或令牌校验）。「测试通过」只说明这个接口返回了符合预期的结构，不显示返回内容，未测试付费调用，也不代表密钥长期有效或拥有全部模型权限 | 同上 |
| 本机保存 | 只加密保存、生成接入卡、打开文档；有真实链接时也打开管理密钥页或控制台 | 从不外发 |

llama.cpp、Ollama、LM Studio 和 vLLM 默认免密。按 OMP 文档，它们的服务开启认证时才需要密钥，所以这四项允许加密保存一把可选密钥，基础地址是 `127.0.0.1` 上的默认端口。nokey 不会访问这些本地服务，没有密钥时也不必建记录。

## SSH 服务器

SSH 条目可以只保存主机、端口、用户、私钥路径和跳板机，也可以另外加密保存登录口令或私钥文本（私钥只从原生文件窗口导入）。nokey 不连接服务器。接入卡和 MCP 不含任何连接资料。

## 只收录、不收密钥的条目

- **账号登录**：OAuth 或订阅登录（例如 Codex、GitHub Copilot、Cursor），按 OMP 官方说明在对应客户端内登录。nokey 不要求粘贴登录态。
- **本地运行**：其余本地推理引擎（例如 SGLang、LocalAI、MLX LM）以及 OMP 的本地推理、网页搜索入口。只提供文档链接。

## 来源标记

- **OMP**：该条目对应 OMP 19.8.1 的某个内置 provider ID（`omp` 字段）。这只说明 OMP 收录了它。
- **配置来自 OMP**：变量名和 API 地址取自 OMP 的官方配置，未逐项与服务商核对。文档链接已尽量换成原厂页面，但原厂接口能力（例如有没有余额接口）nokey 没有另行核验，所以这些条目不做网络检查，密钥同样只在本机加密保存。
- 基础地址随账号、区域或资源变化的服务写成模板（例如 `https://{resource}.openai.azure.com/openai`），不假装通用。

## 余额与用量的接口

| 服务 | 接口 | 返回口径与限制 |
|---|---|---|
| DeepSeek | [查询余额](https://api-docs.deepseek.com/zh-cn/api/get-user-balance/) `GET /user/balance` | `balance_infos[]` 的 `currency`、`total_balance` 和 `is_available`。USD、CNY 分两行 |
| Kimi 国内站 | [查询余额](https://platform.kimi.com/docs/api/balance) `GET https://api.moonshot.cn/v1/users/me/balance` | 要求 `code` 为 0、`status` 为 true，`data.available_balance`、`voucher_balance`、`cash_balance` 都是数字。显示可用余额，单位 CNY |
| Kimi 国际站 | [Balance](https://platform.kimi.ai/docs/api/balance) `GET https://api.moonshot.ai/v1/users/me/balance` | 字段同上，单位 USD。两站的密钥、余额和币种互不相通 |
| OpenCode Go | [Usage](https://opencode.ai/docs/console/go/) `GET https://opencode.ai/inference/go/v1/usage` | `usage.rolling`（5 小时）、`weekly`、`monthly` 三个窗口必须齐全。`percent` 是 0 到 100 的整数，`status` 只能是 `ok` 或 `rate-limited`，`resetsAt` 为 UTC ISO 8601。显示为**已用百分比**，不是余额。任一窗口为 `rate-limited` 即显示「已达上限」。403 `EntitlementError` 显示为权限不足，不回显消息 |
| OpenRouter | [当前密钥](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-api-key) `GET /api/v1/key` | `limit_remaining`、`limit` 为单把密钥的 USD 限额。两者为 null 时显示「未单独设限」：这把密钥仍受账户余额约束，不等于无限 |
| Firecrawl | [Credit Usage](https://docs.firecrawl.dev/api-reference/endpoint/credit-usage) `GET /v2/team/credit-usage` | 团队 `remainingCredits`，不换算成美元 |
| Tavily | [Usage](https://docs.tavily.com/documentation/api-reference/endpoint/usage) `GET /usage` | 当前密钥的 `key.usage` 与可选 `key.limit`，即已用积分；没有上限时只显示「已用 N 积分」 |
| ElevenLabs | [Get user subscription](https://elevenlabs.io/docs/api-reference/user/subscription/get) `GET /v1/user/subscription`，请求头 `xi-api-key` | `character_count` / `character_limit`，即本周期已用字符 |
| Stability AI | [API 参考](https://platform.stability.ai/docs/api-reference) `GET /v1/user/balance` | `credits`，单位为积分 |

## 连接测试的接口

只使用未带密钥时返回 401、403 或 400 的端点，确保错误密钥不会被当作通过。公开可读的模型列表（例如 NVIDIA、DeepInfra、SambaNova、Hugging Face Router）不作连接检查。

- OpenAI 兼容的 `GET /v1/models`：要求 `data` 是数组。Together 的 `GET https://api.together.ai/v1/models` 另接受顶层模型数组，每项必须带字符串 `id`，其他服务不放宽。
- Fireworks：OMP 19.8.1 的兼容规则指出，没有部署的有效密钥访问 `/inference/v1/models` 也会返回 500。因此改用 [List Models](https://docs.fireworks.ai/api-reference/list-models) `GET https://api.fireworks.ai/v1/accounts/fireworks/models`，不带查询参数，要求 `models` 是数组且每项有 `name`。
- Gemini `GET /v1beta/models` 使用 `x-goog-api-key` 请求头。Anthropic `GET /v1/models` 使用 `x-api-key`。
- Cloudflare `GET /client/v4/user/tokens/verify` 要求 `success` 为 true 且 `result.status` 为 `active`。账号 ID 单独保存，不进入接入卡。
- DigitalOcean `GET /v2/account` 要求 `account` 对象。Replicate `GET /v1/account` 要求 `type` 为 `user` 或 `organization`。

## 硅基流动的两个站点

| ID | 站点 | 变量 | API | OMP |
|---|---|---|---|---|
| `siliconflow` | 硅基流动国内站 | `SILICONFLOW_CN_API_KEY` | `https://api.siliconflow.cn/v1` | `siliconflow-cn` |
| `siliconflow-intl` | SiliconFlow 国际站 | `SILICONFLOW_API_KEY` | `https://api.siliconflow.com/v1` | `siliconflow` |

旧版本保存的 `kv://siliconflow/…` 一律仍指国内站，不会迁到国际站。官方[服务调整公告](https://docs.siliconflow.cn/docs/release-notes/overview?release=api-service-adjustment-userinfo-endpoint-deprecation)写明旧 `/user/info` 于 2026-08-14 停止服务，因此两站都只用模型列表做连接检查，不显示余额。

## OMP 覆盖

oh-my-pi 19.8.1 内置的 105 个 provider ID 全部映射到目录（`omp` 字段），由 `CatalogTests.testOMPCoverageAndSiteMapping` 断言集合相等且一一对应。OMP 另有 11 种本地引擎的 endpoint 类型（llama.cpp、NVIDIA Dynamo、KoboldCpp、LMDeploy、LocalAI、mistral.rs、MLX LM、SGLang、TabbyAPI、TensorRT-LLM、Xinference），已收录为本地引擎条目，原名可搜，但不算进这 105 个，`omp` 字段为空。几处对应关系：OMP 的 `google` 对应本目录 `gemini`，`azure` 对应 `azure-openai`，`amazon-bedrock` 对应 `bedrock`，`gitlab-duo` 与 `gitlab-duo-agent` 共用 `gitlab-duo`。

## OMP 调用排行（快照）

OMP 19.8.1 的 `omp stats --json` 以无参数方式调用 `getDashboardStats()`，[默认时间范围是 24 小时](https://github.com/can1357/oh-my-pi/blob/v19.8.1/packages/stats/src/aggregator.ts#L527)，所以一份快照通常覆盖近 24 小时，不能当作 7 天或 30 天的数据。

nokey 只解码 `byModel[]` 的 `provider`、`totalRequests`、`successfulRequests`、`failedRequests`，并要求成功数加失败数等于总数（与 OMP rollup 的定义一致）。provider 必须是 105 个内置 ID 之一，再经各条目的 `omp` 字段对应到 nokey 条目；其余 provider 只累计跳过的请求数。模型名、目录、费用、令牌、时间和其他字段一概不解码、不保留。文件必须是用户在原生窗口里选的常规文件，不超过 8 MB，最多 20,000 项，每项计数不超过 10 亿，汇总防溢出。快照只存在应用内存里，新导入整体替换，锁定即清空，不进入接入卡和 MCP。

## 解释检查结果

- 结果旁边显示查询或测试的时间，随时钟更新；绿色圆点表示一小时内成功，超过一天提示「建议刷新」或「建议重新测试」。没有自动轮询。锁定会清除界面里的结果。
- 401、403、429 分别显示「认证失败」「没有权限」「请求过多」，每条都附下一步。HTTP 429 和套餐窗口「已达上限」不是一回事。网络异常、无法识别的格式、重定向、超过 2 MiB 的响应都不生成结果，也不计入统计。
- 「测试通过」只说明只读接口响应正常，未测试付费调用。模型列表能读不代表能付费调用某个模型，反之亦然。
- OpenCode Go 的「本账期」按账单周期重置，不是自然月。DeepSeek 的 `is_available` 为 false 时只显示「暂无可用余额」，不推测原因。
- 官网深层链接可能随版本、地区或登录状态变化。2026-12-18 匿名检查时，部分控制台返回 403 或 429（浏览器验证、限流）或跳到登录页。这类页面没有进入私人账户核验。

## 目录

<!-- catalog:start -->
共 164 项。
### 国际模型（19）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `openai` | OpenAI | 连接测试<br>`GET https://api.openai.com/v1/models` | `OPENAI_API_KEY` | `https://api.openai.com/v1` | [文档](https://developers.openai.com/api/docs/) · [管理密钥](https://platform.openai.com/api-keys) · [控制台](https://platform.openai.com/settings/organization/billing/overview) | `openai` |
| `openai-codex` | OpenAI Codex 登录 | 账号登录 | — | — | [文档](https://developers.openai.com/codex/) · [控制台](https://chatgpt.com/codex) | `openai-codex` |
| `anthropic` | Anthropic（Claude） | 连接测试<br>`GET https://api.anthropic.com/v1/models` | `ANTHROPIC_API_KEY` | `https://api.anthropic.com` | [文档](https://platform.claude.com/docs/en/api/overview) · [管理密钥](https://platform.claude.com/settings/keys) · [控制台](https://platform.claude.com/settings/billing) | `anthropic` |
| `gemini` | Gemini（谷歌 Gemini） | 连接测试<br>`GET https://generativelanguage.googleapis.com/v1beta/models` | `GEMINI_API_KEY` | `https://generativelanguage.googleapis.com/v1beta` | [文档](https://aistudio.google.com/api-reference) · [管理密钥](https://aistudio.google.com/apikey) · [控制台](https://aistudio.google.com/billing) | `google` |
| `google-ai-ultra` | Google AI Ultra 登录 | 账号登录 | — | — | [文档](https://support.google.com/accounts/answer/16286513) | `google-ai-ultra`<br>配置来自 OMP |
| `google-vertex` | Vertex AI（谷歌云 Vertex） | 本机保存 | `GOOGLE_CLOUD_API_KEY` | `https://{location}-aiplatform.googleapis.com` | [文档](https://cloud.google.com/vertex-ai/generative-ai/docs/start/api-keys) · [管理密钥](https://console.cloud.google.com/apis/credentials) · [控制台](https://console.cloud.google.com/vertex-ai) | `google-vertex` |
| `antigravity-cli` | Antigravity CLI 登录 | 账号登录 | — | — | [文档](https://antigravity.google/docs) | `antigravity-cli` |
| `mistral` | Mistral | 连接测试<br>`GET https://api.mistral.ai/v1/models` | `MISTRAL_API_KEY` | `https://api.mistral.ai/v1` | [文档](https://docs.mistral.ai/) · [管理密钥](https://console.mistral.ai/api-keys/) · [控制台](https://console.mistral.ai/) | `mistral` |
| `xai` | xAI（Grok） | 连接测试<br>`GET https://api.x.ai/v1/models` | `XAI_API_KEY` | `https://api.x.ai/v1` | [文档](https://docs.grok.com/developers/rest-api-reference/inference/models) · [管理密钥](https://console.x.ai/) | `xai` |
| `xai-oauth` | xAI SuperGrok 登录 | 账号登录 | — | — | [文档](https://docs.x.ai/docs/overview) | `xai-oauth` |
| `azure-openai` | Azure OpenAI（微软 Azure） | 本机保存 | `AZURE_OPENAI_API_KEY` | `https://{resource}.openai.azure.com/openai/v1` | [文档](https://learn.microsoft.com/azure/ai-foundry/openai/overview) · [管理密钥](https://portal.azure.com/) · [控制台](https://ai.azure.com/) | `azure` |
| `bedrock` | Amazon Bedrock（亚马逊 Bedrock） | 本机保存 | `AWS_BEARER_TOKEN_BEDROCK` | `https://bedrock-runtime.{region}.amazonaws.com` | [文档](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html) · [控制台](https://console.aws.amazon.com/bedrock/) | `amazon-bedrock` |
| `bedrock-mantle` | Bedrock Mantle | 本机保存 | `AWS_BEARER_TOKEN_BEDROCK` | `https://bedrock-mantle.{region}.api.aws/openai/v1` | [文档](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions.html) · [控制台](https://console.aws.amazon.com/bedrock/) | `bedrock-mantle`<br>配置来自 OMP |
| `meta` | Meta Model API | 本机保存 | `MODEL_API_KEY` | `https://api.meta.ai/v1` | [文档](https://dev.meta.ai/docs/muse-spark-open/deploy) | `meta`<br>配置来自 OMP |
| `muse-code` | Meta Muse Code 登录 | 账号登录 | — | — | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `muse-code`<br>配置来自 OMP |
| `cohere` | Cohere | 本机保存 | `CO_API_KEY` | `https://api.cohere.com/v2` | [文档](https://docs.cohere.com/reference/about) · [管理密钥](https://dashboard.cohere.com/api-keys) · [控制台](https://dashboard.cohere.com/) | — |
| `sakana` | Sakana AI | 本机保存 | `SAKANA_API_KEY` | `https://api.sakana.ai/v1` | [文档](https://sakana.ai/fugu-release/) | `sakana`<br>配置来自 OMP |
| `inception` | Inception | 本机保存 | `INCEPTION_API_KEY` | `https://api.inceptionlabs.ai/v1` | [文档](https://docs.inceptionlabs.ai/) | `inception`<br>配置来自 OMP |
| `liquid` | Liquid AI | 本机保存 | `LIQUID_API_KEY` | `https://api.liquid.ai` | [文档](https://docs.liquid.ai/lfm/models/complete-library) | `liquid`<br>配置来自 OMP |

### 国内模型（17）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `deepseek` | DeepSeek（深度求索） | 余额与用量：账户余额<br>`GET https://api.deepseek.com/user/balance` | `DEEPSEEK_API_KEY` | `https://api.deepseek.com` | [文档](https://api-docs.deepseek.com/zh-cn/) · [管理密钥](https://platform.deepseek.com/api_keys) · [控制台](https://platform.deepseek.com/usage) | `deepseek` |
| `moonshot-cn` | Kimi 国内站（月之暗面） | 余额与用量：账户余额<br>`GET https://api.moonshot.cn/v1/users/me/balance` | `MOONSHOT_API_KEY` | `https://api.moonshot.cn/v1` | [文档](https://platform.kimi.com/docs/api/balance) · [管理密钥](https://platform.kimi.com/console/api-keys) · [控制台](https://platform.kimi.com/console) | — |
| `moonshot` | Kimi 国际站（月之暗面 Global） | 余额与用量：账户余额<br>`GET https://api.moonshot.ai/v1/users/me/balance` | `MOONSHOT_API_KEY` | `https://api.moonshot.ai/v1` | [文档](https://platform.kimi.ai/docs/api/balance) · [管理密钥](https://platform.kimi.ai/console/api-keys) · [控制台](https://platform.kimi.ai/console) | `moonshot` |
| `siliconflow` | 硅基流动（SiliconFlow 国内站） | 连接测试<br>`GET https://api.siliconflow.cn/v1/models` | `SILICONFLOW_CN_API_KEY` | `https://api.siliconflow.cn/v1` | [文档](https://api-docs.siliconflow.cn/docs/api/models-get) · [管理密钥](https://cloud.siliconflow.cn/me/account/ak) · [控制台](https://cloud.siliconflow.cn/) | `siliconflow-cn` |
| `zhipu` | 智谱 BigModel（智谱清言） | 本机保存 | `ZHIPUAI_API_KEY` | `https://open.bigmodel.cn/api/paas/v4` | [文档](https://docs.bigmodel.cn/) · [管理密钥](https://bigmodel.cn/usercenter/proj-mgmt/apikeys) · [控制台](https://bigmodel.cn/console/overview) | — |
| `zai` | Z.ai（智谱国际） | 本机保存 | `ZAI_API_KEY` | `https://api.z.ai/api/coding/paas/v4` | [文档](https://docs.z.ai/) · [控制台](https://z.ai/manage-apikey/apikey-list) | `zai` |
| `dashscope` | 阿里云百炼（通义千问） | 本机保存 | `DASHSCOPE_API_KEY` | `https://dashscope.aliyuncs.com/compatible-mode/v1` | [文档](https://help.aliyun.com/zh/model-studio/) · [控制台](https://bailian.console.aliyun.com/) | — |
| `dashscope-intl` | Alibaba Model Studio（百炼国际站） | 本机保存 | `DASHSCOPE_API_KEY` | `https://dashscope-intl.aliyuncs.com/compatible-mode/v1` | [文档](https://www.alibabacloud.com/help/en/model-studio/) · [控制台](https://modelstudio.console.alibabacloud.com/) | — |
| `qwen-portal` | Qwen Portal 登录（通义千问门户） | 账号登录 | — | — | [文档](https://qwenlm.github.io/qwen-code-docs/en/users/configuration/auth/) | `qwen-portal`<br>配置来自 OMP |
| `minimax-cn` | MiniMax 国内站（稀宇科技） | 本机保存 | `MINIMAX_CN_API_KEY` | `https://api.minimaxi.com/v1` | [文档](https://platform.minimaxi.com/docs) · [控制台](https://platform.minimaxi.com/) | `minimax-cn` |
| `minimax` | MiniMax 国际站（稀宇科技 Global） | 本机保存 | `MINIMAX_API_KEY` | `https://api.minimax.io/v1` | [文档](https://platform.minimax.io/docs) · [控制台](https://platform.minimax.io/) | `minimax` |
| `stepfun` | StepFun（阶跃星辰国际） | 本机保存 | `STEPFUN_API_KEY` | `https://api.stepfun.ai/v1` | [文档](https://platform.stepfun.ai/docs) | `stepfun`<br>配置来自 OMP |
| `stepfun-cn` | 阶跃星辰（StepFun 国内站） | 本机保存 | `STEPFUN_API_KEY` | `https://api.stepfun.com/v1` | [文档](https://platform.stepfun.com/docs) · [控制台](https://platform.stepfun.com/) | — |
| `xiaomi` | Xiaomi MiMo（小米 MiMo） | 本机保存 | `XIAOMI_API_KEY` | `https://api.xiaomimimo.com/v1` | [文档](https://platform.xiaomimimo.com/docs/) · [控制台](https://platform.xiaomimimo.com/) | `xiaomi`<br>配置来自 OMP |
| `qianfan` | 百度千帆（文心） | 本机保存 | `QIANFAN_API_KEY` | `https://qianfan.baidubce.com/v2` | [文档](https://cloud.baidu.com/doc/qianfan/index.html) · [控制台](https://console.bce.baidu.com/qianfan/) | `qianfan` |
| `ark` | 火山方舟（豆包） | 本机保存 | `ARK_API_KEY` | `https://ark.cn-beijing.volces.com/api/v3` | [文档](https://www.volcengine.com/docs/82379) · [控制台](https://console.volcengine.com/ark) | — |
| `hunyuan` | 腾讯混元（Hunyuan） | 本机保存 | `HUNYUAN_API_KEY` | `https://api.hunyuan.cloud.tencent.com/v1` | [文档](https://cloud.tencent.com/document/product/1729) · [控制台](https://console.cloud.tencent.com/hunyuan) | — |

### 路由与推理云（46）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `siliconflow-intl` | SiliconFlow（硅基流动国际站） | 连接测试<br>`GET https://api.siliconflow.com/v1/models` | `SILICONFLOW_API_KEY` | `https://api.siliconflow.com/v1` | [文档](https://docs.siliconflow.com/en/api-reference/models/get-model-list) · [控制台](https://cloud.siliconflow.com/) | `siliconflow` |
| `openrouter` | OpenRouter | 余额与用量：密钥限额<br>`GET https://openrouter.ai/api/v1/key` | `OPENROUTER_API_KEY` | `https://openrouter.ai/api/v1` | [文档](https://openrouter.ai/docs) · [管理密钥](https://openrouter.ai/settings/keys) · [控制台](https://openrouter.ai/settings/credits) | `openrouter` |
| `together` | Together AI | 连接测试<br>`GET https://api.together.ai/v1/models` | `TOGETHER_API_KEY` | `https://api.together.ai/v1` | [文档](https://docs.together.ai/docs/inference/openai-compatibility) · [管理密钥](https://api.together.ai/settings/projects/~current/api-keys) · [控制台](https://api.together.ai/) | `together` |
| `fireworks` | Fireworks AI | 连接测试<br>`GET https://api.fireworks.ai/v1/accounts/fireworks/models` | `FIREWORKS_API_KEY` | `https://api.fireworks.ai/inference/v1` | [文档](https://docs.fireworks.ai/) · [控制台](https://app.fireworks.ai/) | `fireworks` |
| `groq` | Groq | 连接测试<br>`GET https://api.groq.com/openai/v1/models` | `GROQ_API_KEY` | `https://api.groq.com/openai/v1` | [文档](https://console.groq.com/docs/models) · [管理密钥](https://console.groq.com/keys) · [控制台](https://console.groq.com/) | `groq` |
| `cerebras` | Cerebras | 连接测试<br>`GET https://api.cerebras.ai/v1/models` | `CEREBRAS_API_KEY` | `https://api.cerebras.ai/v1` | [文档](https://inference-docs.cerebras.ai/api-reference/models/list-models) · [控制台](https://cloud.cerebras.ai/) | `cerebras` |
| `deepinfra` | DeepInfra | 本机保存 | `DEEPINFRA_API_KEY` | `https://api.deepinfra.com/v1/openai` | [文档](https://deepinfra.com/docs) · [控制台](https://deepinfra.com/dash) | `deepinfra` |
| `sambanova` | SambaNova | 本机保存 | `SAMBANOVA_API_KEY` | `https://api.sambanova.ai/v1` | [文档](https://docs.sambanova.ai/) · [控制台](https://cloud.sambanova.ai/) | `sambanova` |
| `nvidia` | NVIDIA NIM（英伟达） | 本机保存 | `NVIDIA_API_KEY` | `https://integrate.api.nvidia.com/v1` | [文档](https://docs.api.nvidia.com/) · [控制台](https://build.nvidia.com/) | `nvidia` |
| `huggingface` | Hugging Face（抱抱脸） | 本机保存 | `HF_TOKEN` | `https://router.huggingface.co/v1` | [文档](https://huggingface.co/docs/inference-providers/index) · [管理密钥](https://huggingface.co/settings/tokens) · [控制台](https://huggingface.co/settings/billing) | `huggingface` |
| `vercel-ai-gateway` | Vercel AI Gateway | 本机保存 | `AI_GATEWAY_API_KEY` | `https://ai-gateway.vercel.sh/v1` | [文档](https://vercel.com/docs/ai-gateway) · [控制台](https://vercel.com/dashboard) | `vercel-ai-gateway` |
| `cloudflare-ai-gateway` | Cloudflare AI Gateway | 本机保存 | `CLOUDFLARE_AI_GATEWAY_API_KEY` | `https://gateway.ai.cloudflare.com/v1/{account}/{gateway}` | [文档](https://developers.cloudflare.com/ai-gateway/) · [控制台](https://dash.cloudflare.com/) | `cloudflare-ai-gateway` |
| `cloudflare-workers-ai` | Cloudflare Workers AI | 本机保存 | `CLOUDFLARE_API_TOKEN` | `https://api.cloudflare.com/client/v4/accounts/{account}/ai/run` | [文档](https://developers.cloudflare.com/workers-ai/) · [管理密钥](https://dash.cloudflare.com/profile/api-tokens) · [控制台](https://dash.cloudflare.com/) | `cloudflare-workers-ai` |
| `novita` | Novita AI | 本机保存 | `NOVITA_API_KEY` | `https://api.novita.ai/openai/v1` | [文档](https://novita.ai/docs) · [控制台](https://novita.ai/settings/key-management) | `novita` |
| `venice` | Venice AI | 本机保存 | `VENICE_API_KEY` | `https://api.venice.ai/api/v1` | [文档](https://docs.venice.ai/) · [控制台](https://venice.ai/settings/api) | `venice` |
| `nanogpt` | NanoGPT | 本机保存 | `NANO_GPT_API_KEY` | `https://nano-gpt.com/api/v1` | [文档](https://docs.nano-gpt.com/) · [控制台](https://nano-gpt.com/api) | `nanogpt`<br>配置来自 OMP |
| `zenmux` | ZenMux | 本机保存 | `ZENMUX_API_KEY` | `https://zenmux.ai/api/v1` | [文档](https://zenmux.ai/docs/) · [控制台](https://zenmux.ai/) | `zenmux`<br>配置来自 OMP |
| `kilo` | Kilo Gateway | 本机保存 | `KILO_API_KEY` | `https://api.kilo.ai/api/gateway` | [文档](https://kilo.ai/docs/gateway) · [控制台](https://app.kilo.ai/) | `kilo`<br>配置来自 OMP |
| `ollama-cloud` | Ollama Cloud | 本机保存 | `OLLAMA_CLOUD_API_KEY` | `https://ollama.com` | [文档](https://docs.ollama.com/cloud) · [管理密钥](https://ollama.com/settings/keys) | `ollama-cloud` |
| `scaleway` | Scaleway Generative APIs | 本机保存 | `SCW_SECRET_KEY` | `https://api.scaleway.ai/v1` | [文档](https://www.scaleway.com/en/docs/generative-apis/) · [控制台](https://console.scaleway.com/) | `scaleway` |
| `baseten` | Baseten | 本机保存 | `BASETEN_API_KEY` | `https://inference.baseten.co/v1` | [文档](https://docs.baseten.co/) · [控制台](https://app.baseten.co/) | `baseten` |
| `chutes` | Chutes | 本机保存 | `CHUTES_API_KEY` | `https://llm.chutes.ai/v1` | [文档](https://chutes.ai/docs/getting-started/authentication/) · [控制台](https://chutes.ai/) | `chutes`<br>配置来自 OMP |
| `coreweave` | CoreWeave Inference | 本机保存 | `COREWEAVE_API_KEY` | `https://api.inference.wandb.ai/v1` | [文档](https://docs.coreweave.com/products/inference) | `coreweave`<br>配置来自 OMP |
| `gmi-cloud` | GMI Cloud | 本机保存 | `GMI_API_KEY` | `https://api.gmi-serving.com/v1` | [文档](https://docs.gmicloud.ai/quickstart) | `gmi-cloud`<br>配置来自 OMP |
| `modular` | Modular | 本机保存 | `MODULAR_API_KEY` | `https://api.modular.com/v1` | [文档](https://docs.modular.com/) | `modular`<br>配置来自 OMP |
| `aimlapi` | AIML API | 本机保存 | `AIMLAPI_API_KEY` | `https://api.aimlapi.com/v1` | [文档](https://docs.aimlapi.com/) | `aimlapi`<br>配置来自 OMP |
| `aiand` | ai& | 本机保存 | `AIAND_API_KEY` | `https://api.aiand.com/v1` | [文档](https://docs.aiand.com/authentication/) | `aiand`<br>配置来自 OMP |
| `coralbricks` | CoralBricks | 本机保存 | `CORAL_API_KEY` | `https://inference.coralbricks.ai/v1` | [文档](https://www.coralbricks.ai/docs) | `coralbricks`<br>配置来自 OMP |
| `verda` | Verda Inference | 本机保存 | `VERDA_INFERENCE_API_KEY` | `https://inference.verda.com/v1` | [文档](https://docs.verda.com/inference/) | `verda`<br>配置来自 OMP |
| `otari` | Otari | 本机保存 | `OTARI_API_KEY` | — | [文档](https://github.com/mozilla-ai/otari/blob/main/docs/api-reference.md) | `otari`<br>配置来自 OMP |
| `arkanecloud` | ArkaneCloud | 本机保存 | `ARKANECLOUD_API_KEY` | `https://console.arkanecloud.com/api/v2` | [文档](https://docs.arkanecloud.com/arkane-cloud/inference/api/authentication-in-the-arkane-cloud-api) | `arkanecloud`<br>配置来自 OMP |
| `helmcode` | Helmcode | 本机保存 | `HELMCODE_API_KEY` | `https://api.helmcode.com/v1` | [文档](https://helmcode.com/docs) | `helmcode`<br>配置来自 OMP |
| `wafer-serverless` | Wafer Serverless | 本机保存 | `WAFER_SERVERLESS_API_KEY` | `https://pass.wafer.ai/v1` | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `wafer-serverless`<br>配置来自 OMP |
| `litellm` | LiteLLM Proxy | 本机保存 | `LITELLM_API_KEY` | `https://{your-litellm-proxy}` | [文档](https://docs.litellm.ai/) | `litellm` |
| `bifrost` | Bifrost Gateway | 本机保存 | `BIFROST_API_KEY` | `https://{your-bifrost-gateway}` | [文档](https://docs.getbifrost.ai/) | `bifrost`<br>配置来自 OMP |
| `modal` | Modal | 本机保存 | `MODAL_PROXY_TOKEN` | `https://{workspace}--{app}.modal.run` | [文档](https://modal.com/docs) · [控制台](https://modal.com/settings) | `modal` |
| `snowflake` | Snowflake Cortex | 本机保存 | `SNOWFLAKE_PAT` | `https://{account}.snowflakecomputing.com/api/v2/cortex` | [文档](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-rest-api) | `snowflake` |
| `nace` | Nace | 本机保存 | `NACE_API_KEY` | `https://console.nace.ai` | [文档](https://console.nace.ai/docs/drex/guides/authentication) | `nace`<br>配置来自 OMP |
| `typesafe` | TypeSafe | 本机保存 | `TYPESAFE_API_KEY` | `https://api.typesafe.ai` | [文档](https://api.typesafe.ai/docs) | `typesafe`<br>配置来自 OMP |
| `stencil` | Stencil | 本机保存 | `STENCIL_API_KEY` | `https://cloud.stencil.so/v1` | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `stencil`<br>配置来自 OMP |
| `singularityapi-dev` | SingularityAPI Dev | 本机保存 | `SINGULARITYAPI_DEV_API_KEY` | — | [文档](https://docs.singularityapi.dev/get-started/quickstart) | `singularityapi-dev`<br>配置来自 OMP |
| `singularityapi-tech` | SingularityAPI Tech | 本机保存 | `SINGULARITYAPI_TECH_API_KEY` | — | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `singularityapi-tech`<br>配置来自 OMP |
| `yolo-auto` | Yolo-Auto | 本机保存 | `YOLO_AUTO_API_KEY` | `https://yolo-auto.com/v1` | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `yolo-auto`<br>配置来自 OMP |
| `refuseless` | Refuseless | 本机保存 | `REFUSELESS_API_KEY` | `https://api.refuseless.com/v1` | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `refuseless`<br>配置来自 OMP |
| `abliteration` | Abliteration | 本机保存 | `ABLITERATION_API_KEY` | `https://api.abliteration.ai/v1` | [文档](https://abliteration.ai/docs/openai-compatibility) | `abliteration`<br>配置来自 OMP |
| `synthetic` | Synthetic | 本机保存 | `SYNTHETIC_API_KEY` | `https://api.synthetic.new/openai/v1` | [文档](https://dev.synthetic.new/docs/api/getting-started) | `synthetic`<br>配置来自 OMP |

### 编程订阅（24）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `kimi-code` | Kimi Code 国内（月之暗面编程） | 本机保存 | `KIMI_API_KEY` | `https://api.kimi.com/coding/v1` | [文档](https://www.kimi.com/code/docs/) | `kimi-code`<br>配置来自 OMP |
| `kimi-code-global` | Kimi Code 国际（月之暗面编程 Global） | 本机保存 | `KIMI_CODE_GLOBAL_API_KEY` | `https://api.kimi.ai/coding/v1` | [文档](https://www.kimi.ai/help/kimi-code/faq) | `kimi-code-global`<br>配置来自 OMP |
| `zhipu-coding-plan` | 智谱 GLM Coding Plan（智谱编程套餐） | 本机保存 | `ZHIPU_API_KEY` | `https://open.bigmodel.cn/api/coding/paas/v4` | [文档](https://docs.bigmodel.cn/) · [管理密钥](https://bigmodel.cn/usercenter/proj-mgmt/apikeys) | `zhipu-coding-plan` |
| `alibaba-coding-plan` | Alibaba Coding Plan（百炼编程套餐） | 本机保存 | `ALIBABA_CODING_PLAN_API_KEY` | `https://coding-intl.dashscope.aliyuncs.com/v1` | [文档](https://www.alibabacloud.com/help/en/model-studio/coding-plan) | `alibaba-coding-plan`<br>配置来自 OMP |
| `alibaba-token-plan` | QwenCloud Token Plan（通义 Token 套餐） | 本机保存 | `ALIBABA_TOKEN_PLAN_API_KEY` | `https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1` | [文档](https://www.alibabacloud.com/help/en/model-studio/base-url) | `alibaba-token-plan`<br>配置来自 OMP |
| `minimax-code-cn` | MiniMax Coding Plan 国内（MiniMax 编程套餐） | 本机保存 | `MINIMAX_CODE_CN_API_KEY` | `https://api.minimaxi.com/anthropic` | [文档](https://platform.minimax.cn/docs) · [控制台](https://platform.minimaxi.com/) | `minimax-code-cn`<br>配置来自 OMP |
| `minimax-code` | MiniMax Coding Plan 国际（MiniMax 编程套餐 Global） | 本机保存 | `MINIMAX_CODE_API_KEY` | `https://api.minimax.io/anthropic` | [文档](https://platform.minimax.io/docs/coding-plan/intro) · [控制台](https://platform.minimax.io/) | `minimax-code`<br>配置来自 OMP |
| `xiaomi-token-plan-cn` | MiMo Token Plan 中国（小米 MiMo 套餐） | 本机保存 | `XIAOMI_TOKEN_PLAN_CN_API_KEY` | `https://token-plan-cn.xiaomimimo.com/v1` | [文档](https://platform.xiaomimimo.com/docs/) | `xiaomi-token-plan-cn`<br>配置来自 OMP |
| `xiaomi-token-plan-sgp` | MiMo Token Plan 新加坡（小米 MiMo 套餐） | 本机保存 | `XIAOMI_TOKEN_PLAN_SGP_API_KEY` | `https://token-plan-sgp.xiaomimimo.com/v1` | [文档](https://platform.xiaomimimo.com/docs/) | `xiaomi-token-plan-sgp`<br>配置来自 OMP |
| `xiaomi-token-plan-ams` | MiMo Token Plan 阿姆斯特丹（小米 MiMo 套餐） | 本机保存 | `XIAOMI_TOKEN_PLAN_AMS_API_KEY` | `https://token-plan-ams.xiaomimimo.com/v1` | [文档](https://platform.xiaomimimo.com/docs/) | `xiaomi-token-plan-ams`<br>配置来自 OMP |
| `coralbricks-subscription` | CoralBricks 订阅 | 本机保存 | `CORAL_SUBSCRIPTION_KEY` | `https://inference.coralbricks.ai/v1` | [文档](https://www.coralbricks.ai/docs) | `coralbricks-subscription`<br>配置来自 OMP |
| `opencode-go` | OpenCode Go（编程订阅） | 余额与用量：套餐用量<br>`GET https://opencode.ai/inference/go/v1/usage` | `OPENCODE_API_KEY` | `https://opencode.ai/inference/go` | [文档](https://opencode.ai/docs/console/go/) · [管理密钥](https://opencode.ai/console) | `opencode-go` |
| `opencode-zen` | OpenCode Zen | 本机保存 | `OPENCODE_API_KEY` | `https://opencode.ai/inference` | [文档](https://opencode.ai/docs/) · [控制台](https://opencode.ai/console) | `opencode-zen` |
| `github-copilot` | GitHub Copilot 登录 | 账号登录 | — | — | [文档](https://docs.github.com/copilot) · [控制台](https://github.com/settings/copilot) | `github-copilot` |
| `cursor` | Cursor 登录 | 账号登录 | — | — | [文档](https://docs.cursor.com/) · [控制台](https://cursor.com/dashboard) | `cursor` |
| `devin` | Devin | 本机保存 | `DEVIN_API_KEY` | `https://server.codeium.com` | [文档](https://docs.devin.ai/) · [控制台](https://app.devin.ai/) | `devin` |
| `factory-droid` | Factory Droid 登录 | 账号登录 | — | — | [文档](https://docs.factory.ai/) · [控制台](https://app.factory.ai/) | `factory-droid` |
| `kiro` | Kiro | 本机保存 | `KIRO_API_KEY` | — | [文档](https://kiro.dev/docs/) · [控制台](https://kiro.dev/) | `kiro` |
| `cline-pass` | ClinePass | 本机保存 | `CLINE_API_KEY` | `https://api.cline.bot/api/v1` | [文档](https://docs.cline.bot/) · [控制台](https://app.cline.bot/) | `cline-pass` |
| `commandcode` | Command Code | 本机保存 | `COMMAND_CODE_API_KEY` | `https://api.commandcode.ai/provider` | [文档](https://commandcode.ai/blog/introducing-the-command-code-provider-api) | `commandcode`<br>配置来自 OMP |
| `charm-hyper` | Charm Hyper | 本机保存 | `CHARM_HYPER_API_KEY` | — | [文档](https://hyper-docs.charm.land/docs/api/authentication/) | `charm-hyper`<br>配置来自 OMP |
| `firepass` | Fireworks FirePass | 本机保存 | `FIREPASS_API_KEY` | `https://api.fireworks.ai/inference/v1` | [文档](https://docs.fireworks.ai/) | `firepass`<br>配置来自 OMP |
| `umans` | Umans AI Coding Plan | 本机保存 | `UMANS_AI_CODING_PLAN_API_KEY` | `https://api.code.umans.ai` | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/providers.md) | `umans`<br>配置来自 OMP |
| `gitlab-duo` | GitLab Duo | 本机保存 | `GITLAB_TOKEN` | `https://cloud.gitlab.com/ai/v1/proxy/openai/v1` | [文档](https://docs.gitlab.com/user/gitlab_duo/) · [管理密钥](https://gitlab.com/-/user_settings/personal_access_tokens) | `gitlab-duo`, `gitlab-duo-agent` |

### 本地引擎（17）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `ollama` | Ollama 本地 | 本地运行 · 密钥可选 | `OLLAMA_API_KEY` | `http://127.0.0.1:11434` | [文档](https://docs.ollama.com/) | `ollama` |
| `lm-studio` | LM Studio | 本地运行 · 密钥可选 | `LM_STUDIO_API_KEY` | `http://127.0.0.1:1234/v1` | [文档](https://lmstudio.ai/docs) | `lm-studio` |
| `vllm` | vLLM | 本地运行 · 密钥可选 | `VLLM_API_KEY` | `http://127.0.0.1:8000/v1` | [文档](https://docs.vllm.ai/) | `vllm` |
| `apple` | Apple 端侧模型 | 本地运行 | — | — | [文档](https://developer.apple.com/documentation/foundationmodels) | `apple` |
| `local` | OMP 本地推理 | 本地运行 | — | — | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/local-models.md) | `local`<br>配置来自 OMP |
| `web` | OMP 网页搜索 | 本地运行 | — | — | [文档](https://github.com/can1357/oh-my-pi/blob/v19.8.1/docs/tools/web_search.md) | `web`<br>配置来自 OMP |
| `llama-cpp` | llama.cpp | 本地运行 · 密钥可选 | `LLAMA_CPP_API_KEY` | `http://127.0.0.1:8080` | [文档](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) | — |
| `dynamo` | NVIDIA Dynamo | 本地运行 | — | — | [文档](https://docs.nvidia.com/dynamo/latest/cli/getting-started/quickstart) | — |
| `koboldcpp` | KoboldCpp | 本地运行 | — | — | [文档](https://github.com/LostRuins/koboldcpp) | — |
| `lmdeploy` | LMDeploy | 本地运行 | — | — | [文档](https://lmdeploy.readthedocs.io/en/stable/get_started/get_started.html) | — |
| `localai` | LocalAI | 本地运行 | — | — | [文档](https://localai.io/docs/) | — |
| `mistral-rs` | mistral.rs | 本地运行 | — | — | [文档](https://github.com/EricLBuehler/mistral.rs) | — |
| `mlx-lm` | MLX LM | 本地运行 | — | — | [文档](https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/SERVER.md) | — |
| `sglang` | SGLang | 本地运行 | — | — | [文档](https://github.com/sgl-project/sglang) | — |
| `tabbyapi` | TabbyAPI | 本地运行 | — | — | [文档](https://github.com/theroyallab/tabbyAPI) | — |
| `tensorrt-llm` | TensorRT-LLM | 本地运行 | — | — | [文档](https://nvidia.github.io/TensorRT-LLM/commands/trtllm-serve.html) | — |
| `xinference` | Xinference | 本地运行 | — | — | [文档](https://inference.readthedocs.io/en/stable/user_guide/auth_system.html) | — |

### 联网搜索（10）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `tavily` | Tavily | 余额与用量：积分用量<br>`GET https://api.tavily.com/usage` | `TAVILY_API_KEY` | `https://api.tavily.com` | [文档](https://docs.tavily.com/) · [管理密钥](https://app.tavily.com/) | — |
| `tinyfish` | TinyFish | 本机保存 | `TINYFISH_API_KEY` | `https://api.search.tinyfish.ai` | [文档](https://docs.tinyfish.ai/) | — |
| `keenable` | Keenable | 本机保存 | `KEENABLE_API_KEY` | `https://api.keenable.ai/v1` | [文档](https://docs.keenable.ai/api-reference/search) | — |
| `sofya` | Sofya | 本机保存 | `SOFYA_API_KEY` | `https://sofya.co/v1` | [文档](https://sofya.co/docs#search) | — |
| `exa` | Exa | 本机保存 | `EXA_API_KEY` | `https://api.exa.ai` | [文档](https://docs.exa.ai/) · [管理密钥](https://dashboard.exa.ai/api-keys) · [控制台](https://dashboard.exa.ai/) | — |
| `brave` | Brave Search API | 本机保存 | `BRAVE_API_KEY` | `https://api.search.brave.com/res/v1` | [文档](https://api-dashboard.search.brave.com/app/documentation) · [管理密钥](https://api-dashboard.search.brave.com/app/keys) · [控制台](https://api-dashboard.search.brave.com/) | — |
| `perplexity` | Perplexity | 本机保存 | `PERPLEXITY_API_KEY` | `https://api.perplexity.ai` | [文档](https://docs.perplexity.ai/) · [控制台](https://www.perplexity.ai/account/api) | — |
| `serpapi` | SerpApi | 本机保存 | `SERPAPI_API_KEY` | `https://serpapi.com` | [文档](https://serpapi.com/search-api) · [管理密钥](https://serpapi.com/manage-api-key) · [控制台](https://serpapi.com/dashboard) | — |
| `kagi` | Kagi Search | 本机保存 | `KAGI_API_KEY` | `https://kagi.com/api/v0` | [文档](https://help.kagi.com/kagi/api/overview.html) | — |
| `parallel` | Parallel | 本机保存 | `PARALLEL_API_KEY` | `https://api.parallel.ai` | [文档](https://docs.parallel.ai/) · [控制台](https://platform.parallel.ai/) | — |

### 网页采集（4）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `firecrawl` | Firecrawl | 余额与用量：团队积分<br>`GET https://api.firecrawl.dev/v2/team/credit-usage` | `FIRECRAWL_API_KEY` | `https://api.firecrawl.dev/v2` | [文档](https://docs.firecrawl.dev/) · [管理密钥](https://www.firecrawl.dev/app/api-keys) · [控制台](https://www.firecrawl.dev/app) | — |
| `jina` | Jina AI | 本机保存 | `JINA_API_KEY` | `https://r.jina.ai` | [文档](https://jina.ai/reader/) · [控制台](https://jina.ai/api-dashboard/) | — |
| `apify` | Apify | 本机保存 | `APIFY_TOKEN` | `https://api.apify.com/v2` | [文档](https://docs.apify.com/api/v2) · [管理密钥](https://console.apify.com/settings/integrations) · [控制台](https://console.apify.com/) | — |
| `browserbase` | Browserbase | 本机保存 | `BROWSERBASE_API_KEY` | `https://api.browserbase.com/v1` | [文档](https://docs.browserbase.com/) · [控制台](https://www.browserbase.com/settings) | — |

### 语音与音视频（3）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `elevenlabs` | ElevenLabs（语音合成） | 余额与用量：字符用量<br>`GET https://api.elevenlabs.io/v1/user/subscription` | `ELEVENLABS_API_KEY` | `https://api.elevenlabs.io/v1` | [文档](https://elevenlabs.io/docs/api-reference/user/subscription/get) · [管理密钥](https://elevenlabs.io/app/settings/api-keys) · [控制台](https://elevenlabs.io/app/subscription) | — |
| `deepgram` | Deepgram | 本机保存 | `DEEPGRAM_API_KEY` | `https://api.deepgram.com/v1` | [文档](https://developers.deepgram.com/docs) · [控制台](https://console.deepgram.com/) | — |
| `assemblyai` | AssemblyAI | 本机保存 | `ASSEMBLYAI_API_KEY` | `https://api.assemblyai.com` | [文档](https://www.assemblyai.com/docs) · [控制台](https://www.assemblyai.com/dashboard) | — |

### 图像生成（3）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `fal` | fal | 本机保存 | `FAL_KEY` | `https://fal.run` | [文档](https://docs.fal.ai/) · [管理密钥](https://fal.ai/dashboard/keys) · [控制台](https://fal.ai/dashboard) | — |
| `replicate` | Replicate | 连接测试<br>`GET https://api.replicate.com/v1/account` | `REPLICATE_API_TOKEN` | `https://api.replicate.com/v1` | [文档](https://replicate.com/docs/reference/http) · [管理密钥](https://replicate.com/account/api-tokens) · [控制台](https://replicate.com/account) | — |
| `stability` | Stability AI | 余额与用量：账户积分<br>`GET https://api.stability.ai/v1/user/balance` | `STABILITY_API_KEY` | `https://api.stability.ai` | [文档](https://platform.stability.ai/docs/api-reference) · [管理密钥](https://platform.stability.ai/account/keys) · [控制台](https://platform.stability.ai/account/credits) | — |

### 开发与云服务（11）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `github` | GitHub | 本机保存 | `GITHUB_TOKEN` | `https://api.github.com` | [文档](https://docs.github.com/zh/rest) · [管理密钥](https://github.com/settings/tokens) · [控制台](https://github.com/settings/billing) | — |
| `gitlab` | GitLab | 本机保存 | `GITLAB_TOKEN` | `https://gitlab.com/api/v4` | [文档](https://docs.gitlab.com/api/rest/) · [管理密钥](https://gitlab.com/-/user_settings/personal_access_tokens) · [控制台](https://gitlab.com/) | — |
| `cloudflare` | Cloudflare | 连接测试<br>`GET https://api.cloudflare.com/client/v4/user/tokens/verify` | `CLOUDFLARE_API_TOKEN` | `https://api.cloudflare.com/client/v4` | [文档](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/) · [管理密钥](https://dash.cloudflare.com/profile/api-tokens) · [控制台](https://dash.cloudflare.com/) | — |
| `vercel` | Vercel | 本机保存 | `VERCEL_TOKEN` | `https://api.vercel.com` | [文档](https://vercel.com/docs/rest-api) · [管理密钥](https://vercel.com/account/settings/tokens) · [控制台](https://vercel.com/dashboard) | — |
| `netlify` | Netlify | 本机保存 | `NETLIFY_AUTH_TOKEN` | `https://api.netlify.com/api/v1` | [文档](https://docs.netlify.com/api-and-cli-guides/api-guides/get-started-with-api/) · [管理密钥](https://app.netlify.com/user/applications) · [控制台](https://app.netlify.com/) | — |
| `digitalocean` | DigitalOcean | 连接测试<br>`GET https://api.digitalocean.com/v2/account` | `DIGITALOCEAN_TOKEN` | `https://api.digitalocean.com/v2` | [文档](https://docs.digitalocean.com/reference/api/reference/account/) · [管理密钥](https://cloud.digitalocean.com/account/api/tokens) · [控制台](https://cloud.digitalocean.com/) | — |
| `aws` | AWS 访问密钥（亚马逊云） | 本机保存 | `AWS_SECRET_ACCESS_KEY` | `https://{service}.{region}.amazonaws.com` | [文档](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_access-keys.html) · [控制台](https://console.aws.amazon.com/iam/) | — |
| `aliyun` | 阿里云 AccessKey（Alibaba Cloud） | 本机保存 | `ALIBABA_CLOUD_ACCESS_KEY_SECRET` | `https://{product}.{region}.aliyuncs.com` | [文档](https://help.aliyun.com/zh/ram/user-guide/create-an-accesskey-pair) · [控制台](https://ram.console.aliyun.com/manage/ak) | — |
| `tencentcloud` | 腾讯云 API 密钥（Tencent Cloud） | 本机保存 | `TENCENTCLOUD_SECRET_KEY` | `https://{service}.tencentcloudapi.com` | [文档](https://cloud.tencent.com/document/product/598/40488) · [控制台](https://console.cloud.tencent.com/cam/capi) | — |
| `npm` | npm | 本机保存 | `NPM_TOKEN` | `https://registry.npmjs.org` | [文档](https://docs.npmjs.com/about-access-tokens) · [控制台](https://www.npmjs.com/) | — |
| `amap` | 高德地图（AMap） | 本机保存 | `AMAP_KEY` | `https://restapi.amap.com/v3` | [文档](https://lbs.amap.com/api/webservice/summary) · [控制台](https://console.amap.com/dev/key/app) | — |

### 服务器与 SSH（1）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `ssh` | SSH 服务器（远程主机） | SSH | — | — | [文档](https://man.openbsd.org/ssh_config) | — |

### 数据与存储（3）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `supabase` | Supabase | 本机保存 | `SUPABASE_ACCESS_TOKEN` | `https://api.supabase.com/v1` | [文档](https://supabase.com/docs/reference/api/introduction) · [管理密钥](https://supabase.com/dashboard/account/tokens) · [控制台](https://supabase.com/dashboard) | — |
| `neon` | Neon | 本机保存 | `NEON_API_KEY` | `https://console.neon.tech/api/v2` | [文档](https://api-docs.neon.tech/reference/getting-started-with-neon-api) · [控制台](https://console.neon.tech/) | — |
| `pinecone` | Pinecone | 本机保存 | `PINECONE_API_KEY` | `https://api.pinecone.io` | [文档](https://docs.pinecone.io/) · [控制台](https://app.pinecone.io/) | — |

### 协作与通知（6）

| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |
|---|---|---|---|---|---|---|
| `notion` | Notion | 本机保存 | `NOTION_TOKEN` | `https://api.notion.com/v1` | [文档](https://developers.notion.com/) · [控制台](https://www.notion.so/profile/integrations) | — |
| `slack` | Slack | 本机保存 | `SLACK_BOT_TOKEN` | `https://slack.com/api` | [文档](https://docs.slack.dev/) · [控制台](https://api.slack.com/apps) | — |
| `sentry` | Sentry | 本机保存 | `SENTRY_AUTH_TOKEN` | `https://sentry.io/api/0` | [文档](https://docs.sentry.io/api/) · [管理密钥](https://sentry.io/settings/account/api/auth-tokens/) · [控制台](https://sentry.io/) | — |
| `figma` | Figma | 本机保存 | `FIGMA_TOKEN` | `https://api.figma.com/v1` | [文档](https://developers.figma.com/docs/rest-api/) · [控制台](https://www.figma.com/settings) | — |
| `resend` | Resend | 本机保存 | `RESEND_API_KEY` | `https://api.resend.com` | [文档](https://resend.com/docs) · [管理密钥](https://resend.com/api-keys) · [控制台](https://resend.com/overview) | — |
| `sendgrid` | SendGrid | 本机保存 | `SENDGRID_API_KEY` | `https://api.sendgrid.com/v3` | [文档](https://www.twilio.com/docs/sendgrid/api-reference) · [控制台](https://app.sendgrid.com/) | — |

<!-- catalog:end -->
