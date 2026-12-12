#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
ver="${1:-dev}"
out="guvenli-temizlik-${ver}.tar.gz"
# Release iş akışıyla aynı temiz arşiv: yalnızca izlenen dosyalar
# (derleme çıktıları ve node_modules sızmaz).
git archive --format=tar.gz --prefix="guvenli-temizlik-${ver}/" -o "$out" HEAD
echo "Created $out"
