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

# write_req_cnf CNF_FILE ORG DOMAIN... — first domain is the CN, all become SANs.
write_req_cnf() {
  local cnf_file="$1" org="$2"
  shift 2
  local i=1 d
  {
    printf '[req]\ndistinguished_name = req_distinguished_name\nx509_extensions = v3_req\nprompt = no\n\n'
    printf '[req_distinguished_name]\nO = %s\nCN = %s\n\n' "$org" "$1"
    printf '[v3_req]\nkeyUsage = nonRepudiation, digitalSignature, keyEncipherment\nextendedKeyUsage = serverAuth\nsubjectAltName = @alt_names\n\n[alt_names]\n'
    for d in "$@"; do
      printf 'DNS.%d = %s\n' "$i" "$d"
      i=$((i + 1))
    done
  } > "$cnf_file"
}

# create_dev_cert ORG DOMAIN... — cert dir is named after the first domain.
create_dev_cert() {
  local org="$1" domain="$2"
  local work_dir="${PROJECT_ROOT}/development/letsencrypt/live/${domain}"
  local d

  mkdir -p "$work_dir"
  write_req_cnf "$work_dir/req.cnf" "$org" "${@:2}"
  create_selfsigned_cert_letsencrypt_like "$domain" "356" "$work_dir" "$work_dir/req.cnf"
  trust_dev_cert "$work_dir/$domain.crt" "$domain"
  for d in "${@:2}"; do
    hostsfile::add_domain_to_hosts "$d" "127.0.0.1"
  done
}

create_dummy_cert

create_dev_cert "Polyhost Admin" \
  "$ADMIN_DOMAIN" "www.$ADMIN_DOMAIN" "squidex.$ADMIN_DOMAIN" "www.squidex.$ADMIN_DOMAIN"
create_dev_cert "Polyhost Marketing" \
  "$MARKETING_DOMAIN" "www.$MARKETING_DOMAIN"

process_templates "$PROJECT_ROOT/nginx" "$PROJECT_ROOT/env"
