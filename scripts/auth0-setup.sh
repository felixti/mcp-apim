#!/usr/bin/env bash
# Configures the Auth0 tenant as the IdP for the MCP servers behind APIM.
# Idempotent: safe to re-run. Requires `auth0 login` (Auth0 CLI, pinned in mise.toml).
#
# Security model: ONE Auth0 API (resource server) PER MCP server, no lateral token reuse.
#   identifier (= audience = RFC 8707 resource) = <gateway>/<server>/mcp
#   Each API only issues tokens to the clients explicitly granted on it (API access policy
#   require_client_grant), and APIM checks the audience again (defense in depth).
#
# What it does:
#   1. Tenant: RFC 8707 resource parameter (compatibility profile), RFC 9207 iss in authorization
#      responses, DCR strict, CIMD (+ dynamic CIMD if the plan allows), NO default audience
#      (a client that doesn't name a resource gets no API token at all).
#   2. Database connection promoted to domain level, so DCR/CIMD clients can log in with it.
#   3. Pre-registered public client (fixed client_id, PKCE, no secret) for MCP clients run with --client-id.
#   4. Per MCP server: API + access policy + client grants from the matrix below.
#   5. Optional (--remove-legacy): delete the old gateway-wide API <gateway>/ and its grants.
#
# Grant matrix (who can get a token for which server):
#   server         third-party (DCR/CIMD)   pre-registered
#   petstore-mcp   yes                      yes
#   learn-mcp      yes                      yes
#   deepwiki-mcp   yes  (APIM: CIMD only)   no
#   context7-mcp   no                       yes
#   cloudflare-docs-mcp yes (APIM: DCR only) no
set -euo pipefail

GATEWAY="${GATEWAY:-https://apim-mcppoc-ommuh4.azure-api.net}"
SCOPE="mcp:tools"
TOKEN_LIFETIME="${TOKEN_LIFETIME:-900}" # 15 min access tokens
CONNECTION="Username-Password-Authentication"
PREREG_NAME="MCP pre-registered client"
PREREG_CALLBACK_PORT="${PREREG_CALLBACK_PORT:-8765}"
# server:third_party:preregistered
MATRIX=(
  "petstore-mcp:yes:yes"
  "learn-mcp:yes:yes"
  "deepwiki-mcp:yes:no"
  "context7-mcp:no:yes"
  "cloudflare-docs-mcp:yes:no"
)
REMOVE_LEGACY=no
[[ "${1:-}" == "--remove-legacy" ]] && REMOVE_LEGACY=yes

a0() { mise exec -- auth0 "$@"; }
jq_py() { python3 -I -c "import json,sys; d=json.load(sys.stdin); $1"; }

echo "1/5 tenant: resource parameter, iss parameter, DCR strict, CIMD, no default audience"
a0 api patch "tenants/settings" --data '{
  "resource_parameter_profile": "compatibility",
  "authorization_response_iss_parameter_supported": true,
  "default_audience": "",
  "flags": { "enable_dynamic_client_registration": true },
  "dynamic_client_registration_security_mode": "strict",
  "client_id_metadata_document_supported": true
}' >/dev/null
echo "    updated"
if a0 api patch "tenants/settings" --data '{ "client_id_metadata_document_dynamic_registration_supported": true }' >/dev/null 2>&1; then
  echo "    dynamic CIMD enabled"
else
  echo "    dynamic CIMD NOT available on this plan (403 not_entitled): CIMD clients must be imported by an admin"
fi

echo "2/5 connection '$CONNECTION' -> domain level"
conn_id="$(a0 api get "connections?name=$CONNECTION" | jq_py "print(d[0]['id'])")"
a0 api patch "connections/$conn_id" --data '{ "is_domain_connection": true }' >/dev/null
echo "    updated"

echo "3/5 pre-registered public client: '$PREREG_NAME' (callback port $PREREG_CALLBACK_PORT)"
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

grants_json() { a0 api get "client-grants?per_page=100"; }
has_grant() { # audience, "third_party" | client_id   (exact audience compare: the ?audience= filter is lax)
  grants_json | jq_py "import sys; sys.exit(0 if any(g.get('audience')=='$1' and (g.get('default_for')=='third_party_clients' if '$2'=='third_party' else g.get('client_id')=='$2') for g in d) else 1)"
}

echo "4/5 per-server APIs + grants"
for row in "${MATRIX[@]}"; do
  IFS=: read -r server third prereg <<<"$row"
  aud="$GATEWAY/$server/mcp"
  echo "  - $server  ($aud)"
  api_body="{
    \"name\": \"MCP $server\",
    \"scopes\": [{ \"value\": \"$SCOPE\", \"description\": \"Call the tools of $server\" }],
    \"allow_offline_access\": true,
    \"token_lifetime\": $TOKEN_LIFETIME,
    \"token_lifetime_for_web\": $TOKEN_LIFETIME,
    \"skip_consent_for_verifiable_first_party_clients\": true,
    \"subject_type_authorization\": { \"user\": { \"policy\": \"require_client_grant\" }, \"client\": { \"policy\": \"deny_all\" } }
  }"
  rs_id="$(a0 api get "resource-servers" | jq_py "print(next((r['id'] for r in d if r['identifier']=='$aud'), ''))")"
  if [[ -n "$rs_id" ]]; then
    a0 api patch "resource-servers/$rs_id" --data "$api_body" >/dev/null
    echo "      api: exists, settings enforced"
  else
    create_body="$(API_BODY="$api_body" python3 -I -c "
import json,os; b=json.loads(os.environ['API_BODY']); b.update(identifier='$aud', signing_alg='RS256'); print(json.dumps(b))")"
    a0 api post "resource-servers" --data "$create_body" >/dev/null
    echo "      api: created"
  fi
  if [[ "$third" == yes ]]; then
    if has_grant "$aud" third_party; then echo "      grant third-party: exists"; else
      a0 api post "client-grants" --data "{\"default_for\":\"third_party_clients\",\"audience\":\"$aud\",\"scope\":[\"$SCOPE\"],\"subject_type\":\"user\"}" >/dev/null
      echo "      grant third-party: created"; fi
  fi
  if [[ "$prereg" == yes ]]; then
    if has_grant "$aud" "$prereg_id"; then echo "      grant pre-registered: exists"; else
      a0 api post "client-grants" --data "{\"client_id\":\"$prereg_id\",\"audience\":\"$aud\",\"scope\":[\"$SCOPE\"],\"subject_type\":\"user\"}" >/dev/null
      echo "      grant pre-registered: created"; fi
  fi
done

LEGACY="$GATEWAY/"
echo "5/5 legacy gateway-wide API ($LEGACY)"
legacy_id="$(a0 api get "resource-servers" | jq_py "print(next((r['id'] for r in d if r['identifier']=='$LEGACY'), ''))")"
if [[ -z "$legacy_id" ]]; then
  echo "    not present"
elif [[ "$REMOVE_LEGACY" == yes ]]; then
  for g in $(grants_json | jq_py "print(' '.join(g['id'] for g in d if g.get('audience')=='$LEGACY'))"); do
    a0 api delete "client-grants/$g" --force >/dev/null
    echo "    grant $g deleted"
  done
  a0 api delete "resource-servers/$legacy_id" --force >/dev/null
  echo "    api deleted"
else
  echo "    still present: re-run with --remove-legacy once APIM is on per-server audiences"
fi

echo "done. issuer: https://${AUTH0_DOMAIN:-dev-felixti.us.auth0.com}/"
