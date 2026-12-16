#!/usr/bin/env python3
"""Install a Mac App Store provisioning profile for CI, and write the export plist.

`xcodebuild -exportArchive` in automatic mode asks Apple's *cloud signing* for a
profile, and that answers "Cloud signing permission error" when the credentials
are an API key rather than a signed-in Xcode. So the profile is made here
instead, from the certificate the run already has in its keychain, and the export
is pointed at it with manual signing.

Usage:
    appstore-profile.py <bundle-id> <certificate-id> <export-options.plist>

Needs APPLE_TEAM_ID, APP_CONNECT_KEY_ID, APP_CONNECT_ISSUER_ID, APP_CONNECT_KEY_P8.
Reuses an existing active Mac App Store profile for the exact bundle id and
certificate when there is one, so runs do not pile up profiles in the portal.
"""

import base64
import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com"


def b64url(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


def token():
    key_id, issuer_id = os.environ["APP_CONNECT_KEY_ID"], os.environ["APP_CONNECT_ISSUER_ID"]
    key = pathlib.Path("/tmp/AuthKey.p8")
    key.write_bytes(base64.b64decode(os.environ["APP_CONNECT_KEY_P8"]))
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    payload = b64url(json.dumps({"iss": issuer_id, "iat": now, "exp": now + 900,
                                 "aud": "appstoreconnect-v1"}).encode())
    signing_input = header + b"." + payload
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key), "-binary"],
                         input=signing_input, capture_output=True, check=True).stdout
    offset = 2 if der[1] < 0x80 else 3 + (der[1] & 0x7F) - 1

    def read_int(buf, i):
        length = buf[i + 1]
        value = buf[i + 2:i + 2 + length].lstrip(b"\x00")
        return value.rjust(32, b"\x00"), i + 2 + length

    r, offset = read_int(der, offset)
    s, offset = read_int(der, offset)
    return (signing_input + b"." + b64url(r + s)).decode()


def call(method, path, body=None):
    request = urllib.request.Request(
        API + path, method=method,
        data=json.dumps(body).encode() if body else None,
        headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request) as response:
            return response.status, json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        return error.code, error.read().decode(errors="replace")


def main():
    bundle_id, cert_id, plist = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])

    status, result = call("GET", f"/v1/bundleIds?filter[identifier]={bundle_id}")
    if status != 200 or not result.get("data"):
        raise SystemExit(
            f"no App Store Connect bundle ID for {bundle_id} ({status}); "
            "register the App ID & App Store Connect record first"
        )
    exact = [b for b in result["data"] if b.get("attributes", {}).get("identifier") == bundle_id]
    mac_matches = [
        b for b in exact
        if b.get("attributes", {}).get("platform") in ("MAC_OS", "UNIVERSAL")
    ]
    internal_bundle_id = (mac_matches[0] if mac_matches else (exact[0] if exact else result["data"][0]))["id"]

    profile_name = f"CI {bundle_id} Mac App Store"
    status, result = call(
        "GET",
        "/v1/profiles?filter[profileType]=MAC_APP_STORE&include=bundleId,certificates&limit=200",
    )
    existing = []
    if status == 200:
        for p in result.get("data", []):
            attrs = p.get("attributes", {})
            rels = p.get("relationships", {})
            p_bundle = rels.get("bundleId", {}).get("data", {}).get("id")
            p_certs = {c.get("id") for c in rels.get("certificates", {}).get("data", [])}
            if attrs.get("name") == profile_name:
                is_valid = (
                    attrs.get("profileState") == "ACTIVE"
                    and p_bundle == internal_bundle_id
                    and cert_id in p_certs
                )
                existing.append((p, is_valid))

    valid = [p for p, ok in existing if ok]
    if valid:
        profile = valid[0]
        print(f"reusing profile {profile['attributes']['name']}")
    else:
        for stale, _ in existing:
            call("DELETE", f"/v1/profiles/{stale['id']}")
        status, result = call("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {
            "name": profile_name,
            "profileType": "MAC_APP_STORE",
        }, "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": internal_bundle_id}},
            "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
        }}})
        if status not in (200, 201):
            raise SystemExit(f"could not create a profile: {status}\n{result}")
        profile = result["data"]
        print(f"created profile {profile['attributes']['name']}")

    content = base64.b64decode(profile["attributes"]["profileContent"])
    filename = f"{profile['attributes']['uuid']}.provisionprofile"
    for directory in (
        "~/Library/MobileDevice/Provisioning Profiles",
        "~/Library/Developer/Xcode/UserData/Provisioning Profiles",
    ):
        path = pathlib.Path(os.path.expanduser(directory))
        path.mkdir(parents=True, exist_ok=True)
        (path / filename).write_bytes(content)

    plist.write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>export</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>teamID</key>
    <string>{os.environ["APPLE_TEAM_ID"]}</string>
    <key>signingCertificate</key>
    <string>Apple Distribution</string>
    <key>installerSigningCertificate</key>
    <string>3rd Party Mac Developer Installer</string>
    <key>uploadSymbols</key>
    <true/>
    <key>manageAppVersionAndBuildNumber</key>
    <false/>
    <key>provisioningProfiles</key>
    <dict>
        <key>{bundle_id}</key>
        <string>{profile["attributes"]["name"]}</string>
    </dict>
</dict>
</plist>
""")
    print("wrote", plist)


if __name__ == "__main__":
    main()
