"""A local web chat for a Foundry prompt agent whose tools run as the signed-in user.

The user signs in with Microsoft Entra ID (authorization code with PKCE, public client, no secret). The app gets a
token for the agent's blueprint and calls the agent with it. Foundry then acts on behalf of the user through AI
Gateway. Tokens stay on the server, never in the browser.

Usage: python app.py, then open http://localhost:8400
"""

import json
import logging
import os
import re
import secrets
from urllib.parse import urlsplit

import msal
import requests
from dotenv import load_dotenv
from flask import Flask, abort, jsonify, redirect, render_template, request, session, url_for

load_dotenv()
missing = [n for n in ("TENANT_ID", "CLIENT_ID", "BLUEPRINT_SCOPE", "PROJECT_ENDPOINT", "AGENT_NAME") if not os.getenv(n)]
if missing:
    raise SystemExit(f"Set {', '.join(missing)} in .env. See .env.example.")

PORT = 8400
ALLOWED_HOSTS = {f"localhost:{PORT}", f"127.0.0.1:{PORT}"}
REDIRECT_URI = f"http://localhost:{PORT}/auth/callback"
AUTHORITY = f"https://login.microsoftonline.com/{os.environ['TENANT_ID']}"
SCOPES = [os.environ["BLUEPRINT_SCOPE"]]
RESPONSES_URL = (f"{os.environ['PROJECT_ENDPOINT'].rstrip('/')}/agents/{os.environ['AGENT_NAME']}"
                 "/endpoint/protocols/openai/responses?api-version=v1")
CONSENT_HOSTS = ("login.microsoftonline.com", ".consent.azure-apihub.net")

app = Flask(__name__)
app.secret_key = secrets.token_bytes(32)
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax", MAX_CONTENT_LENGTH=16 * 1024)

# Server-side state per browser session: token cache, sign-in flow and conversation. Lost when the app restarts.
SESSIONS: dict[str, dict] = {}


def state() -> dict:
    sid = session.get("sid")
    if sid not in SESSIONS:
        sid = session["sid"] = secrets.token_urlsafe(32)
        SESSIONS[sid] = {"cache": msal.SerializableTokenCache(), "csrf": secrets.token_urlsafe(32)}
    return SESSIONS[sid]


def msal_app(data: dict) -> msal.PublicClientApplication:
    return msal.PublicClientApplication(os.environ["CLIENT_ID"], authority=AUTHORITY, token_cache=data["cache"])


@app.before_request
def guard() -> None:
    # Rejects DNS rebinding: only the local names may reach the app.
    if request.host not in ALLOWED_HOSTS:
        abort(400)
    if request.method == "POST" and not secrets.compare_digest(request.headers.get("X-CSRF-Token", ""), state()["csrf"]):
        abort(403)


@app.after_request
def headers(response):
    response.headers["Content-Security-Policy"] = "default-src 'self'; frame-ancestors 'none'; base-uri 'none'"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Cache-Control"] = "no-store"
    return response


@app.get("/")
def index():
    data = state()
    return render_template("index.html", user=data.get("user"), csrf=data["csrf"], error=data.pop("error", None))


@app.get("/login")
def login():
    data = state()
    data["flow"] = msal_app(data).initiate_auth_code_flow(SCOPES, redirect_uri=REDIRECT_URI, prompt="select_account")
    return redirect(data["flow"]["auth_uri"])


@app.get("/auth/callback")
def callback():
    data = state()
    flow = data.pop("flow", None)
    if not flow:
        return redirect(url_for("index"))
    try:
        result = msal_app(data).acquire_token_by_auth_code_flow(flow, request.args.to_dict())
    except ValueError:
        result = {"error": "state_mismatch"}
    if "access_token" in result:
        claims = result.get("id_token_claims", {})
        data["user"] = claims.get("preferred_username") or claims.get("name") or "signed in"
    else:
        data["error"] = result.get("error_description", result.get("error", "Sign-in failed"))[:400]
    return redirect(url_for("index"))


@app.post("/api/logout")
def logout():
    SESSIONS.pop(session.pop("sid", None), None)
    return jsonify(ok=True)


@app.post("/api/new")
def new_conversation():
    state().pop("previous", None)
    return jsonify(ok=True)


def safe_link(url: str) -> str | None:
    parts = urlsplit(url)
    host = parts.hostname or ""
    ok = parts.scheme == "https" and any(host == h or (h.startswith(".") and host.endswith(h)) for h in CONSENT_HOSTS)
    return url if ok else None


def consent_links(output: list[dict]) -> list[str]:
    """Collects consent links: the agent's own (Data.All) and the connector's (-32001) inside a tool result."""
    links = []
    for item in output:
        if item.get("type") == "oauth_consent_request":
            links.append(item.get("consent_link", ""))
        elif item.get("type") == "mcp_call":
            text = f"{item.get('output') or ''} {item.get('error') or ''}"
            if "-32001" in text:
                links += re.findall(r"https://[^\s\"'\\]+", text)
    return [link for link in dict.fromkeys(filter(None, map(safe_link, links)))]


@app.post("/api/chat")
def chat():
    data = state()
    message = str((request.get_json(silent=True) or {}).get("message", "")).strip()
    if not message:
        return jsonify(error="Type a message."), 400
    client = msal_app(data)
    accounts = client.get_accounts()
    token = client.acquire_token_silent(SCOPES, account=accounts[0]) if accounts else None
    if not token or "access_token" not in token:
        return jsonify(error="Your session expired. Sign in again."), 401

    body = {"input": message[:4000]}
    if data.get("previous"):
        body["previous_response_id"] = data["previous"]
    try:
        response = requests.post(RESPONSES_URL, json=body, timeout=180,
                                 headers={"Authorization": f"Bearer {token['access_token']}"})
    except requests.RequestException:
        return jsonify(error="The agent didn't answer. Try again."), 502
    if not response.ok:
        app.logger.warning("Agent call failed: %s %s", response.status_code, response.text[:800])
        return jsonify(error=f"The agent call failed with HTTP {response.status_code}."), 502

    result = response.json()
    output = result.get("output", [])
    links = consent_links(output)
    # Keeping a turn that needed consent would let the model repeat "please connect" without calling the tool again.
    if not links:
        data["previous"] = result.get("id")
    reply = " ".join(part.get("text", "") for item in output if item.get("type") == "message"
                     for part in item.get("content", []))
    tools = [{"name": i.get("name"), "status": "error" if i.get("error") or "-32001" in str(i.get("output"))
              else i.get("status")} for i in output if i.get("type") == "mcp_call"]
    if result.get("error"):
        app.logger.warning("Agent error: %s", json.dumps(result["error"])[:800])
    return jsonify(reply=reply, tools=tools, consent=links, error=(result.get("error") or {}).get("message"))


if __name__ == "__main__":
    # The request log would record the authorization code in the sign-in callback URL.
    logging.getLogger("werkzeug").setLevel(logging.WARNING)
    print(f"Open http://localhost:{PORT}")
    app.run(host="127.0.0.1", port=PORT, debug=False)
