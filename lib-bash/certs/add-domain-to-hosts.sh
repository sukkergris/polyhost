#!/usr/bin/env bash
# @module hostsfile
# Provides cross-platform functions to add domain entries to the system hosts file.
# Supports macOS, Linux, and Windows (with manual instructions).
#
# Usage:
#   hostsfile::add_domain_to_hosts "example.local" "127.0.0.1"
#   hostsfile::add_domain_to_hosts "sub.example.local"  # defaults to 127.0.0.1

set -u

[[ -n "${_HOSTSFILE_ADD_DOMAIN_LOADED:-}" ]] && return 0 2>/dev/null || true
_HOSTSFILE_ADD_DOMAIN_LOADED=1

_HOSTSFILE_SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=/dev/null
. "$_HOSTSFILE_SCRIPT_DIR/../header.sh"

load_module "os-detection"

# Private helper: validate IPv4 address format (0.0.0.0 - 255.255.255.255)
_hostsfile::validate_ip() {
	local ip="${1:-}"
	local octet

	if ! [[ "${ip}" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
		return 1
	fi

	# Validate each octet is 0-255
	for octet in "${BASH_REMATCH[@]:1}"; do
		[[ ${octet} -le 255 ]] || return 1
	done
	return 0
}

hostsfile::add_domain_to_hosts_macos() {
	local domain="${1:-}"
	local ip_address="${2:-127.0.0.1}"
	local hosts_file="/etc/hosts"

	if [[ -z "${domain}" ]]; then
		printf 'Usage: hostsfile::add_domain_to_hosts_macos <domain> [ip]\n' >&2
		return 1
	fi

	if ! _hostsfile::validate_ip "${ip_address}"; then
		printf 'Invalid IP address: %s\n' "${ip_address}" >&2
		return 1
	fi

	# Use grep -F (fixed string) for safety; grep with literal domain/IP pattern
	if grep -F "${ip_address}" "${hosts_file}" | grep -q "${domain}"; then
		printf 'Host entry already exists: %s -> %s\n' "${domain}" "${ip_address}"
		return 0
	fi

	printf 'Adding host entry: %s -> %s\n' "${domain}" "${ip_address}"
	printf '%s\t%s\n' "${ip_address}" "${domain}" | sudo tee -a "${hosts_file}" >/dev/null
	if [[ $? -eq 0 ]]; then
		return 0
	else
		printf 'Failed to add host entry: %s -> %s\n' "${domain}" "${ip_address}" >&2
		return 1
	fi
}

hostsfile::add_domain_to_hosts_linux() {
	local domain="${1:-}"
	local ip_address="${2:-127.0.0.1}"
	local hosts_file="/etc/hosts"

	if [[ -z "${domain}" ]]; then
		printf 'Usage: hostsfile::add_domain_to_hosts_linux <domain> [ip]\n' >&2
		return 1
	fi

	if ! _hostsfile::validate_ip "${ip_address}"; then
		printf 'Invalid IP address: %s\n' "${ip_address}" >&2
		return 1
	fi

	if grep -F "${ip_address}" "${hosts_file}" | grep -q "${domain}" 2>/dev/null; then
		printf 'Host entry already exists: %s -> %s\n' "${domain}" "${ip_address}"
		return 0
	fi

	printf 'Adding host entry: %s -> %s\n' "${domain}" "${ip_address}"
	printf '%s\t%s\n' "${ip_address}" "${domain}" | sudo tee -a "${hosts_file}" >/dev/null
	if [[ $? -eq 0 ]]; then
		return 0
	else
		printf 'Failed to add host entry: %s -> %s\n' "${domain}" "${ip_address}" >&2
		return 1
	fi
}

hostsfile::add_domain_to_hosts_windows() {
	local domain="${1:-}"
	local ip_address="${2:-127.0.0.1}"

	if [[ -z "${domain}" ]]; then
		printf 'Usage: hostsfile::add_domain_to_hosts_windows <domain> [ip]\n' >&2
		return 1
	fi

	if ! _hostsfile::validate_ip "${ip_address}"; then
		printf 'Invalid IP address: %s\n' "${ip_address}" >&2
		return 1
	fi

	printf 'NotImplementedError: hostsfile::add_domain_to_hosts not fully implemented for Windows. domain=%s ip=%s\n' "${domain}" "${ip_address}" >&2
	printf 'On Windows, add to C:\\Windows\\System32\\drivers\\etc\\hosts: %s %s\n' "${ip_address}" "${domain}" >&2
	return 2
}

hostsfile::add_domain_to_hosts() {
	local domain="${1:-}"
	local ip_address="${2:-127.0.0.1}"

	if [[ -z "${domain}" ]]; then
		printf 'Usage: hostsfile::add_domain_to_hosts <domain> [ip]\n' >&2
		return 1
	fi

	if is_macos; then
		hostsfile::add_domain_to_hosts_macos "${domain}" "${ip_address}"
		return $?
	fi

	if is_linux; then
		hostsfile::add_domain_to_hosts_linux "${domain}" "${ip_address}"
		return $?
	fi

	if is_windows; then
		hostsfile::add_domain_to_hosts_windows "${domain}" "${ip_address}"
		return $?
	fi

	printf 'Unsupported OS: %s\n' "${OS:-unknown}" >&2
	return 1
}

# Allow direct script usage while still supporting source-as-module usage.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	hostsfile::add_domain_to_hosts "$@"
fi
