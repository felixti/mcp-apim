# Runbook: reproduce the APIM + MCP + Auth0 POC

This runbook rebuilds the whole POC from an empty Azure subscription and a new Auth0 tenant. It takes about 1 h, most of it waiting for APIM to provision. The numbered docs (`00`–`07`) explain why each decision was made; this file covers only how to reproduce it.

## What you get

```
MCP client (Claude Code / VS Code)
   │ 1. POST /<server>/mcp            → 401 WWW-Authenticate: Bearer resource_metadata=...
   │ 2. GET  …/.well-known/oauth-protected-resource/<server>/mcp → { resource: <gw>/<server>/mcp, authorization_servers: [Auth0] }
   │ 3. client_id via pre-registration | CIMD | DCR, login + PKCE + resource=<gw>/<server>/mcp at Auth0
   │    → access token for THAT server only (one Auth0 API per server, grant required)
   │ 4. POST /<server>/mcp  Bearer <jwt>
   ▼
Azure API Management (Developer)  ── validate-jwt (iss, aud = this server, scope mcp:tools) + client-type check (azp)
   ├─ /petstore-mcp/mcp   REST API (Swagger Petstore) exposed as MCP tools   any valid token
   │   (/petstore REST itself: 403, reachable only through the MCP server)
   ├─ /learn-mcp/mcp      Microsoft Learn MCP (pass-through)                  any valid token + 10 req/min/user
   ├─ /deepwiki-mcp/mcp   DeepWiki MCP (pass-through)                        CIMD clients only
   ├─ /context7-mcp/mcp   Context7 MCP (pass-through)                        pre-registered client only
   └─ /cloudflare-docs-mcp/mcp  Cloudflare docs MCP (pass-through)           DCR clients only
```

## 0. Prerequisites

| Need | Check | Notes |
|---|---|---|
| Azure subscription with rights to create a resource group | `az account show` | Logged in with `az login` |
| Azure CLI (MIT) | `az version` | |
| Bicep CLI (MIT) | `az bicep version` | Install with `az bicep install` |
| mise | `mise --version` | Installs the pinned Auth0 CLI from `mise.toml` |
| Auth0 account (free plan) | — | Create it at https://auth0.com/signup, region **US** |
| `curl`, `python3` | — | Used by the scripts |

Project rules:

- Get explicit approval before every Azure create or apply.
- Secrets go only in Key Vault. This POC has none: every OAuth client is public and uses PKCE.
- Use only MIT- or Apache-licensed tools.

Approximate cost: APIM Developer ≈ R$0.39/h, about R$282/month. APIM can't be paused, so it bills until you delete it. Auth0 free plan: R$0.

## 1. Clone and install tools

```bash
gh repo clone felixti/mcp-apim && cd mcp-apim
mise trust && mise install        # Auth0 CLI (aqua:auth0/auth0-cli, MIT)
az bicep install
```

## 2. Set environment-specific values

| Value | Where | Default in repo |
|---|---|---|
| Region | `infra/main.bicep` `location`, `scripts/deploy.sh` `location`, `scripts/destroy.sh` `location` | `eastus` |
| Resource group | `infra/main.bicep` `resourceGroupName`, `scripts/destroy.sh` `rg` | `rg-mcp-apim-poc` |
| Auth0 issuer | `infra/modules/mcp-auth.bicep` `auth0Issuer` (keep the trailing `/`) | `https://dev-felixti.us.auth0.com/` |
| Pre-registered client id | `infra/modules/mcp-auth.bicep` `preregisteredClientId` | set in step 4 |
| APIM name | computed: `apim-mcppoc-<hash of RG id>` | read it in step 3 |

The APIM name is deterministic. The same subscription and RG name always give the same name, so its gateway URL `https://<apim-name>.azure-api.net` is known **before** you deploy. Auth0 needs that URL as the API identifier.

## 3. Preview the deployment and read the APIM name

```bash
scripts/deploy.sh what-if
```

