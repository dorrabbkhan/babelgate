#!/usr/bin/env bash
# Usage: sudo scripts/conductor/agent-user/setup.sh
#
# Creates the agent user (default `bgagent`) that Devin and the Claude Code
# conductor run as, so neither can read the owner's files: the owner's home
# stays 750 and the agent user is in none of the owner's groups. A
# folder allowlist enforced by the OS, not by each tool's deny rules (Devin's
# and Claude Code's sandboxes read everything they don't explicitly deny,
# and the owner's docker/lxd/libvirt/sudo groups are each root-equivalent).
#
# What it does, idempotently (re-run after pulling a newer app-token.sh):
#   1. the user: own group, bash, home 700; removed from sudo, docker, lxd,
#      libvirt, adm, kvm if present; the owner's home forced to 750;
#   2. the GitHub App key: copied to /etc/babelgate-conductor (root, 600);
#      a root-owned copy of app-token.sh plus a broker that is the ONE
#      command the agent may run as root (sudoers, no arguments);
#   3. a systemd user timer that refreshes the agent's token cache every
#      10 min, so sandboxed sessions (where sudo can't elevate) get tokens;
#   4. rootless Docker for the agent (no docker group), with the AppArmor
#      profile Ubuntu 24.04+ needs for rootlesskit;
#   5. a clone of the repo in the agent's home;
#   6. verify.sh as the agent: every owner secret path must be unreadable.
#
# Never prints a key or token. What needs a human (CLI logins, the agent's
# own spend-limited provider keys, key rotation) is in README.md.
set -euo pipefail

AGENT="${AGENT:-bgagent}"
REPO_URL="${REPO_URL:-https://github.com/dorrabbkhan/babelgate.git}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ "$(id -u)" = 0 ] || { echo "setup.sh: run with sudo" >&2; exit 2; }
OWNER="${SUDO_USER:-}"
[ -n "$OWNER" ] && [ "$OWNER" != root ] || { echo "setup.sh: run with sudo from the owner's account (SUDO_USER is unset)" >&2; exit 2; }
OWNER_HOME="$(getent passwd "$OWNER" | cut -d: -f6)"
OWNER_CONF="$OWNER_HOME/.config/babelgate-conductor/app.env"
LIB=/usr/local/lib/babelgate-conductor
ETC=/etc/babelgate-conductor
BROKER=/usr/local/sbin/babelgate-app-token
step() { echo; echo "== $*"; }

step "1. user $AGENT"
if ! id -u "$AGENT" >/dev/null 2>&1; then
  useradd --create-home --user-group --shell /bin/bash "$AGENT"
fi
AGENT_HOME="$(getent passwd "$AGENT" | cut -d: -f6)"
AGENT_UID="$(id -u "$AGENT")"
for g in sudo admin wheel docker lxd libvirt adm kvm "$OWNER"; do
  if id -nG "$AGENT" | tr ' ' '\n' | grep -qx "$g"; then gpasswd -d "$AGENT" "$g" >/dev/null; echo "removed $AGENT from group $g"; fi
done
chmod 700 "$AGENT_HOME"
chmod 750 "$OWNER_HOME"
echo "$AGENT uid $AGENT_UID, groups: $(id -nG "$AGENT"); $OWNER_HOME is $(stat -c %a "$OWNER_HOME")"

step "2. App key and token broker"
[ -r "$OWNER_CONF" ] || { echo "setup.sh: $OWNER_CONF not found (the conductor's App config)" >&2; exit 1; }
# Read the values as the owner (app.env may use the owner's $HOME); only
# the four ids and the key PATH cross over, never the key itself.
# shellcheck disable=SC2016 # expanded by the owner's bash, not here
vals="$(runuser -u "$OWNER" -- env HOME="$OWNER_HOME" bash -c \
  'set -e; source "$1"; printf "%s\n" "$APP_CLIENT_ID" "$INSTALLATION_ID" "$APP_REPO" "$APP_KEY"' _ "$OWNER_CONF")"
{ read -r client_id; read -r inst_id; read -r app_repo; read -r key_path; } <<<"$vals"
[ -r "$key_path" ] || { echo "setup.sh: APP_KEY file not found" >&2; exit 1; }
install -d -o root -g root -m 700 "$ETC"
install -o root -g root -m 600 "$key_path" "$ETC/app.pem"
umask 077
cat >"$ETC/app.env" <<EOF
APP_CLIENT_ID=$client_id
INSTALLATION_ID=$inst_id
APP_REPO=$app_repo
APP_KEY=$ETC/app.pem
EOF
umask 022
install -d -o root -g root -m 755 "$LIB"
install -o root -g root -m 755 "$here/../app-token.sh" "$LIB/app-token.sh"
cat >"$BROKER" <<EOF
#!/bin/bash
# babelgate-conductor token broker (scripts/conductor/agent-user/setup.sh).
# Root-owned; $AGENT may run it through sudo, without arguments. Mints a
# fresh installation token from the root-only App key on every call (no
# cache: XDG_CACHE_HOME points nowhere) and prints only the token.
set -euo pipefail
exec /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \\
  XDG_CACHE_HOME=/nonexistent BABELGATE_APP_CONF=$ETC/app.env \\
  $LIB/app-token.sh
