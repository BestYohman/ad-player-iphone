"""The Bundle ID of the app in App Store Connect with this name (from the App Store Connect API, with the team key).
Usage: asc_bundle_id.py "<app name>"   (ASC_KEY_ID, ASC_ISSUER_ID and the key file ASC_KEY_FILE in the environment)"""
import json, os, sys, time, urllib.parse, urllib.request

import jwt  # PyJWT (with cryptography for ES256)

name = sys.argv[1]
key = open(os.environ["ASC_KEY_FILE"]).read()
token = jwt.encode(
    {"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
    key,
    algorithm="ES256",
    headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
)
url = "https://api.appstoreconnect.apple.com/v1/apps?limit=200&fields[apps]=name,bundleId"
req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
try:
    apps = json.load(urllib.request.urlopen(req, timeout=60))["data"]
except urllib.error.HTTPError as e:
    sys.exit(f"App Store Connect said {e.code}: {e.read().decode()[:400]} - check the four secrets (key id, issuer id, the .p8 text, team id).")
for a in apps:
    if a["attributes"]["name"].strip().lower() == name.strip().lower():
        print(a["attributes"]["bundleId"])
        sys.exit(0)
sys.exit(f"No app called '{name}' in App Store Connect. Apps there: " + ", ".join(f"{a['attributes']['name']} ({a['attributes']['bundleId']})" for a in apps))
