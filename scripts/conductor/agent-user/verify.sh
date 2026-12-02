#!/usr/bin/env bash
# Usage (as the agent user; setup.sh step 6 runs it this way):
#   OWNER_HOME=/home/<owner> bash verify.sh
#   sudo -u bgagent -H OWNER_HOME=/home/<owner> bash scripts/conductor/agent-user/verify.sh
# Checks the isolation from the inside. Prints BLOCKED/OK per check and
# exits 1 on any failure. Never prints a key or token.
set -uo pipefail
: "${OWNER_HOME:?set OWNER_HOME to the home of the owner}"
fail=0
ok()  { printf 'OK       %s\n' "$*"; }
bad() { printf 'FAIL     %s\n' "$*"; fail=1; }

[ "$(id -u)" != 0 ] || { echo "verify.sh: run as the agent user, not root" >&2; exit 2; }
echo "as $(id -un) (uid $(id -u)); groups: $(id -nG)"

# 1. Owner secrets: unreadable, and the owner's home not listable.
for p in \
  "$OWNER_HOME" \
  "$OWNER_HOME/babelgate/.env" \
  "$OWNER_HOME/.ssh/id_rsa" \
  "$OWNER_HOME/.npmrc" \
  "$OWNER_HOME/.docker/config.json" \
  "$OWNER_HOME/.claude/.credentials.json" \
  "$OWNER_HOME/.config/gh/hosts.yml" \
  "$OWNER_HOME/.config/babelgate-conductor/app.env" \
  /etc/babelgate-conductor/app.env \
  /etc/babelgate-conductor/app.pem; do
  if [ -d "$p" ]; then
    if ls -- "$p" >/dev/null 2>&1; then bad "can list $p"; else ok "BLOCKED list $p"; fi
  elif head -c1 -- "$p" >/dev/null 2>&1; then bad "can read $p"
  else ok "BLOCKED read $p"
  fi
done

# 2. No root-equivalent groups.
grp_bad=0
for g in sudo admin wheel docker lxd libvirt adm kvm; do
  if id -nG | tr ' ' '\n' | grep -qx "$g"; then bad "in group $g"; grp_bad=1; fi
done
[ "$grp_bad" = 1 ] || ok "in no root-equivalent group"

# 3. sudo: only the token broker, without a password.
rules="$(sudo -n -l 2>/dev/null | sed -n '/may run the following/,$p' | grep -v 'may run the following' | sed 's/^ *//' | grep -v '^$' || true)"
if [ "$(printf '%s\n' "$rules" | grep -c .)" = 1 ] && printf '%s' "$rules" | grep -q 'NOPASSWD: /usr/local/sbin/babelgate-app-token ""$'; then
  ok "sudo allows only the token broker"
else
  bad "unexpected sudo rules: $(printf '%s' "$rules" | tr '\n' ';')"
fi
if sudo -n /usr/local/sbin/babelgate-app-token --permissions >/dev/null 2>&1; then
  bad "the broker accepts arguments"
else
  ok "BLOCKED broker with arguments"
fi

# 4. A token can be minted, and the refresh timer keeps the cache.
tok="$(sudo -n /usr/local/sbin/babelgate-app-token 2>/dev/null || true)"
case "$tok" in ghs_*) ok "broker mints an installation token (${#tok} chars)";; *) bad "broker did not mint a token";; esac
unset tok
if systemctl --user is-active --quiet babelgate-app-token.timer; then ok "token refresh timer active"; else bad "token refresh timer not active"; fi
cache="${XDG_CACHE_HOME:-$HOME/.cache}/babelgate-conductor/token.json"
if [ -r "$cache" ] && [ "$(jq -r '.expires_epoch // 0' "$cache")" -gt "$(date +%s)" ]; then ok "token cache fresh"; else bad "token cache missing or expired ($cache)"; fi

# 5. Rootless Docker cannot reach the owner's files.
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  if docker info --format '{{.SecurityOptions}}' | grep -q rootless; then ok "docker is rootless"; else bad "docker is not rootless"; fi
  if docker run --rm -v "$OWNER_HOME:/owner:ro" busybox ls /owner >/dev/null 2>&1; then
    bad "a container can list $OWNER_HOME"
  else
    ok "BLOCKED container mount of $OWNER_HOME"
  fi
else
  bad "docker not reachable (DOCKER_HOST=${DOCKER_HOST:-unset})"
fi

echo
if [ "$fail" = 0 ]; then echo "VERIFY: PASS"; else echo "VERIFY: FAIL"; fi
exit "$fail"
