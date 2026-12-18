'use strict';
(() => {
  const { catalog, marks, brands, looks, glyphs, icons } = __BUNDLE__;
  const host = window.webkit?.messageHandlers?.nokey;
  const $ = (q) => document.querySelector(q);
  const all = (q) => Array.from(document.querySelectorAll(q));
  const escape = (text) =>
    String(text ?? '').replace(
      /[&<>"']/g,
      (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch],
    );
  const icon = (name, size = 16) =>
    `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">${icons[name] || ''}</svg>`;
  const byId = new Map(catalog.map((p) => [p.id, p]));
  const now = () => Math.floor(Date.now() / 1000);
  const narrow = () => matchMedia('(max-width: 860px)').matches;

  // ---------- Catalog helpers (the Swift table is the single source) ----------
  const CATEGORY_ORDER = [
    'global', 'china', 'router', 'coding', 'local',
    'search', 'scrape', 'media', 'image', 'cloud', 'server', 'data', 'collab',
  ];
  const categoryLabel = Object.fromEntries(catalog.map((p) => [p.category, p.group]));
  const MODEL = new Set(['global', 'china', 'router', 'coding', 'local']);
  // One vocabulary for the directory, the vault, the card, the demo and the help.
  // `noun` is what a built-in read returns; `verb` is the button that asks for it.
  const READS = {
    deepseek: { noun: '账户余额', verb: '查询余额' },
    moonshot: { noun: '账户余额', verb: '查询余额' },
    openrouter: { noun: '密钥限额', verb: '查询限额' },
    firecrawl: { noun: '团队积分', verb: '查询积分' },
    stability: { noun: '账户积分', verb: '查询积分' },
    tavily: { noun: '积分用量', verb: '查询用量' },
    elevenlabs: { noun: '字符用量', verb: '查询用量' },
    opencodeGo: { noun: '套餐用量', verb: '查询用量' },
  };
  const TEST = { noun: '连接测试', verb: '测试连接' };
  // What the check does for a provider: a read with numbers, a connection test, or nothing.
  const checkOf = (p) => (p.capability === 'quota' ? READS[p.probe] || { noun: p.title, verb: '查询' } : p.endpoint ? TEST : null);
  const busyText = (p) => (p.capability === 'quota' ? '查询中…' : '测试中…');
  // Directory filter by what you can do with the entry. Only API-key entries are split by check;
  // logins, local engines and SSH have their own group so they never pad the key groups.
  const USES = [
    ['quota', '余额与用量'],
    ['connection', '连接测试'],
    ['console', '本机保存'],
    ['other', '登录、本地与 SSH'],
  ];
  const useOf = (p) => (p.kind === 'key' && !p.custom && p.category !== 'local' ? p.capability : p.custom ? 'console' : 'other');
  const custom = (row) => ({
    ...row.bookmark,
    id: row.handle,
    name: alias(row),
    custom: true,
    category: 'cloud',
    group: '自定义',
    title: '本地保存',
    probe: 'none',
    capability: 'console',
    kind: 'key',
    aliases: [],
    omp: [],
  });
  const alias = (row) => row.handle.split('/')[3];
  const providerOf = (row) => (row.bookmark ? custom(row) : byId.get(row.handle.split('/')[2]));
  const lookup = (id) => byId.get(id) || custom(state.rows.find((r) => r.handle === id));
  const current = () => state.rows.find((row) => row.handle === state.selected);
  const hasQuota = (p) => p.capability === 'quota';
  const validAlias = (s) =>
    /^[a-z][a-z0-9_-]{0,23}$/.test(s) && !/^(sk-|ghp_|github_pat_|tvly-|fc-|aiza|token-)/.test(s);
  const SCOPE = {
    account_balance: '账户余额',
    key_remaining: '密钥限额',
    no_key_limit: '密钥限额',
    team_remaining: '团队积分',
    key_used: '积分用量',
    plan_usage: '套餐用量',
    characters_used: '字符用量',
    account_credits: '账户积分',
    connection: '连接测试',
  };
  const WINDOW = { rolling: '5 小时', weekly: '本周', monthly: '本账期' };
  const errors = {
    invalidBookmark: '请填公开 HTTPS 地址，不含凭据、端口、查询参数或片段。变量名仅用大写字母、数字和下划线。',
    invalidServer: '请检查主机、端口和用户名。私钥路径需以 / 或 ~/ 开头，不能是 .pub 公钥。',
    invalidCount: '请输入 0 到 10 亿之间的整数。',
    invalidSnapshot: '无法读取快照。请选择 omp stats --json 导出的 JSON 文件（8 MB 以内）。上一份数据不受影响。',
    wrongProvider: '密钥格式与所选服务不符，请核对。',
    invalidHandle: '别名需以小写字母开头，可用字母、数字、短横线和下划线，最多 24 位。',
    invalidKey: 'API 密钥应为 12 到 1024 个可见 ASCII 字符，别名也不能是密钥片段。',
    invalidPassword: '口令至少 12 个字符，两次输入需一致。',
    locked: '未能完成：口令不正确、密钥库已锁定或文件已更改。',
    damaged: '无法识别密钥库文件，已停止读取。',
    conflict: '密钥库已在其他窗口更改，请重新解锁。',
    duplicate: '这个服务下已有同名别名。',
    absent: '找不到这条记录，或它没有保存可复制的值。',
    denied: '未获授权。',
    cancelled: '已取消。',
    unsupported: '这个服务不支持在 nokey 中查询。',
    unauthorized: '认证失败。请核对密钥，或在服务商处确认它仍可使用。',
    forbidden: '没有访问权限。密钥可能缺少相应权限，或服务未开通。',
    rateLimited: '请求过多，请稍后再试。',
    network: '无法连接服务。请检查网络或代理后重试。',
    unexpected: '返回内容无法识别，未显示结果。',
    server: '服务暂时不可用，请稍后再试。',
    tooLarge: '返回内容过大，已停止读取。',
    expired: 'Agent 草稿已过期或已处理，没有保存。',
    storage: '本地读写失败，请检查文件权限。',
    busy: '密钥库正忙，请稍后再试。',
  };
  // Short state and next step for the list; the full sentence is in the detail.
  const note = {
    unauthorized: ['认证失败', '核对或更换密钥'],
    forbidden: ['没有权限', '检查密钥权限'],
    rateLimited: ['请求过多', '稍后再试'],
    network: ['无法连接', '检查网络后重试'],
    unexpected: ['无法识别结果', '查看详情'],
    server: ['服务不可用', '稍后再试'],
    tooLarge: ['响应过大', '查看详情'],
    busy: ['密钥库正忙', '稍后再试'],
    denied: ['未获授权', '查看详情'],
    unsupported: ['不支持查询', '查看详情'],
  };

  // ---------- State ----------
  let state = {
    page: 'vault',
    demo: !host,
    locked: !!host,
    exists: false,
    rows: [],
    selected: '',
    query: '',
    filter: 'all',
    sort: 'custom',
    dir: 'desc',
    days: 7,
    share: false,
    waiting: '',
    binary: '/Applications/nokey.app/Contents/MacOS/nokey',
    client: 'json',
    theme: 'system',
    dirScope: 'common',
    dirCategory: 'all',
    dirCapability: 'all',
    dirOpen: new Set(),
    sheet: false,
    cardOpen: false,
    configOpen: null,
    pick: { query: '', category: 'all', id: '', step: 1 },
    // OMP snapshot after native cleaning: catalog ids and request counts only.
    calls: null,
    callsDir: 'desc',
    callsFilter: 'all',
    // Lock screen and personal page. Only non-secret facts come from native code.
    reason: '',
    touchid: 'unavailable',
    idle: 300,
    away: 60,
    peek: false,
    demoLocked: false,
    unlockNote: '',
    // SSH projects: which ones are expanded in the detail, the open editor and the agent draft.
    // All three are dropped on lock and on every demo switch.
    projectOpen: new Map(),
    editor: null,
    draft: null,
    // Projects page narrowed to one exact project name (from a name in a detail). Not a search.
    projectName: '',
    // Agent drafts over MCP: only facts from native code (a draft waits, the test window), never content.
    agent: { pending: false, channel: false, test: 0, received: null },
    // Demo only: the simulated agent draft, in memory.
    demoDraft: null,
    agentCmd: 'codex',
  };
  // Bumped whenever a session ends (lock, demo switch). A reply or event from an older session
  // is dropped in native() before it can render anything.
  let epoch = 0;
  const DEFAULT_BINARY = state.binary;
  let toastTimer,
    sequence = 0,
    batch = null,
    dragged = '';

  // ---------- Dates and statistics ----------
  const dayKey = (d) =>
    `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  // Calendar arithmetic, so daylight-saving changes never skip or repeat a day.
  const lastDays = (n) => {
    const today = new Date();
    return Array.from({ length: n }, (_, i) => dayKey(new Date(today.getFullYear(), today.getMonth(), today.getDate() - i)));
  };
  function stats(row, n = state.days) {
    const days = row.usage?.days || {};
    const out = { human: 0, business: 0, app: 0, agent: 0 };
    for (const key of lastDays(n)) {
      const d = days[key];
      if (!d) continue;
      for (const k of Object.keys(out)) out[k] += d[k] || 0;
    }
    out.checks = out.app + out.agent;
    return out;
  }
  const todayBusiness = (row) => row.usage?.days?.[dayKey(new Date())]?.business || 0;
  // Real timestamp of the last successful manual use; never inferred from day keys.
  const lastUsed = (row) => row.usage?.last || 0;
  function bump(row, field) {
    const key = dayKey(new Date());
    row.usage = row.usage || { days: {} };
    const d = (row.usage.days[key] = row.usage.days[key] || {});
    d[field] = (d[field] || 0) + 1;
    if (field === 'human') row.usage.last = now();
  }

  // ---------- Sorting ----------
  const SORTS = [
    ['custom', '自定义顺序'],
    ['recent', '最近使用'],
    ['human', '复制次数'],
    ['business', '自填调用'],
    ['checks', '成功检查'],
    ['name', '名称'],
  ];
  function customOrder(rows) {
    const index = new Map(state.rows.map((r, i) => [r.handle, i]));
    return [...rows].sort(
      (a, b) =>
        (a.rank ?? 1e9) - (b.rank ?? 1e9) || index.get(a.handle) - index.get(b.handle),
    );
  }
  function label(row) {
    return (providerOf(row).name + ' ' + alias(row)).toLowerCase();
  }
  function sorted(rows) {
    if (state.sort === 'custom') return customOrder(rows);
    const sign = state.dir === 'asc' ? 1 : -1;
    const metric = (r) =>
      state.sort === 'recent' ? lastUsed(r) : state.sort === 'name' ? 0 : stats(r)[state.sort];
    return [...rows].sort((a, b) => {
      if (state.sort === 'name') return sign * -1 * label(a).localeCompare(label(b), 'zh-CN');
      return (
        sign * (metric(a) - metric(b)) ||
        lastUsed(b) - lastUsed(a) ||
        label(a).localeCompare(label(b), 'zh-CN')
      );
    });
  }

  // ---------- Search ----------
  const fold = (s) => String(s || '').toLowerCase();
  function haystack(p, extra = '') {
    const text = [
      p.name, p.zh, p.id, p.group, p.env, p.base, p.template, p.ident, p.docs,
      ...(p.aliases || []), ...(p.omp || []).map((o) => 'omp ' + o), checkOf(p)?.noun, tagText(p), extra,
    ]
      .map(fold)
      .join(' ');
    return [text, text.replace(/[\s._-]+/g, '')];
  }
  function matches(p, query, extra = '') {
    const tokens = fold(query).trim().split(/\s+/).filter(Boolean);
    if (!tokens.length) return true;
    const [hay, compact] = haystack(p, extra);
    const joined = tokens.join('');
    return tokens.every((t) => hay.includes(t) || compact.includes(t)) || compact.includes(joined);
  }

  // ---------- SSH projects ----------
  // What runs where, as the user recorded it on an SSH entry. Plain text kept in the encrypted vault;
  // nokey never connects to a host to check it. The native side applies the same rules again.
  const ENVS = [
    ['prod', '生产'],
    ['staging', '预发布'],
    ['test', '测试'],
    ['dev', '开发'],
    ['other', '未指定'],
  ];
  const ENV_NAMES = {
    prod: ['prod', 'production', 'live', '生产', '线上', '正式'],
    staging: ['staging', 'stage', 'pre', 'preprod', '预发布', '预发', '预生产'],
    test: ['test', 'testing', 'qa', 'uat', '测试'],
    dev: ['dev', 'development', '开发'],
    other: ['other', '未指定', '其他', '其它'],
  };
  const PROJECT_FIELDS = ['name', 'env', 'path', 'service', 'port', 'note'];
  const PROJECT_LIMIT = 32;
  const envLabel = (env) => (ENVS.find(([id]) => id === env) || ENVS[4])[1];
  const envRank = (env) => Math.max(0, ENVS.findIndex(([id]) => id === env));
  function envOf(raw) {
    const text = String(raw ?? '').trim().toLowerCase();
    if (!text) return 'other';
    return Object.keys(ENV_NAMES).find((id) => ENV_NAMES[id].includes(text)) || null;
  }
  const isServer = (row) => providerOf(row)?.kind === 'server';
  const projectsOf = (row) => (row && isServer(row) && Array.isArray(row.projects) ? row.projects : []);
  const servers = () => customOrder(state.rows.filter(isServer));
  const projectKey = (p) => p.name.normalize('NFKC').toLowerCase() + '\u0000' + p.env;
  const sameProject = (a, b) => PROJECT_FIELDS.every((f) => (a[f] ?? null) === (b[f] ?? null));
  // Only the six fields cross the bridge; the time stamp is nokey's own.
  const plainProject = (p) => Object.fromEntries(PROJECT_FIELDS.filter((f) => p[f] != null).map((f) => [f, p[f]]));
  const FIELD_NAMES = { name: '项目名', env: '环境', path: '目录', service: '服务', port: '业务端口', note: '业务注释' };
  const PROJECT_ERRORS = {
    name: '项目名必填，最多 40 个字，不能换行。',
    env: '环境请选生产、预发布、测试、开发或未指定。',
    path: '目录需以 / 或 ~/ 开头，最多 200 位，不含空格、..、引号或命令符号，也不能指向私钥、.env 等私密文件。',
    service: '服务名以字母或数字开头，只用字母、数字和 . _ - : / @ +，最多 64 位。',
    port: '业务端口是 1 到 65535 的整数，和 SSH 端口分开填写。',
    note: '业务注释最多 500 字、20 行。',
    control: '含有不可见的控制字符，请重新输入。',
    secret: '疑似包含密钥、口令、令牌或私钥，已拒绝，内容未保存。请删去后再试。',
  };
  const chars = (s) => [...s].length;
  const plainText = (s, lines) => !/[\p{Cc}\p{Cf}\u2028\u2029]/u.test(lines ? s.replace(/\n/g, '') : s);
  function privatePath(path) {
    const parts = path.toLowerCase().split('/');
    if (parts.includes('..')) return true;
    const names = ['.ssh', '.gnupg', '.aws', '.kube', '.docker', '.netrc', '.pgpass', 'shadow', 'credentials'];
    return parts.some(
      (part) =>
        names.includes(part) || part.startsWith('.env') || /^id_(rsa|dsa|ecdsa|ed25519)/.test(part) ||
        ['.pem', '.key', '.p12', '.pfx', '.kdbx'].some((end) => part.endsWith(end)),
    );
  }
  // Common shapes of secrets. A safety net, not a scanner: it cannot promise that nothing slips through.
  const SECRET_SHAPES = [
    /-----BEGIN|PRIVATE KEY/,
    /(?:^|[^A-Za-z0-9])(sk-[A-Za-z0-9_-]{16,}|sk_(live|test)_[A-Za-z0-9]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|xox[abprs]-[A-Za-z0-9-]{10,}|A[KS]IA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|hf_[A-Za-z0-9]{20,}|tvly-[A-Za-z0-9-]{16,}|gsk_[A-Za-z0-9]{20,}|xai-[A-Za-z0-9]{20,}|pcsk_[A-Za-z0-9_]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})/i,
    /(password|passwd|passphrase|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|client[_-]?secret)["']?\s*[:=]\s*\S/i,
    /(密码|口令|密钥|令牌|私钥)\s*[:=：]\s*\S/,
    /[A-Za-z][A-Za-z0-9+.-]*:\/\/[^/\s:@]+:[^/\s@]+@/,
  ];
  const looksSecret = (s) =>
    SECRET_SHAPES.some((re) => re.test(s)) ||
    (s.match(/[A-Za-z0-9+=_]{32,}/g) || []).some((run) => /[A-Za-z]/.test(run) && /[0-9]/.test(run));
  // Normalises one record the way nokey stores it. Returns { project } or { field, error }; never echoes input.
  function checkProject(raw) {
    const text = (v) => (v == null ? '' : String(v).trim());
    const name = text(raw.name).split(/\s+/).filter(Boolean).join(' ');
    const note = text(String(raw.note ?? '').replace(/\r\n?/g, '\n'));
    const path = text(raw.path), service = text(raw.service);
    const env = envOf(raw.env);
    const portText = text(raw.port);
    const port = portText === '' ? null : /^\d{1,5}$/.test(portText) ? Number(portText) : NaN;
    const fail = (field, why = field) => ({ field, error: PROJECT_ERRORS[why] });
    for (const [field, value] of [['name', name], ['path', path], ['service', service], ['note', note]])
      if (!plainText(value, field === 'note')) return fail(field, 'control');
    if (!name || chars(name) > 40) return fail('name');
    if (!env) return fail('env');
    if (path && (chars(path) > 200 || !/^(?:\/|~\/)[^\s\\"'`$;|&<>*?]*$/.test(path) || privatePath(path))) return fail('path');
    if (service && !/^[A-Za-z0-9][A-Za-z0-9._@:/+-]{0,63}$/.test(service)) return fail('service');
    if (port !== null && !(Number.isInteger(port) && port >= 1 && port <= 65535)) return fail('port');
    if (note && (chars(note) > 500 || note.split('\n').length > 20)) return fail('note');
    for (const [field, value] of [['name', name], ['path', path], ['service', service], ['note', note]])
      if (value && looksSecret(value)) return fail(field, 'secret');
    const project = { name, env };
    if (path) project.path = path;
    if (service) project.service = service;
    if (port !== null) project.port = port;
    if (note) project.note = note;
    return { project };
  }
  // Words a project can be found by: its own fields, its environment in both languages, and its host.
  const serverWords = (row) => (row.server ? [alias(row), row.server.host, row.server.user, row.server.port !== 22 ? row.server.port : ''].join(' ') : '');
  const projectWords = (p) => [p.name, p.path, p.service, p.port, p.note].filter((v) => v != null).join(' ');
  // A whole word that names an environment (prod, 生产, 测试, staging…) selects records of that
  // environment only; it never matches a host such as web-prod. The other words must all match
  // within one record together with its host, so two projects on one host never combine.
  const ENV_WORDS = new Map(Object.entries(ENV_NAMES).flatMap(([id, names]) => names.map((n) => [n, id])));
  function splitQuery(query) {
    const tokens = fold(query).trim().split(/\s+/).filter(Boolean);
    return {
      envs: new Set(tokens.filter((t) => ENV_WORDS.has(t)).map((t) => ENV_WORDS.get(t))),
      rest: tokens.filter((t) => !ENV_WORDS.has(t)).join(' '),
      any: tokens.length > 0,
    };
  }
  const hostWords = (row) => `${row.handle} ${serverWords(row)}`;
  const projectMatch = (row, p, q) =>
    (!q.envs.size || (q.envs.size === 1 && q.envs.has(p.env))) && matches(providerOf(row), q.rest, `${hostWords(row)} ${projectWords(p)}`);
  // Records this search is about. Empty when the words only name the host: then nothing opens by itself.
  function projectHits(row, query = state.query) {
    const q = splitQuery(query);
    if (!q.any || !projectsOf(row).length) return [];
    if (!q.envs.size && matches(providerOf(row), q.rest, hostWords(row))) return [];
    return projectsOf(row).filter((p) => projectMatch(row, p, q));
  }
  function rowMatches(row, query = state.query) {
    const q = splitQuery(query);
    // The exact alias or host always finds its entry, even when it reads like an environment (「dev」).
    const whole = query.trim().normalize('NFKC').toLowerCase();
    const s = row.server;
    if (whole && isServer(row) && [alias(row), s?.host, s && `${s.user}@${s.host}`].some((w) => w && w.normalize('NFKC').toLowerCase() === whole)) return true;
    // An SSH host found by an environment word must have a record in that environment.
    if (isServer(row) && q.envs.size) return projectsOf(row).some((p) => projectMatch(row, p, q));
    return matches(providerOf(row), query, hostWords(row)) || projectsOf(row).some((p) => projectMatch(row, p, q));
  }
  // 「云店 API（生产、测试）· 帮助中心」: one name per project, its environments beside it.
  function projectSummary(list) {
    const groups = new Map();
    for (const p of list) {
      const key = p.name.normalize('NFKC').toLowerCase();
      if (!groups.has(key)) groups.set(key, { name: p.name, envs: [] });
      groups.get(key).envs.push(p.env);
    }
    return [...groups.values()]
      .map((g) => {
        const envs = [...new Set(g.envs)].filter((e) => e !== 'other').sort((a, b) => envRank(a) - envRank(b));
        return g.name + (envs.length ? `（${envs.map(envLabel).join('、')}）` : '');
      })
      .join(' · ');
  }
  // The fixed task for any agent. It carries nothing from the vault, not even an alias.
  const PROJECT_PROMPT = `请根据我接下来提供的部署说明（如 README、docker-compose、部署文档，我已去掉密钥），整理这台服务器上运行的项目，方便我在本机记录。

要求：
- 只依据我提供的文字，不要连接或扫描服务器，不要运行命令，不要读取私密文件。
- 不知道的字段省略，不要猜测；环境或业务端口不清楚时也省略。有多个端口时只填主要业务端口。
- 不要输出口令、私钥、令牌、API 密钥、连接串、主机地址、IP 或用户名。
- 只输出一个 JSON 数组，不要其他文字，也无需代码块。每项字段：
  name 项目名（必填，最多 40 字）
  env 环境：prod、staging、test、dev 或 other
  path 服务器上的目录，以 / 或 ~/ 开头
  service 服务或容器名
  port 项目自己的业务端口（数字，不是 SSH 端口）
  note 一句话说明用途（最多 200 字）

示例：
[{"name":"云店 API","env":"prod","path":"/srv/shop","service":"shop-api","port":8080,"note":"处理下单与支付回调"}]`;
  const SAMPLE_DRAFT = '整理好了：\n```json\n' + JSON.stringify([
    { name: '云店 API', env: 'prod', path: '/srv/shop-api', service: 'shop-api', port: 8080, note: '处理下单、支付回调和退款通知。' },
    { name: '云店后台', env: 'prod', path: '/srv/shop-admin', service: 'shop-admin', port: 8090, note: '运营后台，管理商品与订单。' },
    { name: '帮助中心', env: 'prod', path: '/srv/help-center', service: 'help-web', port: 3001, note: '对外帮助文档站点，每晚重新生成。' },
  ], null, 2) + '\n```';
  const DEMO_AGENT_DRAFT = [
    { name: '云店 API', env: 'prod', port: 8088, note: '处理下单、支付回调和退款通知。' },
    { name: '云店后台', env: 'prod', path: '/srv/shop-admin', service: 'shop-admin', port: 8090, note: '运营后台：商品与订单。' },
    { name: '帮助中心', env: 'prod', path: '/srv/help-center' },
  ];
  function sampleProjects() {
    return [
      { name: '云店 API', env: 'prod', path: '/srv/shop-api', service: 'shop-api', port: 8080, note: '处理下单、支付回调和退款通知。', updated: now() - 3 * 86400 },
      { name: '云店 API', env: 'test', path: '/srv/shop-api-test', service: 'shop-api-test', port: 8081, note: '测试环境，联调支付沙箱。', updated: now() - 9 * 86400 },
      { name: '帮助中心', env: 'prod', path: '/srv/help-center', service: 'help-web', port: 3000, note: '对外帮助文档站点，静态生成。', updated: now() - 20 * 86400 },
    ];
  }

  // ---------- Demo ----------
  const SAMPLES = [
    ['siliconflow', 'lab', { scope: 'connection' }, [3, 2, 1, 120]],
    ['opencode-go', 'daily', {
      scope: 'plan_usage',
      values: [
        { unit: 'percent', value: '30', limit: '100', window: 'rolling', state: 'ok', resets: 5 * 3600 },
        { unit: 'percent', value: '62', limit: '100', window: 'weekly', state: 'ok', resets: 4 * 86400 },
        { unit: 'percent', value: '48', limit: '100', window: 'monthly', state: 'ok', resets: 13 * 86400 },
      ],
      available: true,
    }, [9, 6, 2, 860]],
    ['deepseek', 'dev', { scope: 'account_balance', values: [{ unit: 'CNY', value: '128.40' }], available: true }, [5, 3, 1, 340]],
    ['moonshot-cn', 'kimi', { scope: 'account_balance', values: [{ unit: 'CNY', value: '49.59' }], available: true }, [2, 1, 0, 64]],
    ['openrouter', 'playground', { scope: 'key_remaining', values: [{ unit: 'USD', value: '18.42', limit: '25' }] }, [4, 1, 1, 0]],
    ['anthropic', 'studio', { scope: 'connection' }, [1, 0, 0, 0]],
    ['tavily', 'search', { scope: 'key_used', values: [{ unit: 'credits', value: '128', limit: '1000' }] }, [1, 2, 0, 45]],
    ['cloudflare', 'edge', null, [0, 0, 0, 0]],
    ['ssh', 'web-prod', null, [2, 0, 0, 0]],
  ];
  function sampleReceipt(id, ago = 0) {
    const sample = SAMPLES.find(([pid]) => pid === id)?.[2];
    const p = byId.get(id);
    const base = sample || { scope: 'connection' };
    const receipt = { values: [], ...structuredClone(base), time: now() - ago * 60 };
    receipt.values = receipt.values.map((v) => (v.resets ? { ...v, resets: now() + v.resets } : v));
    if (p?.probe === 'elevenlabs')
      Object.assign(receipt, { scope: 'characters_used', values: [{ unit: 'characters', value: '12400', limit: '100000' }] });
    return receipt;
  }
  function sampleUsage(seed) {
    const [human, app, agent, business] = seed;
    const days = {};
    lastDays(30).forEach((key, i) => {
      const weight = i < 7 ? 1 : 0.4;
      const h = Math.round(human * weight * ((i % 3) + 1) / 2);
      const b = Math.round(business * weight * ((i % 4) + 2) / 3);
      const d = {};
      if (h) d.human = h;
      if (i % 2 === 0 && app) d.app = app;
      if (i % 5 === 0 && agent) d.agent = agent;
      if (b) d.business = b;
      if (Object.keys(d).length) days[key] = d;
    });
    return { days, last: human ? now() - (seed[0] * 7) * 60 : undefined };
  }
  // Same totals as a synthetic `omp stats --json` export; clearly labelled as a sample.
  function sampleCalls() {
    const rows = [
      ['siliconflow-cn', 13, 2], ['opencode-go', 6, 0], ['siliconflow', 3, 0], ['deepseek', 2, 1],
    ].map(([omp, requests, failed]) => ({
      omp,
      provider: catalog.find((p) => p.omp.includes(omp)).id,
      requests,
      failed,
      successful: requests - failed,
    }));
    return { rows, ignored: 1, imported: now() - 3 * 60 };
  }
  function startDemo() {
    epoch++;
    const rows = SAMPLES.map(([id, name, receipt, seed], i) => ({
      handle: `kv://${id}/${name}`,
      allowed: ['opencode-go', 'deepseek', 'openrouter'].includes(id),
      stored: id !== 'ssh',
      rank: i,
      usage: sampleUsage(seed),
      receipt: receipt ? sampleReceipt(id, [2, 4, 8, 16, 23, 36, 50][i % 7]) : null,
      ...(id === 'ssh'
        ? { server: { host: 'web.example.net', port: 22, user: 'deploy', identity: '~/.ssh/id_ed25519' }, projects: sampleProjects() }
        : {}),
      ...(id === 'cloudflare' ? { ident: 'demo-account-id' } : {}),
    }));
    Object.assign(state, {
      demo: true,
      locked: false,
      calls: sampleCalls(),
      rows,
      selected: rows[0].handle,
      query: '',
      filter: 'all',
      share: false,
      page: 'vault',
      waiting: '',
      demoLocked: false,
      peek: false,
      projectOpen: new Map(),
      editor: null,
      draft: null,
      agent: { pending: false, channel: true, test: 0, received: null },
      demoDraft: null,
    });
  }
  function resetPrivate() {
    epoch++;
    sequence++;
    closeMenu();
    // A drag begun before the lock never drops into the next session.
    dragged = '';
    // Nothing from the old session stays in the hidden toast either.
    clearTimeout(toastTimer);
    $('#snack').hidden = true;
    $('#snack').replaceChildren();
    generation.clear();
    state.calls = null;
    state.binary = DEFAULT_BINARY;
    state.cardOpen = false;
    state.configOpen = null;
    state.pick = { query: '', category: 'all', id: '', step: 1 };
    if (state.page === 'agent' || state.page === 'me' || state.page === 'projects') state.page = 'vault';
    state.projectOpen = new Map();
    state.editor = null;
    state.draft = null;
    state.projectName = '';
    state.agent = { pending: false, channel: state.agent.channel, test: 0, received: null };
    state.demoDraft = null;
    clearTimeout(toastTimer);
    $('#snack').hidden = true;
    batch = null;
    state.rows = [];
    state.selected = '';
    state.share = false;
    state.query = '';
    state.filter = 'all';
    state.waiting = '';
    state.locked = true;
    state.sheet = false;
    hideModal();
  }
  // Attaching a result is a choice about one entry's current result, never a sticky switch.
  const shared = (row) => !!(row?.receipt && state.share && state.share.handle === row.handle && state.share.time === row.receipt.time);
  // Bumped when a key is replaced, so a check that started before cannot land on the new key.
  const generation = new Map();
  function update(data) {
    const old = new Map(state.rows.map((r) => [r.handle, r]));
    if (data.binary) state.binary = data.binary;
    if (data.prefs) applyPrefs(data.prefs);
    if ('locked' in data) state.locked = data.locked;
    if ('exists' in data) state.exists = data.exists;
    if ('calls' in data) state.calls = data.calls || null;
    if ('touchid' in data) state.touchid = data.touchid;
    if ('reason' in data) state.reason = data.reason || '';
    if (data.agent)
      state.agent = {
        pending: !!data.agent.pending,
        channel: !!data.agent.channel,
        test: Number(data.agent.test) || 0,
        received: Number.isInteger(data.agent.received) ? data.agent.received : null,
      };
    if (data.rows)
      state.rows = data.rows.map((r) => ({
        receipt: old.get(r.handle)?.receipt,
        error: old.get(r.handle)?.error,
        ...r,
      }));
    if (!current()) state.selected = sorted(state.rows)[0]?.handle || '';
  }
  function applyPrefs(prefs) {
    if (prefs.theme) state.theme = prefs.theme;
    if (prefs.sort) state.sort = prefs.sort;
    if ([60, 300, 900].includes(prefs.idle)) state.idle = prefs.idle;
    if ([0, 60].includes(prefs.away)) state.away = prefs.away;
    document.documentElement.dataset.theme = state.theme;
  }
  async function native(op, data = {}) {
    const session = epoch;
    const reply = await host.postMessage({ op, ...data });
    // Late replies from a locked or replaced session never render, never warn, never offer a copy box.
    if (session !== epoch) throw new Error('stale');
    if (reply.error) throw new Error(reply.error);
    return reply;
  }
  function savePrefs(prefs) {
    applyPrefs(prefs);
    if (host) native('prefs', prefs).catch(() => {});
  }

  // ---------- Small views ----------
  function toast(text, warning = false) {
    const bar = $('#snack');
    bar.className = warning ? 'warn' : '';
    bar.innerHTML = icon(warning ? 'circle-alert' : 'check', 16) + `<span>${escape(text)}</span>`;
    bar.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => (bar.hidden = true), 3200);
  }
  function failure(e) {
    if (e.message !== 'cancelled' && e.message !== 'stale') toast(errors[e.message] || '操作未完成，请重试。', true);
  }
  function initials(p) {
    const name = p.name.replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
    if (/^[\u4e00-\u9fff]/.test(name)) return name[0];
    const words = name.split(' ').filter(Boolean);
    return (words.length > 1 ? words[0][0] + words[1][0] : name.slice(0, 2)).toUpperCase();
  }
  function logo(p, size = '') {
    if (p.custom) return `<span class="logo glyph ${size}">${icon('plug', 16)}</span>`;
    const glyph = glyphs[p.id] || (p.kind === 'server' ? 'server' : '');
    if (glyph) return `<span class="logo glyph ${size}">${icon(glyph, 16)}</span>`;
    const mark = brands[p.id];
    // looks: mono (inverted in dark mode), plate (light mark on a dark tile), wide (wordmark).
    if (mark) {
      const look = looks[mark] || '';
      return `<span class="logo ${size} ${look.includes('plate') ? 'plate' : ''}" data-mark="${mark}"><img alt="" class="${look}" src="${marks[mark]}"></span>`;
    }
    // Only user-defined or future unknown services reach the lettermark; the build rejects catalog gaps.
    const hue = [...p.id].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 8, 7);
    return `<span class="logo letter t${hue} ${size}" aria-hidden="true">${escape(initials(p))}</span>`;
  }
  // Show a console or key-management link only when it leads somewhere other than the docs.
  const consoleUrl = (p) => (p.console && p.console !== p.docs ? p.console : '');
  const keysUrl = (p) => [p.keys, consoleUrl(p)].find((u) => u && u !== p.docs) || '';
  function link(p, item, text, cls = 'link', symbol = 'arrow-up-right') {
    const target = item === 'docs' ? p.docs : item === 'keys' ? p.keys || p.console || p.docs : p.console || p.docs;
    if (!target) return '';
    return `<a class="${cls}" href="${escape(target)}" data-do="browse" data-id="${escape(p.id)}" data-item="${item}" rel="noreferrer noopener" target="_blank">${text}${symbol ? icon(symbol, 13) : ''}</a>`;
  }
  function tool(op, title, symbol, extra = '') {
    return `<button data-do="${op}" class="icon-btn" title="${title}" aria-label="${title}" ${extra}>${icon(symbol, 16)}</button>`;
  }
  function ago(ts) {
    const m = Math.max(0, Math.floor((now() - ts) / 60));
    if (m < 1) return '刚刚';
    if (m < 60) return m + ' 分钟前';
    if (m < 1440) return Math.floor(m / 60) + ' 小时前';
    return Math.floor(m / 1440) + ' 天前';
  }
  // A list reading too long for its column shows numbers from five digits as 万 / 亿, cut toward zero so a
  // balance is never overstated; the exact value stays in the title, the detail and the card. Small amounts
  // are never rounded away.
  const number = (value, unit) => numberOf(value, unit);
  function numberOf(value, unit, fit = false) {
    const n = Number(value);
    if (unit === 'percent') return n + '%';
    if (fit && Math.abs(n) >= 1e4) {
      const [d, u] = Math.abs(n) >= 1e8 ? [1e8, '亿'] : [1e4, '万'];
      return ({ CNY: '¥', USD: '$' }[unit] || '') + (Math.trunc((n / d) * 100) / 100).toLocaleString('en-US') + u;
    }
    const spec =
      unit === 'credits' || unit === 'characters'
        ? { maximumFractionDigits: 10 }
        : { minimumFractionDigits: 2, maximumFractionDigits: 10 };
    const sign = { CNY: '¥', USD: '$' }[unit] || '';
    return sign + n.toLocaleString('en-US', spec);
  }
  // Short form for narrow columns; the exact value is always in the title and the details.
  const exact = (n) => Number(n || 0).toLocaleString('zh-CN');
  function compact(n) {
    n = Number(n || 0);
    const trim = (v) => String(Number(v.toFixed(v < 10 ? 1 : 0)));
    if (n < 10000) return String(n);
    if (n < 1e8) return trim(n / 1e4) + '万';
    return trim(n / 1e8) + '亿';
  }
  function measurement(m) {
    if (m.unit === 'percent') return `${WINDOW[m.window] || ''} ${m.value}%`;
    return number(m.value, m.unit) + (m.limit != null ? ' / ' + number(m.limit, m.unit) : '');
  }
  // The reading itself, with "used" or "remaining" spelled out where the number could be read either way.
  // `fit` is the list form with long numbers shortened; `short` is the phone form, which also drops limits
  // and names several currencies by count. The full value stays in the title, the detail and the card.
  function receiptSummary(receipt, fit = false, short = false) {
    const plain = summarize(receipt, false, short);
    return fit && plain.length > (short ? 12 : 24) ? summarize(receipt, true, short) : plain;
  }
  function summarize(receipt, fit, short) {
    const v = receipt.values || [];
    const number = (value, unit) => numberOf(value, unit, fit);
    const amount = (m) => number(m.value, m.unit) + (m.unit === 'credits' ? ' 积分' : m.unit === 'characters' ? ' 字符' : '');
    if (short && receipt.scope === 'account_balance' && v.length > 1) return `${v.length} 种货币`;
    const of = (m) => (m.limit != null ? ` / ${amount({ ...m, value: m.limit })}` : '');
    switch (receipt.scope) {
      case 'connection': return '测试通过';
      case 'no_key_limit': return '未单独设限';
      case 'plan_usage': {
        const full = limited(receipt);
        if (full.length) return `${full.map((m) => WINDOW[m.window]).join('、')}已达上限`;
        const rolling = v.find((m) => m.window === 'rolling') || v[0];
        return `${WINDOW[rolling?.window] || ''}已用 ${rolling?.value ?? '—'}%`;
      }
      case 'key_remaining': return v.map((m) => `剩余 ${number(m.value, m.unit)}${m.limit != null && !short ? ` / ${number(m.limit, m.unit)}` : ''}`).join(' · ');
      case 'team_remaining':
      case 'account_credits': return v.map((m) => `剩余 ${amount(m)}`).join(' · ');
      case 'key_used':
      case 'characters_used': return v.map((m) => (m.limit != null && !short ? `已用 ${number(m.value, m.unit)}${of(m)}` : `已用 ${amount(m)}`)).join(' · ');
      default: return v.map((m) => number(m.value, m.unit)).join(' · ');
    }
  }
  const limited = (receipt) => (receipt.values || []).filter((m) => m.state === 'rate-limited');
  // A warning the service itself reported. DeepSeek's flag has no reason attached, so none is guessed.
  function receiptIssue(receipt, p) {
    if (receipt.scope === 'plan_usage') return limited(receipt).length ? '已达上限' : '';
    if (receipt.available !== false) return '';
    return p?.probe === 'moonshot' ? '余额不足' : '暂无可用余额';
  }

  // ---------- Header ----------
  const PAGES = [
    ['vault', '密钥库', '密钥库'],
    ['directory', '服务目录', '目录'],
    ['agent', 'Agent 接入', '接入'],
  ];
  const THEMES = [
    ['system', '跟随系统', 'monitor'],
    ['light', '浅色', 'sun'],
    ['dark', '深色', 'moon'],
  ];
  const markSrc = () => $('.brand img')?.getAttribute('src') || '';
  // Native vault locked (outside the demo), or the web demo locked by its own button.
  const lockedView = () => (host && !state.demo && state.locked) || (state.demo && state.demoLocked);
  // The personal page and the lock button exist once there is something to protect or to show.
  const personal = () => (state.demo && !state.demoLocked) || (host && !state.demo && !state.locked);
  function renderHeader() {
    if (lockedView()) {
      // Locked: no app navigation, only a way back from the public directory.
      $('#tabs').innerHTML = state.peek
        ? `<button class="peek-back" data-do="unpeek">${icon('lock', 14)}<span>已锁定 · 返回</span></button>`
        : '';
      $('#utilities').innerHTML =
        `<button class="icon-btn" data-do="menu" data-id="appearance" aria-haspopup="menu" aria-expanded="false" title="外观" aria-label="外观">${icon((THEMES.find(([id]) => id === state.theme) || THEMES[0])[2], 17)}</button>`;
      return;
    }
    $('#tabs').innerHTML = PAGES.map(
      ([id, name, short]) =>
        `<button data-do="page" data-id="${id}" ${state.page === id ? 'aria-current="page"' : ''}><span class="long">${name}</span><span class="short" aria-hidden="true">${short}</span></button>`,
    ).join('');
    const theme = THEMES.find(([id]) => id === state.theme) || THEMES[0];
    $('#utilities').innerHTML =
      (state.demo
        ? host
          ? `<button class="badge exit" data-do="exit-demo" title="退出演示，回到这台 Mac 的密钥库">退出演示</button>`
          : `<button class="badge demo-badge" data-do="about" title="离线演示：数据都是样例，不接受密钥">演示</button>`
        : '') +
      `<button class="icon-btn theme-btn ${personal() ? 'tuck' : ''}" data-do="menu" data-id="appearance" aria-haspopup="menu" aria-expanded="false" title="外观：${theme[1]}" aria-label="外观：${theme[1]}">${icon(theme[2], 17)}</button>` +
      `<button class="icon-btn help-btn" data-do="help" title="快捷键与帮助" aria-label="快捷键与帮助">${icon('circle-help', 17)}</button>` +
      (personal()
        ? `<button class="icon-btn me-btn" data-do="page" data-id="me" ${state.page === 'me' ? 'aria-current="page"' : ''} title="个人与安全" aria-label="个人与安全">${icon('user-round', 17)}</button>`
        : '') +
      // In the app's demo, 「退出演示」 is the lock: the real vault was locked before the demo began.
      (personal() && !(host && state.demo)
        ? `<button class="lock-btn" data-do="lock" title="${state.demo ? '锁定演示' : '立即锁定（⌘L）'}">${icon('lock', 15)}<span>锁定</span></button>`
        : '');
  }
  function searchBox(placeholder, label = placeholder) {
    // ⌘K hint while empty; once there is text, a clear button takes its place.
    return `<div class="search ${state.query ? 'has-value' : ''}">${icon('search', 16)}<input type="search" id="search" role="searchbox" aria-label="${label}" title="${label}" maxlength="70" placeholder="${placeholder}" autocomplete="off" spellcheck="false" value="${escape(state.query)}"><kbd aria-hidden="true">⌘K</kbd><button type="button" class="clear" data-do="clear-search" title="清除搜索" aria-label="清除搜索">${icon('x', 14)}</button></div>`;
  }
  function render() {
    closeMenu();
    if (lockedView() && !(state.peek && (state.page === 'directory' || state.page === 'agent'))) {
      state.peek = false;
      state.sheet = false;
      document.body.classList.add('locked-view');
      renderHeader();
      renderPortal();
      syncAgentNote();
      return syncSheet();
    }
    syncAgentNote();
    document.body.classList.toggle('locked-view', lockedView());
    if ((state.page === 'me' || state.page === 'projects') && !personal()) state.page = 'vault';
    renderHeader();
    const page = state.page;
    const strip = state.demo ? `<p class="demo-strip">${icon('info', 13)}演示模式 · 样例数据，不会保存</p>` : '';
    if (page === 'me') {
      $('#main').innerHTML = `${strip}<div class="me-wrap"><div class="pagehead me-head"><div class="crumb"><button class="text-btn back" data-do="page" data-id="vault">${icon('arrow-left', 15)}返回密钥库</button><h1>个人与安全</h1></div></div><section id="workspace"></section></div>`;
      renderMe();
      return syncSheet();
    }
    if (page === 'projects') {
      const all = servers().flatMap(projectsOf);
      const names = new Set(all.map((p) => p.name.normalize('NFKC').toLowerCase())).size;
      const record = `<button class="btn primary" data-do="project-record" title="为一台 SSH 服务器记录项目">${icon('plus', 16)}<span>记录项目</span></button>`;
      $('#main').innerHTML = `${strip}<div class="proj-wrap"><div class="pagehead me-head proj-page-head"><div class="crumb"><button class="text-btn back" data-do="page" data-id="vault">${icon('arrow-left', 15)}返回密钥库</button><h1>SSH 项目${all.length ? `<span class="count">${names} 个项目 · ${all.length} 处</span>` : ''}</h1></div>${all.length ? `<div class="actions">${searchBox('搜项目或主机', '搜索项目、环境、目录、服务或主机')}${record}</div>` : ''}</div><section id="workspace"></section></div>`;
      renderProjects();
      return syncSheet();
    }
    const heading = { vault: '密钥库', directory: '服务目录', agent: 'Agent 接入' }[page];
    const count =
      page === 'directory' ? catalog.length : page === 'vault' && !state.locked ? state.rows.length : '';
    const add = `<button class="btn primary" data-do="add" aria-label="添加密钥" title="添加密钥">${icon('plus', 16)}<span>添加</span></button>`;
    const actions =
      page === 'vault' && !state.locked
        ? (state.rows.length ? searchBox('搜索服务或项目', '搜索服务、别名、项目或主机') + `<button class="btn proj-entry-head" data-do="page" data-id="projects" aria-label="SSH 项目" title="按项目查看各台 SSH 服务器上的位置">${icon('server', 15)}<span>SSH</span></button>` : '') + add
        : page === 'directory'
          ? searchBox(`在 ${catalog.length} 项服务中搜索`)
          : '';
    $('#main').innerHTML = `${strip}<div class="pagehead"><h1>${heading}${count !== '' ? `<span class="count">${count}</span>` : ''}</h1>${actions ? `<div class="actions">${actions}</div>` : ''}</div><section id="workspace"></section>`;
    renderContents();
  }
  function renderContents() {
    closeMenu();
    if (state.page === 'directory') renderDirectory();
    else if (state.page === 'agent') renderAgent();
    else if (state.page === 'me') renderMe();
    else if (state.page === 'projects') renderProjects();
    else if (!state.locked) renderVault();
    syncSheet();
  }
  // On narrow screens the detail is a full page: everything behind it is inert.
  function syncSheet() {
    if (state.sheet && !narrow()) state.sheet = false;
    const open = state.page === 'vault' && !state.locked && state.sheet && !!current() && !!$('#detail');
    if (!open) state.sheet = false;
    document.body.classList.toggle('sheet-open', open);
    $('#detail')?.classList.toggle('open', open);
    for (const el of [$('.mast'), $('.pagehead'), $('.list')]) if (el) el.inert = open;
  }

  // ---------- Menus (lightweight, keyboard reachable) ----------
  let menuAnchor = null;
  const menuItem = (op, id, text, symbol = '', extra = '') =>
    `<button role="menuitem" data-do="${op}" ${id != null ? `data-id="${escape(id)}"` : ''} ${extra}>${symbol ? icon(symbol, 15) : '<i></i>'}<span>${text}</span></button>`;
  const menuRadio = (op, id, text, on) =>
    `<button role="menuitemradio" aria-checked="${on}" data-do="${op}" data-id="${escape(id)}"><i>${on ? icon('check', 15) : ''}</i><span>${text}</span></button>`;
  const menuLabel = (text) => `<p class="menu-label">${text}</p>`;
  const SEP = '<hr>';
  function menuContent(id) {
    if (id === 'appearance')
      return (
        menuLabel('外观') +
        THEMES.map(([t, name]) => menuRadio('theme', t, name, state.theme === t)).join('') +
        SEP +
        menuItem('help', null, '快捷键与帮助', 'circle-help') +
        menuItem('about', null, '关于 nokey', 'info')
      );
    if (id === 'sort')
      return (
        menuLabel('排序') +
        SORTS.map(([s, name]) => menuRadio('sort', s, name, state.sort === s)).join('') +
        (state.sort !== 'custom'
          ? SEP + menuRadio('dir', 'desc', state.sort === 'name' ? 'Z → A' : '从多到少', state.dir === 'desc') +
            menuRadio('dir', 'asc', state.sort === 'name' ? 'A → Z' : '从少到多', state.dir === 'asc')
          : '') +
        SEP +
        menuLabel('统计范围') +
        menuRadio('days', '7', '近 7 天', state.days === 7) +
        menuRadio('days', '30', '近 30 天', state.days === 30)
      );
    if (id === 'more') {
      const quota = visible().filter((r) => hasQuota(providerOf(r))).length;
      return (
        menuLabel('筛选') +
        FILTERS.map(([f, name]) => menuRadio('filter', f, `${name}<em>${filtered(state.rows, f).length}</em>`, state.filter === f)).join('') +
        SEP +
        (batch
          ? menuItem('stop-batch', null, '停止刷新', 'x')
          : menuItem('batch', null, `刷新余额与用量${quota ? `<em>${quota}</em>` : ''}`, 'refresh-cw', quota && !state.waiting ? '' : 'disabled')) +
        menuItem('stats-help', null, '统计说明', 'chart-column')
      );
    }
    if (id === 'manage') {
      const row = current();
      if (!row) return '';
      const p = providerOf(row);
      return (
        (p.kind !== 'server' && !p.custom && keysUrl(p) ? link(p, 'keys', icon('external-link', 15) + '<span>管理密钥</span>', '', '').replace('<a ', '<a role="menuitem" ') : '') +
        (p.kind === 'server' ? link(p, 'docs', icon('book-open', 15) + '<span>SSH 文档</span>', '', '').replace('<a ', '<a role="menuitem" ') : '') +
        (state.sort === 'custom'
          ? menuItem('move-up', null, '上移<kbd>⌥↑</kbd>', 'chevron-up') + menuItem('move-down', null, '下移<kbd>⌥↓</kbd>', 'chevron-down')
          : '') +
        SEP +
        menuItem('replace', null, p.kind === 'server' ? '更换 SSH 凭据' : '更换密钥', 'rotate-cw') +
        menuItem('clear-usage-one', null, '清除统计', 'eraser') +
        menuItem('remove', null, '从本机移除', 'trash-2', 'class="danger"')
      );
    }
    return '';
  }
  function openMenu(anchor, id) {
    const reopen = menuAnchor === anchor;
    closeMenu();
    if (reopen) return;
    const menu = $('#menu');
    menu.innerHTML = menuContent(id).replace(/^(<hr>)+|(<hr>)+$/g, '');
    menu.hidden = false;
    menuAnchor = anchor;
    anchor.setAttribute('aria-expanded', 'true');
    const a = anchor.getBoundingClientRect();
    const w = menu.offsetWidth,
      h = menu.offsetHeight;
    const left = Math.max(8, Math.min(a.right - w, innerWidth - w - 8));
    const below = a.bottom + 6,
      above = a.top - h - 6;
    const top = Math.max(8, Math.min(below + h <= innerHeight - 8 || above < 8 ? below : above, innerHeight - h - 8));
    menu.style.left = left + 'px';
    menu.style.top = top + 'px';
    menu.querySelector('button:not(:disabled), a')?.focus();
  }
  function closeMenu(restore = false) {
    const menu = $('#menu');
    if (!menu || menu.hidden) return;
    menu.hidden = true;
    menu.replaceChildren();
    const anchor = menuAnchor;
    menuAnchor = null;
    if (anchor?.isConnected) {
      anchor.setAttribute('aria-expanded', 'false');
      if (restore) anchor.focus();
    }
  }

  // ---------- Vault ----------
  const FILTERS = [
    ['all', '全部'],
    ['model', '模型 API'],
    ['other', '其他'],
    ['quota', '余额与用量'],
    ['agent', 'Agent 查询'],
  ];
  const BASIC = [
    ['all', '全部'],
    ['model', '模型'],
    ['other', '其他'],
  ];
  const METRIC = { human: '复制次数', business: '自填调用', checks: '成功检查' };
  const SHORT = { human: '复制', business: '自填', checks: '检查' };
  function filtered(rows, filter = state.filter) {
    return rows.filter((r) => {
      const p = providerOf(r);
      if (filter === 'model') return MODEL.has(p.category) && !p.custom;
      if (filter === 'other') return !MODEL.has(p.category) || p.custom;
      if (filter === 'quota') return hasQuota(p);
      if (filter === 'agent') return r.allowed;
      return true;
    });
  }
  const visible = () => sorted(filtered(state.rows).filter((r) => rowMatches(r)));
  function sortHeader(key, text, cls = '') {
    const active = state.sort === key;
    const order = state.dir === 'asc' ? '升序' : '降序';
    const arrow = icon(state.dir === 'asc' ? 'arrow-up' : 'arrow-down', 12);
    return `<button class="sorter ${cls}" data-do="sort-by" data-id="${key}" data-dir="${active ? state.dir : ''}" aria-pressed="${active}" aria-label="按${text}排序，当前${order}，点击切换" title="切换升降序">${text}${arrow}</button>`;
  }
  function renderVault() {
    const rows = visible();
    if (!rows.some((r) => r.handle === state.selected)) {
      state.selected = rows[0]?.handle || '';
      state.share = false;
      state.sheet = false;
    }
    if (!state.rows.length) {
      state.sheet = false;
      document.body.classList.remove('sheet-open');
      $('#workspace').innerHTML = `<div class="empty hero">${icon('key-round', 28)}<h2>添加第一把密钥</h2>
      <p>${state.demo ? '演示只添加样例，关闭页面即重置。' : '选择服务并设置简短别名。Agent 拿到的是引用 kv://服务/别名，密钥只在本机加密保存。'}</p>
      <div class="actions"><button data-do="add" class="btn primary">选择服务</button><button class="btn" data-do="page" data-id="directory">浏览目录</button></div>
      <button class="text-btn" data-do="calls">${icon('activity', 15)}OMP 调用排行</button></div>`;
      return;
    }
    const metric = METRIC[state.sort] ? state.sort : '';
    const custom = state.sort === 'custom' && !state.query;
    const sortName = SORTS.find(([id]) => id === state.sort)[1];
    const advanced = FILTERS.find(([id]) => id === state.filter && !BASIC.some(([b]) => b === id));
    const head =
      state.sort === 'custom'
        ? ''
        : `<div class="colhead ${metric ? 'metric' : ''}">${state.sort === 'name' ? sortHeader('name', '名称') : '<span>服务</span>'}${metric ? sortHeader(metric, `${SHORT[metric]} · ${state.days} 天`, 'col-num') : ''}${state.sort === 'recent' ? sortHeader('recent', '最近使用', 'end') : '<span class="end">状态</span>'}</div>`;
    $('#workspace').innerHTML = `<div class="layout">
    <section class="list" aria-label="密钥">
      <div class="toolbar">
        <div class="seg" role="group" aria-label="筛选">${BASIC.map(
          ([id, name]) =>
            `<button data-do="filter" data-id="${id}" aria-pressed="${state.filter === id}">${name}<span class="n">${filtered(state.rows, id).length}</span></button>`,
        ).join('')}</div>
        ${advanced ? `<button class="chip" data-do="filter" data-id="all" title="清除筛选" aria-label="清除筛选：${advanced[1]}">${advanced[1]}${icon('x', 13)}</button>` : ''}
        <span class="spacer"></span>
        ${batch ? `<button class="text-btn" data-do="stop-batch" title="当前请求完成后停止">${icon('x', 15)}<span>停止刷新</span></button>` : ''}
        <button class="text-btn proj-entry" data-do="page" data-id="projects" aria-label="SSH 项目" title="按项目查看各台 SSH 服务器上的位置">${icon('server', 15)}<span>SSH<span class="hide-md"> 项目</span></span></button>
        <button class="text-btn" data-do="calls" aria-label="OMP 调用排行" title="按你导出的 OMP 快照查看各平台请求数">${icon('activity', 15)}<span class="hide-sm hide-md">调用排行</span></button>
        <button class="text-btn" data-do="menu" data-id="sort" aria-haspopup="menu" aria-expanded="false" aria-label="排序：${sortName}，统计近 ${state.days} 天" title="排序与统计范围">${icon('arrow-up-down', 15)}<span class="hide-sm">${sortName}</span></button>
        <button class="icon-btn" data-do="menu" data-id="more" aria-haspopup="menu" aria-expanded="false" title="筛选、刷新、统计说明" aria-label="更多">${icon('ellipsis', 17)}</button>
      </div>
      ${
        rows.length
          ? `${head}<div id="rows" role="list" class="${custom ? 'custom' : ''} ${metric ? 'metric' : ''}">${rows.map(rowView).join('')}</div>`
          : `<div class="empty">${icon('search', 22)}<h2>没有匹配的密钥</h2><button class="btn sm" data-do="clear">清除筛选</button></div>`
      }
    </section>
    ${current() ? detail(current()) : ''}
  </div>`;
  }
  // Relative times carry their timestamp so the minute ticker can keep them honest.
  const stamp = (ts, text) =>
    `<time data-ts="${ts}" title="${text} ${new Date(ts * 1000).toLocaleString()}">${ago(ts)}</time>`;
  function value(row) {
    const p = providerOf(row),
      receipt = row.receipt,
      check = checkOf(p);
    const used = () => {
      const u = lastUsed(row);
      return u ? `<small>上次使用 ${stamp(u, '上次复制或取用')}</small>` : '<small class="faint">未使用</small>';
    };
    // Errors, running checks and service warnings stay visible in every sort.
    let main, sub, important = false;
    if (state.waiting === row.handle) {
      main = `<b class="muted">${icon('refresh-cw', 13)}${busyText(p)}</b>`;
      sub = `<small>${check?.noun || ''}</small>`;
      important = true;
    } else if (row.error) {
      const [short, next] = note[row.error] || ['未完成', '查看详情'];
      main = `<b class="bad">${short}</b>`;
      sub = `<small title="${escape(errors[row.error] || '')}">${next}</small>`;
      important = true;
    } else if (p.kind === 'server') {
      const s = row.server;
      main = s ? `<b class="mono-text" title="${escape(s.user)}@${escape(s.host)}">${escape(s.user)}@${escape(s.host)}</b>` : '<b class="muted">SSH</b>';
      sub = `<small>SSH${s && s.port !== 22 ? ' · 端口 ' + s.port : ''}</small>`;
    } else if (p.custom) {
      main = '<b class="muted">自定义</b>';
      sub = '<small>不查询</small>';
    } else if (!check) {
      main = '<b class="muted" title="nokey 不查询这个服务，余额和用量请在服务商处查看">本机保存</b>';
      sub = '';
    } else if (!receipt) {
      main = `<b class="muted">${check === TEST ? '未测试' : '未查询'}</b>`;
      sub = `<small>${check === TEST ? '只读接口' : check.noun}</small>`;
    } else {
      const issue = receipt.scope === 'plan_usage' ? '' : receiptIssue(receipt, p);
      const bad = !!issue || limited(receipt).length > 0;
      const verb = receipt.scope === 'connection' ? '上次测试' : '上次查询';
      const full = receiptSummary(receipt, true),
        short = receiptSummary(receipt, true, true);
      main = `<b class="${bad ? 'bad' : ''}" title="${escape(receiptSummary(receipt))}"><span class="v-full">${escape(full)}</span>${short !== full ? `<span class="v-short">${escape(short)}</span>` : ''}</b>`;
      // A warning is words, not only a red dot, and it stays next to the time on phones.
      const label = issue ? `<span class="issue">${issue}</span>` : `<span class="scope">${receipt.scope === 'connection' ? '只读接口' : SCOPE[receipt.scope]}</span>`;
      sub = `<small><i class="dot ${bad ? 'bad' : now() - receipt.time < 3600 ? 'good' : ''}" data-ts="${bad ? '' : receipt.time}"></i>${label}<span class="sep"> · </span>${stamp(receipt.time, verb)}</small>`;
      important = bad;
    }
    if (state.sort === 'recent' && !important) sub = used();
    return main + sub;
  }
  // An SSH row leads with its alias and what runs there; the host stays on the right.
  // Projects that match the search come first.
  function serverLabel(row) {
    const list = projectsOf(row);
    const hits = projectHits(row);
    // While a search matches some records, the summary names only those.
    const summary = projectSummary(hits.length ? hits : list);
    return `<span class="label"><strong title="${escape(row.handle)}">${escape(alias(row))}<em class="kind">SSH</em></strong>${
      summary
        ? `<small class="proj-line ${hits.length ? 'hit' : ''}" title="${escape(summary)}">${escape(summary)}</small>`
        : `<code class="full">${escape(row.handle)}</code><code class="short" title="${escape(row.handle)}">${escape(row.handle)}</code>`
    }</span>`;
  }
  function rowView(row) {
    const p = providerOf(row),
      selected = row.handle === state.selected,
      s = stats(row);
    const metric = METRIC[state.sort] ? state.sort : '';
    const draggable = state.sort === 'custom' && !state.query;
    const titles = METRIC;
    return `<div class="row ${selected ? 'selected' : ''}" data-handle="${escape(row.handle)}" data-human="${s.human}" data-business="${s.business}" data-checks="${s.checks}" role="listitem" ${draggable ? 'draggable="true"' : ''}>
    ${draggable ? `<span class="grip" aria-hidden="true">${icon('grip-vertical', 14)}</span>` : ''}
    <button class="pick" data-do="select" data-id="${escape(row.handle)}" aria-pressed="${selected}">${logo(p)}${p.kind === 'server' ? serverLabel(row) : `<span class="label"><strong>${escape(p.name)}${p.zh && !p.name.includes(p.zh) && p.category === 'china' ? `<em>${escape(p.zh)}</em>` : ''}</strong><code class="full">${escape(row.handle)}</code><code class="short" title="${escape(row.handle)}">${escape(alias(row))}</code></span>`}</button>
    ${metric ? `<span class="num ${s[metric] ? '' : 'zero'}" data-value="${s[metric]}" title="${titles[metric]} ${state.days} 天：${exact(s[metric])}${metric === 'checks' ? `（App ${exact(s.app)}，Agent ${exact(s.agent)}）` : ''}">${compact(s[metric])}</span>` : ''}
    <div class="value">${value(row)}</div></div>`;
  }

  // ---------- Agent card ----------
  const INSTRUCTION = '请按文档接入，从环境变量读取密钥。不要索取、输出或写入真实密钥。';
  // The result line the Agent reads word for word: what was read, used or remaining, and when.
  function receiptText(receipt, p) {
    let body;
    if (receipt.scope === 'connection') body = '连接测试通过（只读请求，未测试付费调用）';
    else if (receipt.scope === 'plan_usage')
      body = '套餐用量 ' + receipt.values.map((m) => `${WINDOW[m.window]}已用 ${m.value}%${m.state === 'rate-limited' ? '（已达上限）' : ''}`).join(' · ');
    else if (receipt.scope === 'no_key_limit') body = '密钥限额 未单独设限（仍受账户余额约束）';
    else body = `${SCOPE[receipt.scope]} ${receiptSummary(receipt)}`;
    const issue = receipt.scope === 'plan_usage' ? '' : receiptIssue(receipt, p);
    return (
      (state.demo ? '[演示] ' : '') +
      body +
      (issue ? `，${issue}` : '') +
      ' · ' +
      new Date(receipt.time * 1000).toISOString().replace(/\.\d{3}Z/, 'Z')
    );
  }
  // A result older than a day says so beside its time; the minute ticker keeps this in step.
  const staleHint = (ts, test) => `<span class="stale" data-since="${ts}" ${now() - ts > 86400 ? '' : 'hidden'}> · 建议${test ? '重新测试' : '刷新'}</span>`;
  // The detail's result: the value once, then what it is and when; one short line for a connection test.
  function statusBlock(row, p) {
    if (row.error) {
      const action =
        row.error === 'unauthorized' && host && !state.demo && row.stored
          ? `<button class="text-btn inline" data-do="replace">更换密钥</button>`
          : ['unexpected', 'tooLarge', 'forbidden'].includes(row.error) && consoleUrl(p)
            ? link(p, 'console', '打开控制台', 'text-btn inline', '')
            : '';
      return `<p class="warn">${icon('circle-alert', 15)}<span>${errors[row.error] || '未完成。'}${action ? ' ' + action : ''}</span></p>`;
    }
    const r = row.receipt;
    if (!r) return '';
    if (r.scope === 'plan_usage') return meters(r);
    const issue = receiptIssue(r, p);
    const test = r.scope === 'connection';
    const fine = test
      ? '只读接口响应正常，未测试付费调用。'
      : r.scope === 'no_key_limit'
        ? '这把密钥没有单独限额，仍受账户余额约束。'
        : issue && p.probe === 'deepseek'
          ? 'DeepSeek 显示暂无可用于 API 调用的余额。'
          : '';
    return `<div class="receipt"><p><b class="${issue ? 'bad' : ''}">${escape(receiptSummary(r))}</b>${issue ? ` · <span class="bad">${issue}</span>` : ''}<span class="faint"> · ${test ? '' : SCOPE[r.scope] + ' · '}${stamp(r.time, test ? '测试时间' : '查询时间')}${state.demo ? ' · 演示' : ''}${staleHint(r.time, test)}</span></p>${fine ? `<p class="fine">${fine}</p>` : ''}</div>`;
  }
  // The card never carries SSH connection data, account identifiers or local counts.
  function fields(row) {
    const p = providerOf(row);
    if (p.kind === 'server')
      return [
        ['引用', row.handle],
        ['类型', 'SSH 服务器，连接信息由用户在本机提供'],
      ];
    const out = [
      ['引用', row.handle],
      ['变量', p.env + (p.ident ? `（另需 ${p.ident}）` : '')],
      p.base ? ['API', p.base] : ['API', (p.template || '') + '（按账号或资源替换）'],
      ['文档', p.docs],
    ];
    if (shared(row)) out.push(['结果', receiptText(row.receipt, p)]);
    return out;
  }
  function brief(row) {
    const p = providerOf(row);
    const lines = fields(row)
      .slice(1)
      .map(([k, v]) => (k === '变量' ? '环境变量' : k) + ' ' + v);
    const tail =
      p.kind === 'server'
        ? '请让我在本机终端用已配置的 ssh 别名或 ssh-agent 连接。不要索取口令、私钥或主机信息。'
        : INSTRUCTION;
    return `${p.name} · ${row.handle}\n${lines.join('\n')}\n${tail}`;
  }
  function sshCommand(s) {
    return `ssh ${s.port !== 22 ? `-p ${s.port} ` : ''}${s.identity ? `-i ${s.identity} ` : ''}${s.jump ? `-J ${s.jump} ` : ''}${s.user}@${s.host}`;
  }
  function sshConfig(row) {
    const s = row.server;
    return [
      `Host ${alias(row)}`,
      `  HostName ${s.host}`,
      `  User ${s.user}`,
      ...(s.port !== 22 ? [`  Port ${s.port}`] : []),
      ...(s.identity ? [`  IdentityFile ${s.identity}`, '  IdentitiesOnly yes'] : []),
      ...(s.jump ? [`  ProxyJump ${s.jump}`] : []),
    ].join('\n');
  }
  function meters(receipt) {
    if (!receipt || receipt.scope !== 'plan_usage') return '';
    const full = limited(receipt);
    return `<div class="meters"><p class="meters-head"><b class="${full.length ? 'bad' : ''}">${full.length ? `${full.map((m) => WINDOW[m.window]).join('、')}已达上限` : '套餐用量'}</b><span class="faint"> · ${stamp(receipt.time, '查询时间')}${state.demo ? ' · 演示' : ''}${staleHint(receipt.time, false)}</span></p>${receipt.values
      .map(
        (m) => `<div class="meter ${m.state === 'rate-limited' ? 'bad' : ''}"><span>${WINDOW[m.window]}</span><progress max="100" value="${Math.max(0, Math.min(100, Number(m.value)))}" aria-label="${WINDOW[m.window]}已用 ${m.value}%"></progress><b>${m.value}%</b><small>${m.state === 'rate-limited' ? '已达上限' : ''}${m.resets ? `${m.state === 'rate-limited' ? ' · ' : ''}${new Date(m.resets * 1000).toLocaleString([], { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' })} 重置` : ''}</small></div>`,
      )
      .join('')}<p class="fine">进度条显示各周期的已用比例。</p></div>`;
  }
  // 「运行项目」 in an SSH detail: host → projects. Short rows that open for the facts.
  function projectsBlock(row) {
    const list = projectsOf(row);
    const hits = projectHits(row);
    const order = [...hits, ...list.filter((p) => !hits.includes(p))];
    const items = order.map((p) => {
      const i = list.indexOf(p);
      const key = row.handle + '\u0000' + projectKey(p);
      const open = state.projectOpen.has(key) ? state.projectOpen.get(key) : hits.includes(p);
      const facts = [
        p.path ? `<div><dt>目录</dt><dd><code>${escape(p.path)}</code><button class="icon-btn mini" data-do="copy-path" data-id="${i}" title="复制目录" aria-label="复制目录 ${escape(p.path)}">${icon('copy', 14)}</button></dd></div>` : '',
        p.service ? `<div><dt>服务</dt><dd><code>${escape(p.service)}</code></dd></div>` : '',
        p.port ? `<div><dt>端口</dt><dd><code>${p.port}</code></dd></div>` : '',
        p.note ? `<div class="note"><dt>用途</dt><dd>${escape(p.note)}</dd></div>` : '',
        p.updated ? `<div><dt>更新</dt><dd>${stamp(p.updated, '本机记录更新于')}</dd></div>` : '',
      ].join('');
      return `<li class="proj ${hits.includes(p) ? 'hit' : ''} ${open ? 'open' : ''}" data-index="${i}">
        <div class="proj-head"><button class="proj-name" data-do="project-find" data-id="${i}" title="查看「${escape(p.name)}」在各服务器上的位置"><span>${escape(p.name)}</span></button><span class="env env-${p.env}">${envLabel(p.env)}</span><span class="proj-gist">${escape([p.service, p.port ? ':' + p.port : ''].filter(Boolean).join(' ') || (p.note || '').split('\n')[0])}</span>
        <button class="icon-btn mini" data-do="project-toggle" data-id="${i}" aria-expanded="${open}" title="${open ? '收起' : '展开'}" aria-label="${open ? '收起' : '展开'} ${escape(p.name)} ${envLabel(p.env)}">${icon(open ? 'chevron-up' : 'chevron-down', 15)}</button></div>
        ${open ? `<dl class="proj-facts">${facts || '<div><dt></dt><dd class="faint">只记了项目名。</dd></div>'}</dl><div class="proj-acts"><button class="text-btn" data-do="project-edit" data-id="${i}">${icon('pencil', 14)}编辑</button><button class="text-btn danger-text" data-do="project-remove" data-id="${i}">${icon('trash-2', 14)}移除</button></div>` : ''}
      </li>`;
    });
    return `<section class="projects-box" aria-label="运行项目">
      <div class="box-head"><h3>运行项目${list.length ? `<span class="count">${list.length}</span>` : ''}</h3><span class="spacer"></span>
        <button class="text-btn" data-do="project-draft" title="复制提示词给任意 Agent，粘贴它整理的结果，审阅后保存">${icon('sparkles', 15)}让 Agent 整理</button>
        <button class="text-btn" data-do="project-add" ${list.length >= PROJECT_LIMIT ? 'disabled' : ''}>${icon('plus', 15)}添加项目</button></div>
      ${list.length ? `<ul class="proj-list">${items.join('')}</ul>` : '<p class="fine">记下这台服务器上跑的项目、目录和用途，以后按项目名就能找回位置。</p>'}
    </section>`;
  }
  function detail(row) {
    const p = providerOf(row),
      loading = state.waiting === row.handle,
      s = stats(row);
    const quick = [
      p.kind === 'server' ? '' : link(p, 'docs', icon('book-open', 15) + '<span>文档</span>', 'btn sm', ''),
      p.kind !== 'server' && !p.custom && consoleUrl(p) ? link(p, 'console', icon('wallet', 15) + '<span>打开控制台</span>', 'btn sm', '') : '',
      p.endpoint
        ? `<button class="btn sm" title="只读请求：GET ${escape(p.endpoint)}" data-do="probe" ${state.waiting ? 'disabled' : ''}>${icon('refresh-cw', 15)}<span>${loading ? busyText(p) : checkOf(p).verb}</span></button>`
        : '',
    ].join('');
    const server = row.server;
    const part = (name, v, key) => `<span title="${METRIC[key]} ${state.days} 天：${exact(v)}">${name} <b data-value="${v}" data-stat="${key}">${compact(v)}</b></span>`;
    const status = statusBlock(row, p);
    return `<aside class="detail ${state.sheet ? 'open' : ''}" id="detail" tabindex="-1" aria-label="${escape(p.name)} 详情">
    <div class="sheet-top"><button class="text-btn" data-do="close-sheet">${icon('chevron-left', 17)}返回列表</button></div>
    <div class="detail-head">${logo(p, 'lg')}<div class="grow">${
      p.kind === 'server'
        ? `<h2 title="${escape(alias(row))}">${escape(alias(row))}</h2><span class="subname">SSH 服务器</span>`
        : `<h2 title="${escape(p.name)}">${escape(p.name)}</h2>${p.zh && !p.name.includes(p.zh) ? `<span class="subname">${escape(p.zh)}</span>` : ''}`
    }</div>
      <button class="icon-btn" data-do="menu" data-id="manage" aria-haspopup="menu" aria-expanded="false" title="管理" aria-label="管理这条记录">${icon('ellipsis', 17)}</button></div>
    <button class="ref" data-do="copy-ref" title="复制引用"><code>${escape(row.handle)}</code>${icon('copy', 14)}</button>
    ${quick.trim() ? `<div class="quick">${quick}</div>` : ''}
    ${status}
    ${
      server
        ? `<div class="ssh"><pre class="codebox">${escape(sshCommand(server))}</pre>
      <div class="row-actions"><button class="btn sm" data-do="copy-ssh">${icon('terminal', 14)}复制命令</button><button class="btn sm" data-do="copy-config">${icon('copy', 14)}复制 ssh config</button></div>${row.stored ? '' : '<p class="fine">未保存口令或私钥。</p>'}</div>
    ${projectsBlock(row)}`
        : ''
    }
    <button class="btn primary wide cta" data-do="copy-card">${icon('copy', 16)}复制给 Agent<kbd>↵</kbd></button>
    <p class="assure">${icon('shield-check', 14)}<span>${shared(row) ? '已附检查结果，不含密钥' : '不含密钥和本机统计'}</span></p>
    <details class="fold" id="card-fold" ${state.cardOpen ? 'open' : ''}><summary>${icon('chevron-right', 15)}接入卡内容</summary>
      <dl class="fields">${fields(row)
        .map(([k, v]) => `<div><dt>${k}</dt><dd title="${escape(v)}">${escape(v)}</dd></div>`)
        .join('')}</dl>
      <div class="fold-actions"><label class="check"><input type="checkbox" id="share" ${shared(row) ? 'checked' : ''} ${!row.receipt || loading || batch || p.kind === 'server' ? 'disabled' : ''}>附上检查结果</label><button data-do="preview" class="text-btn">${icon('eye', 14)}完整预览</button></div>
    </details>
    <div class="facts">
      <div class="fact"><span class="k">近 ${state.days} 天</span><span class="v stats-line">${part('复制', s.human, 'human')}${part('检查', s.checks, 'checks')}${part('自填', s.business, 'business')}</span><button class="text-btn" data-do="usage">详情</button></div>
      ${
        p.endpoint
          ? `<div class="fact" title="允许后，Agent 只能发起这条的查询请求，每次都要你在本机输入口令批准。公开资料不需要这个许可。"><span class="k">Agent 查询</span><span class="v">${row.allowed ? '已开启 · 每次需批准' : '未开启'}</span><button data-do="permit" class="switch" role="switch" aria-label="允许 Agent 查询" aria-checked="${row.allowed}"><i></i></button></div>`
          : ''
      }
    </div>
    ${state.demo && p.endpoint ? `<button data-do="simulate" class="text-btn sim">${icon('bot', 15)}演示 Agent 请求</button>` : ''}
  </aside>`;
  }
  const OMP_COMMAND = '(umask 077 && omp stats --json > "$HOME/Downloads/nokey-omp-$(date +%s).json")';
  function callRows() {
    const saved = (id) => state.rows.filter((r) => providerOf(r).id === id).length;
    const sign = state.callsDir === 'asc' ? 1 : -1;
    return (state.calls?.rows || [])
      .filter((r) => byId.has(r.provider))
      .map((r) => ({ ...r, keys: saved(r.provider) }))
      .filter((r) => state.callsFilter === 'all' || r.keys > 0)
      .sort((a, b) => sign * (a.requests - b.requests) || a.omp.localeCompare(b.omp));
  }
  function showCalls(problem = '') {
    const data = state.calls;
    const alert = problem ? `<p class="warn" role="alert">${icon('circle-alert', 15)}<span>${escape(problem)}</span></p>` : '';
    if (!data) {
      return showModal(
        'OMP 调用排行',
        `<p class="lead">按你导出的 OMP 快照给各平台的请求数排序。这是平台合计，和每把密钥的计数分开。</p>${alert}
        <ol class="steps">
          <li><span>在终端导出快照（OMP 默认统计近 24 小时）：</span>
            <div class="codebox copyable"><pre>${escape(OMP_COMMAND)}</pre><button class="btn sm" data-do="copy-omp-command">${icon('copy', 14)}复制</button></div></li>
          <li><span>点「${state.demo ? '载入演示快照' : '选择快照文件'}」，在系统窗口里选中刚导出的 .json。</span></li>
        </ol>
        <p class="info">${icon('shield-check', 15)}<span>导出文件可能含本地目录、模型名等信息，请勿分享。nokey 不运行命令、不自动查找文件、不联网，只读取平台 ID 和请求数。</span></p>`,
        `<button class="btn" data-do="close">稍后</button><button class="btn primary" data-do="calls-import">${icon('folder-open', 15)}${state.demo ? '载入演示快照' : '选择快照文件'}</button>`,
      );
    }
    const rows = callRows();
    const total = data.rows.reduce((n, r) => n + r.requests, 0);
    const failed = data.rows.reduce((n, r) => n + r.failed, 0);
    const when = new Date(data.imported * 1000).toLocaleString([], { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
    showModal(
      'OMP 调用排行',
      `${alert}<p class="calls-meta">${state.demo ? '<span class="tag">演示</span>' : ''}<span>已识别 <b title="${exact(total)}">${exact(total)}</b> 次请求，含失败 ${exact(failed)} 次</span></p>
      <p class="lead small">平台合计，不分摊到单把密钥。</p>
      <div class="calls-tools">
        <div class="seg" role="group" aria-label="筛选"><button data-do="calls-filter" data-id="all" aria-pressed="${state.callsFilter === 'all'}">全部平台</button><button data-do="calls-filter" data-id="saved" aria-pressed="${state.callsFilter === 'saved'}">本机有密钥</button></div>
        <button class="text-btn" data-do="calls-sort" data-dir="${state.callsDir}" aria-label="按请求数排序，当前${state.callsDir === 'asc' ? '升序' : '降序'}">请求数${icon(state.callsDir === 'asc' ? 'arrow-up' : 'arrow-down', 13)}</button>
      </div>
      <div class="calls" role="list">${
        rows
          .map((r) => {
            const p = byId.get(r.provider);
            return `<div class="call" role="listitem" data-provider="${escape(r.provider)}" data-omp="${escape(r.omp)}">${logo(p, 'sm')}
            <div class="grow"><strong>${escape(p.name)}</strong><small><code>${escape(r.omp)}</code> · ${r.keys ? `本机 ${r.keys} 把密钥` : '本机未存密钥'}</small></div>
            <div class="call-num"><b data-value="${r.requests}" title="${exact(r.requests)} 次请求">${compact(r.requests)}</b>${r.failed ? `<small class="bad">含失败 ${exact(r.failed)}</small>` : ''}</div></div>`;
          })
          .join('') || `<p class="fine pad">${state.callsFilter === 'saved' ? '快照里的平台在本机都没有密钥。' : '快照里没有内置平台的请求。'}</p>`
      }</div>
      ${data.ignored ? `<p class="fine">另有 ${exact(data.ignored)} 次请求来自目录未收录的平台，已跳过。</p>` : ''}
      <details class="fold"><summary>${icon('chevron-right', 15)}关于这份快照</summary><p class="fine">${when} 导入，OMP 默认统计近 24 小时。它不计入每把密钥的复制、检查和自填调用。新快照整体替换旧数据，只保留平台 ID 和数字，不进入接入卡和 MCP，锁定即清空。</p></details>`,
      `<button class="btn" data-do="calls-clear">${icon('eraser', 15)}清空</button><span class="spacer"></span><button class="btn" data-do="calls-import">${icon('folder-open', 15)}${state.demo ? '重新载入' : '重新导入'}</button><button class="btn primary" data-do="close">完成</button>`,
    );
  }
  // Errors are shown inside the dialog: a toast would sit behind the modal.
  async function importCalls() {
    try {
      if (state.demo) state.calls = sampleCalls();
      else update(await native('calls-import'));
    } catch (e) {
      if (e.message === 'cancelled' || e.message === 'stale') return;
      if (e.message === 'locked') return hideModal();
      return showCalls(errors[e.message] || errors.invalidSnapshot);
    }
    showCalls();
  }
  async function clearCalls() {
    if (state.demo) state.calls = null;
    else update(await native('calls-clear'));
    showCalls();
  }
  function showUsage(row) {
    const s7 = stats(row, 7),
      s30 = stats(row, 30);
    showModal(
      '统计',
      `<p class="ref-line"><code>${escape(row.handle)}</code></p>
      <table class="stats"><thead><tr><th></th><th>近 7 天</th><th>近 30 天</th></tr></thead><tbody>
        <tr><th>复制次数</th><td>${exact(s7.human)}</td><td>${exact(s30.human)}</td></tr>
        <tr><th>成功检查</th><td title="应用内 ${exact(s7.app)}，Agent ${exact(s7.agent)}">${exact(s7.checks)}<small>应用内 ${exact(s7.app)} · Agent ${exact(s7.agent)}</small></td><td>${exact(s30.checks)}</td></tr>
        <tr><th>自填调用</th><td>${exact(s7.business)}</td><td>${exact(s30.business)}</td></tr>
      </tbody></table>
      <form class="business" data-form="business"><label for="business">今天的调用次数</label><input id="business" type="number" inputmode="numeric" min="0" max="1000000000" step="1" value="${todayBusiness(row) || ''}" placeholder="0"><button class="btn sm" data-do="save-business">保存</button></form>
      <p class="fine">填写今天的总数，会覆盖之前的记录；填 0 清除。数字来自你的日志或账单，nokey 不监听流量。<button class="text-btn inline" data-do="stats-help">统计说明</button></p>`,
      `<button class="btn" data-do="clear-usage-one">${icon('eraser', 15)}清除统计</button><span class="spacer"></span><button class="btn primary" data-do="close">完成</button>`,
    );
    $('#business').focus();
  }
  const REASONS = {
    idle: () => `闲置 ${state.idle / 60} 分钟后已锁定`,
    away: () => '切到其他应用后已锁定',
    hidden: () => '隐藏窗口时已锁定',
    minimized: () => '最小化时已锁定',
    screen: () => '屏幕锁定或息屏时已锁定',
    sleep: () => '睡眠时已锁定',
    session: () => '切换用户时已锁定',
    manual: () => '已锁定',
    storage: () => '密钥库文件已变化，已锁定',
  };
  const UNLOCK_NOTES = {
    touchIDFailed: 'Touch ID 未能确认。可以再试一次，或改用口令。',
    touchIDInvalid: 'Touch ID 已失效，请用口令解锁。解锁后可在「个人与安全」重新开启或移除。',
    unsupported: 'Touch ID 现在不可用，请用口令解锁。',
    locked: '口令不正确，或密钥库文件已更改。',
    damaged: '无法识别密钥库内容，它可能由更新版本的 nokey 写入。请用最新版本打开。',
    invalidPassword: '口令不符合要求：至少 12 个字符。',
    busy: '密钥库正忙，请稍后再试。',
  };
  const TOUCH_NOTES = {
    invalid: 'Touch ID 已失效（指纹、密钥库或绑定已变化），请用口令解锁。',
    paused: 'Touch ID 暂时不可用，请用口令解锁。',
  };
  // The lock screen: one card, nothing private. Enter or a click starts unlocking; nothing prompts on its own.
  function renderPortal() {
    const demo = state.demo;
    const create = !demo && !state.exists;
    const touch = !demo && !create && state.touchid === 'on';
    const why = !demo && !create && REASONS[state.reason] ? REASONS[state.reason]() : '';
    const title = demo ? '演示已锁定' : create ? '在这台 Mac 上创建密钥库' : '解锁 nokey';
    const lead = demo
      ? '演示记录已清空。Mac 应用在这里用 Touch ID 或密钥库口令解锁，网页演示不做任何验证。'
      : create
        ? '密钥、别名、顺序和统计用你设置的密钥库口令加密，只保存在这台 Mac 上，不需要账号。'
        : '你的个人密钥库只在这台 Mac 上。解锁后可查看服务、别名和使用记录。';
    const note = state.unlockNote || (!demo && !create && TOUCH_NOTES[state.touchid]) || '';
    const buttons = demo
      ? `<button class="btn primary" data-do="reenter-demo">${icon('rotate-cw', 16)}重新进入演示</button>`
      : touch
        ? `<button class="btn primary" data-do="unlock" data-id="touchid">${icon('fingerprint', 17)}用 Touch ID 解锁</button><button class="btn" data-do="unlock" data-id="password">${icon('key-round', 16)}输入口令</button>`
        : `<button class="btn primary" data-do="unlock" data-id="password">${create ? icon('plus', 16) + '创建密钥库' : icon('key-round', 16) + '输入口令'}</button>`;
    const links = [
      `<button class="text-btn" data-do="peek">浏览公开目录</button>`,
      !demo ? `<button class="text-btn" data-do="peek-agent">设置 Agent 接入</button>` : '',
      !demo ? `<button class="text-btn" data-do="demo">先看看演示</button>` : '',
    ].filter(Boolean).join('<span class="dot-sep" aria-hidden="true">·</span>');
    $('#main').innerHTML = `<section class="portal" aria-labelledby="portal-title"><div class="portal-card">
      <img class="portal-mark" alt="" src="${markSrc()}">
      <h1 id="portal-title">${title}</h1>
      ${why ? `<p class="why">${icon('lock', 13)}<span>${why}</span></p>` : ''}
      <p class="lead">${lead}</p>
      ${note ? `<p class="note" role="status">${icon('circle-alert', 15)}<span>${note}</span></p>` : ''}
      ${!demo && state.agent.pending ? `<p class="note agent-wait" role="status">${icon('bot', 15)}<span>有一份 Agent 提交的项目草稿，解锁后审核。</span><button class="text-btn inline" data-do="agent-reject">丢弃</button></p>` : ''}
      <div class="portal-actions">${buttons}</div>
      <div class="portal-links">${links}</div>
    </div></section>`;
  }
  const TOUCH = {
    unavailable: ['这台 Mac 不可用', '需要 Touch ID，并已在系统设置中录入指纹。', ''],
    off: ['未开启', '开启时会请你再输入一次口令，并按一次指纹确认。只用于解锁这个 App。', 'enable'],
    on: ['已开启', '只用于解锁这个 App。Agent 请求和临时复制密钥仍各自验证。', 'disable'],
    paused: ['暂不可用', '例如合上了带 Touch ID 的键盘。绑定仍保留，可用口令解锁。', 'disable'],
    invalid: ['已失效', '指纹、密钥库或绑定文件已变化。可以重新开启，或移除这台 Mac 上的绑定。', 'both'],
    demo: ['仅 Mac 应用', '网页演示不调用 Touch ID，也不模拟它。', ''],
  };
  function renderMe() {
    const demo = state.demo;
    const tid = demo ? 'demo' : state.touchid in TOUCH ? state.touchid : 'unavailable';
    const [label, hint, action] = TOUCH[tid];
    const acts = {
      enable: `<button class="btn sm" data-do="touchid-enable">开启</button>`,
      disable: `<button class="btn sm" data-do="touchid-disable">${tid === 'on' ? '关闭' : '移除'}</button>`,
      both: `<button class="btn sm" data-do="touchid-enable">重新开启</button><button class="btn sm" data-do="touchid-disable">移除</button>`,
    }[action] || '';
    const choice = (name, value, options) =>
      `<div class="seg" role="radiogroup" aria-label="${name === 'idle' ? '闲置后锁定' : '切到其他应用后'}">${options
        .map(([v, text]) => `<button role="radio" aria-checked="${v === value}" data-do="lock-pref" data-id="${name}:${v}" ${demo ? 'disabled' : ''}>${text}</button>`)
        .join('')}</div>`;
    const theme = `<div class="seg" role="radiogroup" aria-label="外观">${THEMES.map(
      ([id, name, glyph]) => `<button role="radio" aria-checked="${state.theme === id}" data-do="theme" data-id="${id}">${icon(glyph, 14)}${name}</button>`,
    ).join('')}</div>`;
    const away = state.away === 0 ? '切走时立即锁定。' : '切走时先遮住内容，1 分钟内回来可继续，超过 1 分钟锁定。';
    $('#workspace').innerHTML = `<div class="me">
      <section class="me-card me-id">
        <img class="me-mark" alt="" src="${markSrc()}">
        <div class="me-who"><h2>${demo ? '演示密钥库' : '我的密钥库'}</h2><p>${demo ? '样例数据，只在这个页面的内存里，重新加载即重置。' : '只在这台 Mac 上，用你的密钥库口令加密。没有账号，不同步。'}</p></div>
        <dl class="me-facts">
          <div><dt>状态</dt><dd>${demo ? '演示中' : '已解锁'}</dd></div>
          <div><dt>条目</dt><dd>${state.rows.length} 项</dd></div>
        </dl>
      </section>
      <section class="me-card" aria-labelledby="me-unlock">
        <h2 id="me-unlock">解锁方式</h2>
        <div class="me-row"><div class="me-text"><b>密钥库口令</b><p>${demo ? '演示不设口令，也不做验证。' : '解锁和恢复都靠它。nokey 不保存口令，忘记后无法找回。'}</p></div><span class="state ${demo ? 'demo' : ''}">${demo ? '仅 Mac 应用' : '主要方式'}</span></div>
        <div class="me-row"><div class="me-text"><b>Touch ID</b><p>${hint}</p></div><div class="me-acts"><span class="state ${tid}">${label}</span>${acts}</div></div>
      </section>
      <section class="me-card" aria-labelledby="me-auto">
        <h2 id="me-auto">自动锁定</h2>
        <div class="me-row"><div class="me-text"><b>闲置后锁定</b><p>在 nokey 里没有点击、按键或滚动时计时，只移动鼠标不算。</p></div>${choice('idle', state.idle, [[60, '1 分钟'], [300, '5 分钟'], [900, '15 分钟']])}</div>
        <div class="me-row"><div class="me-text"><b>切到其他应用后</b><p>${away}</p></div>${choice('away', state.away, [[60, '1 分钟后锁定'], [0, '立即锁定']])}</div>
        <p class="fine">${demo ? '网页演示不计时，这些设置在 Mac 应用中生效。' : '最小化、隐藏窗口、锁屏、睡眠和退出时立即锁定。设置只存在这台 Mac 的偏好里，不含任何密钥。'}</p>
      </section>
      <section class="me-card me-wide" aria-labelledby="me-look">
        <div class="me-row"><div class="me-text"><b id="me-look">外观</b></div>${theme}</div>
      </section>
    </div>`;
  }
  // ---------- Directory ----------
  const COMMON = [
    'openai', 'anthropic', 'gemini', 'deepseek', 'moonshot-cn', 'siliconflow', 'zhipu', 'dashscope', 'ark', 'openrouter',
    'opencode-go', 'groq', 'ollama', 'tavily', 'firecrawl', 'elevenlabs', 'github', 'cloudflare', 'ssh', 'supabase',
  ].filter((id) => byId.has(id));
  const SCOPES = [
    ['common', '常用'],
    ['model', '模型 API'],
    ['other', '其他服务'],
    ['all', '全部'],
  ];
  function inScope(p, scope) {
    if (scope === 'common') return COMMON.includes(p.id);
    if (scope === 'model') return MODEL.has(p.category) && !p.custom;
    if (scope === 'other') return !MODEL.has(p.category) || p.custom;
    return true;
  }
  function directoryList() {
    const savedFor = (p) => state.rows.filter((r) => providerOf(r).id === p.id).map((r) => r.handle).join(' ');
    const customRows = state.rows.filter((r) => r.bookmark).map(custom);
    const searching = !!state.query.trim();
    return [...catalog, ...customRows].filter((p) => {
      if (!searching && !inScope(p, state.dirScope)) return false;
      if (state.dirCategory !== 'all' && (p.custom || p.category !== state.dirCategory)) return false;
      if (state.dirCapability !== 'all' && useOf(p) !== state.dirCapability) return false;
      return matches(p, state.query, savedFor(p));
    });
  }
  // A light label only where it changes what you can do: readable numbers, or no API key to store.
  function tagText(p) {
    if (p.kind === 'oauth') return '账号登录';
    if (p.kind === 'local') return '本地运行';
    if (p.category === 'local') return '密钥可选';
    if (p.kind === 'server') return 'SSH';
    if (p.custom) return '自定义';
    return p.capability === 'quota' ? checkOf(p).noun : '';
  }
  const capText = (p) => tagText(p) || p.group;
  function capTag(p) {
    const text = tagText(p);
    if (!text) return '';
    return p.capability === 'quota' && !p.custom
      ? `<span class="tag soft cap-quota" title="可在 nokey 中查询${text}">${text}</span>`
      : `<span class="tag soft" title="${escape(doesText(p))}">${text}</span>`;
  }
  // What nokey actually does with the entry; the same sentence in the directory, the add dialog and the help.
  function doesText(p, url = true) {
    if (p.kind === 'oauth') return '在对应客户端里登录。nokey 不保存登录信息。';
    if (p.kind === 'local') return '本地服务，不需要 API 密钥。nokey 不访问它。';
    if (p.kind === 'server') return '保存主机、端口和用户，可加密保存 SSH 密码或私钥。nokey 不连接服务器。';
    if (p.custom) return '只保存书签和密钥，不联网。';
    if (p.category === 'local') return '本地服务默认不需要密钥，开启认证时可加密保存。nokey 不访问它。';
    if (p.capability === 'quota') return url ? `查询${checkOf(p).noun}：只读请求 GET ${p.endpoint}` : `保存后可查询${checkOf(p).noun}。`;
    if (p.endpoint) return url ? `测试连接：只读请求 GET ${p.endpoint}，未测试付费调用。` : '保存后可测试连接，不测试付费调用。';
    return '只加密保存密钥，不联网查询。余额和用量请在服务商处查看。';
  }
  function moreLinks(p) {
    const extra = (p.keys && p.keys !== p.docs ? link(p, 'keys', '管理密钥') : '') + (consoleUrl(p) && consoleUrl(p) !== p.keys ? link(p, 'console', '打开控制台') : '');
    return `<div class="links ${extra ? '' : 'only-doc'}">${link(p, 'docs', '文档', 'link more-doc')}${extra}</div>`;
  }
  function directoryRow(p) {
    const base = p.base || p.template || '';
    const canAdd = (p.kind === 'key' || p.kind === 'server') && !p.custom && (state.demo || !state.locked);
    const open = state.dirOpen.has(p.id);
    const copyLine = (label, text, op) =>
      `<div><dt>${label}</dt><dd><code title="${escape(text)}">${escape(text)}</code>${tool(op, '复制' + label, 'copy', `data-id="${escape(p.id)}"`)}</dd></div>`;
    const more = open
      ? `<div class="more" id="more-${escape(p.id)}"><dl>
        ${p.env ? copyLine('变量名', p.env, 'copy-env') : ''}
        ${base ? copyLine('API 地址', base, 'copy-base') : ''}
        ${p.ident ? `<div><dt>账号标识</dt><dd><code>${escape(p.ident)}</code></dd></div>` : ''}
        <div><dt>用法</dt><dd class="does">${escape(doesText(p))}</dd></div>
        ${p.omp?.length ? `<div><dt>OMP</dt><dd>${p.omp.map((o) => `<code>${escape(o)}</code>`).join(' ')}${p.source === 'omp' ? '<span class="fine">变量名和地址来自 OMP 配置，未逐项与服务商核对。</span>' : ''}</dd></div>` : ''}
      </dl>${moreLinks(p)}</div>`
      : '';
    return `<div class="dir-row ${open ? 'open' : ''}" data-provider="${escape(p.id)}">
      <div class="who">${logo(p)}<div><strong>${escape(p.name)}</strong><small class="sub-desc">${escape([...new Set([p.zh, p.custom ? '自定义' : p.group].filter(Boolean))].join(' · '))}</small><small class="sub-cap">${capText(p)}</small></div></div>
      <div class="cap">${capTag(p)}</div>
      <div class="acts">${canAdd ? `<button class="btn sm" data-do="add" data-id="${escape(p.id)}">${icon('plus', 14)}添加</button>` : ''}${link(p, 'docs', '文档', 'text-btn link', '')}<button class="icon-btn expand" data-do="dir-expand" data-id="${escape(p.id)}" aria-expanded="${open}" aria-label="${open ? '收起' : '展开'} ${escape(p.name)} 的接入信息" title="变量名、API 地址和用法">${icon('chevron-down', 17)}</button></div>
      ${more}
    </div>`;
  }
  function renderDirectory() {
    const list = directoryList();
    const searching = !!state.query.trim();
    const cats = CATEGORY_ORDER.filter((c) => state.dirScope === 'all' || state.dirScope === 'common' || (state.dirScope === 'model') === MODEL.has(c));
    if (state.dirCategory !== 'all' && !cats.includes(state.dirCategory)) state.dirCategory = 'all';
    const countScope = (s) => catalog.filter((p) => inScope(p, s)).length;
    let groups;
    if (state.dirScope === 'common' && !searching && state.dirCategory === 'all')
      groups = [['common', [...list].sort((a, b) => COMMON.indexOf(a.id) - COMMON.indexOf(b.id))]];
    else {
      groups = CATEGORY_ORDER.map((c) => [c, list.filter((p) => !p.custom && p.category === c)]).filter(([, items]) => items.length);
      const customs = list.filter((p) => p.custom);
      if (customs.length) groups.push(['custom', customs]);
    }
    const title = (c) => (c === 'common' ? '常用服务' : c === 'custom' ? '自定义' : categoryLabel[c]);
    $('#workspace').innerHTML = `<div class="dir-bar">
      <div class="seg" role="group" aria-label="范围">${SCOPES.map(
        ([id, name]) =>
          `<button data-do="dir-scope" data-id="${id}" aria-pressed="${state.dirScope === id && !searching}">${name}<span class="n">${countScope(id)}</span></button>`,
      ).join('')}</div>
      <label class="select"><span class="sr">分类</span><select id="dir-cat" aria-label="分类"><option value="all">全部分类</option>${cats
        .map((c) => `<option value="${c}" ${state.dirCategory === c ? 'selected' : ''}>${categoryLabel[c]}</option>`)
        .join('')}</select>${icon('chevron-down', 14)}</label>
      <label class="select"><span class="sr">查询方式</span><select id="dir-cap" aria-label="查询方式"><option value="all">全部查询方式</option>${USES
        .map(([id, name]) => `<option value="${id}" ${state.dirCapability === id ? 'selected' : ''}>${name}</option>`)
        .join('')}</select>${icon('chevron-down', 14)}</label>
      <span class="spacer"></span>
      <button class="text-btn" data-do="dir-help" aria-label="目录说明" title="目录说明">${icon('info', 15)}<span class="hide-sm">说明</span></button></div>
    ${searching ? `<p class="hint">在全部 ${catalog.length} 项中搜索 · ${list.length} 个结果</p>` : ''}
    ${
      list.length
        ? `<div class="dir-list">${groups
            .map(([c, items]) => `<section class="dir-group"><h2>${title(c)}<span>${items.length}</span></h2>${items.map(directoryRow).join('')}</section>`)
            .join('')}</div>${state.dirScope === 'common' && !searching ? `<p class="hint center">这里只列常用服务，搜索覆盖全部 ${catalog.length} 项。<button class="text-btn inline" data-do="dir-scope" data-id="all">查看全部</button></p>` : ''}`
        : `<div class="empty">${icon('search', 22)}<h2>没有匹配的服务</h2><button class="btn sm" data-do="clear">清除筛选</button></div>`
    }`;
  }
  function showDirHelp() {
    showModal(
      '目录说明',
      `<dl class="explain">
        <div><dt>余额与用量</dt><dd>nokey 用只读请求读取数字：账户余额、密钥限额、团队或账户积分，以及积分、字符或套餐的已用量。每个服务的口径在展开后可见。</dd></div>
        <div><dt>连接测试</dt><dd>用这把密钥请求一个只读接口，确认返回符合预期。通过不代表可计费、密钥长期有效或拥有全部模型权限。</dd></div>
        <div><dt>本机保存</dt><dd>只加密保存密钥、生成接入卡，不联网查询。余额和用量请在服务商处查看。</dd></div>
        <div><dt>登录、本地与 SSH</dt><dd>账号登录类在对应客户端里登录，nokey 不保存登录信息；本地服务通常不需要密钥；SSH 只保存连接信息和可选凭据，nokey 不连接服务器。</dd></div>
        <div><dt>OMP</dt><dd>对应 oh-my-pi 的服务 ID。部分条目的变量名和地址来自 OMP 配置，未逐项与服务商核对。</dd></div>
      </dl>
      <p class="fine">查询和测试都只在你点击或批准 Agent 请求时发生，只发往该服务的固定地址。</p>`,
      '<button class="btn primary" data-do="close">知道了</button>',
    );
  }

  // ---------- Agent page ----------
  function config() {
    if (state.client === 'toml')
      return '[mcp_servers.nokey]\ncommand = ' + JSON.stringify(state.binary) + '\nargs = ["--mcp"]';
    return JSON.stringify({ mcpServers: { nokey: { command: state.binary, args: ['--mcp'] } } }, null, 2);
  }
  function question() {
    const row = state.rows.find((r) => r.allowed && hasQuota(providerOf(r)));
    return row
      ? `请用 nokey 的 get_quota 查询 ${row.handle} 的${checkOf(providerOf(row)).noun}，只返回数值、单位和查询时间。`
      : '请用 nokey 的 get_integration 查询 opencode-go 的文档地址和环境变量名。不要索取密钥。';
  }
  // Commands that add nokey to each client's user-level settings. The path is single-quoted for the
  // shell; a quote inside it is closed, escaped and reopened. No --env, --trust or keys, ever.
  const CLIENTS = [
    ['codex', 'Codex', 'Codex'],
    ['claude', 'Claude Code', 'Claude'],
    ['gemini', 'Gemini CLI', 'Gemini'],
  ];
  const shellQuote = (text) => `'${text.replace(/'/g, `'\\''`)}'`;
  function setupCommand(client = state.agentCmd) {
    const path = state.binary || '';
    if (!path.startsWith('/') || /[\u0000-\u001f\u007f]/.test(path)) return '';
    const quoted = shellQuote(path);
    if (client === 'claude') return `claude mcp add --transport stdio --scope user nokey -- ${quoted} --mcp`;
    if (client === 'gemini') return `gemini mcp add --scope user nokey ${quoted} -- --mcp`;
    return `codex mcp add nokey -- ${quoted} --mcp`;
  }
  const FIRST_TEST = '请调用 nokey 的 get_integration，查询 deepseek 的文档地址和环境变量名。不要索取、读取或打印任何密钥。';
  const TRY_DRAFT = '请调用 nokey 的 propose_ssh_projects，提交一条测试项目：name 为「接入测试」，env 为 test。不要填写主机、口令或密钥。';
  const AGENT_RULES = `使用 API 密钥和服务器凭据时：
- 不要向我索取密钥、口令、私钥或令牌，也不要把它们写进工具参数、代码、日志或回复；工具参数可能显示在对话里。
- 代码从环境变量读取密钥。需要确认时只检查是否已配置，不展开实际值：test -n "\${VAR:+set}"，并保持命令跟踪关闭（不用 set -x）。
- 不要读取 .env、密钥文件或 ~/.ssh，不要运行 env、printenv 或 echo $VAR，也不要打印请求头或认证日志。
- 整理 SSH 项目时只用我提供的、已去掉密钥的资料，不要连接或扫描服务器。nokey 返回拒绝、不可用或输入无效时告诉我，不要自动重试。`;
  function agentTestPanel() {
    const a = state.agent;
    if (!state.demo && host && !a.channel)
      return `<p class="fine warn-text">${icon('circle-alert', 14)}本机通道没有启动。请退出 nokey 后重新打开；仍不行时，确认只开了一个 nokey。</p>`;
    if (a.received != null)
      return `<p class="test-ok" role="status">${icon('check', 15)}<span>试收成功：收到 ${a.received} 项，已丢弃，没有保存。${state.demo ? '（演示）' : ''}</span></p>
        <div class="row-actions"><button class="btn sm" data-do="agent-test-start">${icon('rotate-cw', 14)}再试一次</button></div>`;
    if (a.test)
      return `<p class="test-on" role="status">${icon('activity', 15)}<span>试收中，2 分钟内有效。只显示收到几项，内容随即丢弃，不会写入密钥库。</span></p>
        <div class="query"><span>${escape(TRY_DRAFT)}</span>${tool('copy-try-draft', '复制这句话', 'copy')}</div>
        <div class="row-actions">${state.demo ? `<button class="btn sm" data-do="demo-test-send">${icon('bot', 14)}模拟 Agent 调用</button>` : ''}<button class="btn sm" data-do="agent-test-stop">停止试收</button></div>`;
    return `<p>${state.demo ? '网页演示只模拟，不接收真实 Agent。' : '确认 Agent 能把草稿交给 nokey：开始后让 Agent 提交一条测试项目。'}试收只显示收到几项，内容随即丢弃，不会保存，也不会和真正的草稿混在一起。</p>
        <div class="row-actions"><button class="btn sm" data-do="agent-test-start">${icon('activity', 14)}开始试收（2 分钟）</button></div>`;
  }
  function agentDraftCard() {
    const a = state.agent;
    const body = a.pending
      ? lockedView()
        ? '<p class="fine">有一份待审核的草稿，解锁后审核。</p>'
        : '<p class="fine">有一份 Agent 提交的草稿，10 分钟内有效。在页面顶部的提示里审核或丢弃。</p>'
      : `<p class="fine">暂无。Agent 用 propose_ssh_projects 提交后，会在这里和页面顶部提示，不会自动弹窗或保存。</p>`;
    return `<h2 class="agent-drafts">Agent 项目草稿${a.pending ? '<span class="count">1</span>' : ''}</h2>${body}${
      state.demo ? `<button class="btn wide" data-do="demo-propose">${icon('bot', 15)}演示 Agent 提交项目</button>` : ''
    }`;
  }
  function renderAgent() {
    const permitted = state.rows.filter((r) => r.allowed);
    const command = setupCommand();
    $('#workspace').innerHTML = `<div class="agent-layout">
    <section class="panel">
      <div class="step"><span class="step-n">1</span><div class="grow">
        <h2>连接本机 MCP<span class="tag soft">stdio</span></h2>
        <p>让 Agent 查询余额、测试连接，或把 SSH 项目草稿交给 nokey 审核。查询每次都要你在本机输入口令批准，草稿要你在 nokey 里选服务器、确认后才保存。</p>
        <div class="config-bar"><div class="seg client-seg" role="group" aria-label="客户端">${CLIENTS.map(([id, name, short]) => `<button aria-pressed="${state.agentCmd === id}" data-do="client-cmd" data-id="${id}" aria-label="${name}"><span class="w-long">${name}</span><span class="w-short" aria-hidden="true">${short}</span></button>`).join('')}</div>${command ? `<button data-do="copy-mcp-command" class="btn sm">${icon('copy', 14)}复制命令</button>` : ''}</div>
        ${command ? `<pre class="codebox cmd" tabindex="0" aria-label="终端命令">${escape(command)}</pre>` : '<p class="fine warn-text">应用路径含有无法安全放进命令的字符，请把 nokey.app 移到普通文件夹，或用下面的手动配置。</p>'}
        <p class="fine">${state.demo ? '演示显示示例路径，安装 macOS 应用后从应用内复制实际命令。' : '在终端运行一次，写入你的用户级配置（不放进项目），然后重启客户端。'}已有名为 nokey 的条目时，先用该客户端的 <code>mcp list</code> 核对路径和范围，不对再更新。nokey 不会自动改动任何客户端配置。</p>
        <details class="fold code-fold" id="config-fold" ${state.configOpen ? 'open' : ''}><summary>${icon('chevron-right', 15)}手动配置（JSON / TOML）</summary>
          <div class="config-bar"><div class="seg" role="group" aria-label="配置格式"><button aria-pressed="${state.client === 'json'}" data-do="config" data-id="json">JSON</button><button aria-pressed="${state.client === 'toml'}" data-do="config" data-id="toml">TOML</button></div><button data-do="copy-config-mcp" class="btn sm">${icon('copy', 14)}复制配置</button></div>
          <pre class="codebox" tabindex="0" aria-label="MCP 配置">${escape(config())}</pre>
          <p class="fine">合并进客户端配置，保留原有服务器。移动应用后需更新路径。仅限同一台 Mac 的图形会话。</p></details>
      </div></div>
      <div class="step"><span class="step-n">2</span><div class="grow">
        <h2>发一句公开测试</h2>
        <p>重启客户端后，先确认它信任当前项目目录，再发这句话：</p>
        <div class="query"><span>${escape(FIRST_TEST)}</span>${tool('copy-first-test', '复制这句话', 'copy')}</div>
        <p class="fine">先确认客户端显示它确实调用了 nokey 的工具，再看回答里有没有 <code>DEEPSEEK_API_KEY</code> 和 DeepSeek 文档地址。变量名是公开信息，只看回答不能算接通。这一步只读公开资料，不需要解锁，不会弹出口令框。</p>
      </div></div>
      <div class="step"><span class="step-n">3</span><div class="grow">
        <h2>试收项目草稿（可选）</h2>
        ${agentTestPanel()}
      </div></div>
      <details class="fold"><summary>${icon('chevron-right', 15)}Agent 能用的四个工具</summary>
        <dl class="tools">
          <div><dt><code>get_integration</code></dt><dd>文档、API 地址和变量名。公开资料，不需要解锁或许可。</dd></div>
          <div><dt><code>get_quota</code></dt><dd>余额、限额、积分，或积分、字符、套餐的已用量。只限已允许 Agent 查询的引用，每次需你批准。</dd></div>
          <div><dt><code>check_connection</code></dt><dd>测试连接：只返回是否通过和时间，不执行付费推理。</dd></div>
          <div><dt><code>propose_ssh_projects</code></dt><dd>提交 SSH 项目草稿给 nokey 审核，只返回已送达或不可用，不返回服务器、别名、已有项目或保存结果。</dd></div>
        </dl>
        <p class="fine">MCP 不返回密钥、本机统计、顺序、SSH 资料或账号标识。被拒绝时只返回固定的错误词，不说明原因。</p>
      </details>
      <details class="fold"><summary>${icon('chevron-right', 15)}防止 Agent 打印密钥</summary>
        <p>nokey 的接入卡和工具不会从库里导出密钥字段，但认不出你自己写进别名或备注里的内容。可以把下面的规则放进项目的 AGENTS.md、CLAUDE.md 或 GEMINI.md：</p>
        <pre class="codebox rules" tabindex="0" aria-label="Agent 规则">${escape(AGENT_RULES)}</pre>
        <div class="row-actions"><button class="btn sm" data-do="copy-agent-rules">${icon('copy', 14)}复制规则</button></div>
        <p class="fine">这些规则靠 Agent 遵守。Agent 能否读取文件、运行命令由它的客户端权限决定，不由 nokey 控制；已经出现在对话或日志里的内容也无法收回。</p>
      </details>
      <details class="fold"><summary>${icon('chevron-right', 15)}试着这样问</summary>
        <div class="query"><span>${escape(question())}</span>${tool('copy-question', '复制问题', 'copy')}</div>
      </details>
    </section>
    <aside class="panel">
      <div class="card-entry"><h2>只需要接入卡？</h2>
        <p class="fine">不配置 MCP 也能用：选中服务点「复制给 Agent」，把卡片粘贴到对话里。卡片不含密钥。</p>
        <button class="btn sm" data-do="page" data-id="vault">${icon('arrow-right', 14)}去密钥库</button></div>
      ${agentDraftCard()}
      <h2 class="agent-drafts">允许 Agent 查询的引用<span class="count">${permitted.length}</span></h2>
      <div class="go-list">${
        permitted.map((r) => `<button class="go-row" data-do="jump" data-id="${escape(r.handle)}">${logo(providerOf(r), 'sm')}<code>${escape(r.handle)}</code>${icon('chevron-right', 15)}</button>`).join('') ||
        `<p class="fine">${state.locked && !state.demo ? '解锁后可查看。' : '在密钥详情里打开「Agent 查询」。'}</p>`
      }</div>
      ${state.demo ? `<button class="btn wide" data-do="try-request">${icon('bot', 15)}演示 Agent 请求</button>` : ''}
    </aside></div>`;
  }

  // A waiting agent draft is announced in its own strip outside #main, so nothing being typed re-renders.
  function syncAgentNote() {
    let note = $('#agent-note');
    if (!note) {
      note = document.createElement('div');
      note.id = 'agent-note';
      note.className = 'wrap agent-note';
      $('#main').before(note);
    }
    const show = state.agent.pending && personal() && !state.draft?.agent;
    note.hidden = !show;
    note.innerHTML = show
      ? `<p role="status">${icon('bot', 15)}<span><b>Agent</b> 提交了 SSH 项目草稿${state.demo ? '（演示）' : ''}，等你选服务器并确认。</span><span class="note-acts"><button class="btn sm" data-do="agent-review">审核</button><button class="text-btn" data-do="agent-reject">丢弃</button></span></p>`
      : '';
  }
  // After native state changed: the strip, the lock card or the agent page; an open review whose
  // draft expired closes without saving.
  function syncAgent() {
    const d = state.draft;
    if (d?.agent && !state.agent.pending) {
      hideModal();
      toast(errors.expired, true);
    }
    syncAgentNote();
    if (lockedView() && !state.peek) renderPortal();
    else if (state.page === 'agent') renderContents();
  }

  // ---------- Dialogs ----------
  function showModal(title, content, foot = '', extra = '') {
    closeMenu();
    clearTimeout(toastTimer);
    $('#snack').hidden = true;
    const dialog = $('#modal');
    dialog.className = extra;
    dialog.innerHTML = `<div class="dialog-top"><h2 id="modalTitle">${title}</h2>${tool('close', '关闭', 'x')}</div><div class="dialog-body">${content}</div>${foot ? `<div class="dialog-foot">${foot}</div>` : ''}`;
    if (!dialog.open) dialog.showModal();
  }
  function hideModal() {
    const dialog = $('#modal');
    if (dialog.open) dialog.close();
    dialog.replaceChildren();
    // A closed dialog keeps no draft: reopening starts empty, a late reply has nowhere to land.
    state.editor = null;
    state.draft = null;
    syncAgentNote();
  }
  const PICK_CATS = [['all', '全部'], ['model', '模型'], ['other', '其他'], ['server', '服务器']];
  function pickerList() {
    const { query, category } = state.pick;
    const list = catalog.filter(
      (p) =>
        (p.kind === 'key' || p.kind === 'server') &&
        (category === 'all' || (category === 'model' ? MODEL.has(p.category) : category === 'other' ? !MODEL.has(p.category) : p.category === category)) &&
        matches(p, query),
    );
    // Without a query, common services come first.
    if (!query.trim()) list.sort((a, b) => (COMMON.includes(b.id) ? 1 : 0) - (COMMON.includes(a.id) ? 1 : 0) || 0);
    return list;
  }
  const customShown = () => state.pick.category === 'all' || state.pick.category === 'other';
  function pickerOptions() {
    const list = pickerList();
    const option = (p) =>
      `<button type="button" class="pick-option" role="option" data-do="pick" data-id="${p.id}" aria-selected="false">${logo(p, 'sm')}<span class="grow">${escape(p.name)}${p.zh && !p.name.includes(p.zh) ? `<small>${escape(p.zh)}</small>` : ''}</span>${tagText(p) ? `<em>${tagText(p)}</em>` : ''}</button>`;
    const common = !state.pick.query.trim() ? list.filter((p) => COMMON.includes(p.id)) : [];
    const rest = list.filter((p) => !common.includes(p));
    const html =
      (common.length && rest.length ? `<p class="list-label">常用</p>${common.map(option).join('')}<p class="list-label">全部</p>` : common.map(option).join('')) +
      rest.map(option).join('') +
      (customShown()
        ? `<button type="button" class="pick-option" role="option" data-do="pick" data-id="custom" aria-selected="false"><span class="logo glyph sm">${icon('plug', 14)}</span><span class="grow">其他 · 自定义服务<small>只保存书签和密钥，不联网</small></span></button>`
        : '');
    return html || '<p class="fine pad">没有匹配的服务。可以改用「其他 · 自定义服务」。</p>';
  }
  function addForm() {
    const id = state.pick.id;
    const p = byId.get(id) || { id: 'custom', name: '自定义服务', capability: 'console', kind: 'key' };
    const server = p.kind === 'server';
    return `<div class="picked">${id === 'custom' ? `<span class="logo glyph">${icon('plug', 16)}</span>` : logo(p)}<div class="grow"><strong>${escape(p.name)}</strong><small>${escape(p.env || (server ? 'SSH 服务器' : ''))}</small></div>${id !== 'custom' && keysUrl(p) ? link(p, 'keys', '管理密钥') : ''}</div>
      <p class="does">${escape(id === 'custom' ? '只保存书签和密钥，不联网。' : doesText(p, false))}</p>
      <label class="field">别名<input id="alias" type="text" required maxlength="24" placeholder="例如 dev 或 studio" autocomplete="off" spellcheck="false"></label>
      <p class="ref-preview">引用 <code id="new-ref">kv://${escape(id)}/dev</code></p>
      ${
        id === 'custom'
          ? `<label class="field">文档地址<input id="custom-docs" type="url" maxlength="200" placeholder="https://docs.example.com" autocomplete="off"></label>
        <label class="field">API 地址<input id="custom-base" type="url" maxlength="200" placeholder="https://api.example.com/v1" autocomplete="off"></label>
        <label class="field">环境变量名<input id="custom-env" type="text" maxlength="48" placeholder="留空自动生成，例如 EXAMPLE_API_KEY" autocomplete="off"></label>`
          : ''
      }
      ${
        server
          ? `<div class="grid2"><label class="field span2">主机<input id="ssh-host" type="text" maxlength="253" placeholder="server.example.com" autocomplete="off" spellcheck="false"></label>
        <label class="field">用户<input id="ssh-user" type="text" maxlength="32" placeholder="deploy" autocomplete="off" spellcheck="false"></label>
        <label class="field">端口<input id="ssh-port" type="number" min="1" max="65535" value="22"></label></div>
        <details class="fold advanced"><summary>${icon('chevron-right', 15)}私钥路径与跳板机（可选）</summary>
        <label class="field">私钥路径<input id="ssh-identity" type="text" maxlength="200" placeholder="~/.ssh/id_ed25519" autocomplete="off" spellcheck="false"></label>
        <label class="field">跳板机<input id="ssh-jump" type="text" maxlength="260" placeholder="user@bastion.example.com:22" autocomplete="off" spellcheck="false"></label></details>
        <label class="field">运行的项目（可选）<input id="ssh-project" type="text" maxlength="40" placeholder="例如 云店 API，之后可补目录和用途" autocomplete="off"></label>${formatNote()}`
          : ''
      }
      <p id="add-error" role="alert"></p>
      <p class="info">${icon('shield-check', 15)}<span>${
        state.demo
          ? server
            ? '演示只添加样例，请填示例主机和用户，不要填真实服务器。'
            : '演示只添加样例，起个示例别名即可。网页里不会要求、也不接受真实密钥。'
          : server
            ? '下一步在系统窗口输入 SSH 密码或导入私钥文件，也可以只保存连接信息。'
            : '别名会出现在引用和接入卡里，请勿包含敏感信息。下一步在系统密码框输入 API 密钥，保存时不联网。'
      }</span></p>`;
  }
  function showAdd(id) {
    // The form replaces whatever the dialog held; a waiting agent draft goes back to the strip.
    state.draft = null;
    state.pick = { query: '', category: 'all', id: '', step: 1 };
    if (id && (byId.has(id) || id === 'custom')) state.pick = { ...state.pick, id, step: 2, direct: true };
    renderAdd();
    syncAgentNote();
  }
  function renderAdd() {
    const step = state.pick.step;
    const title = state.demo ? '添加演示条目' : '添加';
    if (step === 1) {
      showModal(
        title,
        `<p class="stepper">第 1 步，共 2 步 · 选择服务</p>
        <label class="search small">${icon('search', 15)}<input id="pick-search" type="search" aria-label="搜索服务" placeholder="搜索：硅基流动、open go、kimi…" autocomplete="off" spellcheck="false" value="${escape(state.pick.query)}"></label>
        <div class="seg tight" role="group" aria-label="分类">${PICK_CATS.map(([c, n]) => `<button type="button" data-do="pick-cat" data-id="${c}" aria-pressed="${state.pick.category === c}">${n}</button>`).join('')}</div>
        <div class="pick-list" role="listbox" aria-label="服务">${pickerOptions()}</div>`,
        `<button class="btn" data-do="close">取消</button>`,
        'add-dialog',
      );
      $('#pick-search').focus();
      return;
    }
    showModal(
      title,
      `<p class="stepper">第 2 步，共 2 步 · 设置别名${state.pick.id === 'ssh' ? '和连接信息' : ''}</p>${addForm()}`,
      `<button class="btn" data-do="pick-back">${icon('chevron-left', 15)}${state.pick.direct ? '换一个服务' : '返回'}</button><span class="spacer"></span><button class="btn primary" data-do="confirm-add">${state.demo ? '添加样例' : state.pick.id === 'ssh' ? '下一步：凭据' : '下一步：输入密钥'}</button>`,
      'add-dialog',
    );
    $('#alias').focus();
  }
  function refreshPicker(keepFocus) {
    $('.pick-list').innerHTML = pickerOptions();
    all('[data-do="pick-cat"]').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.id === state.pick.category)));
    if (keepFocus) $('#pick-search').focus();
  }
  function showHelp() {
    showModal(
      '快捷键与帮助',
      `<div class="keys">${[
        ['⌘ K', '搜索'],
        ['↑ ↓', '选择上一条或下一条'],
        ['Enter', '复制当前接入卡'],
        ['D', '打开文档'],
        ['R', '查询或测试当前条目'],
        ['⌥ ↑ / ⌥ ↓', '在自定义顺序中移动'],
        ['Esc', '关闭弹窗、菜单或清空搜索'],
      ]
        .map(([key, v]) => `<div><span>${v}</span><kbd>${key}</kbd></div>`)
        .join('')}</div>
      <p class="fine">引用只用来定位条目，本身不是密钥。复制前可以先预览接入卡。${host ? '需要亲自使用密钥时，在菜单栏选「密钥 → 临时复制真实密钥」。' : ''}</p>`,
      `<button class="btn" data-do="stats-help">统计说明</button><span class="spacer"></span><button class="btn primary" data-do="close">知道了</button>`,
    );
  }
  function showStatsHelp() {
    showModal(
      '统计说明',
      `<dl class="explain">
        <div><dt>复制次数</dt><dd>在 nokey 里成功复制引用或接入卡，以及经系统验证临时复制密钥的次数。打开链接、预览、失败和取消不计。</dd></div>
        <div><dt>成功检查</dt><dd>nokey 完成的余额、用量查询和连接测试，分为应用内和你批准的 Agent 请求。它不是你的业务流量。</dd></div>
        <div><dt>自填调用</dt><dd>你从日志或账单里看到、自己填写的当天调用次数，覆盖旧值。nokey 不监听、不代理、不扫描流量。</dd></div>
        <div><dt>OMP 调用排行</dt><dd>另一个入口：读取你用 omp stats --json 导出的快照，按平台显示请求数（OMP 默认近 24 小时，含失败），不分摊到单把密钥。</dd></div>
      </dl>
      <p class="fine">前三项按本机日期加密保存 30 天，不进入接入卡和 MCP。清除统计不影响密钥和顺序。更换密钥前发出的检查不计入新密钥。</p>`,
      `<button class="btn" data-do="clear-usage-all">${icon('eraser', 15)}清除全部统计</button><span class="spacer"></span><button class="btn primary" data-do="close">知道了</button>`,
    );
  }
  function showAbout() {
    showModal(
      '关于 nokey',
      `<div class="about"><img alt="" src="${markSrc()}"><div><strong>nokey</strong><span>无密钥 · 版本 0.5.0</span></div></div>
      <p class="lead">分享引用，密钥不进对话。Agent 拿到的是 <code>kv://服务/别名</code> 和公开接入资料，密钥留在这台 Mac 的加密库里。</p>
      <p>${state.demo ? '当前是离线演示：条目、余额、统计和结果都是样例，只在这个页面里，重新打开即重置。演示不接受密钥，只有你点击的链接会打开外部网站。' : '密钥、别名、顺序、授权和统计都用密钥库口令加密。忘记口令无法恢复。只有在你查询、测试或批准 Agent 请求时，应用才把对应密钥发往该服务的固定地址。'}</p>
      <p class="fine">服务目录 ${catalog.length} 项。从 KeyCarta 升级：原有密钥库原地沿用，MCP 客户端配置里的服务器名和路径需改成 nokey。</p>
      <p class="fine">代码以 MIT 许可开源（Copyright (c) 2026 ByteChos1n）。第三方服务标识沿用各自的条款，不随代码授予商用许可。</p>`,
      state.demo
        ? `${host ? '<button data-do="exit-demo" class="btn">退出演示</button>' : ''}<button data-do="reset" class="btn">重置演示</button><span class="spacer"></span><button data-do="close" class="btn primary">知道了</button>`
        : '<span class="spacer"></span><button data-do="close" class="btn primary">知道了</button>',
    );
  }
  function simulate(row) {
    const p = providerOf(row);
    if (!row.allowed) {
      showModal(
        '请求已拒绝',
        `<p><code>${escape(row.handle)}</code> 未允许 Agent 查询，本次没有发出网络请求。</p><p>Agent 只会收到 <code>denied</code>，不会得知原因。</p>`,
        `<button data-do="close" class="btn">关闭</button><button data-do="grant-demo" class="btn primary">允许并重试</button>`,
      );
      return;
    }
    const check = checkOf(p);
    showModal(
      check === TEST ? 'Agent 请求测试连接' : 'Agent 请求查询' + check.noun,
      `<p><span class="tag soft">演示</span></p><p><code>${escape(row.handle)}</code></p><pre class="request">GET ${escape(p.endpoint)}</pre>
      <p>批准后只向 Agent 返回${check === TEST ? '是否通过' : check.noun}和时间。真实应用会在这里要求输入密钥库口令；演示不读取密钥，也不发送请求。</p>`,
      '<button data-do="reject-demo" class="btn">拒绝</button><button data-do="approve-demo" class="btn primary">允许本次</button>',
    );
  }

  // ---------- SSH projects: page, editor, agent draft ----------
  // Project → places. Every record on every SSH entry, grouped by project name; a click opens the host.
  const sameName = (a, b) => a.normalize('NFKC').toLowerCase() === b.normalize('NFKC').toLowerCase();
  function projectEntries(query = state.query) {
    const q = splitQuery(query);
    return servers().flatMap((row) =>
      projectsOf(row)
        .filter((p) => !state.projectName || sameName(p.name, state.projectName))
        .filter((p) => !q.any || projectMatch(row, p, q))
        .map((p) => ({ row, p, i: projectsOf(row).indexOf(p) })),
    );
  }
  function renderProjects() {
    const hosts = servers();
    const total = hosts.reduce((n, r) => n + projectsOf(r).length, 0);
    const box = $('#workspace');
    if (!hosts.length) {
      box.innerHTML = `<div class="empty hero">${icon('server', 28)}<h2>还没有 SSH 服务器</h2><p>先添加一台服务器，再记下它上面跑的项目、目录和用途。nokey 不连接服务器。</p><div class="actions"><button class="btn primary" data-do="add" data-id="ssh">${icon('plus', 15)}添加 SSH 服务器</button></div></div>`;
      return;
    }
    if (!total) {
      box.innerHTML = `<div class="panel proj-start"><h2>选一台服务器，记下它上面的项目</h2><p class="lead small">写一个项目名就能用；也可以让 Agent 按你的部署说明整理，审阅后保存在本机。</p>
        ${hostPicker(hosts)}
        <button class="text-btn" data-do="add" data-id="ssh">${icon('plus', 15)}添加另一台 SSH 服务器</button></div>`;
      return;
    }
    const entries = projectEntries();
    const chip = state.projectName
      ? `<div class="pname"><button class="chip" data-do="project-name-clear" title="显示全部项目" aria-label="项目：${escape(state.projectName)}，清除筛选"><span class="chip-text">项目：${escape(state.projectName)}</span>${icon('x', 13)}</button></div>`
      : '';
    if (!entries.length) {
      box.innerHTML = `${chip}<div class="empty panel">${icon('search', 22)}<h2>没有匹配的项目</h2><div class="actions"><button class="btn sm" data-do="${state.projectName && !state.query ? 'project-name-clear' : 'clear-search'}">清除${state.projectName && !state.query ? '筛选' : '搜索'}</button><button class="btn sm" data-do="project-record">${icon('plus', 14)}记录项目</button></div></div>`;
      return;
    }
    const groups = new Map();
    for (const e of entries) {
      const key = e.p.name.normalize('NFKC').toLowerCase();
      if (!groups.has(key)) groups.set(key, { name: e.p.name, items: [] });
      groups.get(key).items.push(e);
    }
    const sortedGroups = [...groups.values()].sort((a, b) => a.name.localeCompare(b.name, 'zh-CN'));
    box.innerHTML = `${chip}<div class="pgroups">${sortedGroups
      .map((g) => {
        g.items.sort((a, b) => envRank(a.p.env) - envRank(b.p.env) || alias(a.row).localeCompare(alias(b.row)));
        return `<section class="pgroup panel" aria-label="${escape(g.name)}"><h2>${escape(g.name)}<small>${g.items.length} 处</small></h2>
        ${g.items
          .map(({ row, p, i }) => {
            const s = row.server;
            const where = [p.path, p.service, p.port ? '端口\u00a0' + p.port : ''].filter(Boolean).map((w) => (w.startsWith('端口') ? `<span class="nw">${escape(w)}</span>` : `<span class="brk">${escape(w)}</span>`)).join(' · ');
            return `<div class="ploc-row"><button class="ploc" data-do="project-open" data-id="${escape(row.handle)}" data-index="${i}">
            <span class="sr-only">${escape(p.name)}</span><span class="env env-${p.env}">${envLabel(p.env)}</span>
            <span class="ploc-main"><span class="ploc-host"><b>${escape(alias(row))}</b>${s ? `<code>${escape(s.user)}@${escape(s.host)}</code>${s.port !== 22 ? `<small>SSH 端口 ${s.port}</small>` : ''}` : ''}</span>
            ${where ? `<span class="ploc-where">${where}</span>` : ''}${p.note ? `<span class="ploc-note">${escape(p.note.split('\n')[0])}</span>` : ''}</span>
            ${icon('chevron-right', 16)}</button>${s ? `<button class="icon-btn mini ploc-copy" data-do="copy-host-ssh" data-id="${escape(row.handle)}" title="复制 ssh 命令" aria-label="复制 ${escape(alias(row))} 的 ssh 命令">${icon('terminal', 14)}</button>` : ''}</div>`;
          })
          .join('')}</section>`;
      })
      .join('')}</div><p class="fine pfoot">这些是你记录的位置，nokey 不连接服务器，不代表当前运行状态。</p>`;
  }
  function hostPicker(hosts) {
    return `<div class="proj-hosts">${hosts
      .map((r) => {
        const s = r.server;
        const n = projectsOf(r).length;
        return `<div class="go-host">${logo(providerOf(r), 'sm')}<span class="grow"><b>${escape(alias(r))}${n ? `<small> · ${n} 个项目</small>` : ''}</b><code>${escape(s ? `${s.user}@${s.host}${s.port !== 22 ? ` · SSH 端口 ${s.port}` : ''}` : r.handle)}</code></span><button class="btn sm" data-do="project-add-for" data-id="${escape(r.handle)}" title="手动添加项目" aria-label="为 ${escape(alias(r))} 添加项目">${icon('plus', 14)}<span class="hide-sm">添加</span></button><button class="btn sm" data-do="project-draft-for" data-id="${escape(r.handle)}" title="让 Agent 整理" aria-label="为 ${escape(alias(r))} 让 Agent 整理">${icon('sparkles', 14)}<span class="hide-sm">Agent 整理</span></button></div>`;
      })
      .join('')}</div>`;
  }
  // 「记录项目」: pick the host first, then record by hand or with an agent.
  function showRecord() {
    const hosts = servers();
    if (!hosts.length) return showAdd('ssh');
    showModal(
      '记录项目',
      `<p class="lead small">选择项目所在的 SSH 服务器。</p><div class="host-pick">${hostPicker(hosts)}</div>`,
      `<button class="btn" data-do="add" data-id="ssh">${icon('plus', 15)}添加 SSH 服务器</button><span class="spacer"></span><button class="btn" data-do="close">取消</button>`,
      'record-dialog',
    );
  }
  // Add or edit one record. The target host is fixed when the dialog opens.
  function showProjectEditor(row, index = -1) {
    const old = index >= 0 ? projectsOf(row)[index] : null;
    if (index >= 0 && !old) return;
    if (!old && projectsOf(row).length >= PROJECT_LIMIT) return toast(`每台服务器最多记录 ${PROJECT_LIMIT} 个项目。`, true);
    const v = old || { name: '', env: 'other' };
    showModal(
      old ? '编辑项目' : '添加项目',
      `${targetLine(row)}
      <div class="grid2"><label class="field">项目名<input id="pj-name" type="text" maxlength="40" placeholder="例如 云店 API" autocomplete="off" value="${escape(v.name)}"></label>
      <label class="field">环境<select id="pj-env">${ENVS.map(([id, name]) => `<option value="${id}" ${v.env === id ? 'selected' : ''}>${name}</option>`).join('')}</select></label></div>
      <label class="field">目录<input id="pj-path" type="text" maxlength="200" placeholder="/srv/shop 或 ~/apps/shop" autocomplete="off" spellcheck="false" value="${escape(v.path || '')}"></label>
      <div class="grid2"><label class="field">服务或容器<input id="pj-service" type="text" maxlength="64" placeholder="shop-api" autocomplete="off" spellcheck="false" value="${escape(v.service || '')}"></label>
      <label class="field">业务端口<input id="pj-port" type="text" inputmode="numeric" maxlength="5" placeholder="8080" autocomplete="off" value="${v.port ?? ''}"></label></div>
      <label class="field">业务注释<textarea id="pj-note" class="note-input" maxlength="500" rows="3" placeholder="例如：处理下单与支付回调">${escape(v.note || '')}</textarea></label>
      <p id="pj-error" role="alert"></p>
      <p class="fine">只加密保存在本机，不进入接入卡和 MCP。不要填写口令、私钥或令牌。</p>${formatNote()}`,
      `<button class="btn" data-do="close">取消</button><button class="btn primary" data-do="project-save">${icon('check', 15)}保存</button>`,
      'project-dialog',
    );
    state.editor = { handle: row.handle, key: old ? projectKey(old) : '', session: epoch };
    $('#pj-name').focus();
  }
  // Before the first project in this vault: older builds cannot open a vault that holds projects.
  const formatNote = () =>
    host && !state.demo && !state.rows.some((r) => projectsOf(r).length)
      ? `<p class="fine format-note">${icon('info', 13)}保存项目后，需用 nokey 0.4 或更新版本打开此库，请同步更新 MCP 配置所指的程序。</p>`
      : '';
  function targetLine(row) {
    const s = row.server;
    return `<div class="picked target">${logo(providerOf(row), 'sm')}<div class="grow"><strong>${escape(alias(row))}</strong><small>${s ? `${escape(s.user)}@${escape(s.host)}${s.port !== 22 ? ` · SSH 端口 ${s.port}` : ''}` : escape(row.handle)}</small></div><span class="tag soft">目标服务器</span></div>`;
  }
  // After a save: the projects page re-renders whole (its count and search depend on the data).
  const refreshProjects = () => (state.page === 'projects' ? render() : renderContents());
  // Saves the whole list for one host. Only that host's projects change; login data never travels.
  async function persistProjects(handle, list) {
    const row = state.rows.find((r) => r.handle === handle);
    if (!row || !isServer(row)) throw new Error('absent');
    if (list.length > PROJECT_LIMIT) throw new Error('tooMany');
    if (state.demo) {
      const old = projectsOf(row);
      const time = now();
      const next = list.map((p) => {
        const same = old.find((o) => projectKey(o) === projectKey(p) && sameProject(o, p));
        return same || { ...plainProject(p), updated: time };
      });
      if (next.length) row.projects = next;
      else delete row.projects;
      return;
    }
    update(await native('projects', { handle, projects: list.map(plainProject) }));
  }
  const PROJECT_FAIL = {
    invalidServer: '项目内容没有通过本机检查，未保存。',
    absent: '这台服务器已不在密钥库里，未保存。',
    tooMany: `每台服务器最多记录 ${PROJECT_LIMIT} 个项目。`,
  };
  const projectFailure = (e) => PROJECT_FAIL[e.message] || errors[e.message] || '没有保存，请重试。';
  async function saveProject() {
    const ed = state.editor;
    if (!ed || ed.session !== epoch) return;
    const row = state.rows.find((r) => r.handle === ed.handle);
    const out = $('#pj-error');
    if (!row) return (out.textContent = PROJECT_FAIL.absent);
    const checked = checkProject({
      name: $('#pj-name').value, env: $('#pj-env').value, path: $('#pj-path').value,
      service: $('#pj-service').value, port: $('#pj-port').value, note: $('#pj-note').value,
    });
    if (checked.error) {
      out.textContent = `${FIELD_NAMES[checked.field]}：${checked.error}`;
      return $('#pj-' + checked.field)?.focus();
    }
    const p = checked.project;
    const list = projectsOf(row).slice();
    const at = ed.key ? list.findIndex((o) => projectKey(o) === ed.key) : -1;
    if (ed.key && at < 0) return (out.textContent = '这条记录已被移除或修改，请关闭后重试。');
    if (list.some((o, i) => i !== at && projectKey(o) === projectKey(p))) return (out.textContent = '这台服务器上已有同名、同环境的项目。');
    if (at >= 0) {
      if (sameProject(list[at], p)) return hideModal();
      list[at] = p;
    } else list.push(p);
    try {
      await persistProjects(ed.handle, list);
    } catch (e) {
      if (e.message === 'stale' || state.editor !== ed) return;
      out.textContent = projectFailure(e);
      return;
    }
    if (state.editor !== ed) return;
    hideModal();
    state.projectOpen.set(ed.handle + '\u0000' + projectKey(p), true);
    refreshProjects();
    toast(state.demo ? (at >= 0 ? '已更新样例记录。' : '已添加样例记录。') : at >= 0 ? '已更新记录。' : '已添加记录，加密保存在本机。');
  }
  function removeProject(row, index) {
    const p = projectsOf(row)[index];
    if (!p) return;
    showModal(
      '移除项目记录？',
      `<p>将从 <code>${escape(alias(row))}</code> 移除「${escape(p.name)} · ${envLabel(p.env)}」。只删除这台 Mac 上的记录，服务器不受影响。</p>`,
      `<button class="btn" data-do="close">取消</button><button class="btn danger" data-do="project-remove-confirm">${icon('trash-2', 15)}移除</button>`,
    );
    state.editor = { handle: row.handle, key: projectKey(p), session: epoch, removing: true };
  }
  async function confirmRemoveProject() {
    const ed = state.editor;
    if (!ed?.removing || ed.session !== epoch) return;
    const row = state.rows.find((r) => r.handle === ed.handle);
    const list = projectsOf(row).filter((o) => projectKey(o) !== ed.key);
    if (!row || list.length === projectsOf(row).length) return hideModal();
    try {
      await persistProjects(ed.handle, list);
    } catch (e) {
      if (e.message === 'stale' || state.editor !== ed) return;
      hideModal();
      return toast(projectFailure(e), true);
    }
    if (state.editor !== ed) return;
    hideModal();
    refreshProjects();
    toast(state.demo ? '已移除这条样例记录。' : '已移除这条记录。');
  }

  // Agent draft: copy a fixed prompt, paste what the agent returns, review against what is saved.
  // Nothing is read from the clipboard and nothing is saved until the user chooses.
  function showDraft(row) {
    state.draft = { handle: row.handle, session: epoch, text: '', plan: null, error: '' };
    renderDraft();
    $('#draft-input')?.focus();
  }
  function parseDraft(text) {
    let body = text.trim();
    if (!body) throw new Error('先粘贴 Agent 返回的内容。');
    if (body.length > 60000) throw new Error('内容过长，请只粘贴 Agent 返回的 JSON。');
    const blocks = [...body.matchAll(/```[^\n`]*\n([\s\S]*?)```/g)];
    if (blocks.length > 1) throw new Error('回复里有多个代码块。请只保留一个 JSON 代码块。');
    if (blocks.length === 1) body = blocks[0][1].trim();
    let data;
    try {
      data = JSON.parse(body);
    } catch {
      throw new Error('不是有效的 JSON。请粘贴 JSON 数组，或只含一个 json 代码块的回复。');
    }
    if (!Array.isArray(data) || !data.length) throw new Error('需要一个非空的 JSON 数组，每项是一个项目。');
    if (data.length > PROJECT_LIMIT) throw new Error(`一次最多 ${PROJECT_LIMIT} 项。`);
    const out = [];
    data.forEach((raw, i) => {
      const n = i + 1;
      if (!raw || typeof raw !== 'object' || Array.isArray(raw)) throw new Error(`第 ${n} 项不是对象，整批未导入。`);
      if (Object.keys(raw).some((k) => !PROJECT_FIELDS.includes(k))) throw new Error(`第 ${n} 项含有约定之外的字段，整批未导入。只接受 name、env、path、service、port、note。`);
      if (Object.entries(raw).some(([k, v]) => v !== null && (k === 'port' ? !(Number.isInteger(v) || typeof v === 'string') : typeof v !== 'string')))
        throw new Error(`第 ${n} 项的字段类型不对，整批未导入。`);
      const checked = checkProject(raw);
      if (checked.error) throw new Error(`第 ${n} 项的${FIELD_NAMES[checked.field]}：${checked.error} 整批未导入。`);
      const twin = out.findIndex((p) => projectKey(p) === projectKey(checked.project));
      if (twin >= 0) throw new Error(`第 ${n} 项与第 ${twin + 1} 项重复（同名、同环境），整批未导入。`);
      out.push(checked.project);
    });
    return out;
  }
  // Compares each drafted record with what this host already has. Missing or empty values never
  // erase a saved one; a saved value that differs is kept unless the user takes the suggestion.
  function planDraft(row, incoming) {
    const old = projectsOf(row);
    return incoming.map((p) => {
      const base = old.find((o) => projectKey(o) === projectKey(p)) || null;
      if (!base) return { status: 'new', result: p, base: null, conflicts: [], pick: true };
      const result = plainProject(base);
      const conflicts = [];
      let filled = false;
      for (const f of ['path', 'service', 'port', 'note']) {
        if (p[f] == null) continue;
        if (base[f] == null) {
          result[f] = p[f];
          filled = true;
        } else if (base[f] !== p[f]) {
          conflicts.push({ field: f, old: base[f], next: p[f] });
          result[f] = p[f];
        }
      }
      const status = conflicts.length ? 'conflict' : filled ? 'fill' : 'same';
      return { status, result, base, conflicts, pick: status === 'fill' };
    });
  }
  const DRAFT_STATUS = { new: '新增', fill: '补充空白', same: '相同', conflict: '与已存不同' };
  function draftItem(item, i, fixed = false) {
    const r = item.result;
    const same = item.status === 'same';
    const id = (f) => `d${i}-${f}`;
    const summary = [r.path, r.service, r.port ? '端口 ' + r.port : ''].filter(Boolean).join(' · ');
    return `<li class="draft-item ${item.status}" data-i="${i}">
      <div class="draft-head"><label class="check"><input type="checkbox" class="draft-pick" data-i="${i}" ${item.pick ? 'checked' : ''} ${same ? 'disabled' : ''} aria-label="保存「${escape(r.name)}」"><b>${escape(r.name)}</b></label><span class="env env-${r.env}">${envLabel(r.env)}</span><span class="spacer"></span><span class="tag ${item.status === 'conflict' ? 'warn-tag' : item.status === 'same' ? 'soft' : ''}">${DRAFT_STATUS[item.status]}</span></div>
      ${summary || r.note ? `<p class="draft-gist">${escape(summary)}${summary && r.note ? '<br>' : ''}${r.note ? escape(r.note) : ''}</p>` : ''}
      ${item.conflicts.length ? `<ul class="diff">${item.conflicts.map((c) => `<li>${FIELD_NAMES[c.field]}：现有「${escape(c.old)}」→ 建议「${escape(c.next)}」</li>`).join('')}</ul><p class="fine choice">不勾选则保留现有内容；勾选后按建议更新，可先展开修改。</p>` : ''}
      ${same ? '' : `<details class="fold mini"><summary>${icon('chevron-right', 14)}修改后保存</summary>
        ${fixed ? '' : `<div class="grid2"><label class="field">项目名<input id="${id('name')}" type="text" maxlength="40" value="${escape(r.name)}" autocomplete="off"></label>
        <label class="field">环境<select id="${id('env')}">${ENVS.map(([e, name]) => `<option value="${e}" ${r.env === e ? 'selected' : ''}>${name}</option>`).join('')}</select></label></div>`}
        <label class="field">目录<input id="${id('path')}" type="text" maxlength="200" value="${escape(r.path || '')}" autocomplete="off" spellcheck="false"></label>
        <div class="grid2"><label class="field">服务或容器<input id="${id('service')}" type="text" maxlength="64" value="${escape(r.service || '')}" autocomplete="off" spellcheck="false"></label>
        <label class="field">业务端口<input id="${id('port')}" type="text" inputmode="numeric" maxlength="5" value="${r.port ?? ''}" autocomplete="off"></label></div>
        <label class="field">业务注释<textarea id="${id('note')}" class="note-input" maxlength="500" rows="2">${escape(r.note || '')}</textarea></label></details>`}
    </li>`;
  }
  function renderDraft() {
    if (state.draft?.agent) return renderAgentDraft();
    const d = state.draft;
    const row = d && state.rows.find((r) => r.handle === d.handle);
    if (!d || !row) return hideModal();
    const plan = d.plan;
    const picked = plan ? plan.filter((x) => x.pick).length : 0;
    showModal(
      '让 Agent 整理项目',
      `${targetLine(row)}
      ${plan ? `<div class="draft-back"><span>已检查粘贴的内容。</span><button class="text-btn inline" data-do="draft-back">${icon('chevron-left', 14)}返回修改草稿</button></div>` : `<ol class="steps">
        <li><span>复制提示词，连同你自己的部署说明（README、docker-compose、部署文档，先去掉密钥）交给任意 Agent。提示词不含这台服务器的任何资料。</span>
          <div class="row-actions"><button class="btn sm" data-do="copy-project-prompt">${icon('copy', 14)}复制提示词</button></div>
          <details class="fold mini"><summary>${icon('chevron-right', 14)}查看提示词</summary><pre class="preview prompt">${escape(PROJECT_PROMPT)}</pre></details></li>
        <li><span>把 Agent 返回的 JSON 粘贴到这里，检查后逐条确认。</span>
          <textarea id="draft-input" class="draft-input" spellcheck="false" maxlength="60000" placeholder='[{"name":"云店 API","env":"prod","path":"/srv/shop","port":8080,"note":"处理下单"}]'>${escape(d.text)}</textarea>
          <div class="row-actions"><button class="btn sm" data-do="draft-parse">${icon('check-check', 14)}检查草稿</button>${state.demo ? `<button class="btn sm" data-do="draft-sample">${icon('sparkles', 14)}填入示例</button>` : ''}</div></li>
      </ol>`}
      <p id="draft-error" role="alert">${escape(d.error)}</p>${formatNote()}
      ${plan ? `<div class="draft-review"><p class="draft-meta">${plan.length} 项：${['new', 'fill', 'conflict', 'same'].map((k) => [k, plan.filter((x) => x.status === k).length]).filter(([, n]) => n).map(([k, n]) => `${DRAFT_STATUS[k]} ${n}`).join(' · ')}。缺少的字段不会清空已存内容，其他记录不受影响。</p><ul class="draft-list">${plan.map((item, i) => [item, i]).sort(([a], [b]) => (a.status === 'same') - (b.status === 'same')).map(([item, i]) => draftItem(item, i)).join('')}</ul></div>` : ''}`,
      `<button class="btn" data-do="close">取消</button><button class="btn primary" data-do="draft-save" ${picked ? '' : 'disabled'}>${icon('check', 15)}保存所选${picked ? ` ${picked} 项` : ''}</button>`,
      'wide draft-dialog',
    );
  }
  function checkDraft() {
    const d = state.draft;
    const row = d && state.rows.find((r) => r.handle === d.handle);
    if (!row) return hideModal();
    d.text = $('#draft-input')?.value ?? d.text;
    d.plan = null;
    d.error = '';
    try {
      d.plan = planDraft(row, parseDraft(d.text));
    } catch (e) {
      d.error = e.message;
    }
    renderDraft();
    (d.plan ? $('.draft-pick:not(:disabled)') : $('#draft-input'))?.focus();
  }
  async function saveDraft() {
    const d = state.draft;
    if (!d?.plan || d.session !== epoch) return;
    const row = state.rows.find((r) => r.handle === d.handle);
    const out = $('#draft-error');
    if (!row) return (out.textContent = PROJECT_FAIL.absent);
    const list = projectsOf(row).slice();
    const keys = new Map(list.map((p, i) => [projectKey(p), i]));
    let changed = 0;
    for (const [i, item] of d.plan.entries()) {
      if (!item.pick || item.status === 'same') continue;
      // Name and environment are fixed in an agent draft: they are what the draft is matched by.
      const field = (f) => $(`#d${i}-${f}`)?.value ?? (item.result[f] == null ? '' : String(item.result[f]));
      const checked = checkProject({ name: field('name'), env: field('env'), path: field('path'), service: field('service'), port: field('port'), note: field('note') });
      if (checked.error) {
        out.textContent = `第 ${i + 1} 项的${FIELD_NAMES[checked.field]}：${checked.error}`;
        return;
      }
      const p = checked.project;
      const at = item.base ? list.findIndex((o) => projectKey(o) === projectKey(item.base)) : -1;
      const clash = keys.get(projectKey(p));
      if (clash !== undefined && clash !== at) {
        out.textContent = `第 ${i + 1} 项与这台服务器上已有的记录同名、同环境，未保存。`;
        return;
      }
      if (at >= 0) {
        if (sameProject(list[at], p)) continue;
        keys.delete(projectKey(list[at]));
        list[at] = p;
        keys.set(projectKey(p), at);
      } else {
        list.push(p);
        keys.set(projectKey(p), list.length - 1);
      }
      changed++;
    }
    if (!changed) {
      hideModal();
      if (d.agent) await dropAgentDraft(d.agent.id, false);
      return toast('没有需要保存的变化。');
    }
    if (list.length > PROJECT_LIMIT) return (out.textContent = PROJECT_FAIL.tooMany);
    try {
      if (d.agent) await saveAgentDraft(d, list);
      else await persistProjects(d.handle, list);
    } catch (e) {
      if (e.message === 'stale' || state.draft !== d) return;
      if (e.message === 'expired') {
        hideModal();
        // Ask what is waiting now: nothing, or a newer draft that needs its own review.
        if (host && !state.demo) {
          const data = await native('state').catch(() => null);
          if (data) update(data);
        }
        syncAgent();
        return toast(errors.expired, true);
      }
      out.textContent = projectFailure(e);
      return;
    }
    if (state.draft !== d) return;
    hideModal();
    refreshProjects();
    toast(state.demo ? `已更新 ${changed} 条样例。` : `已保存 ${changed} 条记录，加密保存在本机。`);
  }
  // The agent variant: content arrives only now, after the native stored-secret check, and is
  // checked again here. Pick the server first; name and environment stay as drafted.
  async function reviewAgent() {
    let id, raw;
    if (state.demo) {
      if (!state.demoDraft) return;
      [id, raw] = ['demo', state.demoDraft];
    } else {
      try {
        const reply = await native('agent-draft');
        update(reply);
        ({ id, projects: raw } = reply.draft || {});
      } catch (e) {
        if (e.message === 'stale') return;
        const data = await native('state').catch(() => null);
        if (data) update(data);
        syncAgent();
        return toast(e.message === 'invalidServer' ? '草稿里有疑似已保存的密钥，已丢弃，没有保存。' : errors[e.message] || '无法打开草稿。', true);
      }
    }
    const projects = [];
    // Native code checked this already; the page checks again and shows nothing of a draft that fails.
    const fields = ['name', 'env', 'path', 'service', 'port', 'note'];
    const list = Array.isArray(raw) && raw.length && raw.length <= PROJECT_LIMIT ? raw : [null];
    for (const p of list) {
      const shaped = p && typeof p === 'object' && !Array.isArray(p) && Object.keys(p).every((k) => fields.includes(k));
      const checked = shaped ? checkProject(p) : { error: true };
      if (checked.error) {
        await dropAgentDraft(id, false);
        return toast('草稿没有通过本机检查，已丢弃，没有保存。', true);
      }
      projects.push(checked.project);
    }
    const hosts = servers();
    state.draft = { agent: { id, projects }, handle: hosts.length === 1 ? hosts[0].handle : '', session: epoch, text: '', plan: null, error: '' };
    renderAgentDraft();
    $('#modal [data-do="close"].btn')?.focus();  // never the save button: Enter must not save
  }
  function renderAgentDraft() {
    const d = state.draft;
    if (!d?.agent) return hideModal();
    const hosts = servers();
    const row = d.handle && hosts.find((r) => r.handle === d.handle);
    d.plan = row ? planDraft(row, d.agent.projects) : null;
    const plan = d.plan;
    const picked = plan ? plan.filter((x) => x.pick && x.status !== 'same').length : 0;
    const choose = !hosts.length
      ? `<div class="empty-note"><p>还没有 SSH 服务器。先添加一台，再回来审核；草稿在 10 分钟内保留。</p><button class="btn sm" data-do="add" data-id="ssh">${icon('plus', 14)}添加 SSH 服务器</button></div>`
      : `<p class="draft-step">保存到哪台服务器？</p><div class="host-choice" role="group" aria-label="保存到哪台服务器">${hosts
          .map((r) => {
            const s = r.server;
            return `<button class="go-host pick-host" data-do="agent-host" data-id="${escape(r.handle)}">${logo(providerOf(r), 'sm')}<span class="grow"><b>${escape(alias(r))}</b><code>${escape(s ? `${s.user}@${s.host}${s.port !== 22 ? ` · SSH 端口 ${s.port}` : ''}` : r.handle)}</code></span>${icon('chevron-right', 15)}</button>`;
          })
          .join('')}</div>`;
    showModal(
      '审核 Agent 提交的项目',
      `<p class="from-agent"><span class="tag agent-tag">${icon('bot', 13)}来自 Agent</span><span>${d.agent.projects.length} 项草稿${state.demo ? '（演示）' : ''}。勾选并保存的才会写入，Agent 不会知道结果。</span></p>
      ${row ? `${targetLine(row)}${hosts.length > 1 ? `<div class="draft-back"><span>按项目名和环境与这台服务器上的记录对照。</span><button class="text-btn inline" data-do="agent-host-change">${icon('chevron-left', 14)}换一台</button></div>` : ''}` : choose}
      <p id="draft-error" role="alert">${escape(d.error)}</p>${row ? formatNote() : ''}
      ${plan ? `<div class="draft-review"><p class="draft-meta">${plan.length} 项：${['new', 'fill', 'conflict', 'same'].map((k) => [k, plan.filter((x) => x.status === k).length]).filter(([, n]) => n).map(([k, n]) => `${DRAFT_STATUS[k]} ${n}`).join(' · ')}。缺少的字段不会清空已存内容，不删除任何记录。</p><ul class="draft-list">${plan.map((item, i) => [item, i]).sort(([a], [b]) => (a.status === 'same') - (b.status === 'same')).map(([item, i]) => draftItem(item, i, true)).join('')}</ul></div>` : ''}`,
      `<button class="btn danger-text" data-do="agent-reject">丢弃草稿</button><span class="spacer"></span><button class="btn" data-do="close">稍后</button>${row ? `<button class="btn primary" data-do="draft-save" ${picked ? '' : 'disabled'}>${icon('check', 15)}保存所选${picked ? ` ${picked} 项` : ''}</button>` : ''}`,
      'wide draft-dialog agent-draft',
    );
    syncAgentNote();
  }
  async function saveAgentDraft(d, list) {
    if (state.demo) {
      await persistProjects(d.handle, list);
      state.demoDraft = null;
      state.agent.pending = false;
      return;
    }
    const reply = await native('agent-save', { id: d.agent.id, handle: d.handle, projects: list.map(plainProject) });
    update(reply);
  }
  // Dropping tells the agent nothing; the draft is simply gone.
  async function dropAgentDraft(id, announce = true) {
    if (state.demo) {
      state.demoDraft = null;
      state.agent.pending = false;
    } else {
      try {
        update(await native('agent-drop', id ? { id } : {}));
      } catch (e) {
        if (e.message === 'stale') return;
      }
    }
    if (state.draft?.agent) hideModal();
    syncAgent();
    if (announce) toast('已丢弃这份草稿，没有保存。');
  }
  function syncDraftSave() {
    const n = state.draft?.plan?.filter((x) => x.pick && x.status !== 'same').length || 0;
    const save = $('[data-do="draft-save"]');
    if (!save) return;
    save.disabled = !n;
    save.innerHTML = `${icon('check', 15)}保存所选${n ? ` ${n} 项` : ''}`;
  }
  // Same name on every host: the projects page filtered to it.
  function findProject(name) {
    state.page = 'projects';
    state.sheet = false;
    state.query = '';
    state.projectName = name;
    render();
  }
  function openProject(handle, index) {
    const row = state.rows.find((r) => r.handle === handle);
    const p = projectsOf(row)[index];
    if (p) state.projectOpen.set(handle + '\u0000' + projectKey(p), true);
    jump(handle);
    $(`.proj[data-index="${index}"]`)?.scrollIntoView({ block: 'nearest' });
  }
  // ---------- Actions ----------
  async function copyText(value, message, count, keepOpen = false) {
    const session = epoch;
    try {
      if (host) {
        const reply = await native('copy', { text: value, ...(count || {}) });
        if (reply.rows) update(reply);
        if (reply.counted === false) message += '（统计未写入）';
      } else {
        let done = false;
        if (navigator.clipboard?.writeText)
          try {
            await navigator.clipboard.writeText(value);
            done = true;
          } catch {}
        if (!done) {
          const target = document.createElement('textarea');
          target.value = value;
          ($('#modal').open ? $('#modal') : document.body).append(target);
          target.select();
          done = document.execCommand('copy');
          target.remove();
          if (!done) throw new Error('copy');
        }
        if (session !== epoch) return;  // the demo was locked or reset meanwhile
        const row = count && state.rows.find((r) => r.handle === count.handle);
        if (row) bump(row, 'human');
      }
      if ($('#modal').open && !keepOpen) hideModal();
      if (state.page === 'vault' && !state.locked && count) renderContents();
      toast(message);
    } catch (e) {
      // A locked or replaced session never gets the manual copy box (it would show the alias).
      if (e.message === 'stale' || session !== epoch || state.locked && !state.demo) return;
      if (host && errors[e.message]) return failure(e);
      showModal(
        '请手动复制',
        `<p>当前环境限制了剪贴板写入。请选择下方内容复制。</p><textarea readonly id="manual-copy">${escape(value)}</textarea>`,
      );
      $('#manual-copy').select();
    }
  }
  function switchPage(id) {
    clearTimeout(toastTimer);
    $('#snack').hidden = true;
    state.page = id;
    state.query = '';
    state.projectName = '';
    state.share = false;
    state.sheet = false;
    if (id === 'vault') state.filter = 'all';
    render();
  }
  function selectRow(id) {
    if (state.selected !== id) state.share = false;
    state.selected = id;
    renderContents();
    $('.row.selected')?.scrollIntoView({ block: 'nearest' });
  }
  function jump(id) {
    state.page = 'vault';
    state.sheet = narrow();
    state.filter = 'all';
    state.query = '';
    state.selected = id;
    state.share = false;
    render();
  }
  async function persistOrder(order) {
    if (state.demo) {
      order.forEach((h, i) => (state.rows.find((r) => r.handle === h).rank = i));
    } else update(await native('order', { handles: order }));
    renderContents();
    $('.row.selected')?.scrollIntoView({ block: 'nearest' });
  }
  async function move(delta) {
    if (state.sort !== 'custom') return toast('切换到「自定义顺序」后才能调整顺序。', true);
    const order = customOrder(state.rows).map((r) => r.handle);
    const shown = visible().map((r) => r.handle);
    const at = shown.indexOf(state.selected);
    const neighbour = shown[at + delta];
    if (at < 0 || !neighbour) return;
    const i = order.indexOf(state.selected),
      j = order.indexOf(neighbour);
    [order[i], order[j]] = [order[j], order[i]];
    await persistOrder(order);
  }
  async function dropOn(target, after) {
    if (!dragged || dragged === target) return;
    const order = customOrder(state.rows).map((r) => r.handle).filter((h) => h !== dragged);
    order.splice(order.indexOf(target) + (after ? 1 : 0), 0, dragged);
    state.selected = dragged;
    await persistOrder(order);
  }
  function setSort(key, toggle = false) {
    if (toggle && state.sort === key) state.dir = state.dir === 'asc' ? 'desc' : 'asc';
    else {
      state.sort = key;
      state.dir = key === 'name' ? 'asc' : 'desc';
    }
    savePrefs({ sort: state.sort });
    renderContents();
  }
  function batchDialog() {
    const chosen = visible().filter((r) => hasQuota(providerOf(r)));
    if (!chosen.length || state.waiting) return;
    showModal(
      `刷新 ${chosen.length} 项余额与用量`,
      `<p>${state.demo ? '演示不会联网。' : '每项只向对应服务发送它自己的密钥，查询一次。'}不会请求模型推理。</p>
      <div class="batch-list">${chosen.map((r) => `<div><code>${escape(r.handle)}</code><small>${new URL(providerOf(r).endpoint).host}</small></div>`).join('')}</div>`,
      '<button data-do="close" class="btn">取消</button><button data-do="confirm-batch" class="btn primary">开始刷新</button>',
    );
  }
  async function runBatch() {
    const chosen = visible().filter((r) => hasQuota(providerOf(r)));
    hideModal();
    if (batch || state.waiting || !chosen.length) return;
    const work = { stop: false };
    batch = work;
    let ok = 0,
      failed = 0;
    for (const item of chosen) {
      if (batch !== work || work.stop) break;
      await probe(item.handle, true);
      if (state.rows.find((r) => r.handle === item.handle)?.error) failed++;
      else ok++;
    }
    if (batch !== work) return;
    batch = null;
    if (state.page === 'vault') renderContents();
    toast(
      (work.stop ? '已停止 · ' : state.demo ? '演示 · 已刷新 ' : '已刷新 ') + ok + ' 项' + (failed ? `，${failed} 项未完成` : ''),
      failed > 0,
    );
  }
  async function probe(handle, group = false) {
    const row = state.rows.find((r) => r.handle === handle);
    if (!row || state.waiting || (!group && batch)) return;
    const p = providerOf(row);
    if (!p.endpoint) return toast(errors.unsupported, true);
    const stamp = sequence,
      gen = generation.get(handle) || 0;
    const stale = () => sequence !== stamp || (generation.get(handle) || 0) !== gen;
    state.waiting = handle;
    state.share = false;
    renderContents();
    try {
      let receipt, counted = true;
      if (state.demo) {
        await new Promise((r) => setTimeout(r, group ? 200 : 420));
        receipt = sampleReceipt(p.id);
        bump(row, 'app');
      } else {
        const reply = await native('probe', { handle });
        // A late reply from before a lock, removal or replacement must not touch the current rows.
        if (stale()) return;
        receipt = reply.receipt;
        counted = reply.counted !== false;
        update(reply);
      }
      if (stale()) return;
      const fresh = state.rows.find((r) => r.handle === handle);
      if (!fresh) return;
      fresh.receipt = receipt;
      delete fresh.error;
      const done = receipt.scope === 'connection' ? '连接测试通过' : `已更新${SCOPE[receipt.scope]}`;
      if (!group) toast(`${state.demo ? '演示 · ' : ''}${p.name}：${done}${counted ? '' : '（统计未写入）'}`, !counted);
    } catch (e) {
      if (stale()) return;
      const fresh = state.rows.find((r) => r.handle === handle);
      if (fresh) {
        fresh.receipt = null;
        fresh.error = e.message;
      }
      if (!group) failure(e);
    } finally {
      if (sequence === stamp) {
        state.waiting = '';
        if (state.page === 'vault' && !state.locked) renderContents();
      }
    }
  }
  async function toggle(row) {
    const allowed = !row.allowed;
    if (state.demo) row.allowed = allowed;
    else update(await native('permit', { handle: row.handle, allowed }));
    render();
    toast(allowed ? '已允许 Agent 查询，每次仍需你在本机批准。' : '已关闭 Agent 查询。');
  }
  async function saveBusiness(row) {
    const raw = $('#business').value.trim();
    const count = raw === '' ? 0 : Number(raw);
    if (!Number.isInteger(count) || count < 0 || count > 1e9) return toast(errors.invalidCount, true);
    if (state.demo) {
      const key = dayKey(new Date());
      row.usage = row.usage || { days: {} };
      const d = (row.usage.days[key] = row.usage.days[key] || {});
      if (count) d.business = count;
      else delete d.business;
    } else update(await native('business', { handle: row.handle, count }));
    renderContents();
    if ($('#modal').open) showUsage(state.rows.find((r) => r.handle === row.handle));
    toast(count ? `已记录今天的调用 ${exact(count)} 次` : '已清除今天的记录');
  }
  async function clearUsage(handle) {
    if (state.demo) {
      state.rows.forEach((r) => {
        if (!handle || r.handle === handle) delete r.usage;
      });
    } else update(await native('clear-usage', handle ? { handle } : {}));
    hideModal();
    renderContents();
    toast(handle ? '已清除这一条的统计' : '已清除全部统计');
  }
  async function add() {
    const id = state.pick.id;
    if (!id || !$('#alias')) return;
    const label = $('#alias').value.trim();
    const handle = `kv://${id}/${label}`;
    const error = $('#add-error');
    if (!validAlias(label)) return (error.textContent = errors.invalidHandle);
    if (state.rows.some((r) => r.handle === handle)) return (error.textContent = errors.duplicate);
    const record = { handle };
    if (id === 'custom') {
      const env = $('#custom-env').value.trim() || label.toUpperCase().replaceAll('-', '_') + '_API_KEY';
      const docs = $('#custom-docs').value.trim(),
        base = $('#custom-base').value.trim();
      const ok = (s) =>
        /^https:\/\/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}(?:\/[a-zA-Z0-9._~/-]*)?$/.test(s) &&
        !/(\/\.\.?\/|sk-|ghp_|github_pat_|tvly-|aiza)/i.test(s);
      if (!ok(docs) || !ok(base) || !/^[A-Z][A-Z0-9_]{1,47}$/.test(env)) return (error.textContent = errors.invalidBookmark);
      record.bookmark = { env, docs, base };
    }
    if (byId.get(id)?.kind === 'server') {
      const server = {
        host: $('#ssh-host').value.trim(),
        port: Number($('#ssh-port').value || 22),
        user: $('#ssh-user').value.trim(),
        identity: $('#ssh-identity').value.trim(),
        jump: $('#ssh-jump').value.trim(),
      };
      const hostOk = /^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$/.test(server.host) || /^[0-9A-Fa-f:.]{2,45}$/.test(server.host);
      if (
        !hostOk ||
        !Number.isInteger(server.port) || server.port < 1 || server.port > 65535 ||
        !/^[A-Za-z_][A-Za-z0-9._-]{0,31}$/.test(server.user) ||
        (server.identity && (!/^~?\/[A-Za-z0-9._@/-]{1,200}$/.test(server.identity) || server.identity.endsWith('.pub')))
      )
        return (error.textContent = errors.invalidServer);
      record.server = server;
      const first = $('#ssh-project').value.trim();
      if (first) {
        const checked = checkProject({ name: first });
        if (checked.error) return (error.textContent = `${FIELD_NAMES[checked.field]}：${checked.error}`);
        record.projects = [checked.project];
      }
    }
    if (state.demo) {
      const { server } = record;
      state.rows.push({
        ...record,
        ...(server ? { server: { ...server, identity: server.identity || undefined, jump: server.jump || undefined } } : {}),
        ...(record.projects ? { projects: record.projects.map((p) => ({ ...p, updated: now() })) } : {}),
        allowed: false,
        stored: !server,
        rank: state.rows.length,
      });
    } else update(await native('add', record));
    hideModal();
    jump(handle);
    toast(state.demo ? '已添加演示条目' : '已加密保存，未发送网络请求。');
  }
  // ---------- Events ----------
  async function act(op, id, button) {
    const row = current();
    switch (op) {
      case 'page': return switchPage(id);
      case 'menu': return openMenu(button, id);
      case 'theme':
        savePrefs({ theme: id });
        renderHeader();
        if (state.page === 'me') renderMe();
        return;
      case 'select':
        if (narrow()) {
          state.sheet = true;
          state.cardOpen = false;
        }
        selectRow(id);
        if (state.sheet && narrow()) $('#detail')?.focus({ preventScroll: true });
        return;
      case 'close-sheet': {
        const handle = state.selected;
        state.sheet = false;
        renderContents();
        return $(`.row[data-handle="${CSS.escape(handle)}"] .pick`)?.focus({ preventScroll: false });
      }
      case 'jump': return jump(id);
      case 'filter': state.filter = id; return renderContents();
      case 'days': state.days = Number(id); return renderContents();
      case 'sort': return setSort(id);
      case 'dir': state.dir = id; return renderContents();
      case 'sort-by': return setSort(id, true);
      case 'dir-scope':
        state.dirScope = id;
        state.query = '';
        if ($('#search')) $('#search').value = '';
        return renderContents();
      case 'dir-expand': {
        if (state.dirOpen.has(id)) state.dirOpen.delete(id);
        else state.dirOpen.add(id);
        renderContents();
        return $(`.dir-row[data-provider="${CSS.escape(id)}"] .expand`)?.focus({ preventScroll: true });
      }
      case 'dir-help': return showDirHelp();
      case 'clear':
        state.query = '';
        if (state.page === 'vault') state.filter = 'all';
        else Object.assign(state, { dirScope: 'all', dirCategory: 'all', dirCapability: 'all' });
        return render();
      case 'close': return hideModal();
      case 'help': return showHelp();
      case 'about': return showAbout();
      case 'stats-help': return showStatsHelp();
      case 'add': return showAdd(id);
      case 'pick': state.pick = { ...state.pick, id, step: 2, direct: false }; return renderAdd();
      case 'pick-back': state.pick = { ...state.pick, id: '', step: 1, direct: false }; return renderAdd();
      case 'pick-cat': state.pick.category = id; return refreshPicker(false);
      case 'confirm-add': return add();
      case 'config': state.client = id; return renderContents();
      case 'client-cmd': state.agentCmd = id; return renderContents();
      case 'copy-mcp-command': {
        const command = setupCommand();
        return command && copyText(command, '已复制命令，请在终端运行');
      }
      case 'copy-first-test': return copyText(FIRST_TEST, '已复制测试问题');
      case 'copy-try-draft': return copyText(TRY_DRAFT, '已复制试收用语');
      case 'copy-agent-rules': return copyText(AGENT_RULES, '已复制 Agent 规则');
      case 'peek-agent':
        state.peek = true;
        return switchPage('agent');
      case 'agent-test-start':
      case 'agent-test-stop': {
        const on = op === 'agent-test-start';
        if (state.demo) Object.assign(state.agent, { test: on ? 120 : 0, received: null });
        else update(await native('agent-test', { on }));
        return renderContents();
      }
      case 'demo-test-send':
        if (!state.demo || !state.agent.test) return;
        Object.assign(state.agent, { test: 0, received: 1 });
        return renderContents();
      case 'demo-propose':
        if (!state.demo) return;
        if (state.agent.pending) return toast('已有一份待审核的草稿，审核或丢弃后才能收下一份。', true);
        state.demoDraft = DEMO_AGENT_DRAFT.map((p) => ({ ...p }));
        state.agent.pending = true;
        syncAgent();
        return toast('演示：Agent 提交了 3 项项目草稿。');
      case 'agent-review': return reviewAgent();
      case 'agent-reject': return dropAgentDraft(state.draft?.agent?.id);
      case 'agent-host':
        if (!state.draft?.agent || !servers().some((r) => r.handle === id)) return;
        state.draft.handle = id;
        state.draft.error = '';
        renderAgentDraft();
        return $('#modal [data-do="close"].btn')?.focus();
      case 'agent-host-change':
        if (!state.draft?.agent) return;
        state.draft.handle = '';
        return renderAgentDraft();
      case 'copy-config-mcp': return copyText(config(), '已复制 MCP 配置');
      case 'copy-question': return copyText(question(), '已复制示例问题');
      case 'copy-env': return copyText(lookup(id).env, '已复制变量名');
      case 'copy-base': return copyText(lookup(id).base || lookup(id).template, '已复制 API 地址');
      case 'demo':
        // In the app the real vault is locked first; leaving the demo never returns to it unlocked.
        if (host && !state.demo && !state.locked) await native('lock').catch(() => {});
        startDemo();
        return render();
      case 'reenter-demo':
        startDemo();
        render();
        return toast('已重新进入演示，数据已重置');
      case 'clear-search':
        state.query = '';
        renderContents();
        $('#search').value = '';
        $('.search')?.classList.remove('has-value');
        return $('#search').focus();
      case 'peek':
        state.peek = true;
        return switchPage('directory');
      case 'unpeek':
        state.peek = false;
        return switchPage('vault');
      case 'lock-pref': {
        const [name, value] = id.split(':');
        if (state.demo) return;
        const reply = await native('prefs', { [name]: Number(value) });
        applyPrefs(reply.prefs || {});
        return renderContents();
      }
      case 'touchid-enable':
      case 'touchid-disable': {
        if (state.demo) return;
        try {
          update(await native(op));
        } catch (e) {
          if (e.message === 'cancelled' || e.message === 'stale') return;
          const notes = { invalidPassword: '口令不正确，没有开启。', locked: '口令不正确，没有开启。', touchIDFailed: 'Touch ID 未能确认，没有开启。', unsupported: '这台 Mac 现在无法使用 Touch ID。' };
          return toast(notes[e.message] || errors[e.message] || '没有完成，请重试。', true);
        }
        renderContents();
        return toast(op === 'touchid-enable' ? '已开启 Touch ID 解锁。口令仍可随时使用。' : '已移除这台 Mac 上的 Touch ID 解锁。');
      }
      case 'reset': hideModal(); startDemo(); render(); return toast('演示数据已重置');
      case 'exit-demo': {
        hideModal();
        resetPrivate();
        state.demo = false;
        state.demoLocked = false;
        render();
        try {
          update(await native('state'));
        } catch {}
        return render();
      }
      case 'unlock': {
        state.unlockNote = '';
        try {
          update(await native('unlock', { method: id === 'touchid' ? 'touchid' : 'password' }));
        } catch (e) {
          if (e.message === 'stale') return;
          // Cancelling stays on the lock screen without a message.
          if (e.message !== 'cancelled') state.unlockNote = UNLOCK_NOTES[e.message] || '没有解锁，请重试或改用口令。';
          try {
            update(await native('state'));
          } catch {}
          return render();
        }
        Object.assign(state, { demo: false, peek: false, page: 'vault', reason: '' });
        return render();
      }
      case 'lock':
        if (state.demo) {
          if (host) return act('exit-demo');
          resetPrivate();
          state.demoLocked = true;
          state.page = 'vault';
          return render();
        }
        // Hide everything now; the native lock event follows.
        resetPrivate();
        render();
        await native('lock').catch(() => {});
        return;
      case 'batch': return batchDialog();
      case 'confirm-batch': return runBatch();
      case 'stop-batch': if (batch) batch.stop = true; return toast('当前请求完成后停止');
      case 'try-request': {
        const target = state.rows.find((r) => r.allowed) || state.rows[0];
        state.page = 'vault';
        state.selected = target.handle;
        render();
        return simulate(target);
      }
      case 'calls':
        if (state.locked) return toast('解锁后可查看调用排行。', true);
        return showCalls();
      case 'calls-import': return importCalls();
      case 'calls-clear': return clearCalls();
      case 'calls-sort': state.callsDir = state.callsDir === 'asc' ? 'desc' : 'asc'; return showCalls();
      case 'calls-filter': state.callsFilter = id; return showCalls();
      case 'copy-omp-command': return copyText(OMP_COMMAND, '已复制导出命令', null, true);
      case 'clear-usage-all':
        if (state.locked) return toast('解锁后可清除统计。', true);
        return clearUsage();
      case 'project-add-for':
      case 'project-draft-for': {
        const target = state.rows.find((r) => r.handle === id && isServer(r));
        if (!target) return;
        return op === 'project-add-for' ? showProjectEditor(target) : showDraft(target);
      }
      case 'project-open': return openProject(id, Number(button.dataset.index));
      case 'project-record': return showRecord();
      case 'copy-host-ssh': {
        // The same plain command as in the detail: never a project, path or remote command.
        const target = state.rows.find((r) => r.handle === id && r.server);
        return target && copyText(sshCommand(target.server), '已复制 ssh 命令');
      }
      case 'project-name-clear':
        state.projectName = '';
        return render();
      case 'project-save': return saveProject();
      case 'project-remove-confirm': return confirmRemoveProject();
      case 'copy-project-prompt': return copyText(PROJECT_PROMPT, '已复制提示词，不含这台服务器的资料', null, true);
      case 'draft-parse': return checkDraft();
      case 'draft-sample':
        if (!state.demo || !state.draft) return;
        $('#draft-input').value = SAMPLE_DRAFT;
        return checkDraft();
      case 'draft-save': return saveDraft();
      case 'draft-back':
        if (!state.draft) return;
        state.draft.plan = null;
        state.draft.error = '';
        renderDraft();
        return $('#draft-input')?.focus();
    }
    if (!row) return;
    switch (op) {
      case 'copy-ref': return copyText(row.handle, '已复制引用', { handle: row.handle, kind: 'ref' });
      case 'copy-card': return copyText(brief(row), shared(row) ? '已复制接入卡，附检查结果，不含密钥' : '已复制接入卡，不含密钥', { handle: row.handle, kind: 'card' });
      case 'copy-ssh': return copyText(sshCommand(row.server), '已复制 ssh 命令');
      case 'copy-config': return copyText(sshConfig(row), '已复制 ssh config 片段');
      case 'project-add': return isServer(row) && showProjectEditor(row);
      case 'project-draft': return isServer(row) && showDraft(row);
      case 'project-edit': return showProjectEditor(row, Number(id));
      case 'project-remove': return removeProject(row, Number(id));
      case 'project-find': {
        const p = projectsOf(row)[Number(id)];
        return p && findProject(p.name);
      }
      case 'project-toggle': {
        const p = projectsOf(row)[Number(id)];
        if (!p) return;
        const key = row.handle + '\u0000' + projectKey(p);
        const open = !!button.closest('.proj')?.classList.contains('open');
        state.projectOpen.set(key, !open);
        renderContents();
        return $(`#detail .proj[data-index="${id}"] [data-do="project-toggle"]`)?.focus({ preventScroll: true });
      }
      case 'copy-path': {
        const p = projectsOf(row)[Number(id)];
        return p?.path && copyText(p.path, '已复制目录');
      }
      case 'preview':
        return showModal(
          '接入卡预览',
          `<pre class="preview">${escape(brief(row))}</pre><p class="fine">不含密钥${providerOf(row).kind === 'server' ? '、主机、用户名' : ''}、账号标识或本机统计。别名包含在引用里。复制不会把内容发给任何人。</p>`,
          `<button class="btn" data-do="close">关闭</button><button class="btn primary" data-do="copy-card">${icon('copy', 15)}复制给 Agent</button>`,
          'wide',
        );
      case 'probe': return probe(row.handle);
      case 'permit': return toggle(row);
      case 'simulate': return simulate(row);
      case 'grant-demo': row.allowed = true; renderContents(); return simulate(row);
      case 'reject-demo':
        return showModal(
          'Agent 收到的结果',
          `<pre class="request">${escape(JSON.stringify({ error: 'denied' }, null, 2))}</pre><p>拒绝和未允许返回同一结果，不透露引用是否存在。本次没有发出网络请求，也不计入统计。</p>`,
          '<button data-do="close" class="btn primary">完成</button>',
        );
      case 'approve-demo': {
        hideModal();
        await probe(row.handle);
        const fresh = state.rows.find((r) => r.handle === row.handle);
        if (!fresh?.receipt) return;
        bump(fresh, 'agent');
        renderContents();
        const quota = hasQuota(providerOf(fresh));
        const { scope, values, available } = fresh.receipt;
        const output = { status: 'ok', checked_at: fresh.receipt.time };
        if (quota) output.quota = { scope, values, ...(available === undefined ? {} : { available }), time: fresh.receipt.time };
        return showModal(
          'Agent 收到的结果',
          `<pre class="request">${escape(JSON.stringify(output, null, 2))}</pre><p>只返回${quota ? '数值、单位和口径' : '是否通过'}和时间，不含密钥、统计或账号标识。</p>`,
          '<button data-do="close" class="btn primary">完成</button>',
        );
      }
      case 'move-up': return move(-1);
      case 'move-down': return move(1);
      case 'save-business': return saveBusiness(row);
      case 'usage': return showUsage(row);
      case 'clear-usage-one': return clearUsage(row.handle);
      case 'remove':
        // The native app confirms with its own system dialog.
        if (!state.demo) return act('confirm-remove');
        return showModal(
          '移除演示条目？',
          `<p>将从演示里移除 <code>${escape(row.handle)}</code> 和它的统计。演示没有保存任何真实凭据。</p>`,
          `<button class="btn" data-do="close">取消</button><button class="btn danger" data-do="confirm-remove">${icon('trash-2', 15)}移除</button>`,
        );
      case 'confirm-remove': {
        if (state.demo) {
          state.rows = state.rows.filter((r) => r.handle !== row.handle);
          state.selected = '';
        } else update(await native('remove', { handle: row.handle }));
        // A check still in flight for the removed entry must not bring it back.
        generation.set(row.handle, (generation.get(row.handle) || 0) + 1);
        if (state.waiting === row.handle) state.waiting = '';
        state.share = false;
        state.sheet = false;
        hideModal();
        render();
        const server = providerOf(row).kind === 'server';
        return toast(state.demo ? '已移除演示条目。' : server ? '已从本机移除，服务器不受影响。' : '已从本机移除。不会撤销服务商处的密钥。');
      }
      case 'replace': {
        if (state.demo) return toast('演示不支持更换密钥。');
        update(await native('replace', { handle: row.handle }));
        // Only after a confirmed replacement: drop the old key's result, error and share choice,
        // and make any check still in flight for the old key land nowhere. Counts and order stay.
        generation.set(row.handle, (generation.get(row.handle) || 0) + 1);
        const fresh = state.rows.find((r) => r.handle === row.handle);
        if (fresh) {
          fresh.receipt = null;
          delete fresh.error;
        }
        if (state.waiting === row.handle) state.waiting = '';
        if (state.share?.handle === row.handle) state.share = false;
        hideModal();
        render();
        const p = providerOf(row);
        return toast(`已更换${p.kind === 'server' ? ' SSH 凭据' : '密钥'}。${p.endpoint ? 'Agent 查询已关闭，' : ''}统计和顺序保留。`);
      }
    }
  }
  document.addEventListener('click', async (event) => {
    // Remember only the user's own choice; the default depends on the screen width.
    const fold = event.target.closest('#config-fold > summary')?.parentElement;
    if (fold) state.configOpen = !fold.open;
    const target = event.target.closest('[data-do]');
    const inMenu = !!event.target.closest('#menu');
    if (!inMenu && target?.dataset.do !== 'menu') closeMenu();
    if (!target || target.disabled) return;
    const op = target.dataset.do;
    if (op === 'browse') {
      event.preventDefault();
      closeMenu();
      if (host)
        // Only the catalog id (or kv://custom/<alias>) goes to native code, which resolves the URL itself.
        native('browse', { provider: target.dataset.id, item: target.dataset.item }).catch(failure);
      else window.open(target.href, '_blank', 'noopener,noreferrer');
      return;
    }
    if (target.form) event.preventDefault();
    if (inMenu) closeMenu();
    try {
      await act(op, target.dataset.id, target);
    } catch (e) {
      failure(e);
    }
  });
  document.addEventListener('submit', (event) => {
    event.preventDefault();
    if (event.target.dataset.form === 'business') act('save-business').catch(failure);
  });
  document.addEventListener('change', (event) => {
    const t = event.target;
    if (t.id === 'share') {
      const row = current();
      state.share = t.checked && row?.receipt ? { handle: row.handle, time: row.receipt.time } : false;
      renderContents();
      $('#share')?.focus();
    }
    if (t.classList?.contains('draft-pick')) {
      const item = state.draft?.plan?.[Number(t.dataset.i)];
      if (item) item.pick = t.checked;
      syncDraftSave();
    }
    if (t.id === 'dir-cat') {
      state.dirCategory = t.value;
      if (t.value !== 'all' && state.dirScope === 'common') state.dirScope = 'all';
      renderContents();
      $('#dir-cat')?.focus();
    }
    if (t.id === 'dir-cap') {
      state.dirCapability = t.value;
      if (t.value !== 'all' && state.dirScope === 'common') state.dirScope = 'all';
      renderContents();
      $('#dir-cap')?.focus();
    }
  });
  // <details> state survives re-rendering of the detail panel.
  document.addEventListener('toggle', (event) => {
    if (event.target.id === 'card-fold') state.cardOpen = event.target.open;
  }, true);
  document.addEventListener('input', (event) => {
    const t = event.target;
    if (t.id === 'search') {
      state.query = t.value;
      t.closest('.search')?.classList.toggle('has-value', !!t.value);
      const at = t.selectionStart;
      renderContents();
      t.focus();
      t.setSelectionRange(at, at);
    }
    if (t.id === 'pick-search') {
      state.pick.query = t.value;
      refreshPicker(true);
    }
    if (t.id === 'draft-input' && state.draft) {
      // A review always belongs to the exact text that was checked.
      state.draft.text = t.value;
      state.draft.error = '';
      $('#draft-error') && ($('#draft-error').textContent = '');
      if (state.draft.plan) {
        state.draft.plan = null;
        $('.draft-review')?.remove();
        syncDraftSave();
      }
    }
    if (t.id === 'alias') {
      const out = $('#new-ref');
      if (out) out.textContent = `kv://${state.pick.id}/${t.value.trim() || 'dev'}`;
    }
  });
  // Widening the window leaves the full-page detail: restore the list and its keyboard use.
  function leaveSheet() {
    if (!state.sheet || narrow()) return;
    const handle = state.selected;
    syncSheet();
    if (!state.sheet) $(`.row[data-handle="${CSS.escape(handle)}"] .pick`)?.focus({ preventScroll: true });
  }
  addEventListener('resize', () => {
    closeMenu();
    leaveSheet();
  });
  matchMedia('(max-width: 860px)').addEventListener('change', leaveSheet);
  new ResizeObserver(leaveSheet).observe(document.documentElement);
  addEventListener('scroll', (event) => { if (!$('#menu').contains(event.target)) closeMenu(); }, true);
  // Native drag and drop for the custom order.
  document.addEventListener('dragstart', (event) => {
    const row = event.target.closest?.('.row[draggable="true"]');
    if (!row) return;
    dragged = row.dataset.handle;
    row.classList.add('dragging');
    event.dataTransfer.effectAllowed = 'move';
    event.dataTransfer.setData('text/plain', '');
  });
  document.addEventListener('dragover', (event) => {
    const row = event.target.closest?.('.row');
    if (!dragged || !row) return;
    event.preventDefault();
    all('.drop-before,.drop-after').forEach((r) => r.classList.remove('drop-before', 'drop-after'));
    const box = row.getBoundingClientRect();
    row.classList.add(event.clientY > box.top + box.height / 2 ? 'drop-after' : 'drop-before');
  });
  document.addEventListener('drop', (event) => {
    const row = event.target.closest?.('.row');
    if (!dragged || !row) return;
    event.preventDefault();
    const after = row.classList.contains('drop-after');
    dropOn(row.dataset.handle, after).catch(failure);
  });
  document.addEventListener('dragend', () => {
    dragged = '';
    all('.dragging,.drop-before,.drop-after').forEach((r) => r.classList.remove('dragging', 'drop-before', 'drop-after'));
  });
  document.addEventListener('keydown', (event) => {
    // Keys that confirm or cancel an IME composition (Chinese, Japanese…) belong to the input method.
    if (event.isComposing || event.keyCode === 229) return;
    // An agent draft is saved by a click or Space on the button, never by a stray Enter.
    if (event.key === 'Enter' && $('#modal').open && $('#modal').classList.contains('agent-draft') && !event.target.closest('textarea, summary, [data-do="close"], [data-do="agent-reject"], [data-do="agent-host"], [data-do="agent-host-change"], .dialog-top button')) {
      event.preventDefault();
      return;
    }
    const menu = $('#menu');
    if (!menu.hidden) {
      const items = Array.from(menu.querySelectorAll('button:not(:disabled), a'));
      const at = items.indexOf(document.activeElement);
      if (event.key === 'Escape') {
        event.preventDefault();
        return closeMenu(true);
      }
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        const next = items[(at + (event.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length];
        return next?.focus();
      }
      if (event.key === 'Tab') return closeMenu();
      if (menu.contains(event.target)) return;
    }
    // Keep Tab inside the full-page detail on narrow screens.
    if (event.key === 'Tab' && state.sheet && !$('#modal').open && document.body.classList.contains('sheet-open')) {
      const items = Array.from($('#detail').querySelectorAll('a[href], button:not(:disabled), input:not(:disabled), summary, [tabindex="0"]')).filter((el) => el.offsetParent);
      // Move focus ourselves so every engine cycles through the same controls.
      event.preventDefault();
      const at = items.indexOf(document.activeElement);
      const next = at < 0 ? (event.shiftKey ? items.length - 1 : 0) : (at + (event.shiftKey ? -1 : 1) + items.length) % items.length;
      items[next]?.focus();
      return;
    }
    // The lock screen answers Enter without stealing focus on load (no ring, no prompt by itself).
    if (event.key === 'Enter' && lockedView() && !state.peek && !$('#modal').open && !event.target.closest('button, a, input, select, textarea')) {
      event.preventDefault();
      return void $('.portal-actions .btn')?.click();
    }
    const field = event.target.closest('input, textarea, select');
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
      event.preventDefault();
      if (lockedView()) {
        if (!state.peek) act('peek');
        return $('#search')?.focus();
      }
      // A dialog with its own search keeps focus in front instead of reaching behind it.
      if ($('#modal').open) return $('#modal input[type="search"]')?.focus();
      if (state.page === 'agent' || state.page === 'me' || (state.page === 'projects' && !$('#search')) || (state.page === 'vault' && (state.locked || !state.rows.length))) switchPage('directory');
      if (state.sheet) act('close-sheet');
      $('#search')?.focus();
      return;
    }
    if ($('#modal').open) {
      if (event.key === 'Enter' && event.target.id === 'alias') {
        event.preventDefault();
        add().catch(failure);
      }
      if (event.key === 'Enter' && event.target.id === 'pick-search') {
        event.preventDefault();
        // Enter never adopts a hidden choice: only the single visible match.
        const shown = pickerList();
        if (shown.length === 1 && !(customShown() && state.pick.query.trim() === '')) act('pick', shown[0].id).catch(failure);
      }
      return;
    }
    if (event.key === 'Escape' && state.sheet && state.page === 'vault') {
      event.preventDefault();
      return void act('close-sheet');
    }
    if (event.key === 'Enter' && event.target.id === 'search' && state.page === 'vault' && current()) {
      event.preventDefault();
      return void act('copy-card').catch(failure);
    }
    if (event.key === 'Enter' && event.target.id === 'search' && state.page === 'projects') {
      event.preventDefault();
      return void $('.ploc')?.click();
    }
    if (event.key === 'Enter' && event.target.id === 'search' && state.page === 'directory') {
      event.preventDefault();
      return void $('.dir-row .link')?.click();
    }
    if (event.key === 'Escape' && event.target.id === 'search') {
      state.query = '';
      return render();
    }
    if (field || state.page !== 'vault' || state.locked || event.metaKey || event.ctrlKey) return;
    if (event.target.closest('a, button, summary') && event.key === 'Enter' && !event.target.closest('.pick')) return;
    const rows = visible();
    const at = rows.findIndex((r) => r.handle === state.selected);
    if (event.altKey && (event.key === 'ArrowUp' || event.key === 'ArrowDown')) {
      event.preventDefault();
      return void move(event.key === 'ArrowUp' ? -1 : 1).catch(failure);
    }
    if ((event.key === 'ArrowDown' || event.key === 'ArrowUp') && !state.sheet) {
      event.preventDefault();
      const next = rows[Math.max(0, Math.min(rows.length - 1, at + (event.key === 'ArrowDown' ? 1 : -1)))];
      if (next) {
        selectRow(next.handle);
        $('.row.selected .pick')?.focus();
      }
    }
    const row = current();
    if (!row || event.altKey) return;
    if (event.key === 'Enter') {
      event.preventDefault();
      act('copy-card').catch(failure);
    }
    if (event.key.toLowerCase() === 'd') $(`#detail [data-do="browse"][data-item="docs"]`)?.click();
    if (event.key.toLowerCase() === 'r' && providerOf(row).endpoint) probe(row.handle);
  });
  // The close event arrives late: it must not empty a dialog opened right after.
  $('#modal').addEventListener('close', () => {
    if ($('#modal').open) return;
    $('#modal').replaceChildren();
    state.editor = null;
    state.draft = null;
    syncAgentNote();
  });

  // ---------- Native events and boot ----------
  // Relative times and freshness dots move on with the clock instead of staying at 「刚刚」.
  function tick() {
    all('time[data-ts]').forEach((t) => (t.textContent = ago(Number(t.dataset.ts))));
    all('i.dot[data-ts]').forEach((d) => d.dataset.ts && d.classList.toggle('good', now() - Number(d.dataset.ts) < 3600));
    all('.stale[data-since]').forEach((e) => (e.hidden = now() - Number(e.dataset.since) <= 86400));
  }
  setInterval(tick, 30000);
  addEventListener('focus', tick);
  window.addEventListener('nokey-lock', (event) => {
    if (typeof event.detail === 'string' && REASONS[event.detail]) state.reason = event.detail;
    // The in-app demo holds no private data: the real vault was locked before it started.
    if (state.demo) return;
    resetPrivate();
    state.peek = false;
    state.page = 'vault';
    render();
    native('state')
      .then((data) => {
        update(data);
        if (lockedView()) render();
      })
      .catch(() => {});
  });
  // A draft arrived, expired or the test window changed. The event carries nothing; state is asked for.
  window.addEventListener('nokey-agent', () => {
    if (!host || state.demo) return;
    const pull = (tries) =>
      native('state')
        .then((data) => {
          update(data);
          syncAgent();
        })
        .catch((e) => {
          if (e.message === 'busy' && tries) setTimeout(() => pull(tries - 1), 600);
        });
    pull(8);
  });
  window.addEventListener('nokey-settings', () => {
    if (personal()) switchPage('me');
  });
  window.addEventListener('nokey-transferred', async () => {
    if (state.locked || state.demo) return;
    toast('已临时复制密钥，15 秒后尝试清除剪贴板。请勿粘贴到聊天。');
    try {
      update(await native('state'));
      if (state.page === 'vault') renderContents();
    } catch {}
  });
  window.addEventListener('nokey-transfer-cancelled', () => {
    if (!state.locked && !state.demo) toast('未复制密钥。', true);
  });

  async function boot() {
    if (!host) {
      startDemo();
      applyPrefs({ theme: 'system' });
      return render();
    }
    try {
      update(await native('state'));
    } catch {}
    render();
  }
  boot();
})();
