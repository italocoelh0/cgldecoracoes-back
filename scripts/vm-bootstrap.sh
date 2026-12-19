#!/usr/bin/env bash
# Provisiona a VM Oracle (Ubuntu 24.04 ARM) da CGL:
# pacotes base, Docker, fail2ban, updates automáticos e SSH só por chave.
# Uso (na VM): sudo bash vm-bootstrap.sh
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "execute como root (sudo)" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get -y upgrade
apt-get install -y \
  docker.io docker-compose-v2 \
  fail2ban unattended-upgrades \
  rclone curl ca-certificates git ufw

# Docker habilitado no boot e usuário ubuntu sem sudo para docker
systemctl enable --now docker
usermod -aG docker ubuntu || true

# SSH: apenas chave, sem root com senha
install -d -m 0755 /etc/ssh/sshd_config.d
cat >/etc/ssh/sshd_config.d/99-cgl-hardening.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin prohibit-password
MaxAuthTries 4
ClientAliveInterval 300
ClientAliveCountMax 2
EOF
sshd -t
systemctl reload ssh

# fail2ban (jail sshd padrão do Ubuntu)
systemctl enable --now fail2ban

# updates de segurança automáticos
cat >/etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
systemctl enable --now unattended-upgrades

# Firewall local: só SSH de entrada (o resto entra pelo Cloudflare Tunnel)
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp
ufw --force enable

echo
echo "OK. Verifique: docker --version; sudo -u ubuntu docker run --rm hello-world; sudo ufw status; sudo fail2ban-client status sshd"
