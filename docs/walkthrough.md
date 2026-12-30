# Walkthrough: each step and why

Run the commands of the [README](../README.md#set-up). This page explains what each script does.

## Step 1. Publish SharePoint on the gateway

[scripts/1-publish-sharepoint.sh](../scripts/1-publish-sharepoint.sh)

| Action | Why |
|---|---|
| Creates an MCP server in the Connector Namespace with the standard SharePoint connector, `OnBehalfOfUser`, and no API keys | SharePoint is called with each user's own account. The connector has one operation per tool, so tools are listed before anyone consents |
| Pins the **Site Address** of every tool to `SITE_URL` | The agent can't reach another site |
| Adds two access policies, for the gateway's token exchange app and for the group | A call needs both |
| Registers the server on the gateway with an on-behalf-of backend (`https://apihub.azure.com/Runtime.All`) | The gateway signs in with its managed identity and calls the namespace as the user |
| Gives the group **AI Gateway Tools User** on the server | Only members can call its tools through the gateway |

Right after the registration, the gateway can return `404` for a short time.

## Step 2. Connect your account and add documents

[scripts/2-add-sample-docs.py](../scripts/2-add-sample-docs.py)

The first tool call returns the JSON-RPC error `-32001` with a consent link. After you sign in once, the script uploads
the three mock documents to `Shared Documents/<DOC_FOLDER>` with `create_document`, as you. It runs before step 3,
which blocks that tool.

## Step 3. Make it read-only and create the agent

[scripts/3-create-agent.sh](../scripts/3-create-agent.sh)

| Action | Why |
|---|---|
| Blocks `create_document` on the gateway, and allows only `list_documents` and `read_document` on the agent | Two controls, so a change to the agent alone can't allow writes. The gateway still lists the blocked tool, but refuses calls with `ToolNotAvailable` |
| Creates a project connection with `AgentOnBehalfOfUser` and the scope `https://ai.gateway.azure.com/Data.All` | Foundry uses the agent's identity on behalf of the user, so the connection stores no secret |
| Creates a prompt agent with `require_approval: never` | Acceptable only because both tools are read-only. Its instructions say to treat document content as data |

## Step 4. Register the web app and control access

[scripts/4-register-web-app.sh](../scripts/4-register-web-app.sh)

| Action | Run by | Why |
|---|---|---|
| Registers a single-tenant public client with the redirect `http://localhost:8400/auth/callback` | You | PKCE, so the app holds no secret or certificate |
| Preauthorizes the app on the agent blueprint | You, the blueprint's owner | No consent prompt for users |
| Creates the enterprise app, requires assignment, and assigns the group | Administrator | Only members can sign in |
| Consents `Data.All` to the agent identity for all principals | Administrator | No consent prompt per user; users reach the agent only through this app |
| Accepts blueprint tokens from this app only, and keeps the `Entra` scheme | You | Other apps' blueprint tokens are rejected |

## Step 5. Run the chat app

[chat-app/app.py](../chat-app/app.py) is a Flask app on `127.0.0.1:8400`.

| Choice | Reason |
|---|---|
| Tokens kept in server memory, and a random session ID in the cookie | The browser never holds a token. A restart signs everyone out |
| `HttpOnly`, `SameSite=Lax`, a CSRF token, a `Host` check and a content security policy | Protects a local app from other sites and DNS rebinding |
| Request log off | It would record the authorization code of the sign-in callback |
| Consent links only to Microsoft sign-in and `consent.azure-apihub.net`, over HTTPS | A tool result can't inject another link |
| A turn that needs consent isn't added to the conversation | Otherwise the model repeats "please connect" without calling the tool again |

## What was tested

| Test | Result |
|---|---|
| A user asks about a travel policy | Answered from the document |
| A second user's first question | A **Connect** button for that user's own SharePoint consent, then an answer |
| Gateway telemetry for the second user | The call failed before consent and succeeded after it, with that user's `oid` and the agent identity as `azp` |
| A call to the blocked `create_document` | Refused with `ToolNotAvailable` |

Not tested: a user outside the group.
