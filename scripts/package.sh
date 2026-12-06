#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
ver="${1:-dev}"
out="guvenli-temizlik-${ver}.tar.gz"
tar --exclude=./.git --exclude=./guvenli-temizlik-ui/node_modules --exclude=./guvenli-temizlik-ui/frontend/node_modules -czf "$out" .
echo "Created $out"
