"""Exercise the packaged process without accessing a real credential.

Every propose_ssh_projects call here is invalid on purpose and is refused inside this process,
before the local channel is touched. This check must never send a valid draft: a nokey app that
happens to be open on this Mac would receive it. Use tools/first_connect.py --try-draft for that,
deliberately and by hand."""
import json
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1]
binary = root / "dist/nokey.app/Contents/MacOS/nokey"
args = [str(binary), "--mcp"]
# Synthetic markers shaped like secrets; none may come back on stdout or stderr.
MARKER = "sk-" + "fixture" * 4 + "0000"
MARKER_ID = "ghp_" + "fixture" * 5 + "1"
INVALID_DRAFTS = [
    {"projects": []},
    {"projects": [{"name": "x", "host": "private-marker.example.net"}]},
    {"projects": [{"name": "x", "handle": "kv://ssh/private-marker"}]},
    {"projects": [{"name": "x", "note": "token: " + MARKER}]},
    {"projects": [{"name": "x", "path": "~/.ssh/id_ed25519"}]},
    {"projects": [{"name": "x", "approved": True}]},
    {"projects": [{"name": "x"}], "target": "kv://ssh/private-marker"},
    {"projects": [{"name": "x", "port": 70000}]},
    {"target": "private-marker"},
]
requests = [
    {"id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-11-25", "capabilities": {},
        "clientInfo": {"name": "nokey-test", "version": "0.1"}}},
    {"method": "notifications/initialized"},
    {"id": 2, "method": "tools/list"},
    {"id": 3, "method": "tools/call", "params": {
        "name": "get_integration", "arguments": {"provider": "deepseek"}}},
    {"id": 4, "method": "tools/call", "params": {
        "name": "get_quota", "arguments": {"handle": "kv://github/dev"}}},
    {"id": 5, "method": "tools/call", "params": {
        "name": "check_connection", "arguments": {
            "handle": "kv://deepseek/dev", "url": "https://example.org/private-marker"}}},
    {"id": 6, "method": "tools/call", "params": {
        "name": "temporaryCopy", "arguments": {"handle": "kv://deepseek/dev"}}},
    {"id": 7, "method": "ping"},
    {"id": 8, "method": "tools/call", "params": {
        "name": "get_integration", "arguments": {"provider": "ssh"}}},
    {"id": 9, "method": "tools/call", "params": {
        "name": "get_integration", "arguments": {"provider": "opencode-go"}}},
    {"id": 10, "method": "tools/call", "params": {
        "name": "get_integration", "arguments": {"provider": "siliconflow"}}},
    *({"id": 11 + i, "method": "tools/call", "params": {"name": "propose_ssh_projects", "arguments": bad}}
      for i, bad in enumerate(INVALID_DRAFTS)),
    {"id": MARKER_ID, "method": "ping"},
    {"id": "0f8b7a52-6c1e-4d39-9a57-2b1c4e8d7f60", "method": "ping"},
]
payload = "".join(json.dumps({"jsonrpc": "2.0", **req}) + "\n" for req in requests)
result = subprocess.run(args, input=payload, capture_output=True, text=True, check=True, timeout=12)
for word in ("private-marker", MARKER, MARKER_ID, "id_ed25519"):
    assert word not in result.stdout + result.stderr, word
assert not result.stderr, "nothing is written to stderr"
responses = [json.loads(line) for line in result.stdout.splitlines()]
last = 10 + len(INVALID_DRAFTS)
assert [r["id"] for r in responses] == [*range(1, last + 1), None, "0f8b7a52-6c1e-4d39-9a57-2b1c4e8d7f60"]
for reply in responses[10:last]:
    refused = reply.get("error", {}).get("code") == -32602 or (
        reply["result"]["isError"] is True and json.loads(reply["result"]["content"][0]["text"]) == {"error": "invalid_input"})
    assert refused, reply
assert responses[last]["error"]["code"] == -32600  # a credential-shaped id is refused, not echoed
assert responses[last + 1]["result"] == {}  # an ordinary UUID id works
assert responses[0]["result"]["protocolVersion"] == "2025-11-25"
assert {tool["name"] for tool in responses[1]["result"]["tools"]} == {
    "get_integration", "get_quota", "check_connection", "propose_ssh_projects"
}
rules = responses[0]["result"]["instructions"]
assert "never put one in a tool argument" in rules and "do not retry" in rules, rules
assert responses[2]["result"]["structuredContent"]["env"] == "DEEPSEEK_API_KEY"
assert responses[3]["result"]["isError"] is True
assert all(r["error"]["code"] == -32602 for r in responses[4:6])
assert responses[6]["result"] == {}
assert responses[0]["result"]["serverInfo"] == {"name": "nokey", "version": "0.5.0"}, responses[0]
tools = {tool["name"]: tool for tool in responses[1]["result"]["tools"]}
schema = json.dumps(tools)
assert '"ssh"' not in schema and "opencode-go" in schema and "moonshot-cn" in schema
draft = tools["propose_ssh_projects"]["inputSchema"]
item = draft["properties"]["projects"]["items"]
assert draft["additionalProperties"] is False and list(draft["properties"]) == ["projects"]
assert item["additionalProperties"] is False and set(item["properties"]) == {"name", "env", "path", "service", "port", "note"}
assert item["required"] == ["name"] and draft["properties"]["projects"]["maxItems"] == 32
assert tools["propose_ssh_projects"]["annotations"]["readOnlyHint"] is False
assert all(tools[name]["annotations"]["readOnlyHint"] is True for name in ("get_integration", "get_quota", "check_connection"))
assert "not money" in tools["get_quota"]["description"] or "percent" in tools["get_quota"]["description"]
assert responses[7]["error"]["code"] == -32602  # same as any unknown provider
go = responses[8]["result"]["structuredContent"]
assert go["env"] == "OPENCODE_API_KEY" and go["base_url"] == "https://opencode.ai/inference/go"
assert not {"usage", "rank", "human", "business", "server", "ident"} & set(go)
assert responses[9]["result"]["structuredContent"]["base_url"] == "https://api.siliconflow.cn/v1"
print("MCP stdio OK — handshake, instructions, 4 tools, strict draft schema, invalid drafts refused before the channel, credential-shaped id not echoed, catalog schema, public metadata, SSH excluded, no local stats, denied input, no echo, clean shutdown")
