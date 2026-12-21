# 06 — One protected resource per MCP server (no lateral token reuse)

Date: 2026-12-21. Replaces the single gateway-wide audience from [02](02-auth0-idp.md).

## Problem

Before this change every MCP server shared one OAuth resource: audience = `https://<gateway>/`.

- A token obtained for one server (say petstore) was accepted by every other server, except where the `azp` client-type rule blocked it.
- With one scope for everything, you couldn't grant petstore to a user or client and deny learn.
- The MCP authorization spec says the client sends `resource=<canonical URI of the MCP server>` (RFC 8707), and the server must accept only tokens issued for it. The spec allows a base URI, but the most specific URI is the recommended one.

## Design

**resource = audience = Auth0 API identifier = `<gateway>/<server>/mcp`**, one per server.

Isolation is enforced twice:

| Layer | Control | Effect |
|---|---|---|
| Auth0 | One API (resource server) per MCP server | Each token's `aud` names exactly one server |
| Auth0 | API access policy `subject_type_authorization.user = require_client_grant`, `client = deny_all` | Auth0 issues a token only to the clients that have a grant on that API. There are no machine-to-machine tokens. |
| Auth0 | Grant matrix (below) | context7 can't be reached by third-party clients, and deepwiki can't be reached by the pre-registered client: the denial happens at the IdP |
| Auth0 | No `default_audience`, plus `resource_parameter_profile: compatibility` | A client must name the resource (RFC 8707). If it names none, it gets no API token. |
| Auth0 | `authorization_response_iss_parameter_supported` (RFC 9207) | Mix-up attack protection |
| Auth0 | `token_lifetime` 900 s | A leaked token is useful for 15 minutes at most |
| APIM | `validate-jwt` audience = `mcpResource`, built from `context.Api.Path` | A token for another server gets 401. The audience never comes from request input. |
| APIM | `azp` client-type fragments (CIMD-only / pre-registered-only) | Kept as the second line of defense |
| APIM | `Authorization` header deleted after validation | The token is never passed through to a backend |
| APIM | Protected Resource Metadata per server; the root returns 404 | No gateway-wide resource exists to ask for |

Grant matrix (`scripts/auth0-setup.sh`):

| Server | Third-party (DCR / CIMD) | Pre-registered client |
|---|---|---|
| petstore-mcp | yes | yes |
| learn-mcp | yes | yes |
| deepwiki-mcp | yes (APIM still requires CIMD) | **no** |
| context7-mcp | **no** | yes |

## APIM implementation

- Named values: `mcp-gateway-url` (gateway URL, no trailing slash) and `mcp-server-paths` (allow-list, comma-separated). `mcp-audience` is no longer used.
- Fragment `mcp-resource`, the first include in every MCP policy:
  `mcpResource = {{mcp-gateway-url}}/ + context.Api.Path.Trim('/') + /mcp`.
  `context.Api.Path` starts with `/`, so it needs the `Trim`. Without it the value is `https://host//learn-mcp/mcp`. The smoke test caught this.
- `mcp-validate-jwt`: `<audience>@((string)context.Variables["mcpResource"])</audience>`, plus `require-expiration-time` and `require-signed-tokens` set explicitly.
- `mcp-protected-resource-metadata`: the body is built with `JObject`, and `resource` = `mcpResource`.
- `mcp-auth-challenge`: `resource_metadata` points to the RFC 9728 path-inserted URL `<gw>/.well-known/oauth-protected-resource/<server>/mcp`. The challenge also carries `scope="mcp:tools"`, and adds `error="invalid_token"` only when a token was sent (RFC 6750 §3). For pass-through APIs, APIM still rewrites the challenge to `<gw>/<server>/.well-known/oauth-protected-resource`. Both URLs serve the same document.
- `oauth-protected-resource` API: answers only `/.well-known/oauth-protected-resource/<allow-listed server>/mcp`. Everything else, including the root, returns 404.

