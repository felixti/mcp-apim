#!/usr/bin/env bash
# Configures the Auth0 tenant as the IdP for the MCP servers behind APIM.
# Idempotent: safe to re-run. Requires `auth0 login` (Auth0 CLI, pinned in mise.toml).
#
# What it does:
#   1. API (resource server) whose identifier = APIM gateway URL (the MCP "resource").
#   2. Default client grant for third-party (DCR) clients: user-delegated, scope mcp:tools.
#   3. Tenant: default audience + Dynamic Client Registration in strict mode.
#   4. Database connection promoted to domain level, so DCR clients can log in with it.
set -euo pipefail

AUDIENCE="${AUDIENCE:-https://apim-mcppoc-ommuh4.azure-api.net}"
API_NAME="APIM MCP POC"
SCOPE="mcp:tools"
CONNECTION="Username-Password-Authentication"

a0() { mise exec -- auth0 "$@"; }
jq_py() { python3 -I -c "import json,sys; d=json.load(sys.stdin); $1"; }

echo "1/4 resource server: $AUDIENCE"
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

echo "2/4 default grant for third-party (DCR) clients"
if a0 api get "client-grants?audience=$AUDIENCE" | jq_py "import sys; sys.exit(0 if any(g.get('default_for')=='third_party_clients' for g in d) else 1)"; then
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

echo "3/4 tenant: default audience + DCR (strict)"
a0 api patch "tenants/settings" --data "{
  \"default_audience\": \"$AUDIENCE\",
  \"flags\": { \"enable_dynamic_client_registration\": true },
  \"dynamic_client_registration_security_mode\": \"strict\"
}" >/dev/null
echo "    updated"

echo "4/4 connection '$CONNECTION' -> domain level"
conn_id="$(a0 api get "connections?name=$CONNECTION" | jq_py "print(d[0]['id'])")"
a0 api patch "connections/$conn_id" --data '{ "is_domain_connection": true }' >/dev/null
echo "    updated"

echo "done. issuer: https://${AUTH0_DOMAIN:-dev-felixti.us.auth0.com}/"
