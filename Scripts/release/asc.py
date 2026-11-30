#!/usr/bin/env python3
"""Minimal Apple Developer API client for certificate and release provisioning.

The certificate API also covers Developer ID certificates used for website distribution.
Creating or revoking certificates requires separate authorization.

Credentials never live in the repository. By default they are read from
`~/Library/Application Support/Halcyon/apple-signing/asc.env` (KEY_ID, ISSUER_ID)
and the matching `AuthKey_<KEY_ID>.p8` in the same directory; override the directory
with HALCYON_ASC_DIR.

Usage:
  asc.py get <path>                     e.g. asc.py get /v1/certificates
  asc.py post <path> <json-body-file>
  asc.py delete <path>
"""

import json
import os
import pathlib
import sys
import time

import jwt
import requests

BASE = "https://api.appstoreconnect.apple.com"


def credentials():
    directory = pathlib.Path(
        os.environ.get(
            "HALCYON_ASC_DIR",
            pathlib.Path.home() / "Library/Application Support/Halcyon/apple-signing",
        )
    )
    values = {}
    for line in (directory / "asc.env").read_text().splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            values[key.strip()] = value.strip()
    key_id, issuer = values["KEY_ID"], values["ISSUER_ID"]
    private_key = (directory / f"AuthKey_{key_id}.p8").read_text()
    return key_id, issuer, private_key


def token():
    key_id, issuer, private_key = credentials()
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def request(method, path, body=None):
    response = requests.request(
        method,
        BASE + path,
        headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"},
        data=None if body is None else json.dumps(body),
        timeout=60,
    )
    if response.status_code >= 400:
        sys.stderr.write(f"HTTP {response.status_code}\n{response.text}\n")
        sys.exit(1)
    return response.json() if response.text else {}


def main(argv):
    if len(argv) < 3 or argv[1] not in {"get", "post", "delete"}:
        sys.stderr.write(__doc__)
        return 2
    method, path = argv[1], argv[2]
    body = None
    if method == "post":
        body = json.loads(pathlib.Path(argv[3]).read_text())
    result = request(method.upper(), path, body)
    json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
