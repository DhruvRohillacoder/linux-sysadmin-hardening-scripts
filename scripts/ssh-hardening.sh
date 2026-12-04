#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

if (( EUID != 0 )); then
  fail 'Run this script as root (for example: sudo bash scripts/ssh-hardening.sh).'
fi

config=/etc/ssh/sshd_config
[[ -f $config ]] || fail "SSH daemon configuration not found: $config"
command -v sshd >/dev/null 2>&1 || fail 'OpenSSH server is not installed.'
command -v systemctl >/dev/null 2>&1 || fail 'systemctl is required to reload the SSH service.'

sshd -t -f "$config" || fail 'The current SSH configuration is invalid; fix it before hardening.'

backup="${config}.backup.$(date +%Y%m%d%H%M%S)"
cp --preserve=mode,ownership,timestamps "$config" "$backup"
printf 'Backup created: %s\n' "$backup"
printf '\nWARNING: This disables SSH root login, password authentication, and keyboard-interactive authentication.\n'
printf 'Before continuing, verify that a non-root account has working public-key access. Keep your current session open.\n'
read -r -p 'Apply SSH hardening now? [y/N] ' answer
if [[ ! $answer =~ ^[Yy]$ ]]; then
  printf 'No SSH configuration changes made.\n'
  exit 0
fi

tmp=$(mktemp "${config}.XXXXXX")
cleanup() {
  rm -f -- "$tmp"
}
trap cleanup EXIT

{
  printf '%s\n' 'PermitRootLogin no' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no'
  awk '
    /^[[:space:]]*#/ { print; next }
    {
      directive = tolower($1)
      if (directive == "permitrootlogin" || directive == "passwordauthentication" ||
          directive == "kbdinteractiveauthentication" || directive == "challengeresponseauthentication") next
      print
    }
  ' "$config"
} > "$tmp"
chmod --reference="$config" "$tmp"
chown --reference="$config" "$tmp"
mv -- "$tmp" "$config"

restore_backup() {
  cp --preserve=mode,ownership,timestamps "$backup" "$config"
  if ! systemctl reload ssh; then
    printf 'ERROR: Restored the backup, but reloading the previous SSH configuration also failed.\n' >&2
  fi
}

if ! sshd -t -f "$config"; then
  restore_backup
  fail "New SSH configuration is invalid; restored $backup."
fi

if ! systemctl reload ssh; then
  restore_backup
  fail "Could not reload SSH; restored $backup."
fi

if ! effective=$(sshd -T -f "$config"); then
  restore_backup
  fail "Could not verify the effective SSH configuration; restored $backup."
fi
for setting in 'permitrootlogin no' 'passwordauthentication no' 'kbdinteractiveauthentication no'; do
  if ! grep -Fxq "$setting" <<< "$effective"; then
    restore_backup
    fail "Effective SSH setting '$setting' was not applied; restored $backup."
  fi
done

printf 'SSH hardening applied and verified. Keep the current session open and test key-based login in a second session.\n'
printf 'To roll back: sudo cp %q %q && sudo systemctl reload ssh\n' "$backup" "$config"
