"""Regenerate the catalog table in docs/providers.md from the built binary.

    python3 tools/providers_doc.py .build/release/nokey
The table sits between the two marker comments; the text around it is kept.
"""
import json
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
doc = root / "docs" / "providers.md"
catalog = json.loads(subprocess.check_output([sys.argv[1], "--catalog"]))
order = ["global", "china", "router", "coding", "local", "search", "scrape", "media", "image",
         "cloud", "server", "data", "collab"]
cap = {"quota": "余额与用量", "connection": "连接测试", "console": "本机保存"}
kind = {"oauth": "账号登录", "local": "本地运行", "server": "SSH"}


def cell(text):
    return (text or "").replace("|", "\\|")


lines = []
for group in order:
    items = [p for p in catalog if p["category"] == group]
    if not items:
        continue
    lines += ["", f"### {items[0]['group']}（{len(items)}）", "",
              "| ID | 服务 | 功能 | 变量 | API | 链接 | OMP |", "|---|---|---|---|---|---|---|"]
    for p in items:
        name = p["name"] + (f"（{p['zh']}）" if p.get("zh") and p["zh"] not in p["name"] else "")
        ability = kind.get(p["kind"]) or ("本地运行 · 密钥可选" if p["category"] == "local" else cap[p["capability"]])
        if p.get("capability") == "quota" and p.get("kind") == "key" and p["category"] != "local":
            ability += f"：{p['title']}"
        if p.get("endpoint"):
            ability += f"<br>`GET {p['endpoint']}`"
        base = p.get("base") or p.get("template") or ""
        links = [f"[文档]({p['docs']})"]
        if p.get("keys"):
            links.append(f"[管理密钥]({p['keys']})")
        if p.get("console") and p.get("console") != p.get("keys"):
            links.append(f"[控制台]({p['console']})")
        omp = ", ".join(f"`{o}`" for o in p.get("omp", []))
        if p.get("source") == "omp":
            omp += "<br>配置来自 OMP" if omp else "配置来自 OMP"
        lines.append(f"| `{p['id']}` | {cell(name)} | {ability} | `{p['env']}` | {f'`{base}`' if base else '—'} | "
                     f"{' · '.join(links)} | {omp or '—'} |")
table = "\n".join(lines).replace("``", "—")
text = doc.read_text()
start, end = "<!-- catalog:start -->", "<!-- catalog:end -->"
head, rest = text.split(start)
_, tail = rest.split(end)
doc.write_text(f"{head}{start}\n共 {len(catalog)} 项。{table}\n\n{end}{tail}")
print("wrote", len(catalog), "entries")
