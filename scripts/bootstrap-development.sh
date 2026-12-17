#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=/dev/null
source "$SCRIPT_DIR/../lib-bash/header.sh"

load_module "env-substitution"
load_module "helpers"
load_module "add-domain-to-hosts"
load_module "certs"
load_module "os-detection"

if is_container_runtime; then
  printf 'Refusing to run bootstrap inside container runtime.\n' >&2
  exit 1
fi

# Single source of truth for dev domains (also read by docker compose).
load_env_file "$PROJECT_ROOT/.devcontainer/debian/.env"
: "${ADMIN_DOMAIN:?ADMIN_DOMAIN missing in .devcontainer/debian/.env}"
: "${MARKETING_DOMAIN:?MARKETING_DOMAIN missing in .devcontainer/debian/.env}"

# create_dev_cert DOMAIN... — cert dir is named after the first domain.
create_dev_cert() {
  local work_dir="${PROJECT_ROOT}/development/letsencrypt/live/$1"
  local d

  issue_dev_cert "$work_dir" "$@" || exit 1
  for d in "$@"; do
    hostsfile::add_domain_to_hosts "$d" "127.0.0.1"
  done
}

create_dummy_cert

create_dev_cert "$ADMIN_DOMAIN" "www.$ADMIN_DOMAIN" "squidex.$ADMIN_DOMAIN" "www.squidex.$ADMIN_DOMAIN"
create_dev_cert "$MARKETING_DOMAIN" "www.$MARKETING_DOMAIN"

# For the devcontainer's trust store (.devcontainer/scripts/trust-dev-ca.sh).
export_dev_ca "$PROJECT_ROOT/development/mkcert" || exit 1

process_templates "$PROJECT_ROOT/nginx" "$PROJECT_ROOT/env"
