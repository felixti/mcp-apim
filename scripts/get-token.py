#!/usr/bin/env python3
"""Get an Auth0 access token for ONE MCP server behind APIM, for curl/MCP Inspector tests.

OAuth 2.1 authorization code + PKCE, run as the *pre-registered* public client (no secret):
opens the browser at Auth0, catches the redirect on http://localhost:8765/callback, exchanges the code.
Asks for the server's own resource (RFC 8707 `resource` = <gateway>/<server>/mcp), like a real MCP
client: the token is valid on that server only.

The token is written to a file (mode 600) and never printed. Only non-secret claims are shown.
Stdlib only.

    scripts/get-token.py petstore-mcp          # token -> .token.petstore-mcp (git-ignored)
    TOKEN=$(cat .token.petstore-mcp)
    curl -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \\
         -H 'accept: application/json, text/event-stream' \\
         https://<apim>.azure-api.net/petstore-mcp/mcp \\
         -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"getInventory","arguments":{}}}'

Env overrides: AUTH0_DOMAIN, CLIENT_ID, GATEWAY, CALLBACK_PORT, TOKEN_FILE.
The pre-registered client is granted petstore-mcp, learn-mcp and context7-mcp. Asking for deepwiki-mcp
must fail at Auth0 (no grant: deepwiki is CIMD-only), which is itself a test.
"""
import base64
import hashlib
import http.server
import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser

AUTH0_DOMAIN = os.environ.get("AUTH0_DOMAIN", "dev-felixti.us.auth0.com")
CLIENT_ID = os.environ.get("CLIENT_ID", "RphpY0yuPH6tmjbUBxMXB415ibFHFobx")
GATEWAY = os.environ.get("GATEWAY", "https://apim-mcppoc-ommuh4.azure-api.net")
SERVER = sys.argv[1] if len(sys.argv) > 1 else "petstore-mcp"
RESOURCE = f"{GATEWAY}/{SERVER}/mcp"
PORT = int(os.environ.get("CALLBACK_PORT", "8765"))
TOKEN_FILE = os.environ.get("TOKEN_FILE", f".token.{SERVER}")
REDIRECT_URI = f"http://localhost:{PORT}/callback"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


verifier = b64url(secrets.token_bytes(32))
challenge = b64url(hashlib.sha256(verifier.encode()).digest())
state = b64url(secrets.token_bytes(16))

authorize_url = f"https://{AUTH0_DOMAIN}/authorize?" + urllib.parse.urlencode({
    "response_type": "code",
    "client_id": CLIENT_ID,
    "redirect_uri": REDIRECT_URI,
    "resource": RESOURCE,
    "scope": "openid mcp:tools",
    "code_challenge": challenge,
    "code_challenge_method": "S256",
    "state": state,
})

result: dict = {}


class Callback(http.server.BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        result.update({k: v[0] for k, v in q.items()})
        ok = "code" in result and result.get("state") == state
        self.send_response(200 if ok else 400)
        self.send_header("content-type", "text/plain; charset=utf-8")
        self.end_headers()
        self.wfile.write(b"Done, you can close this tab." if ok else b"Login failed, see the terminal.")

    def log_message(self, *args):
        pass


server = http.server.HTTPServer(("127.0.0.1", PORT), Callback)
print(f"Resource: {RESOURCE}")
print(f"Opening the browser for Auth0 login (if it doesn't open, visit):\n  {authorize_url}\n")
webbrowser.open(authorize_url)
server.timeout = 300
deadline = time.time() + 300
while "code" not in result and "error" not in result and time.time() < deadline:
    server.handle_request()

if result.get("error") or "code" not in result:
    sys.exit(f"Login failed: {result.get('error')}: {result.get('error_description', 'timeout')}")
if result.get("state") != state:
    sys.exit("Login failed: state mismatch")

body = urllib.parse.urlencode({
    "grant_type": "authorization_code",
    "client_id": CLIENT_ID,
    "code": result["code"],
    "code_verifier": verifier,
    "redirect_uri": REDIRECT_URI,
    "resource": RESOURCE,
}).encode()
req = urllib.request.Request(f"https://{AUTH0_DOMAIN}/oauth/token", data=body,
                             headers={"content-type": "application/x-www-form-urlencoded"})
try:
    with urllib.request.urlopen(req) as resp:
        tokens = json.load(resp)
except urllib.error.HTTPError as e:
    sys.exit(f"Token exchange failed: {e.code} {e.read().decode(errors='replace')[:300]}")
if "." not in tokens.get("access_token", ""):
    sys.exit("Auth0 returned no JWT for this resource (opaque token): check the API and its grants.")

access_token = tokens["access_token"]
fd = os.open(TOKEN_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f:
    f.write(access_token)

payload = access_token.split(".")[1]
claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
print(f"Token saved to {TOKEN_FILE} (mode 600). Claims:")
for k in ("iss", "aud", "azp", "scope"):
    print(f"  {k}: {claims.get(k)}")
print(f"  expires in: {int((claims['exp'] - time.time()) / 60)} min")
