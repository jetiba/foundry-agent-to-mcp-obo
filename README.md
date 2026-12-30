# Microsoft Foundry agent to MCP with agent identity on-behalf-of (OBO)

A sample that connects a Microsoft Foundry prompt agent to SharePoint through Azure AI Gateway, so every tool call
runs **as the person who chats**, limited to the members of one Microsoft Entra group. It uses agent identity
on-behalf-of (`AgentOnBehalfOfUser`), and no step stores a client secret.

```mermaid
flowchart LR
    U[User] --> W[Local web app<br/>public client, PKCE]
    W -->|blueprint token| F[Foundry agent]
    F -->|agent identity on-behalf-of| G[Azure AI Gateway]
    G -->|on-behalf-of, managed identity| N[Connector Namespace]
    N -->|user's own connection| S[SharePoint]
```

> [!IMPORTANT]
> This is a sample for learning, not production code. The `AgentBlueprint` endpoint scheme, `AgentOnBehalfOfUser`
> and Connector Namespace MCP servers are emerging or preview features, so names and behavior can change.
>
> The flow was tested end to end on December 29, 2026. The numbered scripts are parameterized versions of the commands
> of that test, and haven't been rerun in this form.

## What's in the repository

| Path | Contents |
|---|---|
| [docs/how-it-works.md](docs/how-it-works.md) | The token chain, who is allowed at each layer, and where each permission is stored |
| [docs/walkthrough.md](docs/walkthrough.md) | Each setup step and the reason for it |
| [docs/troubleshooting.md](docs/troubleshooting.md) | Errors seen while building it, and their fixes |
| [scripts/](scripts/) | Setup and clean-up scripts |
| [chat-app/](chat-app/) | A small Flask chat app |
| [cli-test/](cli-test/) | Try the agent with the Azure CLI, without the web app |
| [sharepoint/](sharepoint/) | The SharePoint tool definitions and three mock documents |

## Prerequisites

**Azure resources**

- An [Azure AI Gateway](https://ai.gateway.azure.com), a
  [Connector Namespace](https://learn.microsoft.com/azure/connector-namespace/connector-namespace-overview), and a
  Microsoft Foundry project with a model deployment.
- The gateway's on-behalf-of identities: a user-assigned managed identity on the gateway, and a token exchange app
  registration that trusts it and holds tenant-wide consent to `Runtime.All` of Azure API Connections. Follow the
  Azure CLI steps of
  [lab 34](https://github.com/Azure/aigateway/tree/main/labs/34-connector-namespace-obo) up to **Attach the gateway
  identity**.

**Microsoft 365 and Entra**

- A SharePoint site, and a **security group** whose members can read and write it:

  ```bash
  az ad group create --display-name "Agent users" --mail-nickname agent-users --query id -o tsv
  az ad group member add --group "Agent users" --member-id <user-object-id>
  ```

- Microsoft Entra ID P1 or P2, which assigning a group to an app requires, and a Microsoft 365 licence with
  SharePoint for each user.
- Permission to register apps and to assign Azure roles, and an administrator who can grant tenant-wide consent and
  manage enterprise apps.

**Tools**

Bash, `jq` 1.6 or later, Python 3.10 or later, the Azure CLI with the `aigateway` and `connector-namespace`
(`1.0.0b33` or later) extensions.

## Set up

```bash
# Fill in your values; config.env is git-ignored
cp config.env.example config.env

# 1. SharePoint MCP server in the namespace, published on the gateway for the group
bash scripts/1-publish-sharepoint.sh

# 2. Connect your SharePoint account and upload the mock documents (wait a few minutes after step 1)
. scripts/env.sh
python3 scripts/2-add-sample-docs.py

# 3. Read-only tools, secretless connection, and the agent
bash scripts/3-create-agent.sh

# 4. Web app registration, group access, admin consent, and endpoint rules
bash scripts/4-register-web-app.sh

# 5. Run the chat app, then open http://localhost:8400
cd chat-app
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python app.py
```

To run the administrator steps of script 4 as another account, sign it in to a separate folder and set
`ADMIN_CONFIG_DIR` in `config.env`:

```bash
AZURE_CONFIG_DIR="$HOME/.azure-admin" az login --tenant <tenant-id> --allow-no-subscriptions
```

The first time each user asks a question, the app shows a **Connect** button to sign in to SharePoint. Connect, then
select **Retry**.

## Try it without the web app

The [cli-test](cli-test/) scripts create a second agent that accepts blueprint tokens from the Azure CLI, for your
user only. Run step 1 first.

```bash
. scripts/env.sh
export AGENT_NAME="cli-test-agent" CONNECTION_NAME="cli-test-aobo"
export MCP_TOOL="sharepoint_sharepointonline_list_documents"
bash cli-test/setup.sh

# Set the scope that setup.sh printed, sign in for it in a separate folder, and call the agent
export BLUEPRINT_SCOPE="api://<blueprint-client-id>/access_agent"
AZURE_CONFIG_DIR="$HOME/.azure-cli-test" az login --tenant "$TENANT_ID" --scope "$BLUEPRINT_SCOPE" --allow-no-subscriptions
AZURE_CONFIG_DIR="$HOME/.azure-cli-test" python3 cli-test/call_agent.py "List the documents in the Documents library."

# Delete the test agent and connection, and sign out
bash cli-test/cleanup.sh
AZURE_CONFIG_DIR="$HOME/.azure-cli-test" az logout
```

## Clean up

```bash
bash scripts/cleanup.sh
```

It keeps the group, the documents, the gateway, the namespace and the on-behalf-of identities.

## Limitations

- The chat app is for local use. A hosted app needs a confidential client with a certificate or a federated
  credential, a shared token cache, and HTTPS.
- The Foundry playground, Teams and routines call agents with a Foundry token, which this flow can't exchange. For
  those, use an `OAuth2` connection, which needs a client secret.
- The agent keeps the `Entra` authorization scheme, so users with access to the Foundry project can still call it.
  In tests their tool calls failed, except once right after a successful blueprint call. Don't treat that scheme as
  an access control for the tools; the gateway role and the namespace policy are.
- The gateway's traces can record tool arguments and results, including document content, even with payload capture
  off. Limit who can read them.

## Credits and license

Adapted from the [Azure AI Gateway labs](https://github.com/Azure/aigateway), which include the SharePoint tool
definitions and the mock documents. Licensed under the [MIT License](LICENSE).
