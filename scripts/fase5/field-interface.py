#!/usr/bin/env python3
"""Executa na VM (Fase 5): aplica a interface de upload comprimido em campos de arquivo único."""
import json
import urllib.error
import urllib.request

ENV_PATH = "/opt/cgl/.env"
BASE = "http://127.0.0.1:8055"
TARGETS = [("projects", "cover"), ("site_seo", "og_image")]
INTERFACE = "cgl-compressed-upload"


def load_env(path):
    env = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            env[key] = value
    return env


def call(method, path, payload=None, token=None):
    data = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            body = res.read()
            return res.status, (json.loads(body) if body else None)
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode(errors="replace")[:300]


env = load_env(ENV_PATH)
status, login = call("POST", "/auth/login", {"email": env["ADMIN_EMAIL"], "password": env["ADMIN_PASSWORD"]})
token = login["data"]["access_token"]

for collection, field in TARGETS:
    status, data = call("GET", f"/fields/{collection}/{field}?fields=meta", token=token)
    if status != 200:
        print(f"{collection}.{field}: não existe ({status})")
        continue
    meta = data["data"]["meta"] or {}
    meta["interface"] = INTERFACE
    status, result = call("PATCH", f"/fields/{collection}/{field}", {"meta": meta}, token=token)
    if status == 200:
        print(f"{collection}.{field}: interface = {result['data']['meta']['interface']}")
    else:
        print(f"{collection}.{field}: falha {status} {result}")
