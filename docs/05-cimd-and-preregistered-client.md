# 05 — Client registration methods: CIMD vs pre-registered client id

Date: 2026-12-18. Status: **Auth0 and APIM applied**. Negative paths verified; the happy path and the 403 cross-checks need a real login.

## Background: how an MCP client gets a `client_id`

Before an OAuth flow, an MCP client needs a `client_id` at the authorization server (Auth0). The MCP authorization spec (2025-11-25) lists 3 ways to get one, in this order of preference:

| Priority | Method | How it works | `azp` in the Auth0 access token |
|---|---|---|---|
| 1 | **Pre-registered** | An admin creates the app in Auth0. The client is configured with a fixed `client_id`, e.g. `claude mcp add --client-id`. | the Auth0 client id, e.g. `RphpY0yu...` |
| 2 | **CIMD** (Client ID Metadata Document) | The `client_id` **is an HTTPS URL** that serves a JSON document describing the client (name, redirect URIs...). The AS fetches it, so the client needs no registration call. The AS advertises support with `client_id_metadata_document_supported: true`. | the CIMD URL, e.g. `https://claude.ai/oauth/claude-code-client-metadata` |
| 3 | **DCR** (Dynamic Client Registration) | The client `POST`s to `/oidc/register` and gets a new `client_id` back. | `tpc_...` (Auth0 third-party client) |

Why CIMD matters:

- DCR creates one app per client install and lets anyone write to the tenant.
- With CIMD, the client's identity is a URL on a domain its vendor controls, so the AS knows who the client really is (for example, `claude.ai` is Claude Code). Nothing piles up in the tenant.

## Auth0 configuration (applied with `scripts/auth0-setup.sh`, steps 5–6)

| Setting | Value | API field |
|---|---|---|
| CIMD registration | on | `tenants/settings.client_id_metadata_document_supported` |
| Dynamic CIMD registration (clients self-register at runtime) | on (available on the free plan) | `client_id_metadata_document_dynamic_registration_supported` |
| Pre-registered app `MCP pre-registered client` | native, first-party, public (`token_endpoint_auth_method: none`, PKCE), callbacks `http://localhost:8765/callback` and `http://127.0.0.1:8765/callback` | `POST /api/v2/clients` |

Checks:

- Auth0's `/.well-known/oauth-authorization-server` now returns `client_id_metadata_document_supported: true`. DCR's `registration_endpoint` is still there.
- `POST /api/v2/clients/cimd/preview` validated two real CIMD documents:
  - `https://claude.ai/oauth/claude-code-client-metadata` (Claude Code): valid, no violations.
  - `https://vscode.dev/oauth/client-metadata.json` (Visual Studio Code): valid, no violations.
- The API's user access policy is `allow_all`, so the first-party pre-registered app needs no client grant. The third-party default grant from step 2 already covers DCR and CIMD clients.
- Secrets: none. The pre-registered client is public (PKCE), so its `client_id` is a public identifier and is committed in `infra/modules/mcp-auth.bicep`.

Source: https://auth0.com/docs/get-started/auth0-overview/create-applications/register-applications-with-cimd and https://auth0.com/docs/ai-agents-mcp/personal-agents/tokens-and-claims. With the default Auth0 token profile, the CIMD URL is in `azp`; with RFC 9068 it is in `client_id`.

## APIM: one MCP server per registration method

| MCP server | Backend | Allowed clients | Fragment |
|---|---|---|---|
| `deepwiki-mcp` | `https://mcp.deepwiki.com/mcp` | CIMD only: `azp` starts with `https://` | `mcp-require-cimd-client` |
| `context7-mcp` | `https://mcp.context7.com/mcp` | Pre-registered only: `azp == {{mcp-preregistered-client-id}}` | `mcp-require-preregistered-client` |

Both remote servers answered `initialize` with protocol `2025-06-18` (checked directly, no APIM).

Policy order for each server (`policies/apis/{deepwiki,context7}-mcp.xml`):

