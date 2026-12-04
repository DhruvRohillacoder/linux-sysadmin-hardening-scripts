#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  printf 'Usage: sudo bash %s <new-sudo-username>\n' "$0" >&2
}

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

if (( EUID != 0 )); then
  fail 'Run this script as root (for example: sudo bash scripts/server-setup.sh adminuser).'
fi

if [[ $# -ne 1 ]]; then
  usage
  exit 2
fi

username=$1
if [[ ! $username =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || [[ $username == root ]]; then
  fail 'Choose a valid, non-root Linux username (lowercase letters, digits, underscore, or hyphen).'
fi

if [[ ! -r /etc/os-release ]]; then
  fail 'Cannot identify the operating system; expected Ubuntu 24.04 LTS.'
fi
# shellcheck disable=SC1091
. /etc/os-release
if [[ ${ID:-} != ubuntu || ${VERSION_ID:-} != 24.04 ]]; then
  fail "This script targets Ubuntu 24.04 LTS; detected ${PRETTY_NAME:-unknown OS}."
fi

if id "$username" >/dev/null 2>&1; then
  fail "User '$username' already exists; choose a new username to avoid changing an existing account."
fi

printf 'Updating package indexes and installing required packages...\n'
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get upgrade -y
apt-get install -y sudo ufw openssh-server
unset DEBIAN_FRONTEND

printf 'Creating sudo user %s (you will be prompted to set a password)...\n' "$username"
adduser --gecos '' "$username"
usermod -aG sudo "$username"

mapfile -t ssh_ports < <(sshd -T | awk '$1 == "port" { print $2 }' | sort -un)
if (( ${#ssh_ports[@]} == 0 )); then
  fail 'Could not determine the SSH listening port; firewall was not changed.'
fi
for port in "${ssh_ports[@]}"; do
  if [[ ! $port =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    fail "Invalid SSH port reported by sshd: $port"
  fi
done

printf '\nWARNING: The next step resets existing UFW rules and allows only SSH port(s)'
printf ' %s, HTTP (80/tcp), and HTTPS (443/tcp).\n' "${ssh_ports[*]}"
printf 'Ensure these ports match your remote access and application needs.\n'
read -r -p 'Proceed with resetting UFW rules? [y/N] ' answer
if [[ ! $answer =~ ^[Yy]$ ]]; then
  printf 'UFW was not changed. The sudo user was created successfully.\n'
  exit 0
fi

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
for port in "${ssh_ports[@]}"; do
  ufw allow "$port/tcp" comment 'SSH'
done
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'
ufw --force enable
ufw status verbose

printf '\nServer setup complete. Verify SSH access as %s in a separate session before closing root access.\n' "$username"
