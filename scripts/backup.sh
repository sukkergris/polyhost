#!/usr/bin/env bash
set -u

# Backs up the Mongo event store and Squidex assets for a *production*
# deployment of this stack. Assumes a `docker compose -p polyhost up` run
# from a production docker-compose.yml (not included in this template —
# only the devcontainer compose file exists so far) whose network and
# volumes follow the `<project>_<name>` / `<project>-<name>` naming below.
# Adjust NETWORK/volume names to match whatever compose project name and
# volume names your actual deployment uses.

source "$(dirname -- "${BASH_SOURCE[0]}")/../lib-bash/header.sh"

BACKUP_DIR="${BACKUP_DIR:-/var/backups/polyhost}"
COMPOSE_PROJECT="polyhost"
NETWORK="${COMPOSE_PROJECT}_polyhost-network"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_PATH="${BACKUP_DIR}/${TIMESTAMP}"

log_info "Backup startet: ${BACKUP_PATH}"
mkdir -p "${BACKUP_PATH}/mongo"

log_info "Tager backup af MongoDB (polyhost-mongo_data)..."
docker run --rm \
  --network "${NETWORK}" \
  -v "${BACKUP_PATH}/mongo:/backup" \
  mongo:6 \
  mongodump --host mongo --out /backup
log_ok "MongoDB backup gemt: ${BACKUP_PATH}/mongo"

log_info "Tager backup af Squidex assets (polyhost-squidex_assets)..."
docker run --rm \
  -v polyhost-squidex_assets:/data:ro \
  -v "${BACKUP_PATH}:/backup" \
  alpine \
  tar -czf /backup/squidex-assets.tar.gz -C /data .
log_ok "Assets backup gemt: ${BACKUP_PATH}/squidex-assets.tar.gz"

log_ok "Backup fuldført: ${BACKUP_PATH}"
