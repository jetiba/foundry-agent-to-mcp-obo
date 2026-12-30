#!/usr/bin/env bash
# Deletes the agent and the connection that setup.sh created. It doesn't touch the gateway or the MCP server.
set -euo pipefail

: "${PROJECT_ID:?resource ID of the Foundry project}"
: "${PROJECT_ENDPOINT:?endpoint of the Foundry project}"
: "${AGENT_NAME:?name of the agent to delete}"
: "${CONNECTION_NAME:?name of the project connection to delete}"

az rest --method delete -o none --resource https://ai.azure.com \
  --url "$PROJECT_ENDPOINT/agents/$AGENT_NAME?api-version=v1"
echo "🚮 Deleted the agent $AGENT_NAME"

az rest --method delete -o none \
  --url "https://management.azure.com$PROJECT_ID/connections/$CONNECTION_NAME?api-version=2025-10-01-preview"
echo "🚮 Deleted the connection $CONNECTION_NAME"
