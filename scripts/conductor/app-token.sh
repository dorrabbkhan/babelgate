#!/usr/bin/env bash
# Usage: app-token.sh [--permissions]   (--permissions prints the granted
# permissions as JSON instead of the token, for checking the app's setup)
# Prints a GitHub App installation token for the babelgate-conductor app
# (valid ~1 hour). Config lives outside the repo in
# ~/.config/babelgate-conductor/app.env (APP_CLIENT_ID, INSTALLATION_ID,
# APP_REPO, APP_KEY). Tokens are cached until BABELGATE_TOKEN_MIN_LEFT
# seconds (default 300) before expiry when the cache dir is writable
# (Devin's sandbox makes ~/.cache read-only; then every call mints a fresh
# token, or reads the cache the agent user's refresh timer keeps fresh).
#
# Agent user (scripts/conductor/agent-user/README.md): there the App key
# is root-only and the config is not readable. The token then comes from
# the root-owned broker /usr/local/sbin/babelgate-app-token via `sudo -n`
# (the one command the agent user may run as root), and is cached like a
# minted one. Inside a sandbox sudo cannot elevate, so sandboxed sessions
# rely on the cache the babelgate-app-token.timer user unit refreshes.
set -euo pipefail
CONF="${BABELGATE_APP_CONF:-$HOME/.config/babelgate-conductor/app.env}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/babelgate-conductor/token.json"
BROKER=/usr/local/sbin/babelgate-app-token
MIN_LEFT="${BABELGATE_TOKEN_MIN_LEFT:-300}"
now=$(date +%s)

if [ "${1:-}" != --permissions ] && [ -r "$CACHE" ]; then
  exp=$(jq -r '.expires_epoch // 0' "$CACHE" 2>/dev/null || echo 0)
  if [ "$exp" -gt $((now + MIN_LEFT)) ]; then jq -r .token "$CACHE"; exit 0; fi
fi

write_cache() { # <token> <expires_epoch>
  if mkdir -p "$(dirname "$CACHE")" 2>/dev/null; then
    ( umask 077; jq -n --arg t "$1" --argjson e "$2" '{token:$t, expires_epoch:$e}' >"$CACHE.tmp" \
      && mv "$CACHE.tmp" "$CACHE" ) 2>/dev/null || true
  fi
}

if [ ! -r "$CONF" ]; then
  [ -x "$BROKER" ] || { echo "app-token.sh: $CONF is not readable and there is no broker at $BROKER" >&2; exit 1; }
  [ "${1:-}" != --permissions ] || { echo "app-token.sh: --permissions needs the App config ($CONF)" >&2; exit 1; }
  token=$(sudo -n "$BROKER") || { echo "app-token.sh: the broker failed (sudo -n $BROKER; inside a sandbox sudo cannot elevate, check babelgate-app-token.timer)" >&2; exit 1; }
  [ -n "$token" ] || { echo "app-token.sh: the broker printed no token" >&2; exit 1; }
  # The broker mints a fresh token each call (it keeps no cache) and prints
  # only the token; installation tokens last 1 h, so record 55 min.
  write_cache "$token" $((now + 3300))
  echo "$token"; exit 0
fi

# shellcheck disable=SC1090
source "$CONF"
OPENSSL=/usr/bin/openssl; [ -x "$OPENSSL" ] || OPENSSL=openssl

b64url() { "$OPENSSL" base64 -A | tr '+/' '-_' | tr -d '='; }
header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$APP_CLIENT_ID" | b64url)
sig=$(printf '%s.%s' "$header" "$payload" | "$OPENSSL" dgst -sha256 -sign "$APP_KEY" -binary | b64url)
jwt="$header.$payload.$sig"

resp=$(curl -fsS -X POST \
  -H "Authorization: Bearer $jwt" -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/app/installations/$INSTALLATION_ID/access_tokens" \
  -d "{\"repositories\":[\"$APP_REPO\"]}")
if [ "${1:-}" = --permissions ]; then jq .permissions <<<"$resp"; exit 0; fi
token=$(jq -r .token <<<"$resp")
[ -n "$token" ] && [ "$token" != null ] || { echo "app-token.sh: no token in response" >&2; exit 1; }

expires=$(date -d "$(jq -r .expires_at <<<"$resp")" +%s)
write_cache "$token" "$expires"
echo "$token"
