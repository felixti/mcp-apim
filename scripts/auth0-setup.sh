#!/usr/bin/env bash
# Configures the Auth0 tenant as the IdP for the MCP servers behind APIM.
# Idempotent: safe to re-run. Requires `auth0 login` (Auth0 CLI, pinned in mise.toml).
#
# What it does:
#   1. API (resource server) whose identifier = APIM gateway URL (the MCP "resource").
#   2. Default client grant for third-party (DCR) clients: user-delegated, scope mcp:tools.
#   3. Tenant: default audience + Dynamic Client Registration in strict mode.
#   4. Database connection promoted to domain level, so DCR clients can log in with it.
#   5. Client ID Metadata Documents (CIMD): clients use an HTTPS URL as client_id (MCP 2025-11-25).
#   6. Pre-registered public client (fixed client_id, PKCE, no secret) for MCP clients run with --client-id.
set -euo pipefail

# Trailing slash is required: MCP clients send resource=https://host/ (canonical origin URL).
AUDIENCE="${AUDIENCE:-https://apim-mcppoc-ommuh4.azure-api.net/}"
API_NAME="APIM MCP POC"
SCOPE="mcp:tools"
CONNECTION="Username-Password-Authentication"

a0() { mise exec -- auth0 "$@"; }
jq_py() { python3 -I -c "import json,sys; d=json.load(sys.stdin); $1"; }

echo "1/6 resource server: $AUDIENCE"
if a0 api get "resource-servers" | jq_py "import sys; sys.exit(0 if any(r['identifier']=='$AUDIENCE' for r in d) else 1)"; then
  echo "    exists"
else
  a0 api post "resource-servers" --data "$(cat <<JSON
{
  "name": "$API_NAME",
  "identifier": "$AUDIENCE",
  "signing_alg": "RS256",
  "scopes": [{ "value": "$SCOPE", "description": "Call MCP tools exposed by APIM" }],
  "allow_offline_access": true,
  "token_lifetime": 3600,
  "skip_consent_for_verifiable_first_party_clients": true
}
JSON
)" >/dev/null
  echo "    created"
fi

echo "2/6 default grant for third-party (DCR) clients"
# Compare the audience exactly: the ?audience= filter ignores a trailing slash.
if a0 api get "client-grants?per_page=100" | jq_py "import sys; sys.exit(0 if any(g.get('default_for')=='third_party_clients' and g.get('audience')=='$AUDIENCE' for g in d) else 1)"; then
  echo "    exists"
else
  a0 api post "client-grants" --data "{
    \"default_for\": \"third_party_clients\",
    \"audience\": \"$AUDIENCE\",
    \"scope\": [\"$SCOPE\"],
    \"subject_type\": \"user\"
  }" >/dev/null
  echo "    created"
fi

echo "3/6 tenant: default audience + DCR (strict)"
a0 api patch "tenants/settings" --data "{
  \"default_audience\": \"$AUDIENCE\",
  \"flags\": { \"enable_dynamic_client_registration\": true },
  \"dynamic_client_registration_security_mode\": \"strict\"
}" >/dev/null
echo "    updated"

echo "4/6 connection '$CONNECTION' -> domain level"
conn_id="$(a0 api get "connections?name=$CONNECTION" | jq_py "print(d[0]['id'])")"
a0 api patch "connections/$conn_id" --data '{ "is_domain_connection": true }' >/dev/null
echo "    updated"

echo "5/6 tenant: CIMD registration (+ dynamic CIMD if the plan allows it)"
a0 api patch "tenants/settings" --data '{ "client_id_metadata_document_supported": true }' >/dev/null
echo "    CIMD enabled"
if a0 api patch "tenants/settings" --data '{ "client_id_metadata_document_dynamic_registration_supported": true }' >/dev/null 2>&1; then
  echo "    dynamic CIMD enabled"
else
  echo "    dynamic CIMD NOT available on this plan (403 not_entitled): CIMD clients must be imported by an admin"
fi

PREREG_NAME="MCP pre-registered client"
PREREG_CALLBACK_PORT="${PREREG_CALLBACK_PORT:-8765}"
echo "6/6 pre-registered public client: '$PREREG_NAME' (callback port $PREREG_CALLBACK_PORT)"
prereg_id="$(a0 api get "clients?fields=client_id,name&include_fields=true" | jq_py "print(next((c['client_id'] for c in d if c['name']=='$PREREG_NAME'), ''))")"
if [[ -n "$prereg_id" ]]; then
  echo "    exists"
else
  prereg_id="$(a0 api post "clients" --data "{
    \"name\": \"$PREREG_NAME\",
    \"app_type\": \"native\",
    \"is_first_party\": true,
    \"token_endpoint_auth_method\": \"none\",
    \"grant_types\": [\"authorization_code\", \"refresh_token\"],
    \"callbacks\": [\"http://localhost:$PREREG_CALLBACK_PORT/callback\", \"http://127.0.0.1:$PREREG_CALLBACK_PORT/callback\"],
    \"oidc_conformant\": true
  }" | jq_py "print(d['client_id'])")"
  echo "    created"
fi
# Public client id (not a secret): APIM checks it in the 'azp' claim.
echo "    client_id: $prereg_id"

echo "done. issuer: https://${AUTH0_DOMAIN:-dev-felixti.us.auth0.com}/"
