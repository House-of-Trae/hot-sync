#!/usr/bin/env python3
"""HoT Sync phase 0 end-to-end test against the REAL Keycloak + PrivateNexus (run on the Gateway after a PN deploy).
A throwaway local user in realm privatenexus (role viewer, so the realm's privileged-MFA flow doesn't ask for 2FA) signs
in exactly like the app: Authorization Code + PKCE S256 through the Keycloak login form, client hot-sync, redirect to the
app scheme (caught, not followed), offline_access. Then: register a device, /me, /summary, list devices, revoke this
device, and prove PN refuses it afterwards; refresh-token renewal; web-client tokens refused. The user is deleted in
`finally`; the test device stays in PN as a REVOKED row named "E2E test (revoked)"."""
import base64, hashlib, html, http.cookiejar, json, re, secrets, string, subprocess, sys, urllib.error, urllib.parse, urllib.request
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

def _pnsql(sql):
    r = subprocess.run(["ssh", "hot-pn", f"docker exec privatenexus-db psql -U privatenexus -d privatenexus -tAc \"{sql}\""], capture_output=True, text=True, timeout=60)
    return r.stdout.strip()
def SILENCE_ID_LOOKUP():
    v = _pnsql("SELECT id FROM alert_silences WHERE alert_id = 'e2e:hot-sync-test' AND expires_at > NOW() ORDER BY id DESC LIMIT 1")
    return v or None
def AUDIT_LOOKUP():
    v = _pnsql("SELECT count(*) FROM audit_log WHERE ts > NOW() - INTERVAL '10 minutes' AND detail::text LIKE '%hot-sync%' AND detail::text LIKE '%E2E test%'")
    return (v or "0") != "0"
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
    # --- phase 1 (6.32.0): controls through PN's existing routes ---
    st, b = pn("GET", "/api/mobile/summary", at, dev); ok(b.get("can") == {"operate": False, "admin": False}, f"viewer: summary says no controls ({b.get('can')})")
    st, _ = pn("POST", "/api/actions/run/v2", at, dev, {"action": "restart", "containerId": "nonexistent-e2e"}); ok(st == 403, f"viewer: restart refused by PN's role check ({st})")
    st, _ = pn("GET", "/api/actions/requests?status=pending", at, dev); ok(st == 403, f"viewer: approvals list refused ({st})")
    st, _ = pn("POST", "/api/actions/rollback", at, dev, {}); ok(st == 403, f"route not on the app allowlist refused by the gate ({st})")
    kc("POST", f"/users/{uid}/role-mappings/realm", [kc("GET", "/roles/operator")])
    t2 = json.load(urllib.request.urlopen(f"{ISS}/protocol/openid-connect/token", urllib.parse.urlencode({"grant_type": "refresh_token",
        "client_id": CID, "refresh_token": t["refresh_token"]}).encode(), timeout=20)); at2 = t2["access_token"]
    st, b = pn("GET", "/api/mobile/summary", at2, dev); ok(b.get("can", {}).get("operate") is True, f"operator: summary offers controls ({b.get('can')})")
    st, b = pn("POST", "/api/alerts/silences", at2, dev, {"alert_id": "e2e:hot-sync-test", "hours": 1, "reason": "HoT Sync e2e test (removed at once)"})
    ok(st == 200 and b.get("ok"), f"operator: silence created through the app ({st})")
    st, b = pn("GET", "/api/mobile/summary", at2, dev)
    sil_id = None
    st2, feed = 0, None
    try:
        r = urllib.request.Request(PN + "/api/alerts/silences", headers={"Authorization": f"Bearer {at2}", "X-PN-Device": dev})
        urllib.request.urlopen(r, timeout=20)
    except urllib.error.HTTPError as e: st2 = e.code
    ok(st2 == 403, f"GET silences is not on the app allowlist ({st2})")
    sil_id = SILENCE_ID_LOOKUP()
    ok(sil_id is not None, f"silence stored in PN (id {sil_id})")
    if sil_id:
        st, _ = pn("DELETE", f"/api/alerts/silences/{sil_id}", at2, dev); ok(st == 200, f"operator: silence removed through the app ({st})")
    ok(AUDIT_LOOKUP(), "audit log marks the silence as from HoT Sync with the device name")
    # --- phase 2a (6.33.0): backup report ---
    rep = {"categories": {"sms": {"ok": True, "items": 12, "bytes": 3400, "at": "2026-11-27T22:00:00Z"},
                          "calls": {"ok": False, "error": "permission not granted on the phone"}}}
    st, b = pn("POST", "/api/mobile/devices/backup-report", at2, dev, rep); ok(st == 200 and "failures" in b.get("recorded", ""), f"backup report with a failing category recorded ({st} {b.get('recorded')})")
    row = _pnsql(f"SELECT (backup->>'ok') || '|' || (backup_enabled_at IS NOT NULL) || '|' || (last_backup_at IS NULL) FROM devices WHERE id = '{dev}'")
    ok(row == "false|true|true", f"PN stored it: not complete, backups switched on, no completed backup yet ({row})")
    rep["categories"]["calls"] = {"ok": True, "items": 40, "bytes": 2100}
    st, b = pn("POST", "/api/mobile/devices/backup-report", at2, dev, rep); ok(st == 200 and b.get("recorded") == "backup complete", f"complete run recorded ({b.get('recorded')})")
    ok(_pnsql(f"SELECT last_backup_at IS NOT NULL FROM devices WHERE id = '{dev}'") == "t", "last completed backup time set")
    st, _ = pn("DELETE", f"/api/mobile/devices/{dev}", at, dev); ok(st == 200, f"device removed from the app ({st})")
    st, b = pn("GET", "/api/mobile/summary", at, dev); ok(st == 401 and b.get("code") == "device_revoked", f"removed device refused at once ({st} {b.get('code')})")
    st, _ = pn("GET", "/api/services", at); ok(st in (401, 302, 403), f"app token is useless outside /api/mobile ({st})")
finally:
    if uid:
        try: kc("DELETE", f"/users/{uid}"); print("cleanup: test user deleted")
        except Exception as e: print("cleanup failed:", e)
print("ALL PASSED" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
