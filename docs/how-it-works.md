# How it works

## The token chain

The user's identity stays the same up to the Connector Namespace, while the app that acts for the user changes at each
exchange.

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant W as Web app
    participant E as Entra ID
    participant F as Foundry agent
    participant G as AI Gateway
    participant N as Connector Namespace
    participant S as SharePoint

    U->>W: Sign in and ask
    W->>E: Authorization code with PKCE, scope access_agent
    E-->>W: Token A, for the agent blueprint
    W->>F: Call the agent with token A
    F->>E: Blueprint authenticates and names the agent identity
    E-->>F: Token B, the exchange token
    F->>E: Agent identity on-behalf-of, with B and A
    E-->>F: Token C, for AI Gateway
    F->>G: tools/call with token C
    G->>G: Check the user's role on the MCP server
    G->>E: On-behalf-of C for the token exchange app
    E-->>G: Token D, the federation token
    G->>E: Token for the gateway's managed identity
    E-->>G: Token E, an assertion
    G->>E: Token exchange app on-behalf-of, with E and D
    E-->>G: Token F, for Azure API Connections
    G->>N: tools/call with token F
    N->>N: Check the app and group access policies
    N->>S: Call with the user's own connection
    S-->>U: Result, through the same path
```

| Token | Audience | Acting app | Carries the user |
|---|---|---|---|
| A | The agent blueprint, scope `access_agent` | The web app | Yes |
| B | `api://AzureADTokenExchange` | The blueprint, for the agent identity | No |
| C | AI Gateway, scope `Data.All` | The agent identity | Yes |
| D | The token exchange app, scope `FederationApp.Access` | AI Gateway | Yes |
| E | `api://AzureADTokenExchange` | The gateway's user-assigned identity | No |
| F | `https://apihub.azure.com`, scope `Runtime.All` | The token exchange app | Yes |

The call to SharePoint doesn't use any of these tokens: the namespace uses the connection that the user authorized.
Tokens B and C follow the
[agent on-behalf-of flow](https://learn.microsoft.com/entra/agent-id/agent-on-behalf-of-oauth-flow) of Microsoft Entra
Agent ID.

**No secrets:** the web app uses PKCE, Foundry authenticates the blueprint with a federated credential that it
manages, and the gateway uses its managed identity.

Token A must be for the blueprint. A Foundry token has another audience, so the tool call fails.

## Who is allowed

| Layer | Rule | Where to change it |
|---|---|---|
| Web app sign-in | Members of the group | Entra admin center: the enterprise app's **Users and groups** |
| Agent endpoint | Blueprint tokens from the web app only (`allowed_clients`) | Agent REST API (`agent_endpoint`) |
| AI Gateway | The group has **AI Gateway Tools User** on the MCP server, and `create_document` is blocked | AI Gateway portal: **Access** |
| Connector Namespace | The gateway's app **and** the group | connectors.azure.com: **Access Policies** |
| SharePoint | The user's own site permissions | SharePoint site |

Azure RBAC doesn't apply to blueprint requests. `allowed_principals` takes at most 10 user or service principal IDs
and no groups, so the group is enforced by the app assignment instead. If you omit both the assignment and
`allowed_principals`, any user in your tenant who can get a blueprint token can call the agent.

## Where each permission is stored

The web app's **API permissions** page stays empty, and that's expected:

| Permission | Stored on | Entra admin center |
|---|---|---|
| The web app may request `access_agent` | The agent **blueprint**, which preauthorizes the app | **Entra ID** › **Agents** › **Agent blueprints** › the blueprint › **Manifest** (`preAuthorizedApplications`) |
| The agent identity may call AI Gateway (`Data.All`) | The **agent identity**, as admin consent | From the blueprint, **Linked agent identities** › **View Access** |
| Only the group can sign in | The **enterprise app** (assignment required) | **Enterprise applications** › the app › **Users and groups** and **Properties** |

To read the endpoint rules of an agent:

```bash
az rest --method get --resource https://ai.azure.com \
  --url "<project-endpoint>/agents/<agent-name>?api-version=v1" \
  --query "{blueprint:blueprint.client_id, rules:agent_endpoint.authorization_schemes}"
```

## SharePoint connections

The namespace lists no SharePoint connection for this server, and that's expected. The server is created without a
`connectionName`, so there's no developer connection, and each user's connection is made when they consent. Those
per-user connections don't appear in the connection list, and no way to list or remove one user's connection was
found. To offboard a user, remove them from the group. This should block their access, but wasn't tested.

## Compared with OAuth identity passthrough

| | `OAuth2` connection | `AgentOnBehalfOfUser` (this sample) |
|---|---|---|
| Client secret | Stored in the project connection | None |
| App registration for the connection | Yes | No |
| Foundry playground, Teams, routines | Yes | No |
| Consent to the gateway | Once per user and connection | Once per user and agent identity, or once by an administrator |

See [Configure user delegation for tools](https://learn.microsoft.com/azure/foundry/agents/how-to/configure-user-delegation)
and [Configure agent endpoint authorization](https://learn.microsoft.com/azure/foundry/agents/how-to/configure-agent-endpoint-authorization).
