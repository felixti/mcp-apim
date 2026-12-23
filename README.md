# mcp-apim

POC: Azure API Management (Developer tier) as an MCP gateway, with Auth0 as the IdP. It tests these scenarios:

| # | Scenario | MCP endpoint |
|---|---|---|
| 1 | REST API (Swagger Petstore) exposed as an MCP server | `https://apim-mcppoc-ommuh4.azure-api.net/petstore-mcp/mcp` |
| 2 | Existing MCP server (Microsoft Learn) governed through APIM | `https://apim-mcppoc-ommuh4.azure-api.net/learn-mcp/mcp` |
| 3a | Public MCP server (DeepWiki), **CIMD clients only** | `https://apim-mcppoc-ommuh4.azure-api.net/deepwiki-mcp/mcp` |
| 3b | Public MCP server (Context7), **pre-registered client id only** | `https://apim-mcppoc-ommuh4.azure-api.net/context7-mcp/mcp` |
| 3c | Public MCP server (Cloudflare docs), **DCR clients only** | `https://apim-mcppoc-ommuh4.azure-api.net/cloudflare-docs-mcp/mcp` |

Every server is its own OAuth protected resource. The resource is `<gateway>/<server>/mcp`, and each server has its own Auth0 API. A token is valid for one server only: there is no lateral reuse ([docs/06](docs/06-per-server-audience.md)). Every server requires an Auth0 access token with scope `mcp:tools`. MCP clients discover Auth0 through `/.well-known/oauth-protected-resource/<server>/mcp` (RFC 9728), get a `client_id` through pre-registration, CIMD or DCR (see [docs/05](docs/05-cimd-and-preregistered-client.md) and [docs/07](docs/07-dcr-client.md), which compares the three methods), and log in.

**To reproduce the POC from scratch, follow [docs/RUNBOOK.md](docs/RUNBOOK.md).** The individual steps and the reasoning behind them are in [`docs/`](docs/), from `00-discovery` to `07-dcr-client`.

The APIM instance is temporary and gets deleted once the POC validates.

## Layout

```
infra/          Bicep (subscription scope) — RG + APIM
  modules/      apim, mcp-auth, petstore, learn-mcp, mcp-passthrough (generic remote MCP)
policies/       APIM policies as XML, loaded by Bicep (one file per scope)
scripts/        deploy.sh (what-if | apply), auth0-setup.sh, smoke-test.sh, get-token.py, dcr-get-token.py, lateral-test.sh, destroy.sh
docs/           One numbered file per step (NN-*.md)
```

## Rules

- Every create or apply needs explicit approval. Run `scripts/deploy.sh what-if` first.
- Secrets go only in Key Vault `kv-agentpoc-jt75`. APIM reads them as Key Vault-backed named values.
- Never commit subscription ids, emails or keys.
- Use only MIT- or Apache-licensed tooling and dependencies.
- Every change to the resource (policies, APIs, settings) goes through this repo, with a doc in `docs/`.

## Policy conventions

- `policies/global.xml`: all APIs.
- `policies/apis/<api-name>.xml`: per API or MCP server.
- `policies/fragments/<fragment-id>.xml`: reusable policy fragments (`<fragment>` root), deployed as `Microsoft.ApiManagement/service/policyFragments` and included with `<include-fragment fragment-id="..."/>`:
  - `mcp-resource`: first include in every MCP policy. Sets `mcpResource` = `<gateway>/<api path>/mcp`, the server's own audience.
  - `mcp-validate-jwt`: Auth0 JWT validation (audience = `mcpResource`), used in inbound.
  - `mcp-auth-challenge`: 401 + `WWW-Authenticate resource_metadata`, used in on-error.
  - `mcp-require-cimd-client`: 403 unless the token's `azp` is a CIMD URL.
  - `mcp-require-dcr-client`: 403 unless `azp` is a DCR client id (`tpc_…`).
  - `mcp-require-preregistered-client`: 403 unless `azp` equals the pre-registered client id.
  - `mcp-protected-resource-metadata`: RFC 9728 metadata (`resource` = `mcpResource`), used by `/.well-known/oauth-protected-resource/<server>/mcp` and before auth in pass-through MCP servers.
- MCP caveat: never read `context.Response.Body` in policies that cover MCP servers, because it breaks streaming.
