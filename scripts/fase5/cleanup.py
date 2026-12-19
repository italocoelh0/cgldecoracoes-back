#!/usr/bin/env python3
"""Limpeza dos testes da Fase 5: remove arquivos de teste e o usuário temporário."""
import json
import os
import urllib.error
import urllib.parse
import urllib.request

ENV_PATH = "/opt/cgl/.env"
BASE = "http://127.0.0.1:8055"
TEMP_USER = os.environ["CGL_TEST_USER_ID"]
KNOWN_FILES = os.environ.get("CGL_TEST_FILE_IDS", "").split()


def load_env():
    env = {}
    for line in open(ENV_PATH, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k] = v
    return env


def api(method, path, payload=None, token=None):
    data = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            body = res.read()
            return 200, (json.loads(body)["data"] if body else None)
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode(errors="replace")[:200]


env = load_env()
_, login = api("POST", "/auth/login", {"email": env["ADMIN_EMAIL"], "password": env["ADMIN_PASSWORD"]})
token = login["access_token"]

query = urllib.parse.urlencode({
    "filter[uploaded_by][_eq]": TEMP_USER,
    "fields": "id,filename_download,filesize,uploaded_on",
    "limit": 20,
})
status, files = api("GET", f"/files?{query}", token=token)
ids = set(KNOWN_FILES)
if status == 200 and files:
    for f in files:
        print("arquivo do teste:", f["id"], f["filename_download"], f["filesize"], f["uploaded_on"])
        ids.add(f["id"])

for file_id in sorted(ids):
    status, body = api("DELETE", f"/files/{file_id}", token=token)
    print("delete", file_id, status, "" if status == 204 else body)

status, body = api("DELETE", f"/users/{TEMP_USER}", token=token)
print("delete usuário temporário:", status, "" if status == 204 else body)
