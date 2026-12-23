#!/usr/bin/env bash
# Lateral-movement test: every token must work on its own MCP server ONLY.
# Uses the tokens saved by scripts/get-token.py (.token.<server>, never printed) and, optionally,
# any extra token files given as arguments (e.g. a CIMD token). For each token, calls initialize on
# every server and expects 200 on the server the token was issued for (its "aud"), 401 elsewhere.
# A 403 on the own server is reported as such (APIM client-type rule, e.g. deepwiki = CIMD only).
#   scripts/lateral-test.sh [extra-token-file ...]
set -uo pipefail

GATEWAY="${GATEWAY:-https://apim-mcppoc-ommuh4.azure-api.net}"
SERVERS=(${SERVERS:-petstore-mcp learn-mcp deepwiki-mcp context7-mcp cloudflare-docs-mcp})
INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"lateral","version":"0"}}}'

claim() { python3 -I -c 'import base64,json,sys
p=open(sys.argv[1]).read().strip().split(".")[1]; c=json.loads(base64.urlsafe_b64decode(p+"="*(-len(p)%4)))
v=c.get(sys.argv[2],""); v=[str(v)] if isinstance(v,(str,int,float)) else v
print(next((x for x in v if x.endswith("/mcp")), v[0] if v else ""))' "$1" "$2"; }  # aud may be a list (+ /userinfo)

files=( .token.* "$@" )
fail=0; n=0
printf '%-26s' "token (aud) \\ server"; printf '%-21s' "${SERVERS[@]}"; echo
for f in "${files[@]}"; do
  [[ -f "$f" ]] || continue
  exp="$(claim "$f" exp 2>/dev/null || echo 0)"
  if (( ${exp%.*} <= $(date +%s) )); then printf '%-26s(expired, skipped: re-run get-token.py)\n' "${f#.token.}"; continue; fi
  aud="$(claim "$f" aud)"; azp="$(claim "$f" azp)"
  own="$(sed -E 's#.*/([^/]+)/mcp$#\1#' <<<"$aud")"
  printf '%-26s' "$own"
  for s in "${SERVERS[@]}"; do
    code="$(curl -s -m 30 -o /dev/null -w '%{http_code}' -H "authorization: Bearer $(cat "$f")" \
      -H 'content-type: application/json' -H 'accept: application/json, text/event-stream' "$GATEWAY/$s/mcp" -d "$INIT")"
    if [[ "$s" == "$own" ]]; then mark="$([[ $code == 200 || $code == 403 ]] && echo ok || echo FAIL)"
    else mark="$([[ $code == 401 ]] && echo ok || echo LEAK)"; fi
    [[ "$mark" == ok ]] || fail=1
    printf '%-21s' "$code $mark"; n=$((n+1))
  done
  printf '  (azp=%s)\n' "$([[ "$azp" == https://* ]] && echo "$azp" || echo "${azp:0:6}…")"
done
(( n == 0 )) && { echo "no token files: run scripts/get-token.py <server> first"; exit 2; }
echo; (( fail )) && echo "RESULT: FAIL (LEAK = token accepted by a server it was not issued for)" || echo "RESULT: ok, no lateral reuse"
exit $fail
