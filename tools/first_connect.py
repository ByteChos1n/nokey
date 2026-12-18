#!/usr/bin/env python3
"""First-connection check for nokey's MCP server. Python standard library only, no model needed.

    python3 tools/first_connect.py                 # public self-check, opens no vault
    python3 tools/first_connect.py --try-draft     # also sends one fixed, fictional project draft

The default run only asks for public catalog data (get_integration for deepseek). It needs no
passphrase, no key and no network, and it never reaches the nokey app.

--try-draft additionally hands ONE fixed, made-up project to the nokey app that is open on this Mac.
Nothing is saved by this script: in nokey, either start 「试收项目草稿」 on the Agent page first
(the draft is then only counted and dropped), or discard the draft when it shows up. The draft is
hard-coded below; this script takes no project text, host or credential from you.

Output is limited to fixed, expected values (a version number, known tool names, the public DeepSeek
variable name and documentation address); an unexpected reply is reported as such and never printed.
Exit status: 0 passed, 1 public check failed, 2 program not found, 3 public check passed but the
draft was not delivered.
"""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CANDIDATES = [ROOT / "dist/nokey.app/Contents/MacOS/nokey", Path("/Applications/nokey.app/Contents/MacOS/nokey")]
# The only draft this script can send. Fictional on purpose.
TRIAL = [{"name": "接入测试", "env": "test", "note": "nokey 首次接入试收，可直接丢弃。"}]


def talk(binary, calls):
    """One short session over stdio: initialize, then the given tool calls."""
    requests = [
        {"id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-11-25", "capabilities": {},
            "clientInfo": {"name": "nokey-first-connect", "version": "1"}}},
        {"method": "notifications/initialized"},
        {"id": 2, "method": "tools/list"},
        *({"id": 3 + i, "method": "tools/call", "params": {"name": name, "arguments": args}}
          for i, (name, args) in enumerate(calls)),
    ]
    payload = "".join(json.dumps({"jsonrpc": "2.0", **r}, ensure_ascii=False) + "\n" for r in requests)
    done = subprocess.run([str(binary), "--mcp"], input=payload, capture_output=True, text=True, timeout=30)
    replies = {}
    for line in done.stdout.splitlines():
        try:
            reply = json.loads(line)
        except ValueError:
            continue
        replies[reply.get("id")] = reply
    return replies


KNOWN_TOOLS = ("get_integration", "get_quota", "check_connection", "propose_ssh_projects")
PUBLIC_ENV = "DEEPSEEK_API_KEY"
PUBLIC_DOCS = "https://api-docs.deepseek.com/"


def field(reply, *keys):
    """Walks a reply defensively: any unexpected shape is simply absent."""
    for key in keys:
        if not isinstance(reply, dict):
            return None
        reply = reply.get(key)
    return reply


def main():
    parser = argparse.ArgumentParser(description="nokey MCP 首次接入自检（只用公开资料）")
    parser.add_argument("binary", nargs="?", help="nokey 可执行文件路径，默认先找本仓库的 dist，再找 /Applications")
    parser.add_argument("--try-draft", action="store_true",
                        help="另外向已打开的 nokey 发送一条固定的虚构项目草稿（不会自动保存）")
    args = parser.parse_args()
    binary = Path(args.binary).expanduser() if args.binary else next((c for c in CANDIDATES if c.is_file()), None)
    if not binary or not binary.is_file():
        print("没有找到 nokey 可执行文件。先运行 ./tools/build.sh，或把路径作为参数传入。")
        return 2
    calls = [("get_integration", {"provider": "deepseek"})]
    if args.try_draft:
        print("测试模式：将发送一条固定的虚构项目「接入测试」。")
        print("它不会自动保存。请先在 nokey 的「Agent 接入」页点「开始试收」，")
        print("或者在草稿出现后点「丢弃」。不想保存就不要点「保存」。\n")
        calls.append(("propose_ssh_projects", {"projects": TRIAL}))
    try:
        replies = talk(binary, calls)
    except Exception:  # never a traceback, never raw output
        print("无法启动或没有响应。请确认路径正确，并在这台 Mac 的图形会话里运行。")
        return 1
    # Only fixed, expected values are shown; anything else is reported as unexpected, not printed.
    version = field(replies.get(1), "result", "serverInfo", "version")
    version = version if isinstance(version, str) and re.fullmatch(r"\d{1,3}\.\d{1,3}\.\d{1,3}", version) else None
    named = field(replies.get(1), "result", "serverInfo", "name") == "nokey"
    listed = field(replies.get(2), "result", "tools")
    names = (
        {t["name"] for t in listed if isinstance(t, dict) and isinstance(t.get("name"), str)}
        if isinstance(listed, list) else set())
    tools = [name for name in KNOWN_TOOLS if name in names]
    env = field(replies.get(3), "result", "structuredContent", "env") == PUBLIC_ENV
    docs = field(replies.get(3), "result", "structuredContent", "documentation")
    docs = isinstance(docs, str) and docs.startswith(PUBLIC_DOCS)
    ok = named and bool(version) and env and docs and "get_integration" in tools
    print("握手：" + (f"nokey {version}" if named and version else "不符合预期"))
    print("工具：" + (", ".join(tools) if tools else "不符合预期"))
    print("公开资料：" + (f"变量名 {PUBLIC_ENV}，文档 {PUBLIC_DOCS}" if env and docs else "不符合预期"))
    print("公开自检：" + ("通过。这一步没有打开密钥库，也没有用到任何密钥。" if ok else "未通过，请检查路径后重试。"))
    if not ok:
        return 1
    if args.try_draft:
        if field(replies.get(4), "result", "structuredContent", "status") == "sent":
            print("草稿投递：已送达 nokey，等你在 App 里处理（试收模式下只显示条数并丢弃）。")
            return 0
        print("草稿投递：失败（公开自检已通过）。请打开与 MCP 配置同一路径的 nokey.app；")
        print("如果已有一份草稿在等审核，先处理它，再重试。")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
