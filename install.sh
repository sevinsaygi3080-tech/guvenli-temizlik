#!/usr/bin/env bash
set -Eeuo pipefail

# Güvenli temizlik betiklerini ~/.local/bin (ya da PREFIX) altına kurar.
PREFIX="${PREFIX:-$HOME/.local}"
BINDIR="$PREFIX/bin"
mkdir -p "$BINDIR"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
for f in guvenli-temizlik.sh guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
    if [[ ! -f "$SCRIPT_DIR/$f" ]]; then
        echo "Eksik dosya: $f" >&2
        exit 1
    fi
done

install -m 0755 "$SCRIPT_DIR/guvenli-temizlik.sh" "$BINDIR/guvenli-temizlik"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-safe-delete.py" "$BINDIR/guvenli-temizlik-safe-delete.py"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-envanter.py" "$BINDIR/guvenli-temizlik-envanter.py"

# Ana betik yardımcı dosyayı kendi dizininde arar; kurulumda da aynı dizinde olmalı.
# Zaten aynı dizine kuruldu.

echo "Kuruldu: $BINDIR/guvenli-temizlik"
echo "PATH içinde değilse: export PATH=\"$BINDIR:\$PATH\""
