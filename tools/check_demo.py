"""Optional end-to-end test for the generated demo. Uses an isolated browser."""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import sync_playwright, expect

parser = argparse.ArgumentParser()
parser.add_argument("--browser", choices=["webkit", "chromium"], default="chromium")
parser.add_argument("--executable")
parser.add_argument("--screenshots", type=Path, help="Chromium only. WebKit's screenshot helper injects a style blocked by CSP.")
args = parser.parse_args()
if args.browser == "webkit" and args.screenshots:
    parser.error("Use --browser chromium for screenshots. WebKit tests run without --screenshots.")
demo = Path(__file__).resolve().parents[1] / "dist" / "nokey.html"
# Static checks of every service mark (manifest, hashes, decoding, same-name refusals, atomic import).
subprocess.run([sys.executable, str(Path(__file__).with_name("check_brands.py"))], check=True)

# WCAG contrast for every visible text node, computed in the page. Large text
# (>= 18.66px bold or 24px) needs 3:1; everything else needs 4.5:1.
CONTRAST = """() => {
  const parse = c => { const m = c.match(/rgba?\\(([^)]+)\\)/); if (!m) return null;
    const p = m[1].split(/[ ,/]+/).filter(Boolean).map(Number); return [p[0], p[1], p[2], p[3] ?? 1]; };
  const lum = ([r, g, b]) => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
  const blend = (top, under) => { const a = top[3]; return [0, 1, 2].map(i => top[i] * a + under[i] * (1 - a)).concat(1); };
  const background = el => { const stack = []; for (let n = el; n; n = n.parentElement) {
      const c = parse(getComputedStyle(n).backgroundColor); if (c && c[3] > 0) stack.push(c); if (c && c[3] === 1) break; }
    let base = stack.length && stack[stack.length - 1][3] === 1 ? stack.pop() : [255, 255, 255, 1];
    if (!stack.length && base === undefined) base = [255, 255, 255, 1];
    while (stack.length) base = blend(stack.pop(), base); return base; };
  const failures = [];
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let t = walker.nextNode(); t; t = walker.nextNode()) {
    if (!t.textContent.trim()) continue;
    const el = t.parentElement; const box = el.getBoundingClientRect();
    if (!box.width || !box.height || el.closest('[hidden],noscript,script,style')) continue;
    const cs = getComputedStyle(el); if (cs.visibility === 'hidden' || Number(cs.opacity) < 0.95) continue;
    if (el.closest('button:disabled')) continue;
    const fg = blend(parse(cs.color), background(el)); const bg = background(el);
    const [a, b] = [lum(fg), lum(bg)].sort((x, y) => y - x); const ratio = (a + 0.05) / (b + 0.05);
    const size = parseFloat(cs.fontSize), bold = Number(cs.fontWeight) >= 700;
    const need = size >= 24 || (bold && size >= 18.66) ? 3 : 4.5;
    if (ratio < need) failures.push(`${t.textContent.trim().slice(0, 24)} ${ratio.toFixed(2)} ${size}px`);
  }
  return failures;
}"""