- Read the APIM name from the `+ Microsoft.ApiManagement/service/<apim-name>` line. Export it:
  ```bash
  export GATEWAY=https://<apim-name>.azure-api.net
  ```
- The script hides emails and subscription ids in the output.
- On a fresh subscription, everything shows as `+` (create). On later runs, many `~` lines are expected noise, listed in step 9.

## 4. Configure Auth0

```bash
mise exec -- auth0 login                 # interactive: "As a user", confirm the device code, pick the tenant
GATEWAY=$GATEWAY AUTH0_DOMAIN=<tenant>.us.auth0.com scripts/auth0-setup.sh
```

The script is idempotent. Its 5 steps (design: [06](06-per-server-audience.md)):

1. Tenant settings: `resource_parameter_profile: compatibility` (RFC 8707 `resource`), RFC 9207 `iss`, **no** `default_audience`, DCR `strict`, and CIMD plus dynamic CIMD. If the plan doesn't allow dynamic CIMD, the script prints a warning.
2. Promotes `Username-Password-Authentication` to a domain-level connection, so third-party clients can log in.
3. Creates the public app `MCP pre-registered client` (native, PKCE, callback `http://localhost:8765/callback`) and prints its `client_id`.
4. Creates **one API per MCP server**: identifier `$GATEWAY/<server>/mcp`, scope `mcp:tools`, 15 min tokens, access policy `require_client_grant`. It then adds the grants from the matrix: third-party for petstore, learn, deepwiki and cloudflare-docs; pre-registered for petstore, learn and context7.
5. `--remove-legacy` deletes the old gateway-wide API `$GATEWAY/`, if there is one.

Copy that `client_id` and the issuer into `infra/modules/mcp-auth.bicep` (`preregisteredClientId`, `auth0Issuer`).

Check:

```bash
curl -s https://<tenant>.us.auth0.com/.well-known/oauth-authorization-server | grep -o '"client_id_metadata_document_supported":true'
```

## 5. Deploy

```bash
scripts/deploy.sh what-if     # review, then get approval
scripts/deploy.sh apply       # first run: ~30–45 min (APIM Developer); later runs: ~1–3 min
```

What gets deployed, all from `infra/main.bicep`:

| Module | Resources |
|---|---|
| `apim.bicep` | APIM Developer with a system-assigned identity, the global policy (`policies/global.xml`), and pinned TLS and portal settings |
| `mcp-auth.bicep` | Named values (`auth0-issuer`, `mcp-gateway-url`, `mcp-server-paths`, `mcp-scope`, `mcp-preregistered-client-id`), the `/.well-known/oauth-protected-resource/<server>/mcp` API, and 6 policy fragments |
| `petstore.bicep` | REST API `petstore` (OpenAPI import) and MCP server `petstore-mcp` (5 read-only tools via `mcpTools`) |
| `learn-mcp.bicep` | Backend and pass-through MCP server for Microsoft Learn |
| `mcp-passthrough.bicep` ×3 | `deepwiki-mcp`, `context7-mcp` and `cloudflare-docs-mcp` (backend, MCP API, policy) |

## 6. Smoke test (no login)

```bash
GATEWAY=$GATEWAY AUTH0_DOMAIN=<tenant>.us.auth0.com scripts/smoke-test.sh
```

Every line should say `ok`. The script checks that direct REST access to `/petstore` returns 403. For each MCP server the script checks: 401 without a token, a `resource_metadata` challenge, 200 from the metadata URL in that challenge, and 401 with a bogus token. It also checks that each metadata document's `resource` is the server's own URL (both URL forms), that the root and unknown servers return 404, and that Auth0 advertises CIMD and RFC 9207.

## 7. Connect a real MCP client (login)

```bash
claude mcp add --transport http petstore $GATEWAY/petstore-mcp/mcp
claude mcp add --transport http learn    $GATEWAY/learn-mcp/mcp
claude mcp add --transport http deepwiki $GATEWAY/deepwiki-mcp/mcp                # CIMD
claude mcp add --transport http context7 $GATEWAY/context7-mcp/mcp \
  --client-id <preregisteredClientId> --callback-port 8765                       # pre-registered
```

