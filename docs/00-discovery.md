# 00 — Discovery: APIM tier for the MCP POC

Date: 2026-12-18. Status: research only, nothing created in Azure.

## Goal

Run a development Azure API Management (APIM) instance for a POC that tests MCP in two ways:

1. **REST API as MCP server**: an existing REST API, imported into APIM, exposed as MCP tools.
2. **Existing MCP server**: a remote MCP server put behind APIM for governance (auth, rate limits, logging).

## MCP support by tier (Microsoft Learn, pages updated 2026-06 to 2026-10)

| Tier | REST → MCP | Existing MCP |
|---|---|---|
| Consumption | no (not in the "applies to" list) | no |
| Developer (classic) | yes | yes |
| Basic / Standard / Premium (classic) | yes | yes |
| Basic v2 / Standard v2 / Premium v2 | yes | yes |

Limitations:

- REST API as MCP: **tools only**. MCP resources and prompts are not supported.
- Existing MCP server: tools and resources; no prompts. The server must implement MCP `2025-06-18` or later, over Streamable HTTP or SSE.
- MCP is **not supported in APIM workspaces**.
- Diagnostics: set "Number of payload bytes to log" for Frontend Response to `0`, and never read `context.Response.Body` in MCP policies, because both buffer the response and break streaming.
- Early-access MCP features ship through the optional *AI Gateway* release channel. The base features do not need it.

Sources:
- https://learn.microsoft.com/azure/api-management/mcp-server-overview
- https://learn.microsoft.com/azure/api-management/export-rest-mcp-server
- https://learn.microsoft.com/azure/api-management/expose-existing-mcp-server
- https://learn.microsoft.com/azure/api-management/api-management-features
- https://learn.microsoft.com/azure/api-management/v2-service-tiers-overview

## Provisioning time

The docs give no exact figure. Commonly observed: classic Developer takes **~30–45 min** to create, and deleting it is also slow. v2 tiers take **minutes** ("deploy … in minutes").

## Cost (Azure Retail Prices API, BRL, pay-as-you-go, fetched 2026-12-18)

The same unit price applies in `eastus` and `brazilsouth`. Month = 730 h.

| Tier | BRL / hour | BRL / month | Notes |
|---|---|---|---|
| Developer | 0.386 | ~282 | No SLA, single unit. Cheapest option with MCP support. |
| Basic (classic) | 1.183 | ~864 | No advantage over Developer for this POC. |
| Basic v2 | 1.206 | ~881 | Fast provisioning; first 10M calls/month included, then R$0.176 per 10K. |
| Standard v2 | 5.629 | ~4,109 | Adds VNet integration. More than this POC needs. |
| Premium / Premium v2 | ~22.5 | ~16,400 | Out of scope. |

APIM cannot be stopped. It bills until it is **deleted**.

## Decision (pending approval)

- Tier: **Developer**.
- Resource group: a **new** RG, `rg-mcp-apim-poc`, in `eastus`, the region of `aks-lab` and `kv-agentpoc-jt75`.
- IaC: see the license note below.

## License note on IaC

The project rule allows only MIT or Apache licenses.

- OpenTofu and the `azurerm` and `azapi` providers are **MPL-2.0**, which the rule does not allow.
- Bicep and the Azure CLI are **MIT**, which it allows.
