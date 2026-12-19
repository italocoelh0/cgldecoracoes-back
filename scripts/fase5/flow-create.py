#!/usr/bin/env python3
"""Executa na VM (Fase 5): cria o Flow files.upload -> optimizer.

Idempotente: se já existir um flow com o mesmo nome, não cria outro.
Não imprime segredos.
"""
import json
import urllib.error
import urllib.parse
import urllib.request

ENV_PATH = "/opt/cgl/.env"
BASE = "http://127.0.0.1:8055"
FLOW_NAME = "Otimizar imagem no upload"
OPERATION_KEY = "otimizar"


def load_env(path):
    env = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            env[key] = value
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
            return json.loads(body)["data"] if body else None
    except urllib.error.HTTPError as err:
        detail = err.read().decode(errors="replace")
        raise SystemExit(f"{method} {path} -> HTTP {err.code}: {detail[:400]}") from None


def main():
    env = load_env(ENV_PATH)
    token = api(
        "POST",
        "/auth/login",
        {"email": env["ADMIN_EMAIL"], "password": env["ADMIN_PASSWORD"]},
    )["access_token"]
    service_token = env["OPTIMIZER_TOKEN"]

    query = urllib.parse.urlencode({"filter[name][_eq]": FLOW_NAME, "limit": 1})
    flows = api("GET", f"/flows?{query}", token=token)
    if flows:
        print(f"flow já existe: {flows[0]['id']}")
        return

    flow = api(
        "POST",
        "/flows",
        {
            "name": FLOW_NAME,
            "icon": "image",
            "color": "#9E4318",
            "description": "Normaliza imagens enviadas: 2560 px, WebP, sem EXIF.",
            "status": "active",
            "trigger": "event",
            "accountability": "$trigger",
            "options": {"type": "action", "scope": ["files.upload"]},
        },
        token=token,
    )
    print(f"flow criado: {flow['id']}")

    operation = api(
        "POST",
        "/operations",
        {
            "name": "Enviar ao optimizer",
            "key": OPERATION_KEY,
            "type": "request",
            "flow": flow["id"],
            "position_x": 19,
            "position_y": 1,
            "options": {
                "url": "http://optimizer:3000/optimize",
                "method": "POST",
                "headers": [
                    {"header": "Authorization", "value": f"Bearer {service_token}"},
                    {"header": "Content-Type", "value": "application/json"},
                ],
                "body": '{"file_id":"{{$trigger.key}}"}',
            },
        },
        token=token,
    )
    print(f"operação criada: {operation['id']}")

    api("PATCH", f"/flows/{flow['id']}", {"operation": operation["id"]}, token=token)
    print("flow ativado")


if __name__ == "__main__":
    main()