1. Metadata path: answer with `mcp-protected-resource-metadata` before auth. This works around APIM's rewrite on pass-through servers, see [04](04-existing-mcp-server.md).
2. `mcp-validate-jwt`: issuer, audience and `mcp:tools` scope. Sets `context.Variables["jwt"]`.
3. Client-type check on `azp`. If it fails, return **403** `unauthorized_client`. 403 is right because the token is valid; the client type is what is not allowed. Use 401 only for a missing or bad token.
4. On error: `mcp-auth-challenge` returns 401 with `WWW-Authenticate: Bearer resource_metadata=...`.

New reusable pieces:

- `infra/modules/mcp-passthrough.bicep`: a generic pass-through MCP server (backend, MCP API and policy). A new remote server is about 10 lines in `main.bicep`.
- Named value `mcp-preregistered-client-id`.
- Fragments `mcp-require-cimd-client` and `mcp-require-preregistered-client`.

What-if: 9 creates. The 13 modifications are noise on resources that are already applied and unchanged (XML formatting and server-filled defaults).

## How to connect (Claude Code)

```bash
# CIMD: no flags needed. The client sees client_id_metadata_document_supported and uses its CIMD URL.
claude mcp add --transport http deepwiki https://apim-mcppoc-ommuh4.azure-api.net/deepwiki-mcp/mcp

# Pre-registered: fixed client id and the callback port registered in Auth0.
claude mcp add --transport http context7 https://apim-mcppoc-ommuh4.azure-api.net/context7-mcp/mcp \
  --client-id RphpY0yuPH6tmjbUBxMXB415ibFHFobx --callback-port 8765
```

Expected cross-checks:

- A pre-registered token on `deepwiki-mcp` returns 403.
- A CIMD token on `context7-mcp` returns 403.
- `petstore-mcp` and `learn-mcp` accept any valid Auth0 token, whether it came from DCR, CIMD or the pre-registered client.

## Apply result (2026-12-18)

| Check | `deepwiki-mcp` | `context7-mcp` |
|---|---|---|
| `initialize` without token | 401 + `resource_metadata=<gateway>/deepwiki-mcp/.well-known/oauth-protected-resource` | 401 + `resource_metadata=<gateway>/context7-mcp/.well-known/oauth-protected-resource` |
| Rewritten metadata path | 200 | 200 |
| Bogus token | 401 | 401 |

Still to verify with a browser login (owner):

- [ ] `deepwiki` connected through CIMD: `tools/call` succeeds.
- [ ] `context7` connected with `--client-id`: `tools/call` succeeds.
- [ ] Cross-checks: each server returns 403 to the other client type.

## First login attempt (2026-12-18)

DeepWiki through Claude Code: the CIMD registration worked (Auth0 log: `Create a dynamic CIMD client`). The login then failed on the audience trailing slash, now fixed; see [02](02-auth0-idp.md#fix-2026-12-18-audience-needs-a-trailing-slash). Retry the login.

## Second login attempt (2026-12-18)

The Claude Code login on DeepWiki succeeded: CIMD signup, login and token. The token claims are `aud=<gateway>/`, `scope=mcp:tools offline_access`, and `azp=https://claude.ai/oauth/claude-code-client-metadata`. This confirms that `azp` holds the CIMD URL.

- `deepwiki-mcp` then failed with a 404 from the backend URL bug, now fixed; see [04](04-existing-mcp-server.md).
- `context7-mcp` with the same CIMD token returned **403** `unauthorized_client`, as designed.

- [x] `deepwiki` through CIMD: authenticated, and `initialize` and `tools/list` work through APIM.
- [x] Cross-check: a CIMD token on `context7-mcp` gets 403.
- [x] `context7` with the pre-registered client: token via `scripts/get-token.py context7-mcp`, then `tools/list` returns `resolve-library-id` and `query-docs` (2026-12-21).
- [x] Cross-check: the pre-registered client can't get a deepwiki token at all. Since [06](06-per-server-audience.md), Auth0 refuses it: `not authorized to access resource server`. APIM's 403 stays as the second line of defense.
