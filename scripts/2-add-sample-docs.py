"""Connects your SharePoint account on first use, then uploads the mock documents through the gateway.

Run it before 3-create-agent.sh, which blocks the write tool: python3 scripts/2-add-sample-docs.py
"""

import base64
import json
import os
import pathlib
import subprocess
import sys

from mcp_probe import rpc

PREFIX = "sharepoint_sharepointonline_"
SOURCE = pathlib.Path(__file__).resolve().parent.parent / "sharepoint" / "sample-content"


def call(url: str, token: str, tool: str, arguments: dict, number: int) -> tuple[bool, str]:
    result = rpc(url, token, "tools/call", {"name": PREFIX + tool, "arguments": arguments}, number)["result"]
    text = " ".join(block.get("text", "") for block in result.get("content", []))
    return result.get("isError", False), text


def consent_link(text: str) -> str | None:
    try:
        error = json.loads(text)
    except json.JSONDecodeError:
        return None
    return error.get("data", {}).get("url") if error.get("code") == -32001 else None


def main() -> None:
    url, folder = os.environ.get("MCP_URL"), os.environ.get("DOC_FOLDER")
    if not url or not folder:
        sys.exit("Run '. scripts/env.sh' first.")
    token = subprocess.check_output(
        ["az", "account", "get-access-token", "--scope", "https://ai.gateway.azure.com/.default",
         "--query", "accessToken", "-o", "tsv"], text=True).strip()
    client = {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "samples", "version": "1"}}
    rpc(url, token, "initialize", client, 1)
    rpc(url, token, "notifications/initialized")

    failed, text = call(url, token, "list_documents", {"table": "Documents"}, 2)
    link = consent_link(text) if failed else None
    if link:
        print(f"🔐 Open this link, sign in with the same account, and accept:\n\n  {link}\n")
        input("Press Enter when you're done... ")
        failed, text = call(url, token, "list_documents", {"table": "Documents"}, 3)
    if failed:
        sys.exit(f"🚨 {text[:500]}")

    for number, file in enumerate(sorted(SOURCE.glob("*.txt")), 4):
        arguments = {"folderPath": f"Shared Documents/{folder}", "name": file.name,
                     "body": base64.b64encode(file.read_bytes()).decode()}
        failed, text = call(url, token, "create_document", arguments, number)
        print("🚨" if failed else "📄", file.name, text[:200] if failed else "")


if __name__ == "__main__":
    main()
