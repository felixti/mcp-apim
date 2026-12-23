#!/usr/bin/env bash
# Unauthenticated smoke test for every MCP server behind APIM.
# Expects, per server: 401 + WWW-Authenticate resource_metadata, metadata whose "resource" is THAT
# server's URL (both the challenge URL and the RFC 9728 path-inserted URL), and 401 for a bogus token.
# Also: no gateway-wide metadata (root -> 404), unknown servers -> 404, Auth0 discovery (CIMD, RFC 9207).
#   GATEWAY=https://<apim>.azure-api.net AUTH0_DOMAIN=<tenant>.us.auth0.com scripts/smoke-test.sh
set -uo pipefail

GATEWAY="${GATEWAY:-https://apim-mcppoc-ommuh4.azure-api.net}"
AUTH0_DOMAIN="${AUTH0_DOMAIN:-dev-felixti.us.auth0.com}"
SERVERS=(${SERVERS:-petstore-mcp learn-mcp deepwiki-mcp context7-mcp cloudflare-docs-mcp})

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}}'
fail=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then printf '  ok   %-34s %s\n' "$1" "$3"; else printf '  FAIL %-34s expected %s, got %s\n' "$1" "$2" "$3"; fail=1; fi
}
resource_of() { python3 -I -c 'import json,sys
try: print(json.load(sys.stdin).get("resource", ""))
except Exception: print("<not json>")'; }
post() { curl -s -m 20 -H 'content-type: application/json' -H 'accept: application/json, text/event-stream' "$@" -d "$INIT"; }

echo "== metadata & IdP"
check "root metadata (no shared resource)" 404 "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$GATEWAY/.well-known/oauth-protected-resource")"
check "metadata for unknown server" 404 "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$GATEWAY/.well-known/oauth-protected-resource/nope/mcp")"
check "auth0 authorization-server metadata" 200 "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "https://$AUTH0_DOMAIN/.well-known/oauth-authorization-server")"
check "auth0 advertises CIMD" true "$(curl -s -m 20 "https://$AUTH0_DOMAIN/.well-known/oauth-authorization-server" | python3 -I -c 'import json,sys; print(str(json.load(sys.stdin).get("client_id_metadata_document_supported", False)).lower())')"
check "auth0 sends iss (RFC 9207)" true "$(curl -s -m 20 "https://$AUTH0_DOMAIN/.well-known/oauth-authorization-server" | python3 -I -c 'import json,sys; print(str(json.load(sys.stdin).get("authorization_response_iss_parameter_supported", False)).lower())')"

echo "== direct REST access (must be blocked)"
check "GET /petstore/store/inventory -> 403" 403 "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$GATEWAY/petstore/store/inventory")"

for s in "${SERVERS[@]}"; do
  echo "== $s"
  hdrs="$(post -D - -o /dev/null "$GATEWAY/$s/mcp")"
  check "no token -> 401" 401 "$(awk 'NR==1{print $2}' <<<"$hdrs")"
  prm="$(grep -i '^www-authenticate' <<<"$hdrs" | sed -E 's/.*resource_metadata="([^"]+)".*/\1/' | tr -d '\r')"
  check "challenge has resource_metadata" yes "$([[ "$prm" == https://* ]] && echo yes || echo no)"
  check "resource_metadata URL -> 200" 200 "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$prm")"
  check "metadata resource = server URL" "$GATEWAY/$s/mcp" "$(curl -s -m 20 "$prm" | resource_of)"
  check "path-inserted metadata resource" "$GATEWAY/$s/mcp" "$(curl -s -m 20 "$GATEWAY/.well-known/oauth-protected-resource/$s/mcp" | resource_of)"
  check "bogus token -> 401" 401 "$(post -o /dev/null -w '%{http_code}' -H 'authorization: Bearer a.b.c' "$GATEWAY/$s/mcp")"
done

exit $fail
