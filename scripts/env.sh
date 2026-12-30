# Loads config.env and derives the IDs and URLs. Source it from the repository root: . scripts/env.sh
if [ ! -f config.env ]; then
  echo "🚨 Copy config.env.example to config.env and fill it in" >&2
  return 1
fi
set -a
. ./config.env
SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"
PROJECT_ID="/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$FOUNDRY_RG/providers/Microsoft.CognitiveServices/accounts/$FOUNDRY_ACCOUNT/projects/$PROJECT"
PROJECT_ENDPOINT="$(az rest --method get --url "https://management.azure.com$PROJECT_ID?api-version=2025-10-01-preview" --query 'properties.endpoints."AI Foundry API"' -o tsv)"
PROJECT_ENDPOINT="${PROJECT_ENDPOINT%/}"
GATEWAY_ID="/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$GATEWAY_RG/providers/Microsoft.ApiManagement/aigateways/$GATEWAY"
MCP_URL="https://$(az aigateway show -g "$GATEWAY_RG" -n "$GATEWAY" --query properties.frontend.defaultHostname -o tsv)/default/toolservers/$MCP_SERVER/mcp"
NAMESPACE_ID="/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$NAMESPACE_RG/providers/Microsoft.Web/connectorGateways/$NAMESPACE"
set +a
echo "🌐 Project: $PROJECT_ENDPOINT"
echo "🌐 MCP server: $MCP_URL"
