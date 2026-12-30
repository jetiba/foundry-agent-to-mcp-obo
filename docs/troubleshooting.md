# Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `404` from the gateway right after step 1 | The new MCP server or role hasn't reached the gateway yet | Wait a few minutes and run the command again |
| `Request_ResourceNotFound` for the blueprint | Microsoft Graph doesn't return a new blueprint for a short time | The scripts retry for up to two minutes. Run the script again if it stops |
| `HTTP 400`, `tool_user_error`, "A user error occurred while executing a tool call.", and no consent link | The agent was called with a Foundry token, which agent identity on-behalf-of can't exchange | Call with a token for `api://<blueprint-client-id>/access_agent` |
| `AADSTS65001` when the Azure CLI requests the blueprint scope | No token for that scope yet, and the CLI keeps returning the cached failure | Sign in again with `az login --scope` |
| The Foundry portal shows the connection's authentication as **Unauthenticated** | The stored type is `AgentOnBehalfOfUser`, which the portal labels differently | Read `properties.authType` with `az rest`, and don't save the connection in the portal |
| The chat keeps asking to connect after you connected | The earlier failed turn is in the conversation, so the model doesn't call the tool again | Select **New chat**, or **Retry** |
| The namespace lists no SharePoint connection | Expected for per-user connections | See [How it works](how-it-works.md#sharepoint-connections) |
| `ToolNotAvailable` in step 2 | Step 3 already blocked `create_document` | Add the files to the SharePoint library in the browser |
