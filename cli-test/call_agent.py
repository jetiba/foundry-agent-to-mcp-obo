"""Calls a Foundry agent with an Azure CLI token, and waits for your consent when a tool asks for it.

Usage:
    python3 call_agent.py ["your request"]             # blueprint token (BLUEPRINT_SCOPE)
    python3 call_agent.py --foundry ["your request"]   # Foundry token, to compare
"""

import base64
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request


def token_for(scope: str) -> str:
    return subprocess.check_output(
        ["az", "account", "get-access-token", "--scope", scope, "--query", "accessToken", "-o", "tsv"],
        text=True,
    ).strip()


def claims(token: str) -> dict:
    """Decodes the payload for display only. The service validates the token."""
    payload = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))


def respond(url: str, token: str, body: dict) -> dict:
    request = urllib.request.Request(
        url, json.dumps(body).encode(), {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    )
    try:
        with urllib.request.urlopen(request, timeout=180) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        sys.exit(f"🚨 HTTP {error.code} {error.read().decode()[:800]}")


def main() -> None:
    arguments = sys.argv[1:]
    foundry = "--foundry" in arguments
    if foundry:
        arguments.remove("--foundry")
    missing = [name for name in ("PROJECT_ENDPOINT", "AGENT_NAME") if not os.environ.get(name)]
    if not foundry and not os.environ.get("BLUEPRINT_SCOPE"):
        missing.append("BLUEPRINT_SCOPE")
    if missing:
        sys.exit(f"Set {', '.join(missing)} in your shell.")

    scope = "https://ai.azure.com/.default" if foundry else os.environ["BLUEPRINT_SCOPE"]
    url = (
        f"{os.environ['PROJECT_ENDPOINT'].rstrip('/')}/agents/{os.environ['AGENT_NAME']}"
        "/endpoint/protocols/openai/responses?api-version=v1"
    )
    token = token_for(scope)
    seen = claims(token)
    print("👤 Token claims:", {name: seen.get(name) for name in ("aud", "scp", "azp", "appid", "oid") if seen.get(name)})

    body = {"input": " ".join(arguments) or "Use your tool and summarize the result in one sentence."}
    while True:
        data = respond(url, token, body)
        consent = [item for item in data.get("output", []) if item["type"] == "oauth_consent_request"]
        if not consent:
            break
        print("🔐 Open this link, sign in with the same account, and accept:\n")
        print(f"  {consent[0]['consent_link']}\n")
        input("Press Enter when you're done... ")
        body = {"input": body["input"], "previous_response_id": data["id"]}

    for item in data.get("output", []):
        if item["type"] == "mcp_call":
            print(f"🔧 {item['name']}: {item.get('status')}")
            print(f"   {str(item.get('output') or item.get('error'))[:300]}")
        elif item["type"] == "message":
            print("🤖", " ".join(part.get("text", "") for part in item.get("content", [])))
    if data.get("error"):
        sys.exit(f"🚨 {json.dumps(data['error'])[:800]}")


if __name__ == "__main__":
    main()
