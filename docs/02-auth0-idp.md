# 02 — Auth0 as the IdP for the MCP servers (plan)

Date: 2026-12-18. Status: planned. The owner creates the Auth0 account.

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
