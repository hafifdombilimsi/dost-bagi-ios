#!/usr/bin/env python3
"""CI imzalama: App Store Connect API ile kalıcı dağıtım sertifikası ve App Store profili.

Kullanım:
  signing.py setup   -> bundle ID'yi kaydeder, sertifikayı ve profili bulur (yoksa oluşturur) ve kurar
  signing.py cleanup -> geçici dosyaları siler (hiçbir şeyi iptal etmez)

Dağıtım sertifikasının özel anahtarı repoda şifreli durur (ci/dist-key.enc); şifresi
API anahtarı dosyasının SHA-256 özetidir. Ajan ile aynı takım sertifikası kullanılır.

Ortam: ASC_KEY_PATH, ASC_KEY_ID_CLEAN, ASC_ISSUER_ID_CLEAN, APPLE_TEAM_ID, RUNNER_TEMP, GITHUB_ENV
"""
import base64, json, os, pathlib, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
import jwt

BUNDLE_ID = "com.hafifdombilimsi.dostbagi"
BUNDLE_NAME = "Dost Bagi"
PROFILE_NAME = "Dost Bagi CI APP"
TMP = pathlib.Path(os.environ["RUNNER_TEMP"]) / "signing"


def token():
    key = open(os.environ["ASC_KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID_CLEAN"], "iat": now, "exp": now + 900,
                       "aud": "appstoreconnect-v1"}, key, algorithm="ES256",
                      headers={"kid": os.environ["ASC_KEY_ID_CLEAN"], "typ": "JWT"})


def api(method, path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + token(),
                                          "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"::error::{method} {path} -> {e.code} {e.read().decode()[:800]}")


def sh(*args, **kw):
    return subprocess.run(args, check=True, **kw)


def modulus(args):
    out = subprocess.run(["openssl", *args, "-noout", "-modulus"], capture_output=True, text=True, check=True).stdout
    return out.strip().split("=", 1)[-1]


def bundle_id():
    found = [b for b in api("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE_ID}")["data"]
             if b["attributes"]["identifier"] == BUNDLE_ID]
    if found:
        print("Bundle ID kayıtlı:", BUNDLE_ID)
        return found[0]
    b = api("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": BUNDLE_ID, "name": BUNDLE_NAME, "platform": "IOS"}}})["data"]
    print("Bundle ID kaydedildi:", BUNDLE_ID)
    return b


def setup():
    TMP.mkdir(parents=True, exist_ok=True)
    key = TMP / "dist.key"
    password = subprocess.run(["shasum", "-a", "256", os.environ["ASC_KEY_PATH"]],
                              capture_output=True, text=True, check=True).stdout.split()[0]
    dec = subprocess.run(["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "200000",
                          "-in", "ci/dist-key.enc", "-out", str(key), "-pass", "pass:" + password])
    if dec.returncode != 0:
        sys.exit("::error::İmza anahtarı çözülemedi. ASC_KEY_P8, Ajan'daki ile birebir aynı olmalı.")
    key_mod = modulus(["rsa", "-in", str(key)])

    cert = None
    for c in api("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=200")["data"]:
        der = TMP / "candidate.cer"
        der.write_bytes(base64.b64decode(c["attributes"]["certificateContent"]))
        if modulus(["x509", "-inform", "DER", "-in", str(der)]) == key_mod:
            cert = c
            print("Kalıcı sertifika bulundu:", c["id"])
            break
    if cert is None:
        csr = TMP / "dist.csr"
        sh("openssl", "req", "-new", "-key", str(key), "-out", str(csr), "-subj", "/CN=Dost Bagi CI")
        cert = api("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {
            "certificateType": "DISTRIBUTION", "csrContent": csr.read_text()}}})["data"]
        print("Kalıcı sertifika oluşturuldu:", cert["id"])

    der = TMP / "dist.cer"
    der.write_bytes(base64.b64decode(cert["attributes"]["certificateContent"]))
    pem = TMP / "dist.pem"
    sh("openssl", "x509", "-inform", "DER", "-in", str(der), "-out", str(pem))
    p12 = TMP / "dist.p12"
    sh("openssl", "pkcs12", "-export", "-legacy", "-inkey", str(key), "-in", str(pem), "-out", str(p12),
       "-passout", "pass:ci")

    kc = TMP / "ci.keychain-db"
    sh("security", "create-keychain", "-p", "ci", str(kc))
    sh("security", "set-keychain-settings", "-lut", "21600", str(kc))
    sh("security", "unlock-keychain", "-p", "ci", str(kc))
    sh("security", "import", str(p12), "-k", str(kc), "-P", "ci", "-T", "/usr/bin/codesign", "-T", "/usr/bin/security")
    sh("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", "ci", str(kc),
       stdout=subprocess.DEVNULL)
    existing = subprocess.run(["security", "list-keychains", "-d", "user"], capture_output=True, text=True).stdout
    sh("security", "list-keychains", "-d", "user", "-s", str(kc),
       *[l.strip().strip('"') for l in existing.splitlines() if l.strip()])
    key.unlink()

    bid = bundle_id()
    prof = None
    for p in api("GET", f"/v1/profiles?filter[name]={urllib.parse.quote(PROFILE_NAME)}&limit=20")["data"]:
        linked = api("GET", f"/v1/profiles/{p['id']}/certificates")["data"]
        if prof is None and p["attributes"]["profileState"] == "ACTIVE" and any(c["id"] == cert["id"] for c in linked):
            prof = p
            print("Profil yeniden kullanılıyor:", PROFILE_NAME)
        else:
            api("DELETE", f"/v1/profiles/{p['id']}")
            print("Eski profil silindi:", PROFILE_NAME)
    if prof is None:
        prof = api("POST", "/v1/profiles", {"data": {"type": "profiles",
            "attributes": {"name": PROFILE_NAME, "profileType": "IOS_APP_STORE"},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bid["id"]}},
                              "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
        print("Profil oluşturuldu:", PROFILE_NAME)

    content = base64.b64decode(prof["attributes"]["profileContent"])
    for d in [pathlib.Path.home() / "Library/MobileDevice/Provisioning Profiles",
              pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"]:
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{prof['attributes']['uuid']}.mobileprovision").write_bytes(content)

    plist = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>signingStyle</key><string>manual</string>
<key>signingCertificate</key><string>Apple Distribution</string>
<key>teamID</key><string>{os.environ['APPLE_TEAM_ID']}</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>testFlightInternalTestingOnly</key><false/>
<key>provisioningProfiles</key><dict><key>{BUNDLE_ID}</key><string>{PROFILE_NAME}</string></dict>
</dict></plist>
"""
    (TMP / "ExportOptions.plist").write_text(plist)
    with open(os.environ["GITHUB_ENV"], "a") as f:
        f.write(f"CI_KEYCHAIN={kc}\nAPP_PROFILE_NAME={PROFILE_NAME}\nEXPORT_OPTIONS={TMP / 'ExportOptions.plist'}\n")
    print("İmzalama hazır.")


def cleanup():
    for f in TMP.glob("*"):
        f.unlink()
    print("Geçici imza dosyaları silindi.")


if __name__ == "__main__":
    {"setup": setup, "cleanup": cleanup}[sys.argv[1]]()
