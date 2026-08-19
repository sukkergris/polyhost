#!/usr/bin/env bash
# Host Server Install Script

set -u


"$(dirname "$0")/../programs/docker-compose.installer.sh"

# Optional: Enable and start key services
systemctl enable --now ssh
systemctl enable --now ufw

# Optional: Set up firewall (example)
# ufw allow OpenSSH
# ufw enable

# Optional: Install additional configuration or dotfiles here
# ...

systemctl enable --now certbot.timer
systemctl status certbot.timer --no-pager

echo "Site Fleet CMS server base install complete"