In `claude`, run `/mcp` and choose **Authenticate** for each server. On the first login, use **Sign up** to create a test user, then accept the consent screen. Third-party clients (DCR and CIMD) always see it.

Expected results:

| Server | Client registration | Result |
|---|---|---|
| petstore, learn | any (pre-registered, CIMD or DCR) | tools work |
| `/petstore/...` (REST, direct) | — | 403: Petstore is reachable only through MCP |
| deepwiki | CIMD | tools work. A DCR token gets 403 `unauthorized_client`. The pre-registered client is refused by Auth0 (no grant). |
| context7 | `--client-id` | tools work. CIMD and DCR clients are refused by Auth0 (no grant). |
| cloudflare-docs | DCR (`scripts/dcr-get-token.py`; Claude Code uses CIMD here) | tools work. A CIMD token gets 403. The pre-registered client is refused by Auth0. |
| learn | any | the 11th call within 60 s gets 429 |
| any token on another server | — | 401: each token is valid for one server only (`scripts/lateral-test.sh`) |

## 7b. Get a token without an MCP client (curl / MCP Inspector)

```bash
scripts/get-token.py petstore-mcp   # browser login as the pre-registered client -> .token.petstore-mcp (mode 600, git-ignored)
curl -H "authorization: Bearer $(cat .token.petstore-mcp)" -H 'content-type: application/json' \
     -H 'accept: application/json, text/event-stream' $GATEWAY/petstore-mcp/mcp \
     -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"getInventory","arguments":{}}}'
```

This uses authorization code + PKCE with the pre-registered client and `resource=<gw>/<server>/mcp`. The token is never printed. It is valid on that server only and lasts 15 min. `get-token.py deepwiki-mcp` is refused by Auth0, because the pre-registered client has no grant there.

DCR example ([07](07-dcr-client.md)): `scripts/dcr-get-token.py [server]` registers a client at `/oidc/register` (RFC 7591), saves its `tpc_` id to `.dcr-client.json` and logs in as it. The default server is `cloudflare-docs-mcp`.

Lateral-movement check: run `get-token.py` for petstore-mcp, learn-mcp and context7-mcp, and `dcr-get-token.py`, then:

```bash
scripts/lateral-test.sh     # every token: 200 on its own server, 401 on all others
```

## 8. Change policies

1. Edit the XML in `policies/`:
   - `global.xml`
   - `apis/<server>.xml`
   - `fragments/<id>.xml`
2. Run `scripts/deploy.sh what-if`, get approval, then run `scripts/deploy.sh apply`.
3. Run `scripts/smoke-test.sh`.
4. Add or update a numbered doc in `docs/`, then commit.

To add a new remote MCP server, add a `mcp-passthrough.bicep` module in `infra/main.bicep` and a policy in `policies/apis/<name>.xml`. Copy `deepwiki-mcp.xml` and keep the metadata guard as the first step.

## 9. Known issues and gotchas

