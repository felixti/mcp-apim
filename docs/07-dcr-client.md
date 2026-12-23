# 07 — Dynamic Client Registration (DCR) example, and the three registration methods compared

Date: 2026-12-22. Builds on [05](05-cimd-and-preregistered-client.md) (CIMD, pre-registered) and [06](06-per-server-audience.md) (one resource per server).

## Goal

Add a third public MCP server that accepts **only DCR clients**. With it, each of the three ways an MCP client can get a `client_id` has a server of its own, and the three can be compared.

## What was added

| Piece | Where |
|---|---|
| MCP server `cloudflare-docs-mcp`, pass-through to `https://docs.mcp.cloudflare.com` (public, no auth) | `infra/main.bicep` (module `mcp-passthrough.bicep`) |
| Policy: metadata, then JWT, then DCR check | `policies/apis/cloudflare-docs-mcp.xml` |
| Fragment `mcp-require-dcr-client`: 403 unless `azp` starts with `tpc_` | `policies/fragments/mcp-require-dcr-client.xml` |
| Auth0 API `<gw>/cloudflare-docs-mcp/mcp` with a third-party grant only | `scripts/auth0-setup.sh` (matrix row) |
| DCR client example | `scripts/dcr-get-token.py` |

## The DCR example (`scripts/dcr-get-token.py`)

A real MCP client follows the same steps when it has neither a pre-registered `client_id` nor a CIMD URL:

1. Read `registration_endpoint` from `https://<tenant>/.well-known/oauth-authorization-server`. Here it is `/oidc/register`.
2. `POST /oidc/register` (RFC 7591, no access token needed):
   ```json
   { "client_name": "MCP DCR example (scripts/dcr-get-token.py)",
     "redirect_uris": ["http://localhost:8765/callback", "http://127.0.0.1:8765/callback"],
     "token_endpoint_auth_method": "none",
     "grant_types": ["authorization_code", "refresh_token"],
     "response_types": ["code"] }
   ```
   Auth0 answers with `client_id: "tpc_..."`. The client is public (`none`), so there is no secret.
3. Save the `client_id` to `.dcr-client.json`. The file is git-ignored, and the id is not a secret. Re-runs reuse it, so the tenant doesn't fill up with apps.
4. Log in with authorization code, PKCE and `resource=<gw>/<server>/mcp`, the same flow as `get-token.py`, run as the `tpc_` client. Because the client is third-party, Auth0 shows a consent screen.

```bash
scripts/dcr-get-token.py                    # cloudflare-docs-mcp (default)
scripts/dcr-get-token.py deepwiki-mcp       # any server with a third-party grant
rm .dcr-client.json                         # force a fresh registration next time
```

Why a script and not Claude Code: Claude Code **prefers CIMD** whenever the authorization server advertises it, as Auth0 does here. So it never runs DCR against this tenant. MCP Inspector is another DCR client you can use.

## The three methods compared

| | Pre-registered | CIMD | DCR |
|---|---|---|---|
| Spec | OAuth 2.1 (static client) | `draft-ietf-oauth-client-id-metadata-document` (MCP 2025-11-25) | RFC 7591 |
| Who creates the client | An admin, ahead of time (`auth0-setup.sh`) | No one: `client_id` = an HTTPS URL that hosts the client's metadata | The client itself, at runtime (`POST /oidc/register`) |
| `azp` in the token | Fixed Auth0 id (`RphpY0…`) | The metadata URL (`https://claude.ai/oauth/claude-code-client-metadata`) | `tpc_…` |
| Auth0 client type | First-party (no consent screen) | Third-party (consent screen) | Third-party (consent screen) |
| Auth0 grant | Explicit grant per API | Default third-party grant | Default third-party grant |
| Client configuration | `--client-id` + `--callback-port` | None | None |
| Client identity | Strong: the admin vetted it | Medium: tied to a domain the client controls | Weak: anyone can register any name |
| Tenant clutter | One app | One app per CIMD URL | One app per registration, which grows without limit unless clients reuse it |
| Server here | `context7-mcp` | `deepwiki-mcp` | `cloudflare-docs-mcp` |
| "Only this type" enforced by | **Auth0** (no third-party grant) and APIM `azp` | APIM `azp` (`https://`) | APIM `azp` (`tpc_`) |

Auth0 can't tell DCR and CIMD apart at grant level, because both use the default third-party grant. That's why the "DCR only" and "CIMD only" rules live in APIM. An Auth0 post-login Action could move the check into the IdP; that's an option not taken here.

## Verification (2026-12-22)

- Smoke test: all ok with 5 servers.
- Auth0 logs, in order: `Dynamic client registration` → `Successful login event` → `Successful exchange of authorization code for Access Token`, all for `tpc_d9qNuhyu7mEMAZSJx54cka`.
- `cloudflare-docs-mcp` `tools/list` through APIM returns `search_cloudflare_documentation`, `migrate_pages_to_workers_guide`.

Cross-checks:

| Client → server | Result | Blocked by |
|---|---|---|
| DCR → cloudflare-docs | ✅ 200 | — |
| DCR → deepwiki | token issued, then **403** `unauthorized_client` (only CIMD) | APIM |
| DCR → context7 | **Auth0 refuses**: `not authorized to access resource server` | Auth0 |
| pre-registered → cloudflare-docs | **Auth0 refuses**: `not authorized to access resource server` | Auth0 |

`scripts/lateral-test.sh` shows the DCR tokens are valid only on their own server, and every other server returns 401. The script now skips expired tokens (they last 15 min) instead of reporting them as failures.

Note: third-party tokens come back with `scope: mcp:tools` and a single `aud`. The pre-registered first-party client gets `openid mcp:tools` and `aud: [<server>, <tenant>/userinfo]`. APIM accepts both.

## Full regression run (2026-12-22, after adding the DCR server)

| Check | Result |
|---|---|
| `smoke-test.sh` (no login, 5 servers) | 36 ok, 0 fail |
| `lateral-test.sh` (5 tokens × 5 servers) | every token returns 200 on its own server and 401 elsewhere (the DCR deepwiki token returns 403); no lateral reuse |
| `tools/call` petstore `findPetsByStatus`, learn `microsoft_docs_search`, context7 `resolve-library-id`, cloudflare `search_cloudflare_documentation` | all return results |
| petstore `getInventory` | upstream 500: `petstore3.swagger.io` itself returns 500 on `/store/inventory` when called directly, so this is not an APIM regression |
| Direct `/petstore` REST, with a valid token or with a spoofed `X-Forwarded-For: 127.0.0.1` | 403 |
| learn rate limit (10/min/user) | 429 once the quota is used |
| Auth0 denials: pre-registered → deepwiki and pre-registered → cloudflare-docs | `not authorized to access resource server`, returned to the callback |
| Auth0 denial: DCR → context7 | Same error in the Auth0 log. For a third-party client, Auth0 shows the error **in the browser** and does not redirect to the callback, so `dcr-get-token.py` waits until it times out (5 min). |

Pass-through servers return `result.content` without an `isError` field, so grep for `"result"` and not for `isError`.

## Cleanup

Each `rm .dcr-client.json` followed by a new run creates one more `tpc_` app. To list and delete them:

```bash
mise exec -- auth0 api get "clients?fields=client_id,name&include_fields=true" | grep tpc_
mise exec -- auth0 api delete "clients/<tpc_id>" --force
```
