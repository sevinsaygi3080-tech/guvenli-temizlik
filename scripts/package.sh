#!/usr/bin/env bash
set -Eeuo pipefail

# Sembolik bağlantı üzerinden çağrıldıysak gerçek dizini bul (install.sh ile aynı).
_script_path="${BASH_SOURCE[0]}"
if command -v readlink >/dev/null 2>&1; then
    _resolved=$(readlink -f -- "$_script_path" 2>/dev/null) && _script_path=$_resolved
fi
SCRIPT_DIR=$(cd -- "$(dirname -- "$_script_path")/.." && pwd -P)
unset _script_path _resolved
cd "$SCRIPT_DIR"

ver="${1:-dev}"
# Sürüm çıktı dosya adına girer; yol ayırıcı ve baştaki nokta/tire reddedilir.
case "$ver" in
    ""|*/*|*..*|.*|-*)
        echo "Geçersiz sürüm: $ver" >&2
        exit 1
        ;;
esac
out="guvenli-temizlik-${ver}.tar.gz"
# Release iş akışıyla aynı temiz arşiv: yalnızca izlenen dosyalar
# (derleme çıktıları ve node_modules sızmaz).
git archive --format=tar.gz --prefix="guvenli-temizlik-${ver}/" -o "$out" HEAD
echo "Created $out"
