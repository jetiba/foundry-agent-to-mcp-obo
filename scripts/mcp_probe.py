"""Calls a gateway MCP server with your own Azure CLI token, to prove the gateway path before you add an agent.

Usage:
    python3 mcp_probe.py <mcp-url>                          # list the tools
    python3 mcp_probe.py <mcp-url> <tool> '<json-args>'     # call one tool
"""

import json
import subprocess
import sys
import urllib.error
import urllib.request

session = None


def rpc(url: str, token: str, method: str, params: dict | None = None, msg_id: int | None = None):
    global session
    body = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        body["params"] = params
    if msg_id is not None:
        body["id"] = msg_id
    headers = {
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
        "MCP-Protocol-Version": "2025-06-18",
    }
    if session:
        headers["Mcp-Session-Id"] = session
    try:
        with urllib.request.urlopen(urllib.request.Request(url, json.dumps(body).encode(), headers)) as response:
            session = response.headers.get("Mcp-Session-Id") or session
            text = response.read().decode()
    except urllib.error.HTTPError as error:
        sys.exit(f"🚨 {method}: HTTP {error.code} {error.read().decode()[:600]}")
    if text.startswith(("event:", "data:")):
        text = "".join(line[5:].strip() for line in text.splitlines() if line.startswith("data:"))
    return json.loads(text) if text else None


def main() -> None:
    if len(sys.argv) not in (2, 4) or not sys.argv[1].startswith("https://"):
        sys.exit(__doc__)
    url = sys.argv[1]
    token = subprocess.check_output(
        ["az", "account", "get-access-token", "--scope", "https://ai.gateway.azure.com/.default",
         "--query", "accessToken", "-o", "tsv"],
        text=True,
    ).strip()
    client = {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "probe", "version": "1"}}
    rpc(url, token, "initialize", client, 1)
    rpc(url, token, "notifications/initialized")
    if len(sys.argv) == 4:
        call = {"name": sys.argv[2], "arguments": json.loads(sys.argv[3])}
        print(json.dumps(rpc(url, token, "tools/call", call, 3))[:900])
    else:
        for tool in rpc(url, token, "tools/list", {}, 2)["result"]["tools"]:
            print(f"🔧 {tool['name']} (required: {', '.join(tool.get('inputSchema', {}).get('required', []))})")


if __name__ == "__main__":
    main()