| Symptom | Cause | Fix / note |
|---|---|---|
| Pass-through MCP returns 404 (`Not Found`, `Profile 'mcp' not found`) once authenticated | APIM forwards to `<backend url>/mcp` | Set the backend to the **base** URL (`https://mcp.deepwiki.com`, not `.../mcp`) |
| A policy blocking the source REST API also breaks the MCP tools built from it | MCP tool calls run the REST operation internally with the same `OriginalUrl` | Tell them apart by `context.Request.IpAddress == "127.0.0.1"` (internal loopback). Never use `X-Forwarded-For`, because it can be spoofed |
| Auth0 shows "Oops!, something went wrong" at login; the Auth0 logs say `Service not found: https://<gateway>/` | The MCP client canonicalizes the PRM `resource` to `https://host/` (with a trailing slash) and sends it as `resource=`. The API identifier had no slash. | The API identifier, `mcp-audience` and PRM `resource` all use the trailing slash. Auth0 identifiers can't be edited, so create a new API and delete the old one. |
| Metadata `resource` is `https://host//learn-mcp/mcp` | `context.Api.Path` starts with `/` | `context.Api.Path.Trim('/')` in `mcp-resource` and `mcp-auth-challenge` |
| Deploy fails: `The 'server' start tag ... does not match the end tag of 'set-body'` | `<server>` inside a JSON body is parsed as XML | Write `{server}` |
| `get-token.py deepwiki-mcp`: `Client ... is not authorized to access resource server` | By design: API access policy `require_client_grant`, and the pre-registered client has no grant on deepwiki | — |
| `auth0 api delete` prints `this is a destructive command; re-run with --force` and deletes nothing | The Auth0 CLI asks for confirmation, and `--no-input` turns that into an error | `auth0 api delete ... --force` (the script does this) |
| After moving to per-server audiences, Claude Code returns 401 | The cached token has the old `aud=<gateway>/` | `/mcp` → server → Clear authentication → Authenticate |
| `auth0-setup.sh` says the grant "exists" for a new API | Auth0's `client-grants?audience=` filter ignores a trailing slash | The script compares the audience exactly in Python |
| A pass-through MCP returns `resource_metadata=<gateway>/<path>/.well-known/...`, and that URL returns 401 (the client loops) | APIM rewrites the challenge for pass-through MCP APIs | Each pass-through policy answers `*.well-known/oauth-protected-resource` with the `mcp-protected-resource-metadata` fragment **before** `validate-jwt` |
| Bicep warning BCP037 on `mcpTools`, `backendId`, `mcpProperties` | Bicep types don't model MCP APIs yet | Expected. The shape comes from `Azure-Samples/AI-Gateway` (MIT), API version `2024-06-01-preview` |
| what-if shows `~` on unchanged resources (`format xml => rawxml`, `isAgent`, `subscriptionKeyParameterNames`, `natGatewayState`, petstore contact/license) | Server-side defaults and XML normalization | Noise. Review only the resources you changed |
| what-if wants to enable the portals or drop TLS `customProperties` | Template didn't pin values that APIM set at creation | Already pinned in `apim.bicep` |
| what-if prints the publisher email | It shows the current value of a secure param | `deploy.sh` redacts emails and subscription ids |
| `GET tenants/settings` shows `dynamic_client_registration_security_mode: null` | Auth0 API quirk | Check a DCR client's `third_party_security_mode` instead (`strict`) |
| Dynamic CIMD returns 403 `not_entitled` | Not on your Auth0 plan | Import CIMD clients by hand (`POST /api/v2/clients/cimd/preview`, then register) |
| Streaming MCP responses break | Response-body logging, or reading `context.Response.Body` in a policy | Keep frontend response payload logging at 0 bytes, and never read the body in MCP policies |
| `mcp-session-id` header missing | APIM's MCP servers are stateless | Expected |

## 10. Teardown

```bash
scripts/destroy.sh     # deletes the RG, then purges the soft-deleted APIM (or the name stays locked for 48 h)
```

Auth0 cleanup is optional. Either delete the tenant (Dashboard → Settings → Advanced → Delete tenant), or remove the API `APIM MCP POC`, the app `MCP pre-registered client`, and any DCR or CIMD apps.

## References

- APIM MCP overview: https://learn.microsoft.com/azure/api-management/mcp-server-overview
- REST API as MCP: https://learn.microsoft.com/azure/api-management/export-rest-mcp-server
- Existing MCP server: https://learn.microsoft.com/azure/api-management/expose-existing-mcp-server
- Auth0 DCR: https://auth0.com/docs/get-started/applications/dynamic-client-registration
- Auth0 CIMD: https://auth0.com/docs/get-started/auth0-overview/create-applications/register-applications-with-cimd
- Bicep MCP samples: https://github.com/Azure-Samples/AI-Gateway/tree/main/labs/mcp-from-api
