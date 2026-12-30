#!/usr/bin/env bash
# Registers the web app, limits it to the group, consents for the agent identity, sets the agent's endpoint rules,
# and writes chat-app/.env. The steps marked "admin" need an administrator (see ADMIN_CONFIG_DIR).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh
: "${AGENT_NAME:?}" "${GROUP_ID:?}" "${APP_NAME:?}"

GRAPH=https://graph.microsoft.com
AI_GATEWAY_APP=18550318-e177-4205-a743-6816d6fcdc3f
admin() {
  if [ -n "${ADMIN_CONFIG_DIR:-}" ]; then AZURE_CONFIG_DIR="$ADMIN_CONFIG_DIR" az "$@"; else az "$@"; fi
}
retry() {
  local attempt
  for attempt in {1..12}; do
    "$@" 2>/dev/null && return 0
    [ "$attempt" -lt 12 ] && sleep 10
  done
  "$@"
}

AGENT="$(az rest --method get --resource https://ai.azure.com --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1" -o json)"
BLUEPRINT_ID="$(jq -r .blueprint.client_id <<< "$AGENT")"
AGENT_IDENTITY_ID="$(jq -r .instance_identity.client_id <<< "$AGENT")"

# Public client with PKCE: the local web app holds no secret or certificate
APP_ID="$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv)"
[ -n "$APP_ID" ] || APP_ID="$(az ad app create --display-name "$APP_NAME" --sign-in-audience AzureADMyOrg \
  --public-client-redirect-uris http://localhost:8400/auth/callback --query appId -o tsv)"
echo "👤 App $APP_NAME: $APP_ID"

# Preauthorize the app on the agent's blueprint (you own it), so users see no prompt for access_agent
BLUEPRINT="$(retry az rest --method get -o json --url "$GRAPH/beta/applications(appId='$BLUEPRINT_ID')")"
SCOPE_ID="$(jq -r '.api.oauth2PermissionScopes[] | select(.value == "access_agent") | .id' <<< "$BLUEPRINT")"
az rest --method patch -o none --url "$GRAPH/beta/applications/$(jq -r .id <<< "$BLUEPRINT")/microsoft.graph.agentIdentityBlueprint" \
  --headers Content-Type=application/json OData-Version=4.0 \
  --body "$(jq -nc --arg a "$APP_ID" --arg s "$SCOPE_ID" '{api: {preAuthorizedApplications: [{appId: $a, permissionIds: [$s]}]}}')"
echo "🔑 The blueprint preauthorizes the app"

# admin: only members of the group can sign in to the app
SP_ID="$(admin ad sp list --filter "appId eq '$APP_ID'" --query "[0].id" -o tsv)"
[ -n "$SP_ID" ] || SP_ID="$(retry admin ad sp create --id "$APP_ID" --query id -o tsv)"
admin rest --method patch -o none --url "$GRAPH/v1.0/servicePrincipals/$SP_ID" --headers Content-Type=application/json \
  --body '{"appRoleAssignmentRequired":true}'
if [ -z "$(admin rest --method get --url "$GRAPH/v1.0/servicePrincipals/$SP_ID/appRoleAssignedTo" \
  --query "value[?principalId=='$GROUP_ID'].id" -o tsv)" ]; then
  admin rest --method post -o none --url "$GRAPH/v1.0/servicePrincipals/$SP_ID/appRoleAssignedTo" \
    --headers Content-Type=application/json --body "$(jq -nc --arg g "$GROUP_ID" --arg r "$SP_ID" \
    '{principalId: $g, resourceId: $r, appRoleId: "00000000-0000-0000-0000-000000000000"}')"
fi
echo "🔐 Assignment required, and the group is assigned"

# admin: the agent identity may call AI Gateway for every user who reaches it
AGENT_SP="$(retry admin ad sp show --id "$AGENT_IDENTITY_ID" --query id -o tsv)"
GATEWAY_SP="$(admin ad sp show --id "$AI_GATEWAY_APP" --query id -o tsv 2>/dev/null || admin ad sp create --id "$AI_GATEWAY_APP" --query id -o tsv)"
if [ -z "$(admin rest --method get --url "$GRAPH/v1.0/oauth2PermissionGrants?\$filter=clientId eq '$AGENT_SP'" \
  --query "value[?resourceId=='$GATEWAY_SP'].id" -o tsv)" ]; then
  admin rest --method post -o none --url "$GRAPH/v1.0/oauth2PermissionGrants" --headers Content-Type=application/json \
    --body "$(jq -nc --arg c "$AGENT_SP" --arg r "$GATEWAY_SP" \
    '{clientId: $c, consentType: "AllPrincipals", resourceId: $r, scope: "Data.All"}')"
fi
echo "✅ Admin consent for Data.All to the agent identity"

# Accept blueprint tokens only from the web app. The update replaces the array, so it repeats the Entra scheme
az rest --method patch -o none --resource https://ai.azure.com --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1" \
  --headers Content-Type=application/merge-patch+json \
  --body "$(jq -nc --arg a "$APP_ID" '{agent_endpoint: {authorization_schemes: [
    {type: "Entra", isolation_key_source: {kind: "Entra"}},
    {type: "AgentBlueprint", isolation_key_source: {kind: "Entra"}, token_validation_rules: {allowed_clients: [$a]}}]}}')"
echo "🔐 The agent accepts blueprint tokens from the web app only"

printf 'TENANT_ID=%s\nCLIENT_ID=%s\nBLUEPRINT_SCOPE=api://%s/access_agent\nPROJECT_ENDPOINT=%s\nAGENT_NAME=%s\n' \
  "$TENANT_ID" "$APP_ID" "$BLUEPRINT_ID" "$PROJECT_ENDPOINT" "$AGENT_NAME" > chat-app/.env
echo "📄 Wrote chat-app/.env"
