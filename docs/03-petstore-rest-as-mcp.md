# 03 — Scenario 1: Swagger Petstore REST API as an MCP server

Date: 2026-12-18. Status: code written; what-if and apply wait for the APIM provisioning to finish.

## Source API

- Swagger Petstore, OpenAPI 3.0.4, Apache-2.0. Spec URL: `https://petstore3.swagger.io/api/v3/openapi.json`.
- The spec declares a relative server (`/api/v3`), so `serviceUrl` is set to `https://petstore3.swagger.io/api/v3`.
- The backend is a public, shared demo. Don't send real data to it.

## What gets deployed (`infra/modules/petstore.bicep`)

| Resource | Path | Notes |
|---|---|---|
| `apis/petstore` (REST) | `/petstore` | Imported with `openapi+json-link`. No subscription key (owner decision, 2026-12-18). |
| `apis/petstore-mcp` (`type: mcp`) | `/petstore-mcp/mcp` | 5 read-only tools. No subscription. Policy in `policies/apis/petstore-mcp.xml`. |

Tools: `findPetsByStatus`, `findPetsByTags`, `getPetById`, `getInventory`, `getOrderById`. Write operations are left out on purpose.

## Bicep shape for MCP APIs

`type: 'mcp'` and `mcpTools` are not in the Bicep type definitions yet; the Bicep reference documents only `mcpProperties` in 2025-09-01-preview. The working shape comes from `Azure-Samples/AI-Gateway` (MIT), `labs/mcp-from-api`, which uses API version `2024-06-01-preview`:

```bicep
properties: {
  type: 'mcp'
  path: 'petstore-mcp'
  mcpTools: [ { name: '<op>', operationId: '<rest api id>/operations/<op>', description: '...' } ]
}
```

The same lab's pass-through server, for scenario 2, uses `type: 'mcp'` + `backendId` + `mcpProperties.transportType: 'streamable'`.

## Plan

1. Smoke test without auth: `initialize`, `tools/list`, and `tools/call getInventory`, run with curl or MCP Inspector against `/petstore-mcp/mcp`.
2. Add Auth0: `validate-jwt`, a 401 with `WWW-Authenticate: Bearer resource_metadata=...`, and `/.well-known/oauth-protected-resource`. See [02](02-auth0-idp.md).
