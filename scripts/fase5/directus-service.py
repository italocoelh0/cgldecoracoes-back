#!/usr/bin/env python3
"""Executa na VM (Fase 5): cria o usuário de serviço do optimizer no Directus.

- lê/grava /opt/cgl/.env
- garante papel "Optimizer" + policy homônima
- policy com read/update apenas em directus_files
- usuário optimizer@cgl.local com token estático
- não imprime segredos

Uso: python3 /tmp/phase5-directus.py
"""
import json
import secrets
import urllib.error
import urllib.parse
import urllib.request

ENV_PATH = "/opt/cgl/.env"
BASE = "http://127.0.0.1:8055"
EMAIL = "optimizer@cgldecoracoes.com.br"
POLICY_NAME = "Optimizer"


def load_env(path):
    env = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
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
        raise SystemExit(f"{method} {path} -> HTTP {err.code}: {detail[:500]}") from None


def main():
    env = load_env(ENV_PATH)
    token = api(
        "POST",
        "/auth/login",
        {"email": env["ADMIN_EMAIL"], "password": env["ADMIN_PASSWORD"]},
    )["access_token"]

    optimizer_token = env.get("OPTIMIZER_TOKEN") or secrets.token_hex(32)

    roles = api("GET", "/roles?filter[name][_eq]=Optimizer&limit=1", token=token)
    if roles:
        role = roles[0]
        print("papel já existente")
    else:
        role = api(
            "POST",
            "/roles",
            {
                "name": "Optimizer",
                "description": "Serviço de otimização de imagens (somente arquivos)",
                "admin_access": False,
                "app_access": False,
            },
            token=token,
        )
        print(f"papel criado: {role['id']}")
    role_id = role["id"]

    query = urllib.parse.urlencode({"filter[name][_eq]": POLICY_NAME, "limit": 1})
    policies = api("GET", f"/policies?{query}", token=token)
    if policies:
        policy = policies[0]
        print("policy já existente")
    else:
        policy = api(
            "POST",
            "/policies",
            {
                "name": POLICY_NAME,
                "description": "Leitura e atualização de arquivos para o optimizer",
                "icon": "image",
                "admin_access": False,
                "app_access": False,
            },
            token=token,
        )
        print(f"policy criada: {policy['id']}")
    policy_id = policy["id"]

    for action in ("read", "update"):
        try:
            api(
                "POST",
                "/permissions",
                {
                    "policy": policy_id,
                    "collection": "directus_files",
                    "action": action,
                    "fields": ["*"],
                    "permissions": {},
                    "validation": {},
                    "presets": {},
                },
                token=token,
            )
            print(f"permissão criada: directus_files {action}")
        except SystemExit as err:
            message = str(err)
            if "already" in message.lower() or "unique" in message.lower() or "duplicate" in message.lower():
                print(f"permissão já existente: directus_files {action}")
            else:
                raise

    query = urllib.parse.urlencode({"filter[email][_eq]": EMAIL, "limit": 1})
    users = api("GET", f"/users?{query}", token=token)
    if users:
        user = users[0]
        if user.get("token") != optimizer_token:
            api("PATCH", f"/users/{user['id']}", {"token": optimizer_token}, token=token)
            print("token do usuário atualizado")
        else:
            print("usuário já configurado")
    else:
        try:
            user = api(
                "POST",
                "/users",
                {
                    "email": EMAIL,
                    "password": secrets.token_urlsafe(24),
                    "role": role_id,
                    "policies": [policy_id],
                    "token": optimizer_token,
                    "status": "active",
                    "first_name": "Optimizer",
                    "last_name": "Service",
                },
                token=token,
            )
            print(f"usuário criado: {user['id']}")
        except SystemExit as err:
            if "policies" not in str(err):
                raise
            user = api(
                "POST",
                "/users",
                {
                    "email": EMAIL,
                    "password": secrets.token_urlsafe(24),
                    "role": role_id,
                    "token": optimizer_token,
                    "status": "active",
                    "first_name": "Optimizer",
                    "last_name": "Service",
                },
                token=token,
            )
            print(f"usuário criado sem policies diretas: {user['id']}")

    if "OPTIMIZER_TOKEN" not in env:
        with open(ENV_PATH, "a", encoding="utf-8") as fh:
            fh.write(f"\nOPTIMIZER_TOKEN={optimizer_token}\n")
        print("OPTIMIZER_TOKEN gravado em .env")
    elif env["OPTIMIZER_TOKEN"] != optimizer_token:
        print("ATENÇÃO: OPTIMIZER_TOKEN do .env difere do token do usuário (mantido o do .env)")
    else:
        print("OPTIMIZER_TOKEN já presente em .env")


if __name__ == "__main__":
    main()
