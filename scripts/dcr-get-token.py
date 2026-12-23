#!/usr/bin/env python3
"""DCR example: register an MCP client at Auth0 on the fly, then get a token for one MCP server.

Step 1 is Dynamic Client Registration (RFC 7591), which an MCP client does when it has neither a
pre-registered client_id nor a CIMD URL:

    POST https://<tenant>/oidc/register
    { "client_name": ..., "redirect_uris": [http://localhost:8765/callback, ...],
      "token_endpoint_auth_method": "none", "grant_types": ["authorization_code","refresh_token"],
      "response_types": ["code"] }
    -> { "client_id": "tpc_...", ... }     (public client: no secret; no access token needed)

The endpoint comes from the Auth0 metadata (registration_endpoint), the way an MCP client finds it.
The client_id is stored in .dcr-client.json (git-ignored, not a secret) and reused, so re-runs don't
create a new Auth0 application each time. Delete the file to register again.

Step 2 is the same authorization code + PKCE + resource login as get-token.py, as the new tpc_ client.

    scripts/dcr-get-token.py                      # default server: cloudflare-docs-mcp
    scripts/dcr-get-token.py petstore-mcp         # DCR token for another server (it has a third-party grant)

Env overrides: AUTH0_DOMAIN, CALLBACK_PORT, DCR_FILE (plus GATEWAY, TOKEN_FILE for get-token.py).
"""
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

AUTH0_DOMAIN = os.environ.get("AUTH0_DOMAIN", "dev-felixti.us.auth0.com")
PORT = int(os.environ.get("CALLBACK_PORT", "8765"))
DCR_FILE = os.environ.get("DCR_FILE", ".dcr-client.json")
SERVER = sys.argv[1] if len(sys.argv) > 1 else "cloudflare-docs-mcp"


def http_json(url, body=None):
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body else None,
                                 headers={"content-type": "application/json"})
    try:
        with urllib.request.urlopen(req) as resp:
            return json.load(resp)
    except urllib.error.HTTPError as e:
        sys.exit(f"{url}: {e.code} {e.read().decode(errors='replace')[:300]}")


if os.path.exists(DCR_FILE):
    client = json.load(open(DCR_FILE))
    print(f"Reusing DCR client {client['client_id']} from {DCR_FILE}", flush=True)
else:
    meta = http_json(f"https://{AUTH0_DOMAIN}/.well-known/oauth-authorization-server")
    reg_endpoint = meta.get("registration_endpoint") or sys.exit("Auth0 advertises no registration_endpoint (DCR off?)")
    print(f"Registering a new client at {reg_endpoint} (RFC 7591) ...", flush=True)
    client = http_json(reg_endpoint, {
        "client_name": "MCP DCR example (scripts/dcr-get-token.py)",
        "redirect_uris": [f"http://localhost:{PORT}/callback", f"http://127.0.0.1:{PORT}/callback"],
        "token_endpoint_auth_method": "none",
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
    })
    keep = {k: client.get(k) for k in ("client_id", "client_name", "redirect_uris", "token_endpoint_auth_method")}
    fd = os.open(DCR_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(keep, f, indent=2)
    print(f"Registered: client_id={client['client_id']} (saved to {DCR_FILE})", flush=True)

print(flush=True)
env = dict(os.environ, CLIENT_ID=client["client_id"], CALLBACK_PORT=str(PORT))
here = os.path.dirname(os.path.abspath(__file__))
sys.exit(subprocess.call([sys.executable, "-I", os.path.join(here, "get-token.py"), SERVER], env=env))
