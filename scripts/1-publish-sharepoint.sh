#!/usr/bin/env bash
# Creates a per-user SharePoint MCP server in the Connector Namespace and publishes it on AI Gateway for the group.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh
: "${EXCHANGE_APP_ID:?}" "${IDENTITY_CLIENT_ID:?}" "${GROUP_ID:?}" "${SITE_URL:?}"

# Pins the site address of every tool, so the agent can't reach another site
CONNECTORS="$(mktemp)"
trap 'rm -f "$CONNECTORS"' EXIT
jq --arg site "$SITE_URL" 'walk(if . == "{{SITE_URL}}" then $site else . end)' \
  sharepoint/sharepoint-mcp-connectors.json > "$CONNECTORS"

az connector-namespace mcp-connector create -g "$NAMESPACE_RG" --namespace "$NAMESPACE" -n "$NAMESPACE_SERVER" \
  --description "SharePoint documents, as the signed-in user" --authentication-mode OnBehalfOfUser \
  --disable-api-key-auth true --state Enabled --no-auto-tools --connectors "@$CONNECTORS" -o none
echo "🔌 Namespace server $NAMESPACE_SERVER is ready"

# A call is admitted only when the gateway's app and a member of the group both match
SERVER="https://management.azure.com$NAMESPACE_ID/mcpServerConfigs/$NAMESPACE_SERVER"
az rest --method put -o none --url "$SERVER/accessPolicies/app-$EXCHANGE_APP_ID?api-version=2026-05-01-preview" \
  --body "$(jq -nc --arg a "$EXCHANGE_APP_ID" --arg t "$TENANT_ID" \
    '{properties: {principalType: "Application", principal: {type: "ActiveDirectory", identity: {clientId: $a, tenantId: $t}}}}')"
az rest --method put -o none --url "$SERVER/accessPolicies/group-$GROUP_ID?api-version=2026-05-01-preview" \
  --body "$(jq -nc --arg g "$GROUP_ID" --arg t "$TENANT_ID" \
    '{properties: {principalType: "Group", principal: {type: "ActiveDirectory", identity: {objectId: $g, tenantId: $t}}}}')"
echo "🔐 Access policies: gateway app and group"

NAMESPACE_MCP_URL="$(az rest --method get --url "$SERVER?api-version=2026-05-01-preview" --query properties.mcpEndpointUrl -o tsv)"
ENDPOINTS="$(jq -nc --arg url "$NAMESPACE_MCP_URL" --arg app "$EXCHANGE_APP_ID" --arg id "$IDENTITY_CLIENT_ID" \
  '[{kind: "mcp", namespace: "sharepoint", required: true,
    mcp: {url: $url, transport: "streamableHttp"},
    authentication: {oauth2: {grantType: "tokenExchange", tokenExchange: {profile: "entraOnBehalfOf",
      federatedClientApplication: {applicationId: $app, appCredential: {type: "userAssignedManagedIdentity", clientId: $id}},
      scopes: ["https://apihub.azure.com/Runtime.All"]}}}}]')"
if az aigateway mcp show -g "$GATEWAY_RG" --gateway-name "$GATEWAY" -n "$MCP_SERVER" -o none 2>/dev/null; then
  az aigateway mcp update -g "$GATEWAY_RG" --gateway-name "$GATEWAY" -n "$MCP_SERVER" --endpoints "$ENDPOINTS" -o none
else
  az aigateway mcp create -g "$GATEWAY_RG" --gateway-name "$GATEWAY" -n "$MCP_SERVER" --display-name "$MCP_SERVER" \
    --description "SharePoint tools through a Connector Namespace, on-behalf-of" --versions 2025-06-18 \
    --endpoints "$ENDPOINTS" -o none
fi
echo "🔌 Gateway server $MCP_SERVER is ready"

az role assignment create --assignee-object-id "$GROUP_ID" --assignee-principal-type Group \
  --role dce03f8d-857f-4e40-a90d-67770fa6ecd2 --scope "$GATEWAY_ID/workspaces/default/toolServers/$MCP_SERVER" -o none
echo "🔐 The group has AI Gateway Tools User on $MCP_SERVER"
echo "⏳ Role assignments and new servers can take a few minutes to apply"