with sync_playwright() as playwright:
    engine = getattr(playwright, args.browser)
    browser = engine.launch(headless=True, executable_path=args.executable)
    context = browser.new_context(locale="zh-CN", viewport={"width": 1280, "height": 800})
    # Stub writes inside this isolated test context. Never use the host clipboard.
    context.add_init_script("""
        Object.defineProperty(navigator,'clipboard',{value:{
          writeText: async text => {window.copied=text;}
        }});
    """)
    external = []
    errors = []
    context.on("request", lambda req: external.append(req.url) if req.url.startswith("http") else None)
    page = context.new_page()
    page.set_default_timeout(3400)
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    page.goto(demo.as_uri())
    q = page.locator

    def button(name):
        return q('[data-do="' + name + '"]')

    def click(name):
        button(name).first.click()

    def tab(name):
        q('nav [data-id="' + name + '"]').click()

    def snap(name):
        if args.screenshots:
            args.screenshots.mkdir(exist_ok=True, parents=True)
            page.screenshot(path=str(args.screenshots / (name + ".png")), full_page=True, caret='initial')

    def copied():
        return page.evaluate("window.copied")

    def rows():
        return q("#rows .row")

    def number(handle, key):
        return int(q(f'.row[data-handle="{handle}"]').get_attribute("data-" + key))

    def menu(name, op, value=None):
        q(f'[data-do="menu"][data-id="{name}"]').first.click()
        target = f'#menu [data-do="{op}"]' + (f'[data-id="{value}"]' if value is not None else "")
        q(target).click()
        expect(q("#menu")).to_be_hidden()

    def complete_rows():
        return page.evaluate("Array.from(document.querySelectorAll('#rows .row')).filter(r=>{const b=r.getBoundingClientRect();return b.top>=0&&b.bottom<=innerHeight}).length")

    def contrast(label):
        bad = page.evaluate(CONTRAST)
        assert not bad, (label, bad)

    # First screen: brand, calm list, 6-9 complete rows at 1280x800 with the detail beside them.
    expect(page).to_have_title("nokey · 无密钥")
    expect(q(".brand")).to_have_attribute("aria-label", "nokey 无密钥，回到密钥库")
    assert q(".brand svg.wordmark path").count() == 5
    assert 64 <= page.evaluate("document.querySelector('.mast').getBoundingClientRect().height") <= 68
    assert page.evaluate("document.querySelector('link[rel=icon]').href.startsWith('data:image/svg+xml')")
    expect(rows()).to_have_count(9)
    first = [rows().nth(i).get_attribute("data-handle") for i in range(2)]
    assert first == ["kv://siliconflow/lab", "kv://opencode-go/daily"], first
    expect(q(".row.selected .label strong")).to_contain_text("硅基流动")
    assert 6 <= complete_rows() <= 9, complete_rows()
    detail = page.evaluate("(()=>{const b=document.querySelector('.detail').getBoundingClientRect();return [b.left,b.width]})()")
    assert detail[0] > 800 and 360 <= detail[1] <= 388, detail
    # Quiet by default: no per-metric columns, no drag handles shown, one primary action in the detail.
    expect(q("#rows .num")).to_have_count(0)
    assert q(".grip").evaluate_all("g => g.every(x => getComputedStyle(x).opacity === '0')")
    expect(q(".detail .btn.primary")).to_have_count(1)
    expect(q("#card-fold")).not_to_have_attribute("open", "")
    expect(q('input[type="password"]')).to_have_count(0)
    assert page.evaluate("Array.from(document.images).every(i=>i.complete && i.naturalWidth>0)")
    contrast("light")
    snap("preview")

    # OpenCode Go reports plan usage per window, never as a balance.
    q('[data-do="select"][data-id="kv://opencode-go/daily"]').click()
    expect(q(".meter")).to_have_count(3)
    expect(q(".meters")).to_contain_text("5 小时")
    expect(q(".meters")).to_contain_text("本周")
    expect(q(".meters")).to_contain_text("本账期")  # OpenCode Go resets monthly by billing period, not calendar month
    expect(q(".meters-head time")).to_have_attribute("title", re.compile("^查询时间"))  # told apart from the reset times
    expect(q(".meters")).to_contain_text("重置")
    expect(q(".row.selected .value small")).to_contain_text("套餐用量")
    expect(q(".row.selected .value b")).to_have_text("5 小时已用 30%")
    expect(q(".row.selected .value")).not_to_contain_text("余额")
    expect(q(".detail")).to_contain_text("各周期的已用比例")
    # A balance says what it is; a connection test says what it does not prove.
    q('[data-do="select"][data-id="kv://deepseek/dev"]').click()
    expect(q(".row.selected .value b")).to_have_text("¥128.40")
    expect(q(".row.selected .value small .scope")).to_have_text("账户余额")
    expect(q('.detail [data-do="probe"]')).to_have_text("查询余额")
    q('[data-do="select"][data-id="kv://siliconflow/lab"]').click()
    expect(q(".row.selected .value b")).to_have_text("测试通过")
    expect(q(".row.selected .value small .scope")).to_have_text("只读接口")  # not 「测试通过」 twice
    expect(q(".detail .receipt .fine")).to_have_text("只读接口响应正常，未测试付费调用。")
    expect(q(".detail .receipt")).not_to_contain_text("GET")  # the address stays in the button's tooltip
    expect(q('.detail [data-do="probe"]')).to_have_attribute("title", re.compile("GET https://api.siliconflow.cn/v1/models"))
    expect(q('.detail [data-do="probe"]')).to_have_text("测试连接")
    q('[data-do="select"][data-id="kv://cloudflare/edge"]').click()
    expect(q(".row.selected .value b")).to_have_text("未测试")
    q('[data-do="select"][data-id="kv://openrouter/playground"]').click()
    expect(q(".row.selected .value b")).to_have_text("剩余 $18.42 / $25.00", use_inner_text=True)
    expect(q(".detail .receipt b")).to_have_text("剩余 $18.42 / $25.00")
    expect(q(".detail .receipt")).to_contain_text("密钥限额 · ")  # the value once, then what it is
    expect(q(".row.selected .value small .scope")).to_have_text("密钥限额")
    q('[data-do="select"][data-id="kv://tavily/search"]').click()
    expect(q(".row.selected .value b")).to_have_text("已用 128 / 1,000 积分", use_inner_text=True)
    body = page.evaluate("document.body.innerText")
    for word in ("仅连通", "直接查额度", "连接正常", "限流", "额度", "人工", "业务"):
        assert word not in body, word
    q('[data-do="select"][data-id="kv://opencode-go/daily"]').click()

    menu("more", "batch")
    expect(q(".batch-list>div")).to_have_count(5)
    click("close")

    # The card carries no secret, account id, SSH data or local counts.
    q('[data-do="select"][data-id="kv://deepseek/dev"]').click()
    human = number("kv://deepseek/dev", "human")
    click("copy-card")
    assert "kv://deepseek/dev" in copied() and "DEEPSEEK_API_KEY" in copied()
    assert "128.40" not in copied()
    assert number("kv://deepseek/dev", "human") == human + 1
    q("#card-fold summary").click()
    expect(q(".fields")).to_contain_text("DEEPSEEK_API_KEY")
    # Long values stay on one line in the short preview; the full text is in the title.
    assert q(".fields dd").evaluate_all("d => d.every(x => getComputedStyle(x).whiteSpace === 'nowrap' && x.title === x.textContent)")
    expect(q(".assure")).to_have_text("不含密钥和本机统计")
    q("#share").check()
    expect(q(".assure")).to_have_text("已附检查结果，不含密钥")
    click("preview")
    expect(q("dialog pre")).to_contain_text("128.40")
    preview = q("dialog pre").text_content()
    assert "账户余额 ¥128.40" in preview  # a shared result names what it measured
    assert "复制" not in preview.split("请按文档")[0] and "自填" not in preview
    snap("sharing")
    page.keyboard.press("Escape")
    q('[data-do="select"][data-id="kv://openrouter/playground"]').click()
    expect(q("#card-fold")).to_have_attribute("open", "")  # the disclosure state is remembered
    assert not q("#share").is_checked()
    before = number("kv://openrouter/playground", "human")
    click("copy-ref")
    assert copied() == "kv://openrouter/playground"
    assert number("kv://openrouter/playground", "human") == before + 1
    # Browsing and previews never count.
    click("preview")
    page.keyboard.press("Escape")
    assert number("kv://openrouter/playground", "human") == before + 1
    checks = number("kv://openrouter/playground", "checks")
    click("simulate")
    expect(q(".request")).to_contain_text("https://openrouter.ai/api/v1/key")
    click("reject-demo")
    expect(q("dialog")).to_contain_text("denied")
    click("close")
    assert number("kv://openrouter/playground", "checks") == checks
    click("permit")
    expect(q(".detail .fact").nth(1)).to_contain_text("未开启")
    click("simulate")
    expect(q("dialog")).to_contain_text("请求已拒绝")
    expect(q("dialog")).to_contain_text("不会得知原因")
    click("grant-demo")
    click("approve-demo")
    result = json.loads(q("dialog pre").text_content())
    assert result["quota"]["scope"] == "key_remaining"
    assert "usage" not in json.dumps(result) and "human" not in json.dumps(result)
    click("close")
    assert number("kv://openrouter/playground", "checks") == checks + 2  # one App check plus the approved Agent request

    # Business calls: overwrite today's total; 0 clears it.
    q('[data-do="select"][data-id="kv://anthropic/studio"]').click()
    click("usage")
    q("#business").fill("120")
    click("save-business")
    assert number("kv://anthropic/studio", "business") == 120
    q("#business").fill("45")
    click("save-business")
    assert number("kv://anthropic/studio", "business") == 45
    q("#business").fill("0")
    click("save-business")
    assert number("kv://anthropic/studio", "business") == 0
    q("#business").fill("-3")
    click("save-business")
    expect(q("#snack")).to_contain_text("整数")
    # Large totals use a short form; the exact value stays in the title and the dialog.
    q("#business").fill("30000000")
    click("save-business")
    expect(q("dialog .stats")).to_contain_text("30,000,000")
    click("close")
    expect(q('.stats-line [data-stat="business"]')).to_have_text("3000万")
    menu("sort", "sort", "business")
    cell = q('.row[data-handle="kv://anthropic/studio"] .num')
    expect(cell).to_have_text("3000万")
    expect(cell).to_have_attribute("title", "自填调用 7 天：30,000,000")
    expect(q('[data-do="sort-by"][data-id="business"]')).to_contain_text("自填 · 7 天")
    expect(q("#rows .num")).to_have_count(9)  # only the metric being sorted gets a column
    for width in (320, 390):
        page.set_viewport_size({"width": width, "height": 844})
        assert page.evaluate("Array.from(document.querySelectorAll('#rows .num')).every(c => c.scrollWidth <= c.clientWidth + 1)"), width
        q('[data-do="select"][data-id="kv://anthropic/studio"]').click()
        assert page.evaluate("(() => { const s = document.querySelector('.stats-line'); return s.offsetParent && s.scrollWidth <= s.clientWidth + 1 })()"), width
        click("close-sheet")
    page.set_viewport_size({"width": 1280, "height": 800})
    menu("sort", "sort", "custom")
    q('[data-do="select"][data-id="kv://anthropic/studio"]').click()
    click("usage")
    q("#business").fill("0")
    click("save-business")
    click("close")

    # Local call ranking: platform totals from an OMP snapshot, separate from per-key counts.
    click("calls")
    expect(q("dialog .dialog-top")).to_contain_text("OMP 调用排行")
    expect(q("dialog .calls-meta .tag")).to_have_text("演示")
    expect(q("dialog .call")).to_have_count(4)
    assert q("dialog .call").evaluate_all("r => r.map(x => x.dataset.omp)") == ["siliconflow-cn", "opencode-go", "siliconflow", "deepseek"]
    assert q("dialog .call").evaluate_all("r => r.map(x => x.dataset.provider)") == ["siliconflow", "opencode-go", "siliconflow-intl", "deepseek"]
    assert q("dialog .call-num b").evaluate_all("r => r.map(x => Number(x.dataset.value))") == [13, 6, 3, 2]
    expect(q('dialog .call[data-omp="siliconflow-cn"]')).to_contain_text("含失败 2")
    expect(q('dialog .call[data-omp="deepseek"]')).to_contain_text("含失败 1")
    expect(q("dialog")).to_contain_text("另有 1 次请求")
    expect(q("dialog details")).to_contain_text("近 24 小时")
    expect(q('dialog .call[data-omp="siliconflow"]')).to_contain_text("本机未存密钥")
    expect(q('dialog .call[data-omp="siliconflow-cn"]')).to_contain_text("本机 1 把密钥")
    # The disclaimer is stated once for the whole list, not repeated per row.
    assert page.evaluate("document.querySelector('dialog').innerText.split('不分摊').length - 1") == 1
    click("calls-sort")
    assert q("dialog .call").evaluate_all("r => r.map(x => x.dataset.omp)") == ["deepseek", "siliconflow", "opencode-go", "siliconflow-cn"]
    q('[data-do="calls-filter"][data-id="saved"]').click()
    expect(q("dialog .call")).to_have_count(3)
    q('[data-do="calls-filter"][data-id="all"]').click()
    click("calls-sort")
    click("calls-clear")
    expect(q("dialog .call")).to_have_count(0)
    expect(q("dialog .steps")).to_be_visible()
    expect(q("dialog")).not_to_contain_text("0 次")
    click("copy-omp-command")
    assert copied() == '(umask 077 && omp stats --json > "$HOME/Downloads/nokey-omp-$(date +%s).json")'
    expect(q("dialog .steps")).to_be_visible()
    click("calls-import")
    expect(q("dialog .call")).to_have_count(4)
    click("calls-import")
    expect(q("dialog .call")).to_have_count(4)  # a new snapshot replaces, never adds
    assert q("dialog .call-num b").evaluate_all("r => r.map(x => Number(x.dataset.value))") == [13, 6, 3, 2]
    contrast("call ranking")
    snap("calls")
    # Long lists scroll inside the dialog body; the last row and the footer stay reachable.
    page.set_viewport_size({"width": 710, "height": 540})
    q("dialog .call").last.scroll_into_view_if_needed()
    expect(q("dialog .call").last).to_be_in_viewport()
    expect(q('dialog [data-do="calls-clear"]')).to_be_in_viewport()
    assert page.evaluate("(() => { const b = document.querySelector('.dialog-body'); const c = document.querySelector('.calls'); return c.scrollHeight <= c.clientHeight + 1 && b.scrollHeight >= b.clientHeight })()")
    page.set_viewport_size({"width": 1280, "height": 800})
    click("close")
    click("copy-card")
    assert "siliconflow-cn" not in copied() and "13" not in copied().split("kv://")[0]

    # Sorting: each metric both ways through the menu and its column header; recent; custom with keyboard and menu.
    for key in ("human", "business", "checks"):
        menu("sort", "sort", key)
        values = [int(v) for v in q(f"#rows .row").evaluate_all(f"r => r.map(x => x.dataset.{key})")]
        assert values == sorted(values, reverse=True), (key, values)
        assert [int(v) for v in q("#rows .num").evaluate_all("c => c.map(x => x.dataset.value)")] == values
        q(f'[data-do="sort-by"][data-id="{key}"]').click()
        values = [int(v) for v in q(f"#rows .row").evaluate_all(f"r => r.map(x => x.dataset.{key})")]
        assert values == sorted(values), (key, values)
    menu("sort", "sort", "recent")
    expect(q('[data-do="sort-by"][data-id="recent"]')).to_have_attribute("aria-pressed", "true")
    expect(q('[data-do="sort-by"][data-id="recent"]')).to_have_attribute("data-dir", "desc")
    expect(q('[data-do="sort-by"][data-id="recent"]')).to_contain_text("最近使用")
    stamps = page.evaluate("""Array.from(document.querySelectorAll('#rows .row')).map(r => r.querySelector('.value small time')?.title || '')""")
    assert all(t.startswith("上次复制或取用") or not t for t in stamps), stamps
    menu("sort", "days", "30")
    expect(q('[data-do="menu"][data-id="sort"]')).to_have_attribute("aria-label", "排序：最近使用，统计近 30 天")
    menu("sort", "sort", "custom")
    expect(q(".colhead")).to_have_count(0)
    q('[data-do="select"][data-id="kv://opencode-go/daily"]').click()
    q('.row.selected .pick').focus()
    page.keyboard.press("Alt+ArrowUp")
    assert rows().first.get_attribute("data-handle") == "kv://opencode-go/daily"
    menu("manage", "move-down")
    assert rows().first.get_attribute("data-handle") == "kv://siliconflow/lab"
    q('.row[data-handle="kv://tavily/search"]').hover()
    assert q('.row[data-handle="kv://tavily/search"] .grip').evaluate("g => getComputedStyle(g).opacity") == "1"
    q('.row[data-handle="kv://tavily/search"]').drag_to(q('.row[data-handle="kv://siliconflow/lab"]'), target_position={"x": 20, "y": 4})
    assert rows().first.get_attribute("data-handle") == "kv://tavily/search"
    # Menus open from the keyboard and close with Escape, returning focus.
    q('[data-do="menu"][data-id="more"]').focus()
    page.keyboard.press("Enter")
    expect(q("#menu")).to_be_visible()
    page.keyboard.press("ArrowDown")
    page.keyboard.press("Escape")
    expect(q("#menu")).to_be_hidden()
    expect(q('[data-do="menu"][data-id="more"]')).to_be_focused()

    menu("more", "filter", "quota")
    expect(rows()).to_have_count(5)
    expect(q(".toolbar .chip")).to_contain_text("余额与用量")
    menu("more", "batch")
    expect(q("dialog .dialog-top")).to_contain_text("刷新 5 项余额与用量")
    click("confirm-batch")
    expect(q("#snack")).to_contain_text("已刷新 5 项", timeout=6000)
    expect(q("#rows time").filter(has_text=re.compile("^刚刚$"))).to_have_count(5)
    # Relative times move on with the clock instead of staying at 「刚刚」.
    page.evaluate("document.querySelector('#rows time').dataset.ts = String(Math.floor(Date.now() / 1000) - 7200); window.dispatchEvent(new Event('focus'))")
    expect(q("#rows time").first).to_have_text("2 小时前")
    q('[data-do="filter"][data-id="model"]').click()
    expect(rows()).to_have_count(6)
    q('[data-do="filter"][data-id="other"]').click()
    expect(rows()).to_have_count(3)
    q('[data-do="filter"][data-id="all"]').click()

    page.keyboard.press("Control+k")
    expect(q("#search")).to_be_focused()
    q("#search").fill("claude")
    expect(rows()).to_have_count(1)
    page.keyboard.press("Enter")
    assert "ANTHROPIC_API_KEY" in copied()
    for query in ("硅基流动", "open go", "opengo"):
        q("#search").fill(query)
        expect(rows()).to_have_count(1)
    q("#search").fill("a-nonexistent-alias")
    expect(rows()).to_have_count(0)
    click("clear")

    # Add is two steps. Step 2 always shows the chosen service; Enter only adopts a single visible match.
    q('.pagehead [data-do="add"]').click()
    expect(q("dialog .stepper")).to_contain_text("第 1 步")
    expect(q("#alias")).to_have_count(0)
    q("#pick-search").fill("tavily")
    q('[data-do="pick"][data-id="tavily"]').click()
    expect(q("#new-ref")).to_contain_text("kv://tavily/")
    expect(q(".picked")).to_contain_text("Tavily")
    expect(q("dialog .does")).to_have_text("保存后可查询积分用量。")
    expect(q("dialog")).not_to_contain_text("GET")
    expect(q("dialog .info")).to_contain_text("示例别名")
    click("pick-back")
    expect(q("#pick-search")).to_be_focused()
    q("#pick-search").fill("zz-no-such-service")
    q("#pick-search").press("Enter")
    expect(q("#alias")).to_have_count(0)
    expect(q('[data-do="confirm-add"]')).to_have_count(0)
    q("#pick-search").fill("mistral")
    q("#pick-search").press("Enter")
    expect(q("#new-ref")).to_contain_text("kv://mistral/")
    click("pick-back")
    q("#pick-search").fill("")
    q('[data-do="pick-cat"][data-id="server"]').click()
    assert q(".pick-option").evaluate_all("o => o.map(x => x.dataset.id)") == ["ssh"]
    q('[data-do="pick-cat"][data-id="other"]').click()
    q('[data-do="pick"][data-id="custom"]').click()
    expect(q("#custom-docs")).to_be_visible()
    click("close")
    contrast("add closed")

    # Add: alias validation, CRUD.
    q('.pagehead [data-do="add"]').click()
    q("#pick-search").fill("deepseek")
    q('[data-do="pick"][data-id="deepseek"]').click()
    q("#alias").fill("dev")
    click("confirm-add")
    expect(q("#add-error")).to_contain_text("已有")
    q("#alias").fill("sk-synthetic-test")
    click("confirm-add")
    expect(q("#add-error")).to_contain_text("别名")
    click("pick-back")
    q("#pick-search").fill("mistral")
    q('[data-do="pick"][data-id="mistral"]').click()
    q("#alias").fill("sandbox")
    click("confirm-add")
    expect(q(".detail .ref")).to_contain_text("kv://mistral/sandbox")
    click("probe")
    expect(q(".row.selected .value small")).to_contain_text("刚刚")
    click("permit")
    menu("manage", "remove")
    click("confirm-remove")
    expect(rows()).to_have_count(9)

    # SSH: connection metadata stays out of the card; ssh command and config are local copies.
    q('.pagehead [data-do="add"]').click()
    q("#pick-search").fill("ssh")
    q('[data-do="pick"][data-id="ssh"]').click()
    q("#alias").fill("db")
    q("#ssh-host").fill("db.example.net")
    q("#ssh-user").fill("ops")
    expect(q("#ssh-identity")).to_be_hidden()  # advanced fields start folded
    q(".advanced summary").click()
    q("#ssh-identity").fill("~/.ssh/id_ed25519.pub")
    click("confirm-add")
    expect(q("#add-error")).to_contain_text("公钥")
    q("#ssh-identity").fill("~/.ssh/id_ed25519")
    q("#ssh-port").fill("2222")
    click("confirm-add")
    expect(q(".detail .ref")).to_contain_text("kv://ssh/db")
    expect(button("probe")).to_have_count(0)
    expect(button("permit")).to_have_count(0)
    click("copy-ssh")
    assert copied() == "ssh -p 2222 -i ~/.ssh/id_ed25519 ops@db.example.net"
    click("copy-config")
    assert "HostName db.example.net" in copied() and "Port 2222" in copied()
    click("copy-card")
    card = copied()
    assert "kv://ssh/db" in card and "db.example.net" not in card and "ops" not in card and "2222" not in card
    q('[data-do="select"][data-id="kv://cloudflare/edge"]').click()
    click("copy-card")
    assert "CLOUDFLARE_API_TOKEN" in copied() and "demo-account-id" not in copied()

    q('.pagehead [data-do="add"]').click()
    q('[data-do="pick-cat"][data-id="other"]').click()
    q('[data-do="pick"][data-id="custom"]').click()
    q("#alias").fill("maps")
    q("#custom-docs").fill("https://docs.example.org/test?token=demo")
    q("#custom-base").fill("https://maps.example.org")
    click("confirm-add")
    expect(q("#add-error")).to_contain_text("HTTPS")
    q("#custom-docs").fill("https://docs.example.org")
    click("confirm-add")
    expect(button("probe")).to_have_count(0)
    expect(button("permit")).to_have_count(0)
    click("copy-card")
    assert "MAPS_API_KEY" in copied() and "docs.example.org" in copied()

    # Directory: a short common list by default; global search covers everything; every category and capability is reachable.
    tab("directory")
    total = int(q(".pagehead .count").text_content())
    assert total >= 160, total
    expect(q('.dir-bar [data-do="dir-scope"][data-id="common"]')).to_have_attribute("aria-pressed", "true")
    assert 8 <= q(".dir-row").count() <= 20, q(".dir-row").count()
    assert q(".dir-row").evaluate_all("r => r.every(x => x.querySelectorAll(':scope > div:not(.more)').length <= 3)")
    expect(q(".dir-row .more")).to_have_count(0)  # API addresses and OMP details only on request
    for query, expected in (("硅基流动", "siliconflow"), ("SiliconFlow", "siliconflow-intl"), ("月之暗面", "moonshot-cn"),
                            ("kimi", "moonshot"), ("open go", "opencode-go"), ("opengo", "opencode-go"),
                            ("opencode go", "opencode-go"), ("cloudflare", "cloudflare"), ("ssh", "ssh"), ("sglang", "sglang")):
        q("#search").fill(query)
        ids = q(".dir-row").evaluate_all("rows => rows.map(r => r.dataset.provider)")
        assert expected in ids, (query, ids)
    q("#search").fill("maps")
    expect(q(".dir-row")).to_have_count(1)
    click("dir-expand")
    expect(q(".dir-row .more")).to_be_visible()
    click("copy-base")
    assert copied() == "https://maps.example.org"
    q("#search").fill("")
    q('.dir-bar [data-do="dir-scope"][data-id="all"]').click()
    expect(q(".dir-row")).to_have_count(total + 1)
    # No row repeats its own subtitle (OpenCode Go's Chinese name equals its group), and expanded rows never link the same page twice.
    assert q(".dir-row .sub-desc").evaluate_all("e => e.filter(x => { const t = x.textContent.split(' · '); return new Set(t).size !== t.length }).length") == 0
    expect(q('.dir-row[data-provider="opencode-go"] .sub-desc')).to_have_text("编程订阅")
    q("[data-do=dir-expand]").evaluate_all("b => b.forEach(x => x.click())")
    assert q(".more .links").evaluate_all("l => l.filter(x => { const h = [...x.querySelectorAll('a')].map(a => a.href); return new Set(h).size !== h.length }).length") == 0
    q("[data-do=dir-expand][aria-expanded=true]").evaluate_all("b => b.forEach(x => x.click())")
    assert q(".dir-group").count() >= 9
    # Rows stay quiet: only readable numbers and entries without an API key carry a light label.
    assert q(".dir-row .tag").evaluate_all("t => t.every(x => /^(账户余额|密钥限额|团队积分|账户积分|积分用量|字符用量|套餐用量|账号登录|本地运行|密钥可选|SSH|自定义)$/.test(x.textContent))")
    expect(q('.dir-row[data-provider="openai"] .tag')).to_have_count(0)  # a connection test is not a label
    expect(q('.dir-row[data-provider="zhipu"] .tag')).to_have_count(0)
    expect(q('.dir-row[data-provider="openrouter"] .tag')).to_have_text("密钥限额")
    expect(q('.dir-row[data-provider="tavily"] .tag')).to_have_text("积分用量")
    expect(q('.dir-row[data-provider="ollama"] .tag')).to_have_text("密钥可选")
    expect(q('.dir-row[data-provider="openai-codex"] .tag')).to_have_text("账号登录")
    assert q("#dir-cap option").evaluate_all("o => o.map(x => x.textContent)") == ["全部查询方式", "余额与用量", "连接测试", "本机保存", "登录、本地与 SSH"]
    groups = {}
    for use in ("quota", "connection", "console", "other"):
        q("#dir-cap").select_option(use)
        groups[use] = q(".dir-row").evaluate_all("r => r.map(x => x.dataset.provider)")
    assert len(groups["quota"]) == 9 and len(groups["connection"]) == 14, {k: len(v) for k, v in groups.items()}
    assert sum(len(v) for v in groups.values()) == total + 1  # every entry in exactly one group, the custom one included
    expect(q(".dir-row .tag.cap-quota")).to_have_count(0)  # the 「other」 group shows its own labels
    for no_key in ("openai-codex", "ollama", "sglang", "ssh"):
        assert no_key in groups["other"] and no_key not in groups["console"], no_key
    q("#dir-cap").select_option("quota")
    expect(q(".dir-row .tag.cap-quota")).to_have_count(9)
    q("#dir-cap").select_option("connection")
    q('.dir-row[data-provider="openai"] [data-do="dir-expand"]').click()
    expect(q('.dir-row[data-provider="openai"] .does')).to_contain_text("测试连接：只读请求 GET https://api.openai.com/v1/models，未测试付费调用")
    # One docs link per breakpoint: the row's own on desktop, the expanded one on phones.
    assert q('.dir-row[data-provider="openai"] a[data-item="docs"]').evaluate_all("a => a.filter(x => x.offsetParent).length") == 1
    page.set_viewport_size({"width": 390, "height": 844})
    assert q('.dir-row[data-provider="openai"] a[data-item="docs"]').evaluate_all("a => a.filter(x => x.offsetParent).length") == 1
    page.set_viewport_size({"width": 1280, "height": 800})
    q('.dir-row[data-provider="openai"] [data-do="dir-expand"]').click()
    # Every entry expanded at 320: long GET addresses wrap instead of widening the page.
    q("#dir-cap").select_option("all")
    scope = q('.dir-bar [data-do="dir-scope"][aria-pressed="true"]').get_attribute("data-id")
    q('.dir-bar [data-do="dir-scope"][data-id="all"]').click()
    page.set_viewport_size({"width": 320, "height": 700})
    toggle_all = """() => Array.from(document.querySelectorAll('.dir-row')).map(r => r.dataset.provider).forEach(id =>
        document.querySelector(`.dir-row[data-provider="${id}"] [data-do="dir-expand"]`).click())"""
    opened = q(".more dd.does").count()
    page.evaluate(toggle_all)
    assert q(".more dd.does").count() >= total - opened, q(".more dd.does").count()
    assert page.evaluate("Array.from(document.querySelectorAll('.more dd.does')).every(d => d.scrollWidth <= d.clientWidth + 1)")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.evaluate(toggle_all)
    expect(q(".more dd.does")).to_have_count(opened)  # each row toggled twice: back where it was
    page.set_viewport_size({"width": 1280, "height": 800})
    q(f'.dir-bar [data-do="dir-scope"][data-id="{scope}"]').click()
    q('.dir-bar [data-do="dir-scope"][data-id="common"]').click()
    q("#dir-cat").select_option("search")
    expect(q('.dir-bar [data-do="dir-scope"][data-id="all"]')).to_have_attribute("aria-pressed", "true")
    assert q(".dir-group").count() == 1 and q(".dir-row").count() >= 8
    q("#dir-cat").select_option("all")
    q('.dir-bar [data-do="dir-scope"][data-id="model"]').click()
    assert all(c in ("global", "china", "router", "coding", "local") for c in q("#dir-cat option").evaluate_all("o => o.map(x => x.value).filter(v => v !== 'all')"))
    click("dir-help")
    expect(q("dialog .dialog-top")).to_contain_text("目录说明")
    expect(q("dialog")).to_contain_text("不代表可计费")
    click("close")
    q('.dir-bar [data-do="dir-scope"][data-id="common"]').click()
    q('.dir-row[data-provider="deepseek"] [data-do="add"]').click()  # straight to the form for that service
    expect(q("#new-ref")).to_contain_text("kv://deepseek/")
    expect(q("#alias")).to_be_focused()
    click("close")
    contrast("directory")
    snap("directory")

    tab("agent")
    # Setup: one user-level command per client, the path single-quoted, nothing else on the line.
    path = "'/Applications/nokey.app/Contents/MacOS/nokey'"
    commands = {"codex": f"codex mcp add nokey -- {path} --mcp",
                "claude": f"claude mcp add --transport stdio --scope user nokey -- {path} --mcp",
                "gemini": f"gemini mcp add --scope user nokey {path} -- --mcp"}
    for client, expected in commands.items():
        q(f'[data-do="client-cmd"][data-id="{client}"]').click()
        click("copy-mcp-command")
        assert copied() == expected, copied()
        expect(q("pre.codebox.cmd")).to_have_text(expected)
    expect(q(".agent-layout .step")).to_have_count(3)  # connect, public test, optional trial
    expect(q(".agent-layout .step h2").first).to_contain_text("连接本机 MCP")
    expect(q("#config-fold")).not_to_have_attribute("open", "")  # manual config stays folded until asked for
    q("#config-fold > summary").click()
    click("copy-config-mcp")
    cmd = json.loads(copied())["mcpServers"]["nokey"]
    assert len(cmd) == 2 and cmd["args"] == ["--mcp"] and cmd["command"].endswith("/nokey.app/Contents/MacOS/nokey")
    q('[data-id="toml"]').click()
    click("copy-config-mcp")
    assert "[mcp_servers.nokey]" in copied()
    expect(q(".agent-layout .fold")).to_have_count(4)
    assert q(".agent-layout .fold:not(#config-fold)").evaluate_all("d => d.every(x => !x.open)")
    click("copy-first-test")
    assert "get_integration" in copied() and "deepseek" in copied() and "不要索取" in copied()
    expect(q(".agent-layout .step").nth(1)).to_contain_text("DEEPSEEK_API_KEY")
    q(".agent-layout .fold").filter(has_text="防止 Agent 打印密钥").locator("summary").click()
    click("copy-agent-rules")
    for word in ('test -n "${VAR:+set}"', "printenv", "不要向我索取", "set -x", "不要自动重试"):
        assert word in copied(), word
    expect(q(".agent-layout .fold").filter(has_text="防止 Agent 打印密钥")).to_contain_text("不由 nokey 控制")
    contrast("agent")
    q(".agent-layout .fold").filter(has_text="防止 Agent 打印密钥").locator("summary").click()
    q("#config-fold > summary").click()
    snap("agent")
    expect(q(".agent-layout aside h2").filter(has_text="允许 Agent 查询的引用")).to_have_count(1)
    expect(q(".agent-layout aside .card-entry")).to_contain_text("只需要接入卡")
    click("try-request")
    expect(q("#modal")).to_contain_text("演示")
    expect(q('#modal [data-do="approve-demo"]')).to_have_text("允许本次")
    click("close")

    # Dark theme keeps the same contrast floor.
    tab("vault")
    menu("appearance", "theme", "dark")
    expect(q("html")).to_have_attribute("data-theme", "dark")
    contrast("dark")
    snap("dark")
    q('.pagehead [data-do="add"]').click()
    contrast("dark dialog")
    snap("add-dialog")
    click("close")
    menu("more", "stats-help")
    expect(q("dialog")).to_contain_text("不进入接入卡和 MCP")
    for term in ("复制次数", "成功检查", "自填调用", "OMP 调用排行"):
        expect(q("dialog")).to_contain_text(term)
    expect(q("dialog")).to_contain_text("清除统计不影响密钥和顺序")
    expect(q("#snack")).to_be_hidden()
    click("clear-usage-all")
    assert q("#rows .row").evaluate_all("r => r.every(x => x.dataset.human === '0' && x.dataset.business === '0' && x.dataset.checks === '0')")
    menu("appearance", "theme", "light")

    click("about")
    expect(q("dialog")).to_contain_text("0.5.0")
    expect(q("dialog")).to_contain_text("无密钥")
    expect(q("dialog")).to_contain_text("MIT 许可")
    click("reset")
    expect(rows()).to_have_count(9)
    # Phones: header and toolbar stay compact; the detail opens as its own page with a way back.
    page.set_viewport_size({"width": 390, "height": 844})
    tab("vault")
    assert page.evaluate("document.querySelector('.toolbar').getBoundingClientRect().bottom") <= 200
    assert complete_rows() >= 5, complete_rows()
    expect(q("#detail")).to_be_hidden()
    # Phones lead with the alias that tells keys apart; the full reference stays in the title and the detail.
    expect(q('.row[data-handle="kv://siliconflow/lab"] code.short')).to_have_text("lab")
    expect(q('.row[data-handle="kv://siliconflow/lab"] code.full')).to_be_hidden()
    q('[data-do="select"][data-id="kv://deepseek/dev"]').click()
    expect(q("#detail")).to_be_visible()
    expect(q("#detail")).to_be_focused()
    expect(q('[data-do="close-sheet"]')).to_be_in_viewport()
    # Focus cannot wander behind the open detail page.
    assert page.evaluate("['.mast', '.pagehead', '.list'].every(s => document.querySelector(s).inert)")
    for _ in range(14):
        page.keyboard.press("Tab")
        assert page.evaluate("document.activeElement.closest('#detail') !== null"), "focus left the detail"
    assert page.evaluate("getComputedStyle(document.body).overflow") == "hidden"  # no double scrolling
    contrast("sheet")
    snap("sheet390")
    page.keyboard.press("Escape")
    expect(q("#detail")).to_be_hidden()
    expect(q('.row[data-handle="kv://deepseek/dev"] .pick')).to_be_focused()
    q('[data-do="select"][data-id="kv://deepseek/dev"]').click()
    click("close-sheet")
    expect(q("#detail")).to_be_hidden()
    q('[data-do="select"][data-id="kv://deepseek/dev"]').click()
    page.set_viewport_size({"width": 1280, "height": 800})  # widening leaves the full-page detail
    expect(q("#detail")).to_be_visible()
    expect(q(".sheet-top")).to_be_hidden()
    expect(q("body")).not_to_have_class(re.compile("sheet-open"))  # resize events arrive on the next frame
    expect(q(".list")).not_to_have_attribute("inert", "")
    page.set_viewport_size({"width": 390, "height": 844})
    tab("agent")
    expect(q("#config-fold")).not_to_have_attribute("open", "")  # the manual config is folded; the command copies in one tap
    expect(button("copy-mcp-command")).to_be_visible()
    # On phones the guide comes first; the grants list never pushes it down.
    assert page.evaluate("document.querySelector('.agent-layout section').getBoundingClientRect().top < document.querySelector('.agent-layout aside').getBoundingClientRect().top")
    for width in (320, 360):
        page.set_viewport_size({"width": width, "height": 700})
        assert page.evaluate("document.documentElement.scrollWidth<=window.innerWidth"), width
        expect(q(".client-seg button")).to_have_text(["Codex", "Claude", "Gemini"], use_inner_text=True)
    page.set_viewport_size({"width": 1280, "height": 800})
    tab("vault")

    # Menus stay inside small windows and scroll internally; the last item is reachable by keyboard.
    menu("sort", "sort", "human")
    for w, h in ((320, 480), (640, 360), (710, 540), (920, 540)):
        page.set_viewport_size({"width": w, "height": h})
        # Narrow headers move the appearance choice to the personal page (checked below).
        for name in ("sort", "more") + (("appearance",) if w > 640 else ()):
            q(f'[data-do="menu"][data-id="{name}"]').first.click()
            box = page.evaluate("(() => { const b = document.querySelector('#menu').getBoundingClientRect(); return [b.top, b.bottom, b.left, b.right] })()")
            assert box[0] >= 7 and box[1] <= h - 7 and box[2] >= 7 and box[3] <= w - 7, (w, h, name, box)
            page.keyboard.press("ArrowUp")  # wraps to the last item
            expect(q("#menu :is(button:not(:disabled), a)").last).to_be_focused()
            expect(q("#menu :is(button:not(:disabled), a)").last).to_be_in_viewport()
            page.keyboard.press("Escape")
            expect(q("#menu")).to_be_hidden()
    page.set_viewport_size({"width": 1280, "height": 800})
    menu("sort", "sort", "custom")

    for section in ("vault", "directory", "agent"):
        tab(section)
        for width in [320, 375, 390, 680, 710, 768, 880, 960, 1024, 1200, 1440, 1728]:
            page.set_viewport_size({"width": width, "height": 890})
            assert page.evaluate("document.documentElement.scrollWidth<=window.innerWidth"), (section, width)
            assert page.evaluate("Array.from(document.querySelectorAll('.btn, .text-btn, #tabs button')).every(b => !b.offsetParent || b.scrollWidth <= b.clientWidth + 1)"), (section, width)
            if width in (390, 1440):
                snap(section + str(width))
    page.set_viewport_size({"width": 1280, "height": 800})
    # Native bridge contract, with a stubbed message handler (no app, no vault).
    native = context.new_page()
    native.add_init_script("""
      window.sent = [];
      const rows = [
        {handle:'kv://siliconflow/lab', allowed:false, stored:true, rank:0, usage:{days:{}}},
        {handle:'kv://custom/maps', allowed:false, stored:true, rank:1,
         bookmark:{env:'MAPS_API_KEY', docs:'https://docs.example.org', base:'https://maps.example.org'}},
      ];
      window.webkit = {messageHandlers: {nokey: {postMessage: async message => {
        window.sent.push(message);
        if (message.op === 'copy') return {copied: true};
        if (message.op === 'browse') return {};
        if (message.op === 'calls-import') {
          window.imports = (window.imports || 0) + 1;
          if (window.imports === 1) return {error: 'cancelled'};
          if (window.imports === 2 || window.imports === 5) return {error: 'invalidSnapshot'};
          window.calls = {rows: [{omp:'siliconflow-cn', provider:'siliconflow', requests:13, successful:11, failed:2},
                                 {omp:'deepseek', provider:'deepseek', requests:2, successful:1, failed:1}], ignored: 1, imported: 1797000000};
        }
        if (message.op === 'calls-clear') window.calls = null;
        if (message.op === 'state' && window.locked) return {locked:true, exists:true, rows:[], calls:null};
        return {locked:false, exists:true, rows, calls: window.calls || null, prefs:{theme:'light', sort:'custom'}, binary:'/Applications/nokey.app/Contents/MacOS/nokey'};
      }}}};
    """)
    native.on("pageerror", lambda error: errors.append(str(error)))
    native.goto(demo.as_uri())
    n = native.locator
    expect(n("#rows .row")).to_have_count(2)
    n('.detail [data-do="browse"][data-item="docs"]').click()
    n('nav [data-id="directory"]').click()
    n("#search").fill("maps")
    n('.dir-row [data-do="browse"][data-item="docs"]').click()
    n('nav [data-id="vault"]').click()
    n('[data-do="copy-card"]').first.click()
    n('[data-do="copy-ref"]').first.click()
    n('[data-do="calls"]').click()
    expect(n("dialog .steps")).to_be_visible()
    n('[data-do="calls-import"]').click()  # cancelled in the native panel: no change, no warning
    expect(n("dialog .steps")).to_be_visible()
    expect(n("#snack")).to_be_hidden()
    n('[data-do="calls-import"]').click()  # rejected file: message inside the dialog
    expect(n("dialog [role=alert]")).to_contain_text("无法读取快照")
    expect(n("dialog .call")).to_have_count(0)
    n('[data-do="calls-import"]').click()
    expect(n("dialog .call")).to_have_count(2)
    expect(n("dialog .calls-meta")).to_contain_text("已识别 15 次请求，含失败 3 次")
    n('[data-do="calls-import"]').click()
    expect(n("dialog .call")).to_have_count(2)
    expect(n('dialog .call[data-omp="siliconflow-cn"]')).to_contain_text("本机 1 把密钥")
    n('[data-do="calls-import"]').click()  # a later bad file keeps the previous snapshot and the vault
    expect(n("dialog [role=alert]")).to_contain_text("上一份数据不受影响")
    expect(n("dialog .call")).to_have_count(2)
    expect(n("#rows .row")).to_have_count(2)
    n('[data-do="calls-clear"]').click()
    expect(n("dialog .steps")).to_be_visible()
    n('[data-do="calls-import"]').click()
    expect(n("dialog .call")).to_have_count(2)
    n('[data-do="close"]').first.click()
    sent = native.evaluate("window.sent")
    browse = [m for m in sent if m["op"] == "browse"]
    assert browse == [{"op": "browse", "provider": "siliconflow", "item": "docs"},
                      {"op": "browse", "provider": "kv://custom/maps", "item": "docs"}], browse
    copies = [(m["op"], m.get("handle"), m.get("kind")) for m in sent if m["op"] == "copy"]
    assert copies == [("copy", "kv://siliconflow/lab", "card"), ("copy", "kv://siliconflow/lab", "ref")], copies
    assert {m["op"] for m in sent} <= {"state", "browse", "copy", "calls-import", "calls-clear"}, sent
    assert all(set(m) == {"op"} for m in sent if m["op"].startswith("calls")), sent  # no paths or data from the page
    n('[data-do="calls"]').click()
    expect(n("dialog .call")).to_have_count(2)
    native.evaluate("window.locked = true; window.dispatchEvent(new Event('nokey-lock'))")
    expect(n("#rows .row")).to_have_count(0)
    expect(n("dialog")).to_be_hidden()
    assert native.evaluate("document.body.innerText").find("siliconflow-cn") < 0
    expect(n("#snack")).to_be_hidden()
    expect(n('[data-do="unlock"]')).to_be_visible()
    # In the app, the demo always offers a one-click way back to the local vault, also in narrow windows.
    n('[data-do="demo"]').click()
    native.set_viewport_size({"width": 710, "height": 540})
    expect(n('.utilities [data-do="exit-demo"]')).to_be_visible()
    expect(n('.utilities [data-do="exit-demo"]')).to_have_text("退出演示")
    n('.utilities [data-do="exit-demo"]').click()
    expect(n('[data-do="unlock"]')).to_be_visible()
    expect(n('[data-do="exit-demo"]')).to_have_count(0)
    native.close()

    # Lock screen, Touch ID entry, personal page and late replies, with a stubbed native bridge.
    # The page never sees a passphrase, a key or biometric data; nothing prompts on its own.
    lk = context.new_page()
    lk.add_init_script("""
      window.sent = [];
      window.S = {locked: true, exists: true, touchid: 'on', reason: 'idle', idle: 300, away: 60};
      const rows = [{handle:'kv://siliconflow/lab', allowed:false, stored:true, rank:0, usage:{days:{}}},
                    {handle:'kv://deepseek/secret-alias', allowed:false, stored:true, rank:1, usage:{days:{}}}];
      const reply = () => S.locked
        ? {locked:true, exists:S.exists, rows:[], calls:null, touchid:S.touchid, reason:S.reason, prefs:{theme:'light', sort:'custom', idle:S.idle, away:S.away}}
        : {locked:false, exists:true, rows, calls:null, touchid:S.touchid, reason:'', prefs:{theme:'light', sort:'custom', idle:S.idle, away:S.away}};
      const held = () => new Promise(r => (window.release = r));
      window.webkit = {messageHandlers: {nokey: {postMessage: async m => {
        window.sent.push(m);
        if (m.op === 'unlock') {
          if (window.unlockError) return {error: window.unlockError};
          S.locked = false; return reply();
        }
        if (m.op === 'lock') {
          S.locked = true; S.reason = 'manual';
          setTimeout(() => window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'manual'})));
          return {};
        }
        if (m.op === 'prefs') {
          if (S.locked && ('idle' in m || 'away' in m)) return {error: 'locked'};
          if ('idle' in m) S.idle = m.idle;
          if ('away' in m) S.away = m.away;
          return {prefs: reply().prefs};
        }
        if (m.op === 'touchid-enable') { S.touchid = 'on'; return reply(); }
        if (m.op === 'touchid-disable') { S.touchid = 'off'; return reply(); }
        if (m.op === 'copy' && window.holdCopy) { const r = await held(); return r; }
        if (m.op === 'calls-import' && window.holdImport) { const r = await held(); return r; }
        if (m.op === 'copy') return {copied: true};
        return reply();
      }}}};
    """)
    lk.on("pageerror", lambda error: errors.append(str(error)))
    lk.goto(demo.as_uri())
    k = lk.locator
    sent_ops = lambda: [m["op"] for m in lk.evaluate("window.sent")]

    def portal_hides_everything():
        expect(k(".portal")).to_be_visible()
        expect(k('#tabs [data-do="page"]')).to_have_count(0)
        expect(k('[data-id="agent"], [data-id="me"], .lock-btn, #search, #rows .row, dialog[open]')).to_have_count(0)
        body = lk.evaluate("document.body.innerText")
        assert "secret-alias" not in body and "siliconflow/lab" not in body and "/Applications" not in body, body
        assert "secret-alias" not in lk.evaluate("document.body.innerHTML")  # no hidden DOM either

    # Touch ID bound: the primary button uses it, the passphrase stays one click away, no auto prompt.
    portal_hides_everything()
    expect(k(".portal h1")).to_have_text("解锁 nokey")
    expect(k(".portal .why")).to_have_text("闲置 5 分钟后已锁定")
    expect(k(".portal-actions .btn")).to_have_text(["用 Touch ID 解锁", "输入口令"])
    expect(k('.portal-actions [data-id="touchid"]')).not_to_be_focused()  # no ring and no sheet on load
    assert "unlock" not in sent_ops()
    assert k("input[type=password]").count() == 0
    lk.evaluate("window.unlockError = 'cancelled'")
    lk.keyboard.press("Enter")  # Enter starts it, nothing else
    lk.wait_for_function("window.sent.some(m => m.op === 'unlock')")
    assert [m for m in lk.evaluate("window.sent") if m["op"] == "unlock"] == [{"op": "unlock", "method": "touchid"}]
    expect(k(".portal")).to_be_visible()
    expect(k(".portal .note")).to_have_count(0)  # cancelling is not an error
    lk.evaluate("window.unlockError = 'touchIDFailed'")
    k('.portal-actions [data-id="touchid"]').click()
    expect(k(".portal .note")).to_contain_text("Touch ID 未能确认")
    expect(k('.portal-actions [data-id="password"]')).to_be_visible()
    # Invalid, unavailable or missing bindings go straight to the passphrase; a new Mac creates a vault.
    for touchid, exists, buttons, note in (
        ("invalid", True, ["输入口令"], "已失效"),
        ("paused", True, ["输入口令"], "暂时不可用"),
        ("unavailable", True, ["输入口令"], None),
        ("off", False, ["创建密钥库"], None),
    ):
        lk.evaluate(f"S.touchid = '{touchid}'; S.exists = {str(exists).lower()}; window.unlockError = 'cancelled'")
        k('.portal-actions .btn').first.click()
        expect(k(".portal-actions .btn")).to_have_text(buttons)
        if note:
            expect(k(".portal .note")).to_contain_text(note)
        else:
            expect(k(".portal .note")).to_have_count(0)
    expect(k(".portal h1")).to_have_text("在这台 Mac 上创建密钥库")
    lk.evaluate("S.exists = true; S.touchid = 'on'")
    # Public directory without unlocking, and back; ⌘K also opens it. The real lock stays.
    k('.portal [data-do="peek"]').click()
    expect(k(".dir-row").first).to_be_visible()
    expect(k(".peek-back")).to_have_text("已锁定 · 返回")
    expect(k('#tabs [data-do="page"], .lock-btn, [data-id="me"]')).to_have_count(0)
    k(".peek-back").click()
    portal_hides_everything()
    lk.keyboard.press("Meta+k")
    expect(k(".dir-row").first).to_be_visible()
    k(".peek-back").click()
    # Unlock with the passphrase (the native prompt is stubbed): header gets lock and personal page.
    lk.evaluate("window.unlockError = null")
    k('.portal-actions [data-id="password"]').click()
    expect(k("#rows .row")).to_have_count(2)
    assert [m for m in lk.evaluate("window.sent") if m["op"] == "unlock"][-1] == {"op": "unlock", "method": "password"}
    expect(k(".lock-btn")).to_be_visible()
    expect(k(".lock-btn")).to_have_attribute("title", "立即锁定（⌘L）")
    lk.set_viewport_size({"width": 320, "height": 640})  # the app's own header at its narrowest
    for sel in ('#tabs [data-id="agent"]', '.utilities [data-id="me"]', ".lock-btn"):
        b = lk.locator(sel).bounding_box()
        assert b and b["x"] >= 0 and b["x"] + b["width"] <= 320, (sel, b)
    lk.set_viewport_size({"width": 1280, "height": 800})
    k('.utilities [data-id="me"]').click()
    expect(k(".pagehead h1")).to_have_text("个人与安全")
    expect(k(".me-id h2")).to_have_text("我的密钥库")
    expect(k(".me-facts")).to_contain_text("2 项")
    body = lk.evaluate("document.body.innerText")
    assert "/Users/" not in body and "@" not in body  # no user name, path or account
    expect(k(".me .state.on")).to_have_text("已开启")
    k('[data-do="lock-pref"][data-id="idle:900"]').click()
    expect(k('[data-do="lock-pref"][data-id="idle:900"]')).to_have_attribute("aria-checked", "true")
    k('[data-do="lock-pref"][data-id="away:0"]').click()
    expect(k('[data-do="lock-pref"][data-id="away:0"]')).to_have_attribute("aria-checked", "true")
    prefs = [m for m in lk.evaluate("window.sent") if m["op"] == "prefs"]
    assert prefs[-2:] == [{"op": "prefs", "idle": 900}, {"op": "prefs", "away": 0}], prefs
    k('[data-do="touchid-disable"]').click()
    expect(k('.me [data-do="touchid-enable"]')).to_have_text("开启")
    k('[data-do="touchid-enable"]').click()
    expect(k('.me [data-do="touchid-disable"]')).to_have_text("关闭")
    assert all(set(m) == {"op"} for m in lk.evaluate("window.sent") if m["op"].startswith("touchid"))  # nothing from the page
    k('[data-do="page"][data-id="vault"]').first.click()
    # A copy reply that arrives after a lock never shows the manual copy box, a toast or the rows.
    for hold, start, late in (
        ("holdCopy", '[data-do="copy-card"]', "{error: 'unexpected'}"),
        ("holdCopy", '[data-do="copy-card"]', "{copied: true}"),
        ("holdImport", '[data-do="calls"]', "{error: 'invalidSnapshot'}"),
    ):
        lk.evaluate(f"window.{hold} = true")
        k(start).first.click()
        if hold == "holdImport":
            k('[data-do="calls-import"]').click()
        lk.wait_for_function("typeof window.release === 'function'")
        if hold == "holdImport":  # a dialog is open: the lock comes from the native side (⌘L, timer, sleep)
            lk.evaluate("S.locked = true; window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'manual'}))")
        else:
            k(".lock-btn").click()
        expect(k(".portal")).to_be_visible()
        lk.evaluate(f"window.{hold} = false; const r = window.release; window.release = null; r({late})")
        lk.wait_for_timeout(120)
        portal_hides_everything()
        expect(k("#snack")).to_be_hidden()
        lk.evaluate("window.dispatchEvent(new Event('nokey-transferred')); window.dispatchEvent(new Event('nokey-transfer-cancelled'))")
        expect(k("#snack")).to_be_hidden()
        k('.portal-actions [data-id="password"]').click()
        expect(k("#rows .row")).to_have_count(2)
    # A drag begun before a lock never drops into the next session.
    expect(k('#rows .row[draggable="true"]')).to_have_count(2)
    lk.evaluate("document.querySelector('#rows .row[draggable=\"true\"]').dispatchEvent(new DragEvent('dragstart', {bubbles: true, dataTransfer: new DataTransfer()}))")
    lk.evaluate("S.locked = true; window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'manual'}))")
    portal_hides_everything()
    k('.portal-actions [data-id="password"]').click()
    expect(k("#rows .row")).to_have_count(2)
    lk.evaluate("document.querySelectorAll('#rows .row')[1].dispatchEvent(new DragEvent('drop', {bubbles: true, cancelable: true, dataTransfer: new DataTransfer()}))")
    lk.wait_for_timeout(100)
    assert "order" not in sent_ops(), sent_ops()
    # A native lock while on the personal page or Agent page returns to the lock screen with its reason.
    k('.utilities [data-id="me"]').click()
    lk.evaluate("S.locked = true; S.reason = 'away'; window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'away'}))")
    portal_hides_everything()
    expect(k(".portal .why")).to_have_text("切到其他应用后已锁定")
    # Lock timing never changes from the lock screen.
    lk.evaluate("window.lockedPrefs = window.webkit.messageHandlers.nokey.postMessage({op: 'prefs', idle: 900})")
    assert lk.evaluate("window.lockedPrefs.then(r => r.error)") == "locked"
    # The in-app demo starts from a locked vault and leaves it locked.
    k('.portal [data-do="demo"]').click()
    expect(k("#rows .row")).to_have_count(9)
    expect(k(".lock-btn")).to_have_count(0)  # 「退出演示」 is the lock here
    for width in (320, 360, 641):  # the app's demo header: tabs, personal page and exit all fit
        lk.set_viewport_size({"width": width, "height": 640})
        for sel in ('#tabs [data-id="agent"]', '.utilities [data-id="me"]', '.utilities [data-do="exit-demo"]'):
            b = lk.locator(sel).bounding_box()
            assert b and b["x"] >= 0 and b["x"] + b["width"] <= width, (width, sel, b)
    lk.set_viewport_size({"width": 1280, "height": 800})
    k('.utilities [data-do="exit-demo"]').click()
    portal_hides_everything()
    expect(k(".portal h1")).to_have_text("解锁 nokey")
    lk.close()

    # Browser demo: same lock and personal page, no Touch ID, no passphrase, a clear way back in.
    page.set_viewport_size({"width": 1280, "height": 800})
    page.goto(demo.as_uri())
    q('.utilities [data-id="me"]').click()
    expect(q(".me-id h2")).to_have_text("演示密钥库")
    expect(q('.me [data-do="touchid-enable"], .me [data-do="touchid-disable"]')).to_have_count(0)
    expect(q(".me .state.demo")).to_have_text(["仅 Mac 应用", "仅 Mac 应用"])
    expect(q('[data-do="lock-pref"]').first).to_be_disabled()
    page.set_viewport_size({"width": 320, "height": 700})
    q('.me [data-do="theme"][data-id="dark"]').click()
    assert page.evaluate("document.documentElement.dataset.theme") == "dark"
    expect(q('.me [data-do="theme"][data-id="dark"]')).to_have_attribute("aria-checked", "true")
    q('.me [data-do="theme"][data-id="light"]').click()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.set_viewport_size({"width": 1280, "height": 800})
    q(".lock-btn").click()
    expect(q(".portal h1")).to_have_text("演示已锁定")
    expect(q(".portal-actions .btn")).to_have_text(["重新进入演示"])
    expect(q('#rows .row, #tabs [data-do="page"], [data-do="unlock"]')).to_have_count(0)
    assert "openrouter/playground" not in page.evaluate("document.body.innerHTML")
    q('[data-do="reenter-demo"]').click()
    expect(q("#rows .row")).to_have_count(9)

    # Geometry: page actions share the detail column, one height per row, toolbar edges follow the rows.
    def box(sel):
        return page.locator(sel).first.bounding_box()
    for width in (1280, 960):
        page.set_viewport_size({"width": width, "height": 800})
        actions, detail = box(".pagehead .actions"), box("#detail")
        assert abs(actions["x"] - detail["x"]) <= 1 and abs(actions["x"] + actions["width"] - detail["x"] - detail["width"]) <= 1, (width, actions, detail)
        assert box(".search")["height"] == box('.pagehead [data-do="add"]')["height"] == 38, width
        assert abs(box(".toolbar .seg")["x"] - box("#rows .row .logo")["x"]) <= 1, width
    for width in (861, 710, 390, 320):
        page.set_viewport_size({"width": width, "height": 800})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        assert page.evaluate("(t => t.scrollWidth <= t.clientWidth)(document.querySelector('.toolbar'))"), width
    # Narrow headers keep all three tabs, the personal page and the lock reachable.
    for width in (320, 360, 641, 700):
        page.set_viewport_size({"width": width, "height": 700})
        for sel in ('#tabs [data-id="vault"]', '#tabs [data-id="directory"]', '#tabs [data-id="agent"]', '.utilities [data-id="me"]', ".lock-btn"):
            b = box(sel)
            assert b and b["x"] >= 0 and b["x"] + b["width"] <= width, (width, sel, b)
        assert page.evaluate("(t => t.scrollWidth <= t.clientWidth)(document.querySelector('#tabs'))"), width
    expect(q(".demo-strip")).to_be_hidden()
    page.set_viewport_size({"width": 320, "height": 700})
    expect(q(".demo-strip")).to_be_visible()  # the demo stays named when the badge has no room
    q('#tabs [data-id="agent"]').click()
    expect(q('#tabs [data-id="agent"]')).to_have_attribute("aria-current", "page")
    q('#tabs [data-id="vault"]').click()
    # IME: Enter picks a candidate and Esc cancels the composition; neither copies nor clears.
    page.set_viewport_size({"width": 1280, "height": 800})
    q('[data-do="select"][data-id="kv://openrouter/playground"]').click()
    q("#search").fill("open")
    page.evaluate("window.copied = undefined")
    for key in ("Enter", "Escape"):
        page.evaluate(f"document.querySelector('#search').dispatchEvent(new KeyboardEvent('keydown', {{key: '{key}', isComposing: true, bubbles: true, cancelable: true}}))")
    page.wait_for_timeout(100)
    assert page.evaluate("window.copied") is None
    expect(q("#search")).to_have_value("open")
    q(".search .clear").click()
    # Search: the ⌘K hint gives way to a clear button once there is text.
    page.set_viewport_size({"width": 1280, "height": 800})
    expect(q(".search kbd")).to_be_visible()
    expect(q(".search .clear")).to_be_hidden()
    q("#search").fill("deep")
    expect(q(".search kbd")).to_be_hidden()
    q(".search .clear").click()
    expect(q("#search")).to_have_value("")
    expect(q("#search")).to_be_focused()
    expect(q("#rows .row")).to_have_count(9)
    # Directory filters keep two rows on a phone.
    page.set_viewport_size({"width": 390, "height": 800})
    q('#tabs [data-id="directory"]').click()
    tops = page.evaluate("[...document.querySelectorAll('.dir-bar > *')].filter(e => e.offsetParent).map(e => Math.round(e.getBoundingClientRect().top))")
    assert len(set(tops)) == 2, tops
    page.set_viewport_size({"width": 1280, "height": 800})
    q('#tabs [data-id="vault"]').click()

    # Results, errors, sharing and key replacement against a stubbed native bridge. Synthetic values only.
    st = context.new_page()
    st.add_init_script("""
      const T = () => Math.floor(Date.now() / 1000);
      window.items = [['deepseek','dev'], ['openrouter','team'], ['tavily','search'], ['elevenlabs','voice'], ['firecrawl','crawl'],
        ['opencode-go','daily'], ['siliconflow','lab'], ['moonshot-cn','kimi'], ['zhipu','glm']]
        .map(([p, a], i) => ({handle: `kv://${p}/${a}`, allowed: p === 'elevenlabs', stored: true, rank: i, usage: {days: {}}}));
      window.receipts = {
        'kv://deepseek/dev': {scope: 'account_balance', values: [{unit: 'CNY', value: '0.00'}], available: false},
        'kv://openrouter/team': {scope: 'no_key_limit', values: []},
        'kv://tavily/search': {scope: 'key_used', values: [{unit: 'credits', value: '320', limit: null}]},
        'kv://elevenlabs/voice': {scope: 'characters_used', values: [{unit: 'characters', value: '12400', limit: '100000'}]},
        'kv://firecrawl/crawl': {scope: 'team_remaining', values: [{unit: 'credits', value: '1200'}]},
        'kv://opencode-go/daily': {scope: 'plan_usage', available: false, values: [
          {unit: 'percent', value: '40', limit: '100', window: 'rolling', state: 'ok'},
          {unit: 'percent', value: '100', limit: '100', window: 'weekly', state: 'rate-limited', resets: T() + 86400},
          {unit: 'percent', value: '70', limit: '100', window: 'monthly', state: 'ok'}]},
        'kv://siliconflow/lab': {scope: 'connection', values: []},
        'kv://moonshot-cn/kimi': {scope: 'account_balance', values: [{unit: 'CNY', value: '49.59'}], available: true},
      };
      window.issue = {};
      window.webkit = {messageHandlers: {nokey: {postMessage: async m => {
        const reply = () => ({locked: false, exists: true, rows: structuredClone(window.items), prefs: {theme: 'light', sort: 'custom'}});
        if (m.op === 'probe') {
          const before = reply();  // a late reply carries the rows as they were when it was sent
          if (window.hold) await new Promise(r => (window.release = r));
          if (window.issue[m.handle]) return {error: window.issue[m.handle]};
          return {...before, receipt: {...structuredClone(window.receipts[m.handle]), time: T()}, counted: true};
        }
        if (m.op === 'replace') {
          if (window.cancelReplace) return {error: 'cancelled'};
          window.items.find(x => x.handle === m.handle).allowed = false;
          return reply();
        }
        if (m.op === 'remove') {
          if (window.cancelRemove) return {error: 'cancelled'};
          window.items = window.items.filter(x => x.handle !== m.handle);
          return reply();
        }
        if (m.op === 'copy') { window.copied = m.text; return {...reply(), counted: true}; }
        return reply();
      }}}};
    """)
    st.on("pageerror", lambda error: errors.append(str(error)))
    st.goto(demo.as_uri())
    t = st.locator

    def pick(handle):
        t(f'[data-do="select"][data-id="{handle}"]').click()

    def cell(handle, part="b"):
        return t(f'.row[data-handle="{handle}"] .value {part}')

    def check(handle):
        pick(handle)
        t('.detail [data-do="probe"]').click()
        expect(t('.detail [data-do="probe"]')).to_be_enabled()

    def manage(op):
        t('.detail [data-do="menu"][data-id="manage"]').click()
        t(f'#menu [data-do="{op}"]').click()

    def card():
        t('.detail [data-do="copy-card"]').click()
        st.wait_for_function("window.copied !== undefined")
        text = st.evaluate("window.copied")
        st.evaluate("window.copied = undefined")
        return text

    # Before a check: what can be read or tested; nothing to promise where there is no check.
    expect(cell("kv://deepseek/dev")).to_have_text("未查询")
    expect(cell("kv://deepseek/dev", "small")).to_have_text("账户余额")
    expect(cell("kv://siliconflow/lab")).to_have_text("未测试")
    expect(cell("kv://zhipu/glm")).to_have_text("本机保存")
    pick("kv://zhipu/glm")
    expect(t('.detail [data-do="probe"]')).to_have_count(0)
    expect(t('.detail [data-item="console"]')).to_have_count(1)  # only because Zhipu has a real console link
    # Each result names what it is, used or remaining, with the time beside it.
    for handle, main, sub in (
        ("kv://deepseek/dev", "¥0.00", "暂无可用余额"),
        ("kv://openrouter/team", "未单独设限", "密钥限额"),
        ("kv://tavily/search", "已用 320 积分", "积分用量"),
        ("kv://elevenlabs/voice", "已用 12,400 / 100,000 字符", "字符用量"),
        ("kv://firecrawl/crawl", "剩余 1,200 积分", "团队积分"),
        ("kv://opencode-go/daily", "本周已达上限", "套餐用量"),
        ("kv://siliconflow/lab", "测试通过", "只读接口"),
        ("kv://moonshot-cn/kimi", "¥49.59", "账户余额"),
    ):
        check(handle)
        expect(cell(handle)).to_have_text(main, use_inner_text=True)
        expect(cell(handle, "small :is(.scope, .issue)")).to_have_text(sub)
        expect(cell(handle, "small time")).to_have_text("刚刚")
    pick("kv://openrouter/team")
    expect(t(".detail .receipt")).to_contain_text("仍受账户余额约束")  # no limit of its own is not unlimited
    pick("kv://deepseek/dev")
    expect(t(".detail .receipt")).to_contain_text("DeepSeek 显示暂无可用于 API 调用的余额")
    pick("kv://opencode-go/daily")
    expect(t(".meters-head b")).to_have_text("本周已达上限")
    expect(t(".meter.bad")).to_have_count(1)
    expect(t(".meter.bad")).to_contain_text("重置")
    pick("kv://siliconflow/lab")
    expect(t('.detail [data-do="probe"]')).to_have_attribute("title", "只读请求：GET https://api.siliconflow.cn/v1/models")
    t("#card-fold summary").click()
    t("#share").check()
    assert "连接测试通过（只读请求，未测试付费调用）" in card()
    body = st.evaluate("document.body.innerText")
    assert "限流" not in body and "连接正常" not in body and "额度" not in body, body
    # Errors: a short state with a next step in the list, the full sentence in the detail. HTTP 429 is not a plan limit.
    st.evaluate("window.issue['kv://moonshot-cn/kimi'] = 'unauthorized'; window.issue['kv://tavily/search'] = 'rateLimited'")
    check("kv://moonshot-cn/kimi")
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("认证失败")
    expect(cell("kv://moonshot-cn/kimi", "small")).to_have_text("核对或更换密钥")
    expect(t(".detail .warn")).to_contain_text("认证失败")
    expect(t("#share")).to_be_disabled()  # a failed refresh leaves nothing to attach
    assert "49.59" not in card()
    check("kv://tavily/search")
    expect(cell("kv://tavily/search")).to_have_text("请求过多")
    expect(cell("kv://tavily/search", "small")).to_have_text("稍后再试")
    st.evaluate("window.issue['kv://tavily/search'] = 'unexpected'")
    check("kv://tavily/search")
    expect(cell("kv://tavily/search", "small")).to_have_text("查看详情")  # retrying will not help here
    expect(t('.detail .warn [data-item="console"]')).to_have_count(1)
    st.evaluate("window.issue = {}")
    check("kv://tavily/search")
    # Results older than a day suggest a refresh, in the detail and for plan usage.
    pick("kv://openrouter/team")
    expect(t(".detail .stale")).to_be_hidden()
    st.evaluate("document.querySelector('.detail .stale').dataset.since = String(Math.floor(Date.now() / 1000) - 90000); window.dispatchEvent(new Event('focus'))")
    expect(t(".detail .stale")).to_have_text(" · 建议刷新")
    # The 「recent」 sort keeps errors and service warnings in view.
    t('[data-do="menu"][data-id="sort"]').click()
    t('#menu [data-do="sort"][data-id="recent"]').click()
    expect(cell("kv://moonshot-cn/kimi", "small")).to_have_text("核对或更换密钥")
    expect(cell("kv://deepseek/dev", "small .issue")).to_have_text("暂无可用余额")
    expect(cell("kv://firecrawl/crawl", "small")).to_have_text("未使用")
    t('[data-do="menu"][data-id="sort"]').click()
    t('#menu [data-do="sort"][data-id="custom"]').click()

    # Attaching a result belongs to one entry and one result.
    pick("kv://deepseek/dev")
    t("#share").check()
    assert "账户余额 ¥0.00，暂无可用余额" in card()
    pick("kv://firecrawl/crawl")
    expect(t("#share")).not_to_be_checked()
    assert "1,200" not in card() and "结果" not in card()
    pick("kv://deepseek/dev")
    expect(t("#share")).not_to_be_checked()  # leaving and coming back does not re-attach
    t("#share").check()
    check("kv://deepseek/dev")  # a new result needs a new choice
    expect(t("#share")).not_to_be_checked()
    assert "结果" not in card()
    # Removing the selected entry moves to the next one without carrying the choice over.
    t("#share").check()
    st.evaluate("window.cancelRemove = true")
    manage("remove")
    expect(t("#share")).to_be_checked()  # cancelled: nothing changes
    st.evaluate("window.cancelRemove = false")
    manage("remove")
    expect(t('.row[data-handle="kv://deepseek/dev"]')).to_have_count(0)
    expect(t("#snack")).to_contain_text("不会撤销服务商处的密钥")
    expect(t(".row.selected")).to_have_attribute("data-handle", "kv://openrouter/team")
    expect(t("#share")).not_to_be_checked()
    assert "结果" not in card()

    # Replacing a key: cancel keeps everything; success clears the old result, error and choice, keeps counts.
    pick("kv://firecrawl/crawl")
    t("#share").check()
    copies = int(t('.row[data-handle="kv://firecrawl/crawl"]').get_attribute("data-human"))
    st.evaluate("window.cancelReplace = true")
    manage("replace")
    expect(t("#share")).to_be_checked()
    expect(cell("kv://firecrawl/crawl")).to_have_text("剩余 1,200 积分")
    st.evaluate("window.cancelReplace = false")
    manage("replace")
    expect(cell("kv://firecrawl/crawl")).to_have_text("未查询")
    expect(t("#snack")).to_contain_text("Agent 查询已关闭，统计和顺序保留")
    expect(t("#share")).not_to_be_checked()
    expect(t("#share")).to_be_disabled()
    assert "1,200" not in card()
    assert int(t('.row[data-handle="kv://firecrawl/crawl"]').get_attribute("data-human")) >= copies
    check("kv://moonshot-cn/kimi")  # recovers from the earlier error
    st.evaluate("window.issue['kv://moonshot-cn/kimi'] = 'unauthorized'")
    check("kv://moonshot-cn/kimi")
    st.evaluate("window.issue = {}")
    manage("replace")
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("未查询")  # the old key's error is gone too
    # A check that started before the replacement never lands on the new key.
    pick("kv://elevenlabs/voice")
    st.evaluate("window.hold = true")
    t('.detail [data-do="probe"]').click()
    expect(cell("kv://elevenlabs/voice")).to_have_text("查询中…")
    manage("replace")
    st.evaluate("window.hold = false; window.release()")
    st.wait_for_timeout(150)
    expect(cell("kv://elevenlabs/voice")).to_have_text("未查询")
    expect(t('.detail [data-do="permit"]')).to_have_attribute("aria-checked", "false")  # the late reply cannot reopen it
    expect(t('.detail [data-do="probe"]')).to_be_enabled()
    # Nor can it bring back an entry removed while it was on its way.
    pick("kv://tavily/search")
    st.evaluate("window.hold = true")
    t('.detail [data-do="probe"]').click()
    manage("remove")
    expect(t('.row[data-handle="kv://tavily/search"]')).to_have_count(0)
    st.evaluate("window.hold = false; window.release()")
    st.wait_for_timeout(150)
    expect(t('.row[data-handle="kv://tavily/search"]')).to_have_count(0)
    # Narrow: the result keeps its time, the scope word gives way.
    check("kv://elevenlabs/voice")
    st.set_viewport_size({"width": 320, "height": 700})
    expect(cell("kv://elevenlabs/voice", "small time")).to_be_visible()
    expect(cell("kv://elevenlabs/voice", "small .scope")).to_be_hidden()
    expect(cell("kv://elevenlabs/voice")).to_have_text("已用 12,400 字符", use_inner_text=True)  # whole value, limit in the detail
    check("kv://moonshot-cn/kimi")
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("¥49.59", use_inner_text=True)
    st.set_viewport_size({"width": 1280, "height": 800})
    st.evaluate("window.receipts['kv://moonshot-cn/kimi'] = {scope: 'account_balance', values: [{unit: 'CNY', value: '0.004'}], available: false}")
    check("kv://moonshot-cn/kimi")
    st.set_viewport_size({"width": 320, "height": 700})
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("¥0.004", use_inner_text=True)
    expect(cell("kv://moonshot-cn/kimi", "small .issue")).to_be_visible()  # the warning is words, not only a red dot
    expect(cell("kv://moonshot-cn/kimi", "small .issue")).to_have_text("余额不足")
    # Very long readings are shortened explicitly, never cut into a smaller-looking number.
    st.set_viewport_size({"width": 1280, "height": 800})
    st.evaluate("""window.receipts['kv://moonshot-cn/kimi'] = {scope: 'account_balance', available: true,
      values: [{unit: 'CNY', value: '1558391.0049'}, {unit: 'USD', value: '441584.0025'}]};
      window.receipts['kv://elevenlabs/voice'] = {scope: 'characters_used', values: [{unit: 'characters', value: '123456789', limit: '2147483647'}]}""")
    for handle in ("kv://elevenlabs/voice", "kv://moonshot-cn/kimi"):
        check(handle)
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("¥155.83万 · $44.15万", use_inner_text=True)
    expect(cell("kv://elevenlabs/voice")).to_have_text("已用 1.23亿 / 21.47亿 字符", use_inner_text=True)
    expect(cell("kv://elevenlabs/voice")).to_have_attribute("title", "已用 123,456,789 / 2,147,483,647 字符")
    pick("kv://elevenlabs/voice")
    expect(t(".detail .receipt b")).to_have_text("已用 123,456,789 / 2,147,483,647 字符")
    st.set_viewport_size({"width": 320, "height": 700})
    expect(cell("kv://elevenlabs/voice")).to_have_text("已用 1.23亿 字符", use_inner_text=True)
    expect(cell("kv://moonshot-cn/kimi")).to_have_text("2 种货币", use_inner_text=True)
    assert st.evaluate("Array.from(document.querySelectorAll('#rows .value :is(.v-full, .v-short)')).filter(e => e.offsetParent).every(e => e.scrollWidth <= e.clientWidth + 1)")  # tiny balances are not rounded away
    assert st.evaluate("document.documentElement.scrollWidth <= innerWidth")
    assert st.evaluate("Array.from(document.querySelectorAll('#rows .value b')).every(b => b.scrollWidth <= b.clientWidth + 1)")
    st.close()

    # All 105 OMP providers in one snapshot: the dialog scrolls to the last row at 710x540.
    import subprocess
    binary = Path(__file__).resolve().parents[1] / "dist/nokey.app/Contents/MacOS/nokey"
    # The catalog from the built page; when the app binary is present it must agree with it.
    bundled = json.loads(re.search(r"const \{ catalog, marks, brands, looks, glyphs, icons \} = (\{.*?\});\n", demo.read_text(), re.S).group(1))["catalog"]
    # The project's own licence travels with the page and the app, next to the third-party notices.
    page_text = demo.read_text()
    assert "MIT License" in page_text and "Copyright (c) 2026 ByteChos1n" in page_text
    assert page_text.index("nokey — project code:") < page_text.index("ISC License")
    packed = binary.parents[1] / "Resources/LICENSE"
    if binary.exists():
        assert packed.read_text() == (Path(__file__).resolve().parents[1] / "LICENSE").read_text()
    if binary.exists():
        assert json.loads(subprocess.check_output([str(binary), "--catalog"])) == bundled, "rebuild: the page is older than the app"
    owners = [(o, p["id"]) for p in bundled for o in p["omp"]]
    assert len(owners) == 105
    long_calls = {"rows": [{"omp": o, "provider": i, "requests": 1000 - k, "successful": 1000 - k, "failed": 0}
                           for k, (o, i) in enumerate(owners)], "ignored": 0, "imported": 1797000000}
    long = context.new_page()
    long.set_viewport_size({"width": 710, "height": 540})
    long.add_init_script("window.calls = " + json.dumps(long_calls) + """;
      window.webkit = {messageHandlers: {nokey: {postMessage: async m =>
        ({locked:false, exists:true, rows:[], calls:window.calls, prefs:{theme:'light', sort:'custom'}})}}};
    """)
    long.on("pageerror", lambda error: errors.append(str(error)))
    long.goto(demo.as_uri())
    long.locator('.empty [data-do="calls"]').click()
    expect(long.locator("dialog .call")).to_have_count(105)
    long.locator("dialog .call").last.scroll_into_view_if_needed()
    expect(long.locator("dialog .call").last).to_be_in_viewport()
    expect(long.locator('dialog [data-do="calls-clear"]')).to_be_in_viewport()
    long.close()

    # An unlocked but empty vault still offers the ranking.
    empty = context.new_page()
    empty.add_init_script("""
      window.webkit = {messageHandlers: {nokey: {postMessage: async m =>
        ({locked:false, exists:true, rows:[], calls:null, prefs:{theme:'dark', sort:'custom'}})}}};
    """)
    empty.on("pageerror", lambda error: errors.append(str(error)))
    empty.goto(demo.as_uri())
    empty.locator('.empty [data-do="calls"]').click()
    expect(empty.locator("dialog .steps")).to_be_visible()
    empty.close()

    # Service marks: all 164 catalog services show their own picture in both themes, never a lettermark.
    marks = context.new_page()
    marks.on("pageerror", lambda error: errors.append(str(error)))
    marks.goto(demo.as_uri())
    mk = marks.locator
    mk('#tabs [data-id="directory"]').click()
    mk('.seg [data-do="dir-scope"][data-id="all"]').click()
    expect(mk(".dir-row")).to_have_count(164)
    expect(mk(".dir-row .logo.letter")).to_have_count(0)
    expect(mk(".dir-row .logo img")).to_have_count(163)
    expect(mk('.dir-row[data-provider="ssh"] .logo.glyph')).to_have_count(1)
    VISIBLE = """async () => {
      const out = {};
      const c = document.createElement('canvas'); c.width = c.height = 32; const g = c.getContext('2d', {willReadFrequently: true});
      for (const row of document.querySelectorAll('.dir-row')) {
        const img = row.querySelector('.logo img'); if (!img) continue;
        await img.decode();
        // Inverted (mono) marks are as visible on the dark tile as the original is on white.
        const tile = getComputedStyle(img).filter !== 'none' ? 'rgb(255, 255, 255)' : getComputedStyle(img.parentElement).backgroundColor;
        const [R, G, B] = tile.match(/\d+/g).map(Number);
        g.fillStyle = tile; g.fillRect(0, 0, 32, 32);
        const r = Math.min(32 / img.naturalWidth, 32 / img.naturalHeight), w = img.naturalWidth * r, h = img.naturalHeight * r;
        g.drawImage(img, (32 - w) / 2, (32 - h) / 2, w, h);
        const d = g.getImageData(0, 0, 32, 32).data; let n = 0;
        for (let i = 0; i < d.length; i += 4) if (Math.abs(d[i] - R) + Math.abs(d[i + 1] - G) + Math.abs(d[i + 2] - B) > 60) n++;
        out[row.dataset.provider] = [n, img.naturalWidth > 0, Math.round(img.getBoundingClientRect().width)];
      }
      return out; }"""
    for theme in ("light", "dark"):
        marks.evaluate(f"document.documentElement.dataset.theme = '{theme}'")
        seen = marks.evaluate(VISIBLE)
        assert len(seen) == 163, len(seen)
        faint = {k: v for k, v in seen.items() if v[0] < 24 or not v[1] or v[2] < 20}
        assert not faint, (theme, faint)  # blank, undecodable or shrunken marks
    # Marks keep their own proportions: the drawn picture inside each box matches the file's shape.
    SHAPES = """() => [...document.querySelectorAll('.dir-row .logo img')].map(img => {
      const box = img.getBoundingClientRect(), fit = getComputedStyle(img).objectFit;
      const natural = img.naturalWidth / img.naturalHeight, scale = Math.min(box.width / img.naturalWidth, box.height / img.naturalHeight);
      const drawn = fit === 'contain' ? natural : (fit === 'fill' ? box.width / box.height : natural);
      return [img.closest('.dir-row').dataset.provider, fit, natural, drawn, box.width / box.height, scale * Math.max(img.naturalWidth, img.naturalHeight)];
    })"""
    shapes = marks.evaluate(SHAPES)
    stretched = [s for s in shapes if abs(s[3] - s[2]) > 0.02 * s[2] or (s[1] != "contain" and abs(s[4] - s[2]) > 0.02 * s[2])]
    assert not stretched, stretched
    bifrost = next(s for s in shapes if s[0] == "bifrost")
    assert bifrost[1] == "contain" and abs(bifrost[2] - 51 / 64) < 0.01, bifrost  # 88:110 artwork, not squashed square
    # Coloured brands are never inverted in dark mode; light marks get a dark tile.
    expect(mk('.dir-row[data-provider="sakana"] .logo img.mono')).to_have_count(0)
    expect(mk('.dir-row[data-provider="modal"] .logo.plate')).to_have_count(1)
    expect(mk('.dir-row[data-provider="mlx-lm"] .logo.plate img.wide')).to_have_count(1)
    expect(mk('.dir-row[data-provider="openai"] .logo img.mono')).to_have_count(1)
    marks.evaluate("document.documentElement.dataset.theme = 'light'")
    # The same marks in the add dialog, the vault list and the detail panel.
    mk('#tabs [data-id="vault"]').click()
    expect(mk("#rows .logo.letter")).to_have_count(0)
    expect(mk(".detail .logo.lg img")).to_have_count(1)
    mk('.pagehead [data-do="add"]').click()
    for query, pid in (("NanoGPT", "nanogpt"), ("SerpApi", "serpapi"), ("Pinecone", "pinecone"), ("CoreWeave", "coreweave")):
        mk("#pick-search").fill(query)
        expect(mk(f'.pick-option[data-id="{pid}"] .logo.sm img')).to_have_count(1)
    expect(mk('.pick-option[data-id="custom"] .logo.glyph')).to_have_count(1)  # user-defined services keep the plug
    marks.close()

    # SSH projects: what runs where, recorded on SSH entries. Synthetic hosts and projects only.
    pj = context.new_page()
    pj.set_default_timeout(3400)
    pj.on("pageerror", lambda error: errors.append(str(error)))
    pj.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    pj.goto(demo.as_uri())
    p = pj.locator
    pcopied = lambda: pj.evaluate("window.copied")  # noqa: E731
    web = '.row[data-handle="kv://ssh/web-prod"]'
    expect(p("#rows .row")).to_have_count(9)  # the sample list keeps its nine entries
    expect(p(f"{web} .label strong")).to_contain_text("web-prod")
    expect(p(f"{web} .proj-line")).to_have_text("云店 API（生产、测试） · 帮助中心（生产）")
    expect(p(f"{web} .value b")).to_have_text("deploy@web.example.net")  # the host stays recognisable

    def search(text):
        p("#search").fill(text)

    def shown():
        return p("#rows .row").evaluate_all("r => r.map(x => x.dataset.handle)")

    # Search: each record matches on its own; environment words select the environment, never a host name.
    for query, expected in (("云店 prod", ["kv://ssh/web-prod"]), ("云店 生产", ["kv://ssh/web-prod"]), ("prod 8081", []),
                            ("生产 8081", []), ("help-web 8080", []), ("帮助中心 测试", []), ("预生产", []),
                            ("测试 shop-api-test", ["kv://ssh/web-prod"]), ("支付回调", ["kv://ssh/web-prod"]),
                            ("web.example.net", ["kv://ssh/web-prod"]), ("8081", ["kv://ssh/web-prod"])):
        search(query)
        assert shown() == expected, (query, shown())
    search("云店 prod")
    q_hit = p(f"{web} .proj-line.hit")
    expect(q_hit).to_have_text("云店 API（生产）")  # only the matching record
    search("云店 测试")
    expect(q_hit).to_have_text("云店 API（测试）")
    search("云店 prod")
    p(f'{web} [data-do="select"]').click()
    expect(p("#detail .proj.hit")).to_have_count(1)
    expect(p("#detail .proj.hit .env")).to_have_text("生产")
    expect(p("#detail .proj.open")).to_have_count(1)  # the match opens by itself…
    p('#detail .proj.hit [data-do="project-toggle"]').click()
    expect(p("#detail .proj.open")).to_have_count(0)  # …and can be closed
    search("web-prod")
    expect(p("#detail .proj.open")).to_have_count(0)  # a host search opens nothing by itself
    search("")
    p(f'{web} [data-do="select"]').click()
    expect(p("#detail .projects-box .proj")).to_have_count(3)
    expect(p("#detail .projects-box")).to_contain_text("让 Agent 整理")
    # Copies: the plain directory only; ssh command, config and the agent card never carry a project.
    p('#detail .proj [data-do="project-toggle"]').first.click()
    p('#detail [data-do="copy-path"]').first.click()
    assert pcopied() == "/srv/shop-api", pcopied()
    for op in ("copy-ssh", "copy-config", "copy-card"):
        p(f'#detail [data-do="{op}"]').click()
        text = pcopied()
        for word in ("云店", "帮助中心", "/srv/", "shop-api", "8080", "支付"):
            assert word not in text, (op, word)
    assert pcopied().count("kv://ssh/web-prod") == 1

    # Project → places, then back to the host.
    p('.toolbar [data-do="page"][data-id="projects"]').click()
    expect(p(".pagehead h1")).to_contain_text("SSH 项目")
    expect(p(".pagehead .count")).to_have_text("2 个项目 · 3 处")
    expect(p(".pgroup")).to_have_count(2)
    expect(p(".ploc")).to_have_count(3)
    expect(p(".pgroup").nth(1).locator("h2")).to_contain_text("云店 API")
    expect(p(".pgroup").nth(1).locator(".ploc .env")).to_have_text(["生产", "测试"])
    expect(p(".pfoot")).to_contain_text("不代表当前运行状态")
    search("测试")
    expect(p(".ploc")).to_have_count(1)
    search("web-prod 生产")
    expect(p(".ploc")).to_have_count(2)
    search("nothing-here")
    expect(p(".ploc")).to_have_count(0)
    p('#workspace [data-do="clear-search"]').click()
    expect(p(".ploc")).to_have_count(3)
    p(".pgroup").nth(1).locator(".ploc").nth(1).click()
    expect(p(".detail .ref")).to_contain_text("kv://ssh/web-prod")
    opened = p("#detail .proj.open").filter(has=p(".env", has_text="测试"))
    expect(opened).to_have_count(1)
    opened.locator('[data-do="project-find"]').click()  # a name shows every place of exactly that project
    expect(p(".ploc")).to_have_count(2)
    expect(p(".pname .chip")).to_contain_text("项目：云店 API")
    expect(p("#search")).to_have_value("")
    p('.pname [data-do="project-name-clear"]').click()
    expect(p(".ploc")).to_have_count(3)
    # 「记录项目」 picks a host first.
    p('.pagehead [data-do="project-record"]').click()
    expect(p("dialog .go-host")).to_have_count(1)
    p('dialog [data-do="project-add-for"]').click()
    expect(p("dialog .picked.target")).to_contain_text("web-prod")
    p('dialog [data-do="close"]').first.click()
    p('.crumb [data-do="page"][data-id="vault"]').click()

    # Agent draft: a fixed prompt, a pasted reply, a review against what is saved.
    p(f'{web} [data-do="select"]').click()
    p('#detail [data-do="project-draft"]').click()
    expect(p("dialog .picked.target")).to_contain_text("web-prod")
    p('dialog [data-do="copy-project-prompt"]').click()
    prompt = pcopied()
    assert "JSON 数组" in prompt and "不要连接或扫描服务器" in prompt, prompt
    for word in ("web-prod", "web.example.net", "deploy", "kv://", "云店 API\",\"env\":\"test", "帮助中心"):
        assert word not in prompt, word
    expect(p("dialog")).to_be_visible()  # copying keeps the dialog open
    expect(p('dialog [data-do="draft-save"]')).to_be_disabled()
    count = lambda: pj.evaluate("document.querySelectorAll('#detail .projects-box .proj').length")  # noqa: E731
    for bad, why in (
        ('[{"name":"x","host":"db.example.net"}]', "约定之外"),
        ('[{"name":"x","note":"password=fixture-hunter2"}]', "疑似"),
        ('[{"name":"x","note":"sk-fixtureFIXTUREfixture1234"}]', "疑似"),
        ('[{"name":"x","path":"~/.ssh/id_ed25519"}]', "目录"),
        ('[{"name":"x","port":70000}]', "业务端口"),
        ('[{"name":"x"},{"name":"X"}]', "重复"),
        ('```json\n[]\n```\n```json\n[]\n```', "多个代码块"),
        ('{"name":"x"}', "JSON 数组"),
        ("not json", "不是有效的 JSON"),
        (json.dumps([{"name": f"p{i}"} for i in range(33)]), "最多 32"),
    ):
        p("#draft-input").fill(bad)
        p('dialog [data-do="draft-parse"]').click()
        expect(p("#draft-error")).to_contain_text(why)
        for secret in ("fixture-hunter2", "sk-fixture", "db.example.net", "id_ed25519"):
            assert secret not in p("#draft-error").inner_text(), (bad, secret)  # never echoed
        expect(p(".draft-review")).to_have_count(0)
        expect(p('dialog [data-do="draft-save"]')).to_be_disabled()
    p('dialog [data-do="draft-sample"]').click()
    expect(p(".draft-item")).to_have_count(3)
    expect(p(".draft-meta")).to_contain_text("新增 1 · 与已存不同 1 · 相同 1")
    expect(p("#draft-input")).to_have_count(0)  # the steps fold away while reviewing
    expect(p(".draft-item.same .draft-pick")).to_be_disabled()
    expect(p(".draft-item.conflict .draft-pick")).not_to_be_checked()  # differences are never taken silently
    expect(p(".draft-item.conflict .diff")).to_contain_text("现有「3000」→ 建议「3001」")
    assert p(".draft-item").evaluate_all("x => x.map(i => i.dataset.i)") == ["1", "2", "0"]  # unchanged records last, positions kept
    expect(p('dialog [data-do="draft-save"]')).to_have_text(re.compile("保存所选 1 项"))
    # Going back to the text drops the review: a save never uses a stale check.
    p('dialog [data-do="draft-back"]').click()
    p("#draft-input").press("End")
    p("#draft-input").type(" ")
    expect(p(".draft-review")).to_have_count(0)
    expect(p('dialog [data-do="draft-save"]')).to_be_disabled()
    p('dialog [data-do="draft-parse"]').click()
    p(".draft-item.conflict .draft-pick").check()  # ticked: take the suggestion
    expect(p('dialog [data-do="draft-save"]')).to_have_text(re.compile("保存所选 2 项"))
    p('.draft-item.new details summary').click()
    p("#d1-note").fill("运营后台：商品与订单。")  # an edit survives unticking and ticking again
    p(".draft-item.new .draft-pick").uncheck()
    p(".draft-item.new .draft-pick").check()
    expect(p("#d1-note")).to_have_value("运营后台：商品与订单。")
    p('dialog [data-do="draft-save"]').click()
    expect(p("dialog")).to_be_hidden()
    assert count() == 4, count()
    expect(p("#detail .projects-box")).to_contain_text("云店后台")
    expect(p("#detail .proj").filter(has_text="帮助中心")).to_contain_text(":3001")
    # The same reply again changes nothing and adds nothing.
    p('#detail [data-do="project-draft"]').click()
    p('dialog [data-do="draft-sample"]').click()
    expect(p(".draft-meta")).to_contain_text("与已存不同 1 · 相同 2")  # only the record edited by hand differs
    expect(p(".draft-item.conflict .diff")).to_contain_text("现有「运营后台：商品与订单。」")
    expect(p('dialog [data-do="draft-save"]')).to_be_disabled()  # nothing is taken without a tick
    p('dialog [data-do="close"]').first.click()
    assert count() == 4
    # Manual records: add, refuse a twin or a private path, edit, remove.
    p('#detail [data-do="project-add"]').click()
    p("#pj-name").fill("云店 API")
    p("#pj-env").select_option("test")
    p('dialog [data-do="project-save"]').click()
    expect(p("#pj-error")).to_contain_text("同名、同环境")
    p("#pj-name").fill("数据看板")
    p("#pj-env").select_option("dev")
    p("#pj-path").fill("/srv/../etc")
    p('dialog [data-do="project-save"]').click()
    expect(p("#pj-error")).to_contain_text("目录")
    p("#pj-path").fill("/srv/board")
    p("#pj-port").fill("9000")
    p("#pj-note").fill("周报看板\n只读数据库副本")
    p('dialog [data-do="project-save"]').click()
    expect(p("dialog")).to_be_hidden()
    assert count() == 5
    board = p("#detail .proj").filter(has_text="数据看板")
    expect(board).to_have_class(re.compile("open"))
    expect(board.locator(".note dd")).to_have_text("周报看板\n只读数据库副本")
    board.locator('[data-do="project-edit"]').click()
    p("#pj-service").fill("board-web")
    p('dialog [data-do="project-save"]').click()
    expect(board).to_contain_text("board-web")
    board.locator('[data-do="project-remove"]').click()
    expect(p("dialog")).to_contain_text("只删除这台 Mac 上的记录")
    p('dialog [data-do="project-remove-confirm"]').click()
    assert count() == 4
    # Adding an SSH entry may bring its first project; the same name on two hosts is found on both.
    p('.pagehead [data-do="add"]').click()
    p("#pick-search").fill("ssh")
    p('[data-do="pick"][data-id="ssh"]').click()
    p("#alias").fill("web-test")
    p("#ssh-host").fill("test.example.net")
    p("#ssh-user").fill("deploy")
    p("#ssh-project").fill("password=fixture-x")
    p('[data-do="confirm-add"]').click()
    expect(p("#add-error")).to_contain_text("疑似")
    p("#ssh-project").fill("云店 API")
    p('[data-do="confirm-add"]').click()
    expect(p(".detail .ref")).to_contain_text("kv://ssh/web-test")
    expect(p('.row[data-handle="kv://ssh/web-test"] .proj-line')).to_have_text("云店 API")
    # A host named like an environment is still found by its exact alias.
    p('.pagehead [data-do="add"]').click()
    p("#pick-search").fill("ssh")
    p('[data-do="pick"][data-id="ssh"]').click()
    p("#alias").fill("dev")
    p("#ssh-host").fill("dev.example.net")
    p("#ssh-user").fill("deploy")
    p('[data-do="confirm-add"]').click()
    expect(p(".detail .ref")).to_contain_text("kv://ssh/dev")
    search("dev")
    ssh_hits = [h for h in shown() if h.startswith("kv://ssh/")]
    assert ssh_hits == ["kv://ssh/dev"], shown()  # other services may match "dev" by name or alias
    assert "kv://deepseek/dev" in shown(), shown()
    search("dev 云店")
    assert shown() == [], shown()
    search("")
    p('.toolbar [data-do="page"][data-id="projects"]').click()
    search("云店 API")
    expect(p(".ploc")).to_have_count(3)
    search("云店 test.example")
    expect(p(".ploc")).to_have_count(1)
    expect(p(".ploc")).to_contain_text("未指定")
    # Layout and contrast: four widths, two themes, the page and the draft dialog.
    search("")
    for theme in ("light", "dark"):
        pj.evaluate(f"document.documentElement.dataset.theme = '{theme}'")
        for width in (320, 390, 710, 1280):
            pj.set_viewport_size({"width": width, "height": 860})
            assert pj.evaluate("document.documentElement.scrollWidth<=window.innerWidth"), (theme, width)
            assert pj.evaluate("Array.from(document.querySelectorAll('.btn, .text-btn')).every(b => !b.offsetParent || b.scrollWidth <= b.clientWidth + 1)"), (theme, width)
            bad = pj.evaluate(CONTRAST)
            assert not bad, ("projects", theme, width, bad)
        pj.set_viewport_size({"width": 390, "height": 844})
        p('.crumb [data-do="page"][data-id="vault"]').click()
        expect(p('.pagehead [data-do="page"][data-id="projects"]')).to_be_visible()  # phones: the entry sits in the header
        expect(p(".toolbar .proj-entry")).to_be_hidden()
        p(f'{web} [data-do="select"]').click()
        expect(p("#detail")).to_be_visible()
        assert pj.evaluate("document.querySelector('#detail').scrollWidth <= document.querySelector('#detail').clientWidth + 1")
        p('#detail [data-do="project-draft"]').click()
        p('dialog [data-do="draft-sample"]').click()
        assert pj.evaluate("document.documentElement.scrollWidth<=window.innerWidth")
        bad = pj.evaluate(CONTRAST)
        assert not bad, ("draft", theme, bad)
        p('dialog [data-do="close"]').first.click()
        p('[data-do="close-sheet"]').click()
        pj.set_viewport_size({"width": 1280, "height": 860})
        p('.toolbar [data-do="page"][data-id="projects"]').click()
    # Locking drops the page, the draft and the search; nothing of a project stays on screen.
    p('.crumb [data-do="page"][data-id="vault"]').click()
    p(f'{web} [data-do="select"]').click()
    p('#detail [data-do="project-draft"]').click()
    p("#draft-input").fill('[{"name":"草稿里的项目"}]')
    pj.evaluate("document.querySelector('dialog').close()")  # Esc on the dialog
    p('#detail [data-do="project-draft"]').click()
    expect(p("#draft-input")).to_have_value("")  # a closed dialog keeps no draft
    p("#draft-input").fill('[{"name":"草稿里的项目"}]')
    pj.evaluate("document.querySelector('[data-do=\"lock\"]').click()")
    expect(p("dialog")).to_be_hidden()
    body = pj.evaluate("document.body.innerText")
    for word in ("云店", "帮助中心", "草稿里的项目", "web.example.net", "/srv/"):
        assert word not in body, word
    p('[data-do="peek"]').click()  # the public directory while locked
    p("#search").fill("云店")
    expect(p(".dir-row")).to_have_count(0)
    assert pj.evaluate("!localStorage.length && !sessionStorage.length")
    pj.close()

    # The same flows against a stubbed native bridge: one dedicated op, nothing else from the page.
    pn = context.new_page()
    pn.set_default_timeout(3400)
    pn.add_init_script("""
      window.sent = [];
      window.rows = [
        {handle:'kv://siliconflow/lab', allowed:false, stored:true, rank:0, usage:{days:{}}},
        {handle:'kv://ssh/web', allowed:false, stored:false, rank:1, server:{host:'web.example.net', port:22, user:'deploy'}},
        {handle:'kv://ssh/db', allowed:false, stored:true, rank:2, server:{host:'db.example.net', port:2222, user:'ops'}},
      ];
      const reply = () => ({locked: !!window.locked, exists:true, rows: window.locked ? [] : window.rows, calls:null, prefs:{theme:'light', sort:'custom'}});
      window.webkit = {messageHandlers: {nokey: {postMessage: async m => {
        window.sent.push(JSON.parse(JSON.stringify(m)));
        if (m.op === 'copy') return {copied: true};
        if (m.op === 'projects') {
          if (window.delay) await new Promise(r => setTimeout(r, window.delay));
          if (window.refuse) return {error: window.refuse};
          const row = window.rows.find(r => r.handle === m.handle);
          row.projects = m.projects.map(p => ({...p, updated: 1797000000}));
          if (!row.projects.length) delete row.projects;
        }
        return reply();
      }}}};
    """)
    pn.on("pageerror", lambda error: errors.append(str(error)))
    pn.goto(demo.as_uri())
    m = pn.locator
    expect(m("#rows .row")).to_have_count(3)
    m('.toolbar [data-do="page"][data-id="projects"]').click()
    expect(m(".go-host")).to_have_count(2)  # no projects yet: pick a host
    expect(m(".pagehead .count")).to_have_count(0)
    m('[data-do="project-draft-for"][data-id="kv://ssh/web"]').click()
    expect(m(".format-note")).to_contain_text("nokey 0.4")  # before the first project in this vault
    gemini = '[{"name": "云店 API", "env": "production", "path": "/srv/shop", "service": "shop-api", "port": 8080, "note": "处理下单与支付回调"},\n {"name": "帮助中心", "env": "staging", "note": "文档站点"}]'
    m("#draft-input").fill(gemini)
    m('dialog [data-do="draft-parse"]').click()
    expect(m(".draft-item.new")).to_have_count(2)
    m('dialog [data-do="draft-save"]').click()
    expect(m("dialog")).to_be_hidden()
    expect(m(".pagehead .count")).to_have_text("2 个项目 · 2 处")  # the page re-renders whole: count and search appear
    expect(m("#search")).to_be_visible()
    expect(m(".ploc")).to_have_count(2)
    ops = [x for x in pn.evaluate("window.sent") if x["op"] == "projects"]
    assert len(ops) == 1 and set(ops[0]) == {"op", "handle", "projects"} and ops[0]["handle"] == "kv://ssh/web", ops
    assert ops[0]["projects"] == [
        {"name": "云店 API", "env": "prod", "path": "/srv/shop", "service": "shop-api", "port": 8080, "note": "处理下单与支付回调"},
        {"name": "帮助中心", "env": "staging", "note": "文档站点"}], ops
    copies = [x for x in pn.evaluate("window.sent") if x["op"] == "copy"]
    assert all("handle" not in x and "kind" not in x for x in copies), copies  # prompts and paths are never counted
    # A refused save stays in the dialog, says nothing of the content and changes nothing.
    m('.ploc').first.click()
    m('#detail [data-do="project-add"]').click()
    expect(m(".format-note")).to_have_count(0)
    pn.evaluate("window.refuse = 'invalidServer'")
    m("#pj-name").fill("运维面板")
    m('dialog [data-do="project-save"]').click()
    expect(m("#pj-error")).to_contain_text("没有通过本机检查")
    pn.evaluate("window.refuse = null")
    m('dialog [data-do="close"]').first.click()
    expect(m("#detail .proj")).to_have_count(2)
    # A late reply after a lock lands nowhere.
    pn.evaluate("window.delay = 400")
    m('#detail [data-do="project-add"]').click()
    m("#pj-name").fill("迟到的项目")
    m('dialog [data-do="project-save"]').click()
    pn.evaluate("window.locked = true; window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'manual'}))")
    pn.wait_for_timeout(600)
    expect(m("dialog")).to_be_hidden()
    expect(m('[data-do="unlock"]')).to_be_visible()
    assert "迟到的项目" not in pn.evaluate("document.body.innerText")
    expect(m("#snack")).to_be_hidden()
    assert {x["op"] for x in pn.evaluate("window.sent")} <= {"state", "copy", "projects"}
    pn.close()


    # Agent drafts over MCP, in the demo: simulated only. Nothing is saved without a click on save.
    ag = context.new_page()
    ag.set_default_timeout(3400)
    ag.on("pageerror", lambda error: errors.append(str(error)))
    ag.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    ag.goto(demo.as_uri())
    a = ag.locator
    web = '.row[data-handle="kv://ssh/web-prod"]'
    line = lambda: a(f"{web} .proj-line").inner_text()  # noqa: E731
    before = line()
    a('#tabs [data-id="agent"]').click()
    expect(a("#agent-note")).to_be_hidden()
    expect(a(".agent-layout .step").nth(2)).to_contain_text("网页演示只模拟")
    # Trial: only a count, shown once; no draft waits afterwards.
    a('[data-do="agent-test-start"]').click()
    expect(a(".test-on")).to_contain_text("试收中")
    a('[data-do="copy-try-draft"]').click()
    assert "propose_ssh_projects" in ag.evaluate("window.copied") and "接入测试" in ag.evaluate("window.copied")
    a('[data-do="demo-test-send"]').click()
    expect(a(".test-ok")).to_contain_text("试收成功：收到 1 项，已丢弃，没有保存")
    expect(a("#agent-note")).to_be_hidden()
    a('[data-do="agent-test-start"]').click()
    a('[data-do="agent-test-stop"]').click()
    expect(a(".test-on, .test-ok")).to_have_count(0)
    # A draft arrives: a strip, no dialog, no focus change, nothing saved.
    a('[data-do="demo-propose"]').click()
    expect(a("#agent-note")).to_contain_text("Agent 提交了 SSH 项目草稿")
    expect(a("dialog")).to_be_hidden()
    expect(a('[data-do="agent-review"]')).to_have_count(1)  # one set of buttons, in the strip
    expect(a(".agent-layout aside")).to_contain_text("在页面顶部的提示里审核或丢弃")
    a('[data-do="demo-propose"]').click()  # the slot is full: the waiting draft is not replaced
    expect(a("#snack")).to_contain_text("已有一份待审核的草稿")
    a('#tabs [data-id="vault"]').click()
    expect(a("#agent-note")).to_be_visible()
    assert line() == before
    a("#search").fill("云店")  # the strip does not disturb what is being typed
    expect(a("#search")).to_have_value("云店")
    a("#search").fill("")
    a('#agent-note [data-do="agent-review"]').click()
    expect(a("dialog.agent-draft")).to_be_visible()
    expect(a("dialog .agent-tag")).to_have_text("来自 Agent")
    expect(a("dialog .picked.target")).to_contain_text("web-prod")  # one host: chosen for you, still shown
    expect(a("#agent-note")).to_be_hidden()
    expect(a("dialog .draft-item")).to_have_count(3)
    expect(a("dialog .draft-meta")).to_contain_text("新增 1 · 与已存不同 1 · 相同 1")
    expect(a("dialog .draft-item.conflict .draft-pick")).not_to_be_checked()
    expect(a("dialog .draft-item.conflict .diff")).to_contain_text("现有「8080」→ 建议「8088」")
    expect(a('dialog [id$="-name"], dialog [id$="-env"]')).to_have_count(0)  # matched by name and environment: fixed
    expect(a('dialog .dialog-foot [data-do="close"]')).to_be_focused()
    save = a('dialog [data-do="draft-save"]')
    expect(save).to_have_text(re.compile("保存所选 1 项"))
    save.focus()
    ag.keyboard.press("Enter")  # a stray Enter never saves
    expect(a("dialog.agent-draft")).to_be_visible()
    a('dialog .dialog-foot [data-do="close"]').click()  # later: the draft keeps waiting
    expect(a("dialog")).to_be_hidden()
    expect(a("#agent-note")).to_be_visible()
    assert line() == before
    a('#agent-note [data-do="agent-review"]').click()
    a("dialog .draft-item.conflict .draft-pick").check()
    expect(save).to_have_text(re.compile("保存所选 2 项"))
    save.click()
    expect(a("dialog")).to_be_hidden()
    expect(a("#snack")).to_contain_text("已更新 2 条样例")
    expect(a("#agent-note")).to_be_hidden()
    a(f'{web} [data-do="select"]').click()
    expect(a("#detail .projects-box .proj")).to_have_count(4)  # nothing removed, one added
    expect(a("#detail .proj").filter(has_text="云店后台")).to_have_count(1)
    expect(a("#detail .proj").filter(has_text="shop-api :8088")).to_have_count(1)
    expect(a("#detail .proj").filter(has_text="shop-api-test :8081")).to_have_count(1)
    # Discarding from the strip saves nothing.
    a('#tabs [data-id="agent"]').click()
    a('[data-do="demo-propose"]').click()
    a('#agent-note [data-do="agent-reject"]').click()
    expect(a("#snack")).to_contain_text("已丢弃这份草稿，没有保存")
    expect(a("#agent-note")).to_be_hidden()
    expect(a(".agent-layout aside")).to_contain_text("暂无")
    # Two hosts: the user picks one first; there is no save button before that.
    a('#tabs [data-id="vault"]').click()
    a('.pagehead [data-do="add"]').click()
    a("#pick-search").fill("ssh")
    a('[data-do="pick"][data-id="ssh"]').click()
    a("#alias").fill("web-test")
    a("#ssh-host").fill("test.example.net")
    a("#ssh-user").fill("deploy")
    a('[data-do="confirm-add"]').click()
    a('#tabs [data-id="agent"]').click()
    a('[data-do="demo-propose"]').click()
    a('#agent-note [data-do="agent-review"]').click()
    expect(a("dialog .host-choice .pick-host")).to_have_count(2)
    expect(a('dialog [data-do="draft-save"]')).to_have_count(0)
    expect(a("dialog .draft-item")).to_have_count(0)
    a('dialog .pick-host[data-id="kv://ssh/web-test"]').click()
    expect(a("dialog .picked.target")).to_contain_text("web-test")
    expect(a("dialog .draft-meta")).to_contain_text("新增 3")
    a('dialog [data-do="agent-host-change"]').click()
    expect(a("dialog .host-choice .pick-host")).to_have_count(2)
    for theme in ("light", "dark"):
        ag.evaluate(f"document.documentElement.dataset.theme = '{theme}'")
        a('dialog .pick-host[data-id="kv://ssh/web-prod"]').click()
        for width, height in ((320, 580), (390, 844), (710, 540), (1280, 800)):
            ag.set_viewport_size({"width": width, "height": height})
            assert ag.evaluate("document.documentElement.scrollWidth<=window.innerWidth"), (theme, width)
            assert ag.evaluate("Array.from(document.querySelectorAll('dialog .btn')).every(b => b.scrollWidth <= b.clientWidth + 1)"), (theme, width)
            bad = ag.evaluate(CONTRAST)
            assert not bad, ("agent review", theme, width, bad)
        a('dialog [data-do="agent-host-change"]').click()
    ag.set_viewport_size({"width": 390, "height": 844})
    a('dialog .dialog-foot [data-do="close"]').click()
    expect(a("#agent-note .note-acts")).to_be_visible()  # both actions stay together on a phone
    assert ag.evaluate("(() => { const b = [...document.querySelectorAll('#agent-note .note-acts > *')].map(x => x.getBoundingClientRect().top); return Math.abs(b[0] - b[1]) < 12 })()")
    assert ag.evaluate("document.documentElement.scrollWidth<=window.innerWidth")
    assert not ag.evaluate(CONTRAST)
    ag.set_viewport_size({"width": 1280, "height": 800})
    # Locking drops the waiting draft and anything of it on screen.
    a('#agent-note [data-do="agent-review"]').click()
    a('dialog .pick-host[data-id="kv://ssh/web-test"]').click()
    ag.evaluate("document.querySelector('[data-do=\"lock\"]').click()")
    expect(a("dialog")).to_be_hidden()
    expect(a("#agent-note")).to_be_hidden()
    assert "云店后台" not in ag.evaluate("document.body.innerText")
    a('[data-do="reenter-demo"]').click()
    expect(a("#agent-note")).to_be_hidden()
    ag.close()

    # The same against a stubbed native bridge: content only on request, a dedicated save, fixed answers.
    an = context.new_page()
    an.set_default_timeout(3400)
    an.add_init_script("""
      window.sent = [];
      window.agent = {pending: false, channel: true};
      window.draft = {id: 'draft-1', left: 590, projects: [
        {name: '云店 API', env: 'prod', port: 8088},
        {name: '帮助中心', env: 'staging', note: '文档站点'}]};
      window.rows = [
        {handle:'kv://ssh/web', allowed:false, stored:false, rank:0, server:{host:'web.example.net', port:22, user:'deploy'},
         projects:[{name:'云店 API', env:'prod', path:'/srv/shop', port:8080, updated:1797000000}]},
        {handle:'kv://ssh/db', allowed:false, stored:true, rank:1, server:{host:'db.example.net', port:2222, user:'ops'}},
      ];
      const reply = () => ({locked: !!window.locked, exists:true, rows: window.locked ? [] : window.rows, calls:null,
        agent: window.agent, prefs:{theme:'light', sort:'custom'}, binary:"/Users/me/My App's/nokey.app/Contents/MacOS/nokey"});
      window.webkit = {messageHandlers: {nokey: {postMessage: async m => {
        window.sent.push(JSON.parse(JSON.stringify(m)));
        if (m.op === 'copy') return {copied: true};
        if (m.op === 'agent-test') window.agent = {...window.agent, test: m.on ? 120 : 0, received: undefined};
        if (m.op === 'agent-drop') window.agent = {...window.agent, pending: false};
        if (m.op === 'agent-draft') {
          if (window.failDraft) { const error = window.failDraft; window.agent.pending = false; return {error}; }
          return {...reply(), draft: window.draft};
        }
        if (m.op === 'agent-save') {
          if (window.failSave) { window.agent.pending = false; return {error: window.failSave}; }
          window.rows.find(r => r.handle === m.handle).projects = m.projects.map(p => ({...p, updated: 1797000100}));
          window.agent.pending = false;
        }
        return reply();
      }}}};
      window.arrive = change => { Object.assign(window.agent, change); window.dispatchEvent(new Event('nokey-agent')); };
    """)
    an.on("pageerror", lambda error: errors.append(str(error)))
    an.goto(demo.as_uri())
    n = an.locator
    ops = lambda name: [m for m in an.evaluate("window.sent") if m["op"] == name]  # noqa: E731
    expect(n("#rows .row")).to_have_count(2)
    n("#search").fill("web")
    n("#search").focus()
    an.evaluate("window.arrive({pending: true})")
    expect(n("#agent-note")).to_contain_text("Agent 提交了 SSH 项目草稿")
    expect(n("dialog")).to_be_hidden()  # never opens by itself
    expect(n("#search")).to_be_focused()  # focus and typed text stay where they were
    expect(n("#search")).to_have_value("web")
    assert not ops("agent-draft")  # no content was asked for yet
    assert "帮助中心" not in an.evaluate("document.body.innerText")
    n('#agent-note [data-do="agent-review"]').click()
    expect(n("dialog .host-choice .pick-host")).to_have_count(2)
    expect(n('dialog .pick-host[data-id="kv://ssh/db"]')).to_contain_text("SSH 端口 2222")
    n('dialog .pick-host[data-id="kv://ssh/web"]').click()
    expect(n("dialog .draft-meta")).to_contain_text("新增 1 · 与已存不同 1")
    expect(n("dialog .format-note")).to_have_count(0)  # this vault already holds projects
    n("dialog .draft-item.conflict .draft-pick").check()
    n('dialog [data-do="draft-save"]').click()
    expect(n("dialog")).to_be_hidden()
    expect(n("#agent-note")).to_be_hidden()
    saved = ops("agent-save")
    assert len(saved) == 1 and set(saved[0]) == {"op", "id", "handle", "projects"}, saved
    assert saved[0]["id"] == "draft-1" and saved[0]["handle"] == "kv://ssh/web"
    assert saved[0]["projects"] == [
        {"name": "云店 API", "env": "prod", "path": "/srv/shop", "port": 8088},
        {"name": "帮助中心", "env": "staging", "note": "文档站点"}], saved
    assert not ops("projects")  # an agent draft is saved through its own checked operation
    # No server yet: nothing to choose, the add form opens and the draft goes back to the strip.
    an.evaluate("window.kept = window.rows; window.rows = []; window.draft.projects = [{name: '还没有主机'}]; window.arrive({pending: true})")
    n('#agent-note [data-do="agent-review"]').click()
    expect(n("dialog .empty-note")).to_contain_text("还没有 SSH 服务器")
    expect(n('dialog [data-do="draft-save"]')).to_have_count(0)
    n('dialog .empty-note [data-do="add"]').click()
    expect(n("dialog #ssh-host")).to_be_visible()
    assert not an.evaluate("document.querySelector('#modal').classList.contains('agent-draft')")
    n('dialog [data-do="close"]').first.click()
    expect(n("#agent-note")).to_be_visible()
    n('#agent-note [data-do="agent-reject"]').click()
    expect(n("#agent-note")).to_be_hidden()
    an.evaluate("window.rows = window.kept; window.dispatchEvent(new Event('nokey-agent'))")
    expect(n('#rows .row[data-handle="kv://ssh/web"]')).to_have_count(1)
    # An expired or replaced draft is refused by native code at save time.
    an.evaluate("window.failSave = 'expired'; window.draft.projects = [{name: '迟到的项目'}]; window.arrive({pending: true})")
    n('#agent-note [data-do="agent-review"]').click()
    n('dialog .pick-host[data-id="kv://ssh/db"]').click()
    n('dialog [data-do="draft-save"]').click()
    expect(n("dialog")).to_be_hidden()
    expect(n("#snack")).to_contain_text("已过期或已处理")
    expect(n("#agent-note")).to_be_hidden()
    assert "迟到的项目" not in an.evaluate("document.body.innerText")
    an.evaluate("window.failSave = null")
    # A draft that expires while it is open closes without saving.
    an.evaluate("window.arrive({pending: true})")
    n('#agent-note [data-do="agent-review"]').click()
    expect(n("dialog.agent-draft")).to_be_visible()
    an.evaluate("window.arrive({pending: false})")
    expect(n("dialog")).to_be_hidden()
    expect(n("#snack")).to_contain_text("已过期或已处理")
    # Native found a stored secret in the draft: dropped, nothing of it shown.
    an.evaluate("window.failDraft = 'invalidServer'; window.arrive({pending: true})")
    n('#agent-note [data-do="agent-review"]').click()
    expect(n("#snack")).to_contain_text("疑似已保存的密钥")
    expect(n("dialog")).to_be_hidden()
    expect(n("#agent-note")).to_be_hidden()
    # The page checks again: an off-contract or secret-looking draft is dropped unseen.
    for bad in ('[{name: "x", host: "db.example.net"}]', '[{name: "x", note: "password=fixture-hunter2"}]'):
        dropped = len(ops("agent-drop"))
        an.evaluate(f"window.failDraft = null; window.draft.projects = {bad}; window.arrive({{pending: true}})")
        n('#agent-note [data-do="agent-review"]').click()
        expect(n("#snack")).to_contain_text("没有通过本机检查")
        expect(n("dialog")).to_be_hidden()
        assert len(ops("agent-drop")) == dropped + 1
        body = an.evaluate("document.body.innerText")
        assert "fixture-hunter2" not in body and "db.example.net" not in body.replace("ops@db.example.net", "")
    # Locked: only the fact that a draft waits. Discarding needs no unlock; setup and trial stay reachable.
    an.evaluate("window.draft.projects = [{name: '锁定时到达'}]; window.locked = true; window.agent.pending = false; window.dispatchEvent(new CustomEvent('nokey-lock', {detail: 'manual'}))")
    expect(n('[data-do="unlock"]')).to_be_visible()
    expect(n(".agent-wait")).to_have_count(0)
    an.evaluate("window.arrive({pending: true})")
    expect(n(".agent-wait")).to_contain_text("有一份 Agent 提交的项目草稿，解锁后审核")
    expect(n("#agent-note")).to_be_hidden()
    assert "锁定时到达" not in an.evaluate("document.body.innerText")
    asked = len(ops("agent-draft"))
    n('.agent-wait [data-do="agent-reject"]').click()
    expect(n(".agent-wait")).to_have_count(0)
    assert len(ops("agent-draft")) == asked
    n('[data-do="peek-agent"]').click()
    expect(n(".pagehead h1")).to_contain_text("Agent 接入")
    expect(n("#tabs .peek-back")).to_be_visible()
    expect(n(".agent-layout aside")).to_contain_text("解锁后可查看")
    assert "web.example.net" not in an.evaluate("document.body.innerText")
    n('[data-do="copy-mcp-command"]').click()
    command = ops("copy")[-1]
    assert set(command) == {"op", "text"}, command
    assert command["text"] == "codex mcp add nokey -- '/Users/me/My App'\\''s/nokey.app/Contents/MacOS/nokey' --mcp", command
    n('[data-do="agent-test-start"]').click()
    assert ops("agent-test")[-1] == {"op": "agent-test", "on": True}
    expect(n(".test-on")).to_contain_text("试收中")
    an.evaluate("window.arrive({test: 0, received: 2})")
    expect(n(".test-ok")).to_contain_text("试收成功：收到 2 项，已丢弃，没有保存")
    expect(n("#agent-note")).to_be_hidden()
    an.evaluate("window.arrive({channel: false, received: undefined})")
    expect(n(".agent-layout .step").nth(2)).to_contain_text("本机通道没有启动")
    n("#tabs .peek-back").click()
    expect(n('[data-do="unlock"]')).to_be_visible()
    assert {m["op"] for m in an.evaluate("window.sent")} <= {"state", "copy", "agent-draft", "agent-save", "agent-drop", "agent-test"}
    an.close()

    assert not external, external
    assert not errors, errors
    assert page.evaluate("!localStorage.length && !sessionStorage.length")
    print(args.browser, "OK — brand, first screen, result wording for balances, limits, credits, characters, plan windows and connection tests, errors and next steps, sharing bound to one result, key replacement and in-flight checks, card privacy, stats, menus, sorting, order, grants, two-step add, CRUD, SSH, directory groups, labels and docs links, MCP config, contrast in two themes, phone detail page and focus, OMP call ranking, large numbers, native bridge contract and demo exit, lock screen and Touch ID entry, personal page, late replies after lock, demo lock, column alignment, 164 service marks in two themes, SSH projects (search, places, agent draft review and refusals, manual edits, copies, locking, native op), agent setup (three client commands, public test, trial, rules) and MCP drafts (strip, host choice, review, later, discard, expiry, lock, native ops), 36 layouts, zero HTTP requests")
    browser.close()