EOF
chown root:root "$BROKER"; chmod 755 "$BROKER"
SUDOERS=/etc/sudoers.d/babelgate-agent
printf '%s ALL=(root) NOPASSWD: %s ""\n' "$AGENT" "$BROKER" >"$SUDOERS.tmp"
chmod 440 "$SUDOERS.tmp"
visudo -cqf "$SUDOERS.tmp" && mv "$SUDOERS.tmp" "$SUDOERS"
echo "broker $BROKER; sudoers $SUDOERS"

step "3. token refresh timer (user unit for $AGENT)"
install -d -m 755 /etc/systemd/user
cat >/etc/systemd/user/babelgate-app-token.service <<EOF
[Unit]
Description=Refresh the babelgate-conductor token cache
ConditionUser=$AGENT

[Service]
Type=oneshot
# Mint when < 25 min are left; the timer runs every 10 min, so a cached
# token always has 15 min or more.
Environment=BABELGATE_TOKEN_MIN_LEFT=1500
ExecStart=/bin/bash -c '$LIB/app-token.sh >/dev/null'
EOF
cat >/etc/systemd/user/babelgate-app-token.timer <<EOF
[Unit]
Description=Refresh the babelgate-conductor token cache every 10 min
ConditionUser=$AGENT

[Timer]
OnStartupSec=10s
OnUnitActiveSec=10min

[Install]
WantedBy=timers.target
EOF
loginctl enable-linger "$AGENT"
for _ in $(seq 1 20); do [ -S "/run/user/$AGENT_UID/bus" ] && break; sleep 0.5; done
as_agent() { runuser -u "$AGENT" -- env HOME="$AGENT_HOME" XDG_RUNTIME_DIR="/run/user/$AGENT_UID" \
  DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$AGENT_UID/bus" "$@"; }
as_agent systemctl --user daemon-reload
as_agent systemctl --user enable --now babelgate-app-token.timer
as_agent systemctl --user start babelgate-app-token.service
echo "timer: $(as_agent systemctl --user is-active babelgate-app-token.timer)"

step "4. rootless Docker for $AGENT"
# Ubuntu 24.04+ restricts unprivileged user namespaces, so rootlesskit needs
# a profile with `userns`. Newer Ubuntu ships one (/etc/apparmor.d/rootlesskit).
# A second profile for the same path makes the exec ambiguous and rootlesskit
# fails with "fork/exec /proc/self/exe: permission denied", so add Docker's
# profile only when no other profile attaches to /usr/bin/rootlesskit.
other_profiles="$(grep -lE '^[^#]*/usr/bin/rootlesskit[[:space:]]' /etc/apparmor.d/* 2>/dev/null | grep -vx /etc/apparmor.d/usr.bin.rootlesskit || true)"
if [ -n "$other_profiles" ] && [ -e /etc/apparmor.d/usr.bin.rootlesskit ]; then
  # An earlier run of this script added a duplicate: unload and remove it.
  apparmor_parser -R /etc/apparmor.d/usr.bin.rootlesskit 2>/dev/null || true
  rm -f /etc/apparmor.d/usr.bin.rootlesskit
  echo "removed the duplicate /etc/apparmor.d/usr.bin.rootlesskit (using $other_profiles)"
fi
if [ -z "$other_profiles" ] && [ ! -e /etc/apparmor.d/usr.bin.rootlesskit ] && [ -x /usr/bin/rootlesskit ] && [ -d /etc/apparmor.d ]; then
  # Docker's rootless docs give this profile for a packaged rootlesskit.
  cat >/etc/apparmor.d/usr.bin.rootlesskit <<'EOF'
abi <abi/4.0>,
include <tunables/global>

/usr/bin/rootlesskit flags=(unconfined) {
  userns,

  include if exists <local/usr.bin.rootlesskit>
}
EOF
  systemctl restart apparmor.service
fi
grep -q "^$AGENT:" /etc/subuid || usermod --add-subuids 100000000-100065535 --add-subgids 100000000-100065535 "$AGENT"
if ! as_agent systemctl --user is-active --quiet docker.service; then
  as_agent /usr/bin/dockerd-rootless-setuptool.sh install
fi
PROFILE_LINE="export DOCKER_HOST=unix:///run/user/$AGENT_UID/docker.sock"
grep -qxF "$PROFILE_LINE" "$AGENT_HOME/.bashrc" 2>/dev/null || echo "$PROFILE_LINE" >>"$AGENT_HOME/.bashrc"
chown "$AGENT:$AGENT" "$AGENT_HOME/.bashrc"
echo "docker (rootless): $(as_agent systemctl --user is-active docker.service)"

step "5. repo clone in $AGENT_HOME/babelgate"
if [ ! -d "$AGENT_HOME/babelgate/.git" ]; then
  as_agent git clone -q "$REPO_URL" "$AGENT_HOME/babelgate"
fi
as_agent git -C "$AGENT_HOME/babelgate" log --oneline -1

step "6. verify as $AGENT"
as_agent env OWNER_HOME="$OWNER_HOME" DOCKER_HOST="unix:///run/user/$AGENT_UID/docker.sock" \
  bash -s <"$here/verify.sh"
