# Linux Sysadmin Hardening Scripts

A small set of auditable Bash utilities for initial setup, SSH access hardening, and basic resource monitoring on **Ubuntu 24.04 LTS**. The scripts are intentionally interactive around account creation, firewall reset, and SSH changes because these operations can interrupt remote access.

## Architecture overview

```text
scripts/
├── server-setup.sh          # OS checks, package upgrades, sudo user, UFW policy
├── ssh-hardening.sh         # Timestamped backup, safe SSH config update and reload
└── system-health-monitor.sh # CPU, RAM, swap, and root disk monitoring/logging
```

The scripts are independent and can be run separately. `server-setup.sh` updates the host and installs `sudo`, `ufw`, and `openssh-server`; it creates a new administrator account and configures UFW. `ssh-hardening.sh` disables root, password, and keyboard-interactive SSH authentication after an explicit confirmation, validates the daemon configuration, and restores its backup if validation or reload fails. `system-health-monitor.sh` reports a single system snapshot and appends it to a log; it does not install a scheduler or send notifications.

## Prerequisites

- Ubuntu Server **24.04 LTS**. The setup script rejects other distributions/releases.
- Root privileges, usually via `sudo`.
- An active internet connection for package updates.
- Console or out-of-band access strongly recommended before changing firewall or SSH settings.
- For SSH hardening, working public-key authentication for a non-root account must already be configured and tested.
- `system-health-monitor.sh` uses standard Ubuntu utilities: `top`, `free`, `df`, `awk`, `date`, `tee`, and `numfmt`.

## Usage

From the repository root, review each script first. Run with Bash; the scripts do not rely on executable-bit metadata.

### 1. Server setup

```bash
sudo bash scripts/server-setup.sh adminuser
```

Replace `adminuser` with a new lowercase username. The script updates package indexes, upgrades installed packages, installs prerequisites, and prompts you to set the account password. It adds that account to the `sudo` group. Before changing UFW it displays the detected SSH port(s) and asks for confirmation. Confirming resets existing UFW rules, sets the incoming default to deny, leaves outgoing traffic allowed, and permits only the detected SSH TCP port(s), HTTP (`80/tcp`), and HTTPS (`443/tcp`).

**Firewall warning:** Resetting UFW removes existing firewall rules. Check cloud security groups, provider firewalls, non-standard SSH ports, and application requirements first. If you decline, package updates and user creation still complete, but UFW remains unchanged. Keep provider console access available, and verify a new SSH connection before ending your current session.

### 2. SSH hardening

First configure a public key for a non-root user and successfully test a second SSH login. Then run:

```bash
sudo bash scripts/ssh-hardening.sh
```

After confirmation, the script backs up `/etc/ssh/sshd_config` to a timestamped sibling file, enforces `PermitRootLogin no`, `PasswordAuthentication no`, and `KbdInteractiveAuthentication no`, checks the configuration with `sshd -t`, reloads the `ssh` service, and verifies the effective settings. On a failed validation or reload it restores the backup and attempts to reload the previous configuration. The backup path and a rollback command are printed.

**SSH warning:** Do not proceed without tested key-based access and a recovery path. Disabling keyboard-interactive authentication may also disable PAM-based multi-factor login methods. Keep your existing session open and test a new key-based session before disconnecting. Review any `Match` blocks and included SSH configuration snippets for site-specific behavior.

### 3. System health monitoring

Run a one-time snapshot (the default log path requires root):

```bash
sudo bash scripts/system-health-monitor.sh
```

Optionally choose a log file and set percentage thresholds (defaults: CPU 80%, RAM 85%, swap 50%, root disk 85%):

```bash
sudo env CPU_THRESHOLD=75 MEMORY_THRESHOLD=80 SWAP_THRESHOLD=40 DISK_THRESHOLD=90 \
  bash scripts/system-health-monitor.sh /var/log/system-health-monitor.log
```

Thresholds must be whole-number percentages from `0` to `100`. CPU usage is an instantaneous sample from `top`; RAM usage is calculated from `free`'s available-memory value; swap is used/total; disk is the root filesystem (`/`) usage from `df`. Alerts are written to standard output and appended to the selected log file. The monitor exits non-zero for command or parsing failures, not merely because a resource alert was logged.

To run every five minutes, install a root cron entry with `sudo crontab -e`:

```cron
*/5 * * * * CPU_THRESHOLD=80 MEMORY_THRESHOLD=85 SWAP_THRESHOLD=50 DISK_THRESHOLD=85 /bin/bash /absolute/path/to/linux-sysadmin-hardening-scripts/scripts/system-health-monitor.sh >> /var/log/system-health-monitor-cron.log 2>&1
```

Use the absolute path for the checkout. The cron example captures both monitor output and errors in the cron log; when run directly, the script also appends its metrics to `/var/log/system-health-monitor.log` by default. For managed monitoring, consider log rotation and alert delivery through your existing observability stack.

## Expected output

A successful health-monitor run prints timestamped entries similar to:

```text
2026-01-01T12:00:00+00:00 INFO CPU usage: 8.0% (alert threshold: 80%).
2026-01-01T12:00:00+00:00 INFO RAM usage: 32.4% (available: 2.1GiB); alert threshold: 85%).
2026-01-01T12:00:00+00:00 INFO Swap usage: 0.0% (alert threshold: 50%).
2026-01-01T12:00:00+00:00 INFO Root filesystem usage: 41% (alert threshold: 85%).
2026-01-01T12:00:00+00:00 OK All monitored metrics are below their alert thresholds.
```

When a metric meets or exceeds its threshold, the corresponding `ALERT` line is logged, followed by a summary count. Timestamps and resource values vary by host.

## Safety and operational notes

- These scripts make privileged changes. Read and adapt them for your environment before use; test in a disposable VM first.
- Package upgrades can restart services or alter behavior. Plan a maintenance window and ensure backups exist.
- The setup script does not configure SSH keys, cloud-provider firewall rules, unattended upgrades, or application services.
- UFW is host-level firewalling only. Confirm external network ACLs also permit required SSH/HTTP/HTTPS access.
- The SSH script backs up the main config file but does not snapshot other system state. Keep console access and do not close a known-good session until a new login is verified.
- The health monitor is a lightweight periodic snapshot, not a replacement for full monitoring, historical metrics, disk-space coverage across all mountpoints, or notification/incident response.
- Logs may contain operational information; set appropriate ownership, permissions, and retention for your environment.
