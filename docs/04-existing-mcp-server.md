# 04 — Scenario 2: Existing MCP server (Microsoft Learn) behind APIM

Date: 2026-12-18. Status: **deployed**. Discovery chain verified without a token; the happy path (login + tools call) is pending a real MCP client.

## How to put an existing MCP server behind APIM

Requirements on the remote server (APIM docs): MCP `2025-06-18` or later, over Streamable HTTP or SSE. APIM proxies **tools and resources**, but not prompts.

You need 3 resources (`infra/modules/learn-mcp.bicep`):

1. **Backend**: the remote server's full MCP URL.
   ```bicep
   resource backend 'Microsoft.ApiManagement/service/backends@2024-06-01-preview' = {
     name: 'learn-mcp-backend'
     properties: { url: 'https://learn.microsoft.com/api/mcp', protocol: 'http' }
   }
   ```
2. **MCP API** in pass-through mode: `type: 'mcp'`, plus `backendId` and `mcpProperties.transportType`. This one has no `mcpTools`. Its tools are whatever the remote server advertises.
   ```bicep
   properties: {
     type: 'mcp'
     path: 'learn-mcp'                 // client URL: <gateway>/learn-mcp/mcp
     backendId: backend.name
     mcpProperties: { transportType: 'streamable' }
   }
   ```
3. **Policy**: the governance layer, in `policies/apis/learn-mcp.xml`.

Compare with scenario 1 (REST as MCP), where APIM *builds* the MCP server and `mcpTools` maps each tool to a REST operation. In scenario 2, APIM only *fronts* a server that already exists.

## Governance applied

| Policy | Where | Effect |
|---|---|---|
| `include-fragment mcp-validate-jwt` | inbound | Auth0 JWT required (iss, aud, `mcp:tools`). The token is removed before it reaches the backend. |
| `rate-limit-by-key` on the JWT `sub` | inbound | 10 calls per 60 s per user. Responds 429 with `x-ratelimit-remaining`. |
| `set-header x-mcp-gateway` | outbound | Shows that the response came through the gateway. |
| `include-fragment mcp-auth-challenge` | on-error | 401 + `WWW-Authenticate: Bearer resource_metadata=...` |

## Refactor: shared policy fragments

The auth logic moved out of `petstore-mcp.xml` into 2 policy fragments that both MCP servers include:

- `policies/fragments/mcp-validate-jwt.xml` (inbound)
- `policies/fragments/mcp-auth-challenge.xml` (on-error)

Defined in `infra/modules/mcp-auth.bicep` as `Microsoft.ApiManagement/service/policyFragments`. A new MCP server gets Auth0 by adding 2 `include-fragment` lines.

## What-if (2026-12-18)

- 5 creates: the `learn-mcp` API, its policy, the backend, and 2 fragments.
- `petstore-mcp` policy: modified to use the fragments.
- Other modifications are noise: XML formatting, server-filled defaults (`isAgent`, `subscriptionKeyParameterNames`), and metadata from the OpenAPI import.

## Direct check of the remote server

`initialize` against `https://learn.microsoft.com/api/mcp` returns `protocolVersion 2025-06-18` and `serverInfo: Microsoft Learn MCP Server`, so it is compatible.

## Apply result and a bug found (2026-12-18)

Applied. Both MCP servers return 401 without a token, and the 2 fragments exist in APIM.

**Bug**: for the pass-through `learn-mcp`, APIM **rewrites** the `WWW-Authenticate` header to `resource_metadata=".../learn-mcp/.well-known/oauth-protected-resource"`, and that path went through `validate-jwt`. A client would get 401 when it fetched the metadata and could never reach Auth0. `petstore-mcp` (REST as MCP) is not rewritten.

**Fix (applied 2026-12-18)**:

- The metadata body moved to a new fragment, `mcp-protected-resource-metadata`.
- `oauth-protected-resource.xml` now includes that fragment.
- `learn-mcp.xml` answers any `*.well-known/oauth-protected-resource` path with that fragment **before** `validate-jwt`.
- What-if: 1 create (the fragment) and 12 modifications. The real changes are the `learn-mcp` and `oauth-protected-resource` policies; the rest is formatting and default-value noise.

### Verification after the fix

| Check | Result |
|---|---|
| `petstore-mcp` without token | 401, `resource_metadata=<gateway>/.well-known/oauth-protected-resource` |
| `learn-mcp` without token | 401, `resource_metadata=<gateway>/learn-mcp/.well-known/oauth-protected-resource` (rewritten by APIM) |
| `GET /learn-mcp/.well-known/oauth-protected-resource` | **200**, the same JSON as the root metadata (previously 401) |
| `GET /.well-known/oauth-protected-resource` | 200 |

## Next

Happy-path test with Claude Code for both servers: DCR, Auth0 login, then `tools/call`. After that, check that the rate limit returns 429 on `learn-mcp` once a user goes past 10 calls/min.

## Fix (2026-12-18): APIM appends `/mcp` to the backend URL

With a real token, `learn-mcp` returned 404 `Profile 'mcp' not found` and `deepwiki-mcp` returned 404 `Not Found`. For pass-through MCP APIs, APIM forwards to `<backend url>/mcp`. Backends set to the full endpoint (`.../api/mcp`) therefore received `.../api/mcp/mcp`. Calling `/mcp/mcp` directly returns 404 on Learn, DeepWiki and Context7.

Fix: backends hold the **base** URL:

- `https://learn.microsoft.com/api`
- `https://mcp.deepwiki.com`
- `https://mcp.context7.com`

The `mcpServerUrl` parameter is documented as "base URL, without `/mcp`". Note that the AI-Gateway lab sample uses the full URL.

Verified with an Auth0 token: `initialize` returns 200 with the remote `serverInfo` (Microsoft Learn MCP Server; DeepWiki 4.0.2), and `tools/list` returns each server's tools.