Gotcha: a JSON error body containing `<server>` is parsed as an XML tag, and the deployment fails with `The 'server' start tag ... does not match the end tag of 'set-body'`. Write `{server}` instead.

### Where `mcpResource` is set and read

| Where | What |
|---|---|
| `policies/fragments/mcp-resource.xml` | **Sets it** for every MCP server: `"{{mcp-gateway-url}}/" + context.Api.Path.Trim('/') + "/mcp"` |
| `policies/apis/{petstore,learn,deepwiki,context7}-mcp.xml` | Include `mcp-resource` as the **first** inbound step |
| `policies/apis/oauth-protected-resource.xml` | **Sets it itself** (its own path is `.well-known/...`): from the URL suffix, only for servers in `{{mcp-server-paths}}` |
| `policies/fragments/mcp-validate-jwt.xml` | **Reads it** as the expected token audience |
| `policies/fragments/mcp-protected-resource-metadata.xml` | **Reads it** as the metadata `resource` |
| `infra/modules/mcp-auth.bicep` | Creates the named values `mcp-gateway-url` and `mcp-server-paths` that feed it |

The value comes from APIM configuration (the gateway URL and the API path), never from the request. So a client can't choose which audience is checked.

## Auth0 implementation

`scripts/auth0-setup.sh` is idempotent. If an API already exists, the script re-applies its settings (PATCH).

- The tenant patch sets: `resource_parameter_profile: "compatibility"`, `authorization_response_iss_parameter_supported: true`, and `default_audience: ""`, plus DCR strict and CIMD.
- One API per server: scope `mcp:tools`, RS256, 900 s, offline access, access policy as above.
- Grants: `default_for: third_party_clients` (DCR and CIMD) and/or an explicit grant for the pre-registered client, both `subject_type: user`.
- `--remove-legacy` deletes the old `<gateway>/` API and its grants.

Auth0 tokens list `aud` as an array: `[<server>/mcp, https://<tenant>/userinfo]`. The second entry appears because `openid` is requested. APIM matches either entry, so this is harmless.

## Verification (2026-12-21)

`scripts/smoke-test.sh`: all ok. It now also checks that:
- the root metadata and the metadata of an unknown server return 404;
- `resource` equals the server URL in both metadata URLs;
- Auth0 advertises RFC 9207.

`scripts/get-token.py <server>` uses the pre-registered client and sends `resource=` instead of `audience=`, like an MCP client.

| Request | Result |
|---|---|
| `get-token.py petstore-mcp` / `learn-mcp` / `context7-mcp` | token, `aud` = that server, 15 min |
| `get-token.py deepwiki-mcp` | **denied by Auth0**: `Client "<prereg>" is not authorized to access resource server ".../deepwiki-mcp/mcp"` |
| petstore `tools/call getInventory` | 200, live data |
| context7 `tools/list` | `resolve-library-id`, `query-docs` |

`scripts/lateral-test.sh` checks every token against every server:

```
token (aud) \ server      petstore-mcp  learn-mcp     deepwiki-mcp  context7-mcp
context7-mcp              401 ok        401 ok        401 ok        200 ok
learn-mcp                 401 ok        200 ok        401 ok        401 ok
petstore-mcp              200 ok        401 ok        401 ok        401 ok
RESULT: ok, no lateral reuse
```

Legacy cleanup (2026-12-21): `auth0-setup.sh --remove-legacy` deleted the gateway-wide API `<gateway>/` and its grant. Only the four per-server APIs remain.

## Not done (possible next steps)

- **Sender-constrained tokens (DPoP, RFC 9449):** these would make a stolen token useless without the client's key. MCP clients don't support DPoP yet, and Auth0 offers it only on some plans.
- **RFC 9068 token profile** (`typ: at+jwt`, `client_id` claim): Auth0 offers it as the `rfc9068_profile` dialect. Moving to it would require the `azp` fragments to read `client_id`.
- **Per-tool scopes** (for example `petstore:read`): today audience isolation is per server, and the scope is the same on every server.
- **Refresh token rotation** for the pre-registered client.
