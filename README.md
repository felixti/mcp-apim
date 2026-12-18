# mcp-apim

POC: Azure API Management (Developer tier) as an MCP gateway. It tests two scenarios:

1. A REST API exposed as an MCP server.
2. An existing MCP server exposed and governed through APIM.

The APIM instance is temporary and gets deleted once the POC validates.

## Layout

```
infra/          Bicep (subscription scope) — RG + APIM
  modules/      apim.bicep
policies/       APIM policies as XML, loaded by Bicep (one file per scope)
scripts/        deploy.sh (what-if | apply), destroy.sh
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
  - `mcp-validate-jwt`: Auth0 JWT validation, used in inbound.
  - `mcp-auth-challenge`: 401 + `WWW-Authenticate resource_metadata`, used in on-error.
- MCP caveat: never read `context.Response.Body` in policies that cover MCP servers, because it breaks streaming.
