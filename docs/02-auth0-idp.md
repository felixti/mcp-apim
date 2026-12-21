# 02 — Auth0 as the IdP for the MCP servers

> **Superseded in part (2026-12-21):** the single gateway-wide audience described here was replaced by one audience per MCP server. See [06](06-per-server-audience.md).

Date: 2026-12-18. Status: **Auth0 side done** (APIM policies pending).

## Why

MCP clients such as VS Code and Claude Code authenticate with OAuth 2.1. They discover the auth server, register themselves with Dynamic Client Registration (DCR), and send a bearer token to the MCP server.

APIM sits in front as the resource server: it validates the JWT, so the backends never deal with auth. Auth0's free plan works as the IdP for this.

## Target flow

```
MCP client ──(1) GET /mcp ─────────────────────────► APIM ── 401 + WWW-Authenticate (resource_metadata)
MCP client ──(2) GET /.well-known/oauth-protected-resource ─► APIM ── { authorization_servers: [auth0] }
MCP client ──(3) DCR + authorization code + PKCE ─► Auth0 ── access token (aud = MCP resource)
MCP client ──(4) GET /mcp  Bearer <jwt> ─────────► APIM validate-jwt ──► backend (REST API or MCP server)
```

## Auth0 setup

| Step | Who | Tool |
|---|---|---|
| Create a free account and tenant (US region) | owner (browser) | — |
| Log in to Auth0 CLI | owner (`auth0 login`, interactive) | Auth0 CLI (MIT) |
| Create the API (resource server). Identifier = the MCP resource URL on APIM. | Claude | Auth0 CLI |
| Set the tenant **Default Audience** to that identifier, for clients that don't send `audience` | Claude | Auth0 CLI / Management API |
| Enable DCR with `dynamic_client_registration_security_mode: "strict"` and default API permissions | Claude | Management API |
| Make a login connection available to third-party (DCR) apps | Claude | Management API |
| Create an M2M app for scripted tests. Store its client secret in `kv-agentpoc-jt75` only. | Claude | Auth0 CLI + az CLI |

Warning (Auth0 docs): open DCR lets anyone create applications in the tenant without a token. That is acceptable only for this throwaway POC tenant.

## APIM changes (Bicep, later step)

- Named values: `auth0-domain` and `auth0-audience`. These are not secrets.
- Policy on each MCP server: `validate-jwt`, using `openid-config` at `https://<tenant>/.well-known/openid-configuration`, plus a required `aud` claim.
- On 401, return `WWW-Authenticate` pointing to the protected resource metadata.
- Serve `/.well-known/oauth-protected-resource` (RFC 9728) from APIM.

## Sources

- https://auth0.com/docs/get-started/applications/dynamic-client-registration
- https://auth0.com/docs/get-started/tenant-settings
- https://auth0.com/docs/troubleshoot/product-lifecycle/deprecations-and-migrations/migrate-to-enhanced-security-third-party-applications

## Result (2026-12-18)

- Tenant: `dev-felixti.us.auth0.com` (free plan). Issuer: `https://dev-felixti.us.auth0.com/`.
- Auth0 CLI 1.41.0 (MIT), pinned in `mise.toml`. The owner logged in interactively with `auth0 login`.
- Configuration applied with `scripts/auth0-setup.sh`, which is idempotent:
  - API `APIM MCP POC`: identifier `https://apim-mcppoc-ommuh4.azure-api.net`, scope `mcp:tools`, RS256, 1 h tokens, offline access allowed.
  - Default client grant for `third_party_clients`: `subject_type=user`, scope `mcp:tools`.
  - Tenant `default_audience` set to the API identifier. DCR enabled in `strict` mode.
  - `Username-Password-Authentication` promoted to a domain-level connection.

### Design choice: one audience for all MCP servers

The Auth0 API identifier is the APIM gateway root, not a per-server URL. APIM serves protected resource metadata with `resource` set to that same value. MCP clients then send `resource=<gateway root>`, and Auth0 uses its resource-parameter compatibility profile to map it to this API.

### Verification

- The OIDC discovery document exposes `registration_endpoint` (`/oidc/register`) and PKCE `S256`.
- DCR smoke test: a public client registered through `/oidc/register` got `third_party_security_mode: strict` and `is_first_party: false`. The test client was deleted afterwards.
- Note: `GET tenants/settings` returns `dynamic_client_registration_security_mode: null` even though the mode is applied. Trust the per-client check instead.

### Secrets

None so far: DCR clients are public (PKCE, no secret). If an M2M test app is added later, its secret goes only to `kv-agentpoc-jt75`.

## Update (2026-12-18): CIMD and a pre-registered client

`scripts/auth0-setup.sh` now runs 6 steps. It also enables CIMD (static and dynamic) and creates the public app `MCP pre-registered client`. See [05](05-cimd-and-preregistered-client.md).

## Fix (2026-12-18): audience needs a trailing slash

The first real login (DeepWiki, CIMD) reached Auth0, where the dynamic CIMD client was created. Auth0 then showed a generic error page. The Auth0 logs said `Service not found: https://apim-mcppoc-ommuh4.azure-api.net/`.

- Cause: the MCP client canonicalizes the PRM `resource` URL. An origin-only URL always serializes with `/`, and the client sends that as `resource=`. The API identifier had no slash.
- Fix (approved and applied):
  1. Created a new API with identifier `https://apim-mcppoc-ommuh4.azure-api.net/` and a default third-party grant. Set `default_audience` to it.
  2. Deleted the old API (`.../azure-api.net`, no slash) and its grant. They had never issued a token.
  3. APIM: `mcp-audience` = `<gatewayUrl>/`. The challenge became `{{mcp-audience}}.well-known/oauth-protected-resource`, with no double slash.
  4. Script fix: `client-grants?audience=` ignores the trailing slash and returned the old grant, so `auth0-setup.sh` now compares the audience exactly.
- Verification:
  - PRM `resource` = `https://apim-mcppoc-ommuh4.azure-api.net/`.
  - `/authorize` with `resource=<gateway>/` returns 302 to `/u/login` for the pre-registered client and for the Claude Code CIMD client.
  - The smoke test passes all 20 checks.
