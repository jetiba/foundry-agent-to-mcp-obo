#!/usr/bin/env bash
# Deletes what scripts 1 to 4 created. It keeps the group, the documents, the gateway and the Connector Namespace.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh

GRAPH=https://graph.microsoft.com
admin() {
  if [ -n "${ADMIN_CONFIG_DIR:-}" ]; then AZURE_CONFIG_DIR="$ADMIN_CONFIG_DIR" az "$@"; else az "$@"; fi
}
read -r -p "Delete the agent, web app registration and MCP servers named in config.env? (y/N) " answer
[ "$answer" = "y" ] || exit 0

# admin: remove the consent before the agent identity goes away
AGENT_IDENTITY_ID="$(az rest --method get --resource https://ai.azure.com \
  --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1" --query instance_identity.client_id -o tsv 2>/dev/null || true)"
if [ -n "$AGENT_IDENTITY_ID" ]; then
  AGENT_SP="$(admin ad sp list --filter "appId eq '$AGENT_IDENTITY_ID'" --query "[0].id" -o tsv)"
  if [ -n "$AGENT_SP" ]; then
    for grant in $(admin rest --method get --url "$GRAPH/v1.0/oauth2PermissionGrants?\$filter=clientId eq '$AGENT_SP'" --query "value[].id" -o tsv); do
      admin rest --method delete -o none --url "$GRAPH/v1.0/oauth2PermissionGrants/$grant"
    done
    echo "🚮 Deleted the agent identity's consent"
  fi
  az rest --method delete -o none --resource https://ai.azure.com --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1"
  echo "🚮 Deleted the agent $AGENT_NAME"
fi
az rest --method delete -o none --url "https://management.azure.com$PROJECT_ID/connections/$CONNECTION_NAME?api-version=2025-10-01-preview"
echo "🚮 Deleted the connection $CONNECTION_NAME"

APP_ID="$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv)"
[ -z "$APP_ID" ] || { az ad app delete --id "$APP_ID" && echo "🚮 Deleted the app $APP_NAME"; }

az role assignment delete --assignee "$GROUP_ID" --scope "$GATEWAY_ID/workspaces/default/toolServers/$MCP_SERVER" -o none
az aigateway mcp delete -g "$GATEWAY_RG" --gateway-name "$GATEWAY" -n "$MCP_SERVER" --yes
az connector-namespace mcp-connector delete -g "$NAMESPACE_RG" --namespace "$NAMESPACE" -n "$NAMESPACE_SERVER" --yes
echo "🚮 Deleted the gateway and namespace MCP servers"
rm -f chat-app/.env
