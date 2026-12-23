#!/usr/bin/env bash
# Deploys infra/main.bicep at subscription scope with the az CLI.
#   scripts/deploy.sh what-if   -> preview only (default)
#   scripts/deploy.sh apply     -> create/update (needs explicit approval)
# The publisher email comes from the signed-in az account and is never printed.
set -euo pipefail

cd "$(dirname "$0")/.."
mode="${1:-what-if}"
location="eastus"
deployment="mcp-apim-poc"

APIM_PUBLISHER_EMAIL="${APIM_PUBLISHER_EMAIL:-$(az account show --query user.name -o tsv)}"

common=(
  --location "$location"
  --name "$deployment"
  --template-file infra/main.bicep
  --parameters publisherEmail="$APIM_PUBLISHER_EMAIL"
)

# Mask emails and subscription ids in anything az prints (what-if shows current values).
redact() { sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<redacted-email>/g; s#/subscriptions/[0-9a-fA-F-]+#/subscriptions/***#g'; }

case "$mode" in
  what-if) az deployment sub what-if "${common[@]}" --only-show-errors 2>&1 | redact ;;
  apply)
    az deployment sub create "${common[@]}" --only-show-errors \
      --query "properties.outputs.{rg:resourceGroupName.value, apim:apimName.value, gateway:gatewayUrl.value, petstoreMcp:petstoreMcpEndpoint.value, learnMcp:learnMcpEndpoint.value, deepwikiMcp:deepwikiMcpEndpoint.value, context7Mcp:context7McpEndpoint.value, cloudflareDocsMcp:cloudflareDocsMcpEndpoint.value}" -o table 2>&1 | redact
    ;;
  *) echo "usage: $0 [what-if|apply]" >&2; exit 2 ;;
esac
