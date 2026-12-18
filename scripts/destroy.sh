#!/usr/bin/env bash
# Tears down the POC: deletes the RG, then purges the soft-deleted APIM
# (APIM keeps soft-deleted instances for 48h and blocks reusing the name).
set -euo pipefail

rg="rg-mcp-apim-poc"
location="eastus"

apim="$(az apim list -g "$rg" --query "[0].name" -o tsv 2>/dev/null || true)"
az group delete -n "$rg" --yes
if [[ -n "$apim" ]]; then
  az apim deletedservice purge --service-name "$apim" --location "$location"
fi
echo "Destroyed $rg${apim:+ and purged $apim}"
