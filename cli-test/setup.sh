#!/usr/bin/env bash
# Creates the AgentOnBehalfOfUser connection and the agent, then lets the Azure CLI call the agent with a blueprint token.
set -euo pipefail

: "${PROJECT_ID:?resource ID of the Foundry project}"
: "${PROJECT_ENDPOINT:?endpoint of the Foundry project}"
: "${MCP_URL:?URL of the gateway MCP server}"
: "${MCP_TOOL:?name of the one tool that the agent may call}"
: "${AGENT_MODEL:?model deployment of the Foundry project}"
: "${AGENT_NAME:?name of the agent to create}"
: "${CONNECTION_NAME:?name of the project connection to create}"

AZURE_CLI_APP="04b07795-8ddb-461a-bbee-02f9e1bf7b46"

az rest --method put -o none \
  --url "https://management.azure.com$PROJECT_ID/connections/$CONNECTION_NAME?api-version=2025-10-01-preview" \
  --body "$(jq -nc --arg target "$MCP_URL" '{properties: {category: "RemoteTool", authType: "AgentOnBehalfOfUser",
    target: $target, scopes: ["https://ai.gateway.azure.com/Data.All"], metadata: {type: "generic_mcp"}}}')"
echo "🔌 Connection $CONNECTION_NAME uses AgentOnBehalfOfUser"

az rest --method post -o none --resource https://ai.azure.com \
  --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME/versions?api-version=v1" \
  --body "$(jq -nc --arg model "$AGENT_MODEL" --arg url "$MCP_URL" --arg conn "$CONNECTION_NAME" --arg tool "$MCP_TOOL" \
    '{definition: {kind: "prompt", model: $model, instructions: "Use the tool to answer.",
      tools: [{type: "mcp", server_label: "gateway", server_url: $url, project_connection_id: $conn,
        require_approval: "never", allowed_tools: [$tool]}]}}')"
echo "🤖 Agent $AGENT_NAME is ready"

ME="$(az ad signed-in-user show --query id -o tsv)"
# The update replaces the whole array, so it repeats the Entra scheme that the playground needs
BLUEPRINT_ID="$(az rest --method patch --resource https://ai.azure.com \
  --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1" \
  --headers Content-Type=application/merge-patch+json \
  --body "$(jq -nc --arg me "$ME" --arg cli "$AZURE_CLI_APP" '{agent_endpoint: {authorization_schemes: [
    {type: "Entra", isolation_key_source: {kind: "Entra"}},
    {type: "AgentBlueprint", isolation_key_source: {kind: "Entra"},
      token_validation_rules: {allowed_clients: [$cli], allowed_principals: [$me]}}]}}')" \
  --query blueprint.client_id -o tsv)"
echo "🔐 Agent $AGENT_NAME accepts blueprint tokens from you through the Azure CLI"

# Microsoft Graph can return "not found" for a short time after Foundry creates the blueprint
for attempt in {1..12}; do
  BLUEPRINT="$(az rest --method get -o json --url "https://graph.microsoft.com/beta/applications(appId='$BLUEPRINT_ID')" 2>/dev/null)" && break
  [ "$attempt" -lt 12 ] || { echo "🚨 The blueprint $BLUEPRINT_ID isn't in Microsoft Graph yet. Run the script again." >&2; exit 1; }
  echo "⏳ Waiting for the blueprint in Microsoft Graph"
  sleep 10
done
SCOPE_ID="$(jq -r '.api.oauth2PermissionScopes[] | select(.value == "access_agent") | .id' <<< "$BLUEPRINT")"
az rest --method patch -o none \
  --url "https://graph.microsoft.com/beta/applications/$(jq -r .id <<< "$BLUEPRINT")/microsoft.graph.agentIdentityBlueprint" \
  --headers Content-Type=application/json OData-Version=4.0 \
  --body "$(jq -nc --arg cli "$AZURE_CLI_APP" --arg scope "$SCOPE_ID" \
    '{api: {preAuthorizedApplications: [{appId: $cli, permissionIds: [$scope]}]}}')"
echo "🔑 The blueprint preauthorizes the Azure CLI for access_agent"

echo
echo "📝 Next, set: export BLUEPRINT_SCOPE=api://$BLUEPRINT_ID/access_agent"
