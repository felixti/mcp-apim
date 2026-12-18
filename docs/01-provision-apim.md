# 01 — Provision APIM (Developer)

Date: 2026-12-18. Approved by the owner in chat ("provisione um developer").

## Decisions

| Item | Value | Why |
|---|---|---|
| Tier | Developer (classic), 1 unit | Cheapest tier with MCP support (~R$282/month). See [00-discovery](00-discovery.md). |
| Resource group | `rg-mcp-apim-poc` (new) | Isolated cost; teardown = delete RG. |
| Region | `eastus` | Same region as `aks-lab` and `kv-agentpoc-jt75`. |
| IaC | Bicep (MIT), deployed with az CLI (MIT) | Policies live as XML files in `policies/` and Bicep loads them with `loadTextContent`. OpenTofu/azurerm are MPL-2.0, which the project's license rule rules out. |
| Identity | System-assigned managed identity | Used later to read secrets from Key Vault as APIM named values. |
| Lifecycle | Delete after validation | Tag `lifecycle=delete-after-validation`. |

## What gets created

Output of `scripts/deploy.sh what-if`: 3 resources to create.

- `Microsoft.Resources/resourceGroups/rg-mcp-apim-poc`
- `Microsoft.ApiManagement/service/apim-mcppoc-ommuh4` (Developer)
- `.../policies/policy`: global policy from `policies/global.xml`

## Steps

```bash
az bicep install          # one-time, Bicep CLI v0.50.24
scripts/deploy.sh what-if # preview
scripts/deploy.sh apply   # create (~30-45 min for Developer)
```

The `publisherEmail` parameter comes from the signed-in az account at deploy time. It is a `@secure()` parameter, so it is not committed, not printed, and not kept in the deployment history.

## Teardown

```bash
scripts/destroy.sh   # deletes the RG, then purges the soft-deleted APIM
```

APIM soft-deletes instances for 48 h, and the name cannot be reused until the instance is purged.

## Result

_(filled in after the apply finishes)_
