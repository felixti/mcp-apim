# 03 — Scenario 1: Swagger Petstore REST API as an MCP server

Date: 2026-12-18. Status: step 1 (no auth) **deployed and verified**; step 2 (Auth0) written, pending approval.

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

## Step 1 result (2026-12-18)

Applied with `scripts/deploy.sh apply`. MCP endpoint: `https://apim-mcppoc-ommuh4.azure-api.net/petstore-mcp/mcp`.

Smoke test with curl over Streamable HTTP, protocol `2025-06-18`:

- `initialize` returns `serverInfo: Azure API Management 1.0.0` and capabilities `tools.listChanged`. No `mcp-session-id` header is returned, so the server is stateless.
- `notifications/initialized` returns 202.
- `tools/list` returns the 5 tools.
- `tools/call getInventory` returns `isError: false` with live Petstore inventory JSON.

## Step 2: Auth0 (code in `infra/modules/mcp-auth.bicep`, `policies/apis/petstore-mcp.xml`)

- Named values (not secret): `auth0-issuer`, `mcp-audience` (the gateway root), `mcp-scope`.
- API `oauth-protected-resource` at `/.well-known/oauth-protected-resource`, with a `/*` path-suffixed variant. It returns the RFC 9728 JSON `{resource, authorization_servers, scopes_supported}`.
- `petstore-mcp` policy:
  - `validate-jwt` with Auth0 OIDC discovery, checking audience, issuer and the `mcp:tools` scope.
  - Deletes the `Authorization` header before calling the backend, so the token never reaches the public Petstore.
  - In `on-error`, when `validate-jwt` fails it returns 401 with `WWW-Authenticate: Bearer resource_metadata="<gateway>/.well-known/oauth-protected-resource"`.
- What-if noise on `petstore`: properties such as contact, license and description show as removed. They come from the OpenAPI import and are restored when the spec is re-imported.

## Step 2 result (2026-12-18)

Applied. Negative-path checks with curl:

| Check | Result |
|---|---|
| `initialize` without token | 401, with `WWW-Authenticate: Bearer resource_metadata="https://apim-mcppoc-ommuh4.azure-api.net/.well-known/oauth-protected-resource"` |
| `initialize` with a bogus token | 401 |
| `GET /.well-known/oauth-protected-resource` | 200, JSON with `resource` = gateway root and `authorization_servers` = Auth0 issuer |
| `GET /.well-known/oauth-protected-resource/petstore-mcp/mcp` | 200 (path-suffixed form) |
| Auth0 `/.well-known/oauth-authorization-server` | 200 |

The happy path (a real MCP client doing DCR, user login, then a tools call) is tested next with Claude Code.

## Step 3: block direct REST access (owner decision 2026-12-18, applied)

The REST API `/petstore` answered 200 without any auth, because the subscription key was removed and Auth0 only covers the MCP servers. Decision: the Petstore must be reachable **only** through `petstore-mcp`.

- Policy `policies/apis/petstore.xml` returns 403 when `context.Request.OriginalUrl.Path` targets `/petstore`.
- It keys on the **original** URL because MCP tool calls run the `petstore` operations internally, and their original URL is `/petstore-mcp/mcp`.
- Verifying `tools/call` after this change needs an Auth0 token, so it has to run through a real MCP client login.

Result after apply:

- `GET /petstore/store/inventory` returns 403 `{"error":"forbidden",...}`.
- `GET /petstore` returns 404, because no operation matches.
- `scripts/smoke-test.sh` passes everything; the 403 check is now part of it.
- [x] `tools/call` on `petstore-mcp` with a real token: broken at first, fixed below. If it returns 403, the original-URL check is wrong for MCP tool calls; the fallback is to remove `petstorePolicy`.

## Fix (2026-12-18): the REST block also blocked MCP tool calls

With a real token, `tools/call getInventory` returned the 403 body. A temporary diagnostic body (header **names** only) compared the two paths:

| | MCP tool call | Direct REST call |
|---|---|---|
| `OriginalUrl` | `/petstore/store/inventory` | `/petstore/store/inventory` (the same, so it can't tell them apart) |
| `IpAddress` | `127.0.0.1` (APIM internal loopback dispatch) | the client's public IP |
| Headers | adds `X-Forwarded-For` | — |

New rule: block when `context.Request.IpAddress != "127.0.0.1"`. `IpAddress` is the TCP peer, so a client can't spoof it; a forged `X-Forwarded-For: 127.0.0.1` still gets 403. The diagnostic body was removed.

Verified with an Auth0 token:

- `tools/call getInventory` returns live inventory.
- Direct `GET /petstore/store/inventory` returns 403.
- A direct call with a spoofed `X-Forwarded-For` returns 403.
