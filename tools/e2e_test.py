#!/usr/bin/env python3
"""HoT Sync phase 0 end-to-end test against the REAL Keycloak + PrivateNexus (run on the Gateway after a PN deploy).
A throwaway local user in realm privatenexus (role viewer, so the realm's privileged-MFA flow doesn't ask for 2FA) signs
in exactly like the app: Authorization Code + PKCE S256 through the Keycloak login form, client hot-sync, redirect to the
app scheme (caught, not followed), offline_access. Then: register a device, /me, /summary, list devices, revoke this
device, and prove PN refuses it afterwards; refresh-token renewal; web-client tokens refused. The user is deleted in
`finally`; the test device stays in PN as a REVOKED row named "E2E test (revoked)"."""
import base64, hashlib, html, http.cookiejar, json, re, secrets, string, sys, urllib.error, urllib.parse, urllib.request
KC, REALM, CID = "https://auth.house-of-trae.com", "privatenexus", "hot-sync"
ISS = f"{KC}/realms/{REALM}"; REDIRECT = "net.privatenexus.hotsync:/oauthredirect"; PN = "https://app.privatenexus.net"
fails = 0
def ok(c, m):
    global fails; print(("ok   " if c else "FAIL ") + m); fails += 0 if c else 1
pw = open("/opt/stacks/keycloak/secrets/admin_password").read().strip()
TOK = json.load(urllib.request.urlopen(f"{KC}/realms/master/protocol/openid-connect/token", urllib.parse.urlencode(
    {"grant_type": "password", "client_id": "admin-cli", "username": "tristian", "password": pw}).encode(), timeout=20))["access_token"]; pw = None
def kc(m, path, body=None):
    r = urllib.request.Request(f"{KC}/admin/realms/{REALM}{path}", method=m, data=json.dumps(body).encode() if body is not None else None,
                               headers={"Authorization": f"Bearer {TOK}", "Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=30) as x: b = x.read(); return json.loads(b) if b else None
class NoRedir(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
def pn(method, path, token, device=None, body=None):
    h = {"Authorization": f"Bearer {token}", "Content-Type": "application/json", "X-PN-App-Version": "e2e"}
    if device: h["X-PN-Device"] = device
    r = urllib.request.Request(PN + path, method=method, data=json.dumps(body).encode() if body is not None else None, headers=h)
    try:
        with urllib.request.urlopen(r, timeout=60) as x: return x.status, json.loads(x.read() or b"{}")
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b"{}")
uid = None
try:
    upw = "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(18)) + "!aA1"
    kc("POST", "/users", {"username": "hotsync-e2e", "enabled": True, "email": "hotsync-e2e@example.invalid", "emailVerified": True,
                          "firstName": "HoT Sync", "lastName": "E2E", "requiredActions": [], "credentials": [{"type": "password", "value": upw, "temporary": False}]})
    uid = kc("GET", "/users?username=hotsync-e2e&exact=true")[0]["id"]
    kc("POST", f"/users/{uid}/role-mappings/realm", [kc("GET", "/roles/viewer")])
    # --- the app's sign-in: PKCE through the real login form ---
    verifier = base64.urlsafe_b64encode(secrets.token_bytes(32)).rstrip(b"=").decode()
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), NoRedir)
    q = urllib.parse.urlencode({"client_id": CID, "redirect_uri": REDIRECT, "response_type": "code", "scope": "openid profile email offline_access",
                                "state": secrets.token_hex(8), "code_challenge": challenge, "code_challenge_method": "S256", "prompt": "login"})
    body = op.open(f"{ISS}/protocol/openid-connect/auth?{q}", timeout=20).read().decode()
    action = html.unescape(re.search(r'action="([^"]+)"', body).group(1))
    try: op.open(urllib.request.Request(action, data=urllib.parse.urlencode({"username": "hotsync-e2e", "password": upw}).encode()), timeout=20); loc = ""
    except urllib.error.HTTPError as e: loc = e.headers.get("Location", "")
    ok(loc.startswith(REDIRECT) and "code=" in loc, f"Keycloak redirects to the app scheme with a code ({loc[:45]}…)")
    code = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)["code"][0]
    t = json.load(urllib.request.urlopen(f"{ISS}/protocol/openid-connect/token", urllib.parse.urlencode({"grant_type": "authorization_code",
        "client_id": CID, "code": code, "redirect_uri": REDIRECT, "code_verifier": verifier}).encode(), timeout=20))
    ok(t.get("refresh_token") and "offline_access" in t.get("scope", ""), f"token exchange with PKCE: offline token issued (scope: {t.get('scope')})")
    at = t["access_token"]
    st, b = pn("GET", "/api/mobile/summary", at); ok(st == 401 and b.get("code") == "device_unknown", f"summary without a device refused ({st} {b.get('code')})")
    st, b = pn("POST", "/api/mobile/devices/register", at, body={"name": "E2E test (revoked)", "platform": "android", "app_version": "e2e"})
    ok(st == 201, f"device registered ({st})"); dev = b["device"]["id"]
    st, b = pn("GET", "/api/mobile/me", at, dev); ok(st == 200 and b["user"]["role"] == "viewer", f"/me: role {b.get('user', {}).get('role')}, device {b.get('device', {}).get('name')}")
    st, b = pn("GET", "/api/mobile/summary", at, dev)
    ok(st == 200 and "services" in b and "alerts" in b, f"summary: {b.get('services', {}).get('total')} services, alerts {b.get('alerts', {}).get('counts')}, {len(b.get('signals', []))} signals, newest backup {str(b.get('backups', {}).get('newest'))[:16]}")
    r = json.load(urllib.request.urlopen(f"{ISS}/protocol/openid-connect/token", urllib.parse.urlencode({"grant_type": "refresh_token",
        "client_id": CID, "refresh_token": t["refresh_token"]}).encode(), timeout=20))
    st, _ = pn("GET", "/api/mobile/summary", r["access_token"], dev); ok(st == 200, f"refreshed token works ({st})")
    st, b = pn("GET", "/api/mobile/devices", at, dev); ok(st == 200 and any(d["current"] for d in b["devices"]), "device list marks this device as current")
    st, _ = pn("DELETE", f"/api/mobile/devices/{dev}", at, dev); ok(st == 200, f"device removed from the app ({st})")
    st, b = pn("GET", "/api/mobile/summary", at, dev); ok(st == 401 and b.get("code") == "device_revoked", f"removed device refused at once ({st} {b.get('code')})")
    st, _ = pn("GET", "/api/services", at); ok(st in (401, 302, 403), f"app token is useless outside /api/mobile ({st})")
finally:
    if uid:
        try: kc("DELETE", f"/users/{uid}"); print("cleanup: test user deleted")
        except Exception as e: print("cleanup failed:", e)
print("ALL PASSED" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
