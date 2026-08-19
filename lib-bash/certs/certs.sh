#!/usr/bin/env bash

# Bash version of pragma once
[[ -n "${_CERTS_LOADED:-}" ]] && return 0
_CERTS_LOADED=1

_CERTS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# ------------------------------------------------------------------
# create_dummy_cert [OUT_DIR]
#
# Creates a minimal self-signed cert — no SAN, no passphrase, 10-year validity.
# Used as a placeholder so nginx can start before a real cert exists.
# LESSON: "${1:-$PROJECT_ROOT/nginx/ssl}" is a default-value substitution.
# If $1 is unset or empty, use the fallback on the right of :-.
# ------------------------------------------------------------------
create_dummy_cert() {
  local out_dir="${1:-$PROJECT_ROOT/nginx/ssl}"

  mkdir -p "$out_dir"
  openssl req -x509 -nodes \
    -newkey rsa:2048 \
    -days 3650 \
    -out "$out_dir/dummy.crt" \
    -keyout "$out_dir/dummy.key" \
    -subj "/CN=_"
}

# ------------------------------------------------------------------
# create_selfsigned_cert CERT_NAME [DAYS] [CERT_DIR]
#
# Generates a real self-signed cert using the reg.cnf template (with SANs).
# LESSON: local variables keep the function's state private. Without local,
# cert_name/days/cert_dir would leak into the caller's environment.
# LESSON: cnf_file="$(generate_reg_cnf ...)" — one function calls another
# and captures its stdout. This is how you compose bash functions.
# ------------------------------------------------------------------
create_selfsigned_cert() {
  local cert_name="$1"
  local days="${2}"
  local cert_dir="${3}"
  local cnf_file="${4:-req.cnf}"

  if [[ -z "$cert_name" ]]; then
    printf 'DOMAIN/cert name is empty. Set DOMAIN in env/nginx.env before generating certificates.\n' >&2
    return 1
  fi

  openssl genrsa -out "$cert_dir/$cert_name.key" 2048

  openssl req -x509 -new \
    -key "$cert_dir/$cert_name.key" \
    -sha256 -days "$days" \
    -out "$cert_dir/$cert_name.crt" \
    -config "$cnf_file" \
    -extensions v3_req

  chmod 644 "$cert_dir/$cert_name.crt" "$cert_dir/$cert_name.key"
}

create_selfsigned_cert_letsencrypt_like() {
  local dist_dir="$1"
  local cnf_file="${2:-req.cnf}"
  local days="${3:-3650}"

  openssl genrsa -out "${dist_dir}/privkey.pem" 2048

  openssl req -x509 -new \
    -key "${dist_dir}/privkey.pem" \
    -sha256 -days "${days}" \
    -out "${dist_dir}/fullchain.pem" \
    -config "${dist_dir}/${cnf_file}" \
    -extensions v3_req

  chmod 644 "${dist_dir}"/privkey.pem "${dist_dir}"/fullchain.pem
}
# ------------------------------------------------------------------
# trust_dev_cert CERT_FILE DOMAIN
#
# Routes certificate trust to the platform-specific implementation.
# ------------------------------------------------------------------
trust_dev_cert() {
  local cert_file="$1"
  local domain="$2"

  # Trust-store installation is host-level and should not run from containers.
  if (declare -F is_container_runtime >/dev/null && is_container_runtime) || [[ -f "/.dockerenv" ]] || [[ -f "/run/.containerenv" ]]; then
    printf 'Refusing to trust cert inside container runtime. Run this step on host instead.\n' >&2
    printf 'Detected container while processing domain: %s\n' "$domain" >&2
    return 1
  fi

  if is_macos; then
    bash "$_CERTS_DIR/trust-dev-cert.macos.sh" "$cert_file" "$domain"
    return $?
  fi

  if [[ "${IS_WSL:-false}" == "true" ]]; then
    bash "$_CERTS_DIR/trust-dev-cert.windows.sh" "$cert_file" "$domain"
    return $?
  fi

  if is_linux; then
    bash "$_CERTS_DIR/trust-dev-cert.linux.sh" "$cert_file" "$domain"
    return $?
  fi

  if is_windows; then
    bash "$_CERTS_DIR/trust-dev-cert.windows.sh" "$cert_file" "$domain"
    return $?
  fi

  printf 'Unsupported OS: %s\n' "${OS:-unknown}" >&2
  return 1
}
