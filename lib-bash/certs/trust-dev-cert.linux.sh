#!/usr/bin/env bash
set -u

CERT_FILE="${1:-}"
DOMAIN="${2:-}"

if [[ -z "${CERT_FILE}" ]] || [[ -z "${DOMAIN}" ]]; then
    echo "Usage: $0 <certificate-file> <domain>" >&2
    exit 1
fi

if [[ ! -f "${CERT_FILE}" ]]; then
    echo "Certificate file not found: ${CERT_FILE}" >&2
    exit 1
fi

if command -v trust >/dev/null 2>&1; then
    # Arch, Fedora (p11-kit): stores the anchor and regenerates the CA bundle
    sudo trust anchor --store "${CERT_FILE}"
elif command -v update-ca-certificates >/dev/null 2>&1; then
    # Debian, Ubuntu
    sudo cp "${CERT_FILE}" "/usr/local/share/ca-certificates/${DOMAIN}.crt"
    sudo update-ca-certificates
else
    echo "No supported trust store tool found (trust / update-ca-certificates)" >&2
    exit 1
fi
