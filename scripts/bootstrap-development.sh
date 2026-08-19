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
  "www.p-admin.local"
  "squidex.p-admin.local"
  "www.squidex.p-admin.local"
  "p-marketing.local"
  "www.p-marketing.local"
)

cert_dir="$PROJECT_ROOT/nginx/ssl"
mkdir -p "$cert_dir"

for domain in "${DOMAINS[@]}"; do
  create_selfsigned_cert "$domain" "356" "$cert_dir"
  trust_dev_cert "$cert_dir/$domain.crt" "$domain"
  hostsfile::add_domain_to_hosts "$domain" "127.0.0.1"
done

process_templates "$PROJECT_ROOT/nginx" "$PROJECT_ROOT/env"
