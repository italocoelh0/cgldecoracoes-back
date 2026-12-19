#!/usr/bin/env python3
"""Conferência read-only da Fase 5: interface do campo e extensões carregadas."""
import json
import urllib.error
import urllib.request

ENV_PATH = "/opt/cgl/.env"
BASE = "http://127.0.0.1:8055"


def load_env():
    env = {}
    for line in open(ENV_PATH, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k] = v
    return env


def call(method, path, payload=None, token=None, raw=False):
    data = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            body = res.read()
            return res.status, (body if raw else (json.loads(body) if body else None))
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode(errors="replace")[:300]


env = load_env()
_, login = call("POST", "/auth/login", {"email": env["ADMIN_EMAIL"], "password": env["ADMIN_PASSWORD"]})
token = login["data"]["access_token"]

status, field = call("GET", "/fields/projects/cover?fields=meta.interface,meta.options,meta.special", token=token)
print("campo cover:", status, json.dumps(field)[:500])

status, exts = call("GET", "/extensions?limit=50", token=token)
print("extensões:", status, json.dumps(exts)[:800])

status, src = call("GET", "/extensions/sources/index.js", token=token, raw=True)
if status == 200:
    text = src.decode(errors="replace")
    print("sources/index.js:", len(text), "bytes; contém cgl-compressed-upload:", "cgl-compressed-upload" in text)
else:
    print("sources/index.js:", status, src)
