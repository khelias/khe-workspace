#!/usr/bin/env bash
# Puts gitleaks, checked against a pinned hash, into <dir>.   tools.sh <dir>
set -euo pipefail
version=8.30.1
sha=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
mkdir -p "$1"
curl -fsSL --retry 3 -o "$1/gitleaks.tar.gz" \
  "https://github.com/gitleaks/gitleaks/releases/download/v${version}/gitleaks_${version}_linux_x64.tar.gz"
echo "$sha  $1/gitleaks.tar.gz" | sha256sum -c - >/dev/null
tar -xzf "$1/gitleaks.tar.gz" -C "$1" gitleaks
rm -f "$1/gitleaks.tar.gz"
