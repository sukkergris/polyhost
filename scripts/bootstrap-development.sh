#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=/dev/null
source "$SCRIPT_DIR/../lib-bash/header.sh"

load_module "env-substitution"
load_module "add-domain-to-hosts"
load_module "certs"
load_module "os-detection"

if is_container_runtime; then
  printf 'Refusing to run bootstrap inside container runtime.\n' >&2
  exit 1
fi

DOMAINS=(
  "p-admin.local"
  "p-marketing.local"
)
SUB_DOMAINS=(
  "www.p-admin.local"
  "squidex.p-admin.local"
  "www.squidex.p-admin.local"
  "www.p-marketing.local"
)

create_dummy_cert

cert_dir="${PROJECT_ROOT}/development/letsencrypt/live"

for domain in "${DOMAINS[@]}"; do
  work_dir="${cert_dir}/${domain}"
  create_selfsigned_cert_letsencrypt_like "$domain" "356" "${work_dir}" "${work_dir}/req.cnf"
  trust_dev_cert "$work_dir/$domain.crt" "$domain"
  hostsfile::add_domain_to_hosts "$domain" "127.0.0.1"
done

for domain in "${SUB_DOMAINS[@]}"; do
  hostsfile::add_domain_to_hosts "$domain" "127.0.0.1"
done

process_templates "$PROJECT_ROOT/nginx" "$PROJECT_ROOT/env"
