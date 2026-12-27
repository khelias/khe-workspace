#!/usr/bin/env bash
# The MCP server through which a session reads and files the family's documents
# in Paperless (docs.khe.ee, home network and Tailscale only). Register once:
#
#   claude mcp add paperless --scope user -- ~/Projects/khe/scripts/paperless-mcp.sh
#
# paperless-ngx-mcp is third-party and its minor follows Paperless's, so
# paperless-mcp/ pins it with a lockfile. The token is the user `claude`'s, whose
# rights Paperless itself enforces (khe-homelab services/apps/paperless/accounts.py);
# the profile only hides the tools it could not use. Files to upload go through
# ~/.cache/khe-paperless/in, the one folder the server may read.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)/paperless-mcp"
work="$HOME/.cache/khe-paperless"
token="$HOME/.config/khe/paperless"
[ -s "$token" ] || { echo "no token in $token" >&2; exit 1; }

# shellcheck disable=SC2012  # version directories, no odd names
node="$(ls -d "$HOME"/.nvm/versions/node/v2[4-9]*/bin 2>/dev/null | sort -V | tail -1 || true)"
[ -z "$node" ] || PATH="$node:$PATH"
node -e 'process.exit(parseInt(process.versions.node) >= 24 ? 0 : 1)' 2>/dev/null ||
  { echo "needs Node 24 or newer" >&2; exit 1; }

umask 077
mkdir -p "$work/in" "$work/server"
# The lockfile is copied last, so an install that failed is tried again.
if ! cmp -s "$here/package-lock.json" "$work/server/installed-lock.json"; then
  cp "$here/package.json" "$here/package-lock.json" "$work/server/"
  npm ci --prefix "$work/server" --ignore-scripts --no-audit --no-fund >&2
  cp "$here/package-lock.json" "$work/server/installed-lock.json"
fi

PAPERLESS_API_KEY="$(cat "$token")" \
PAPERLESS_URL="${PAPERLESS_URL:-https://docs.khe.ee}" \
PAPERLESS_PROFILE=organize \
PAPERLESS_FILE_ROOT="$work/in" \
  exec node "$work/server/node_modules/paperless-ngx-mcp/build/index.js"
