#!/usr/bin/env bash
set -Eeuo pipefail

# Güvenli Temizlik kurucusu: betikleri, arayüz ikilisini (varsa), systemd
# kullanıcı birimlerini ve masaüstü başlatıcısını tek komutta kurar.
#
# Kullanım: ./install.sh [--zamanlayicilar] [--kaldır]
#   --zamanlayicilar  dört zamanlayıcıyı (çöp kutusu, envanter, haftalık
#                     temizlik, keşif) etkinleştirir; verilmezse birimler
#                     yalnızca kopyalanır.
#   --kaldır          kurulan her şeyi kaldırır (zamanlayıcılar önce
#                     durdurulur/devre dışı bırakılır).
# Ortam: PREFIX (varsayılan ~/.local),
#        GUVENLI_TEMIZLIK_UI_BIN (arayüz ikilisinin yolu; varsayılan
#        guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui)

ZAMANLAYICILAR=0
KALDIR=0
for arg in "$@"; do
    case "$arg" in
        --zamanlayicilar) ZAMANLAYICILAR=1 ;;
        --kaldır|--kaldir) KALDIR=1 ;;
        *) echo "Bilinmeyen seçenek: $arg (kullanım: ./install.sh [--zamanlayicilar] [--kaldır])" >&2; exit 1 ;;
    esac
done

if [[ $EUID -eq 0 && -z ${PREFIX:-} ]]; then
    echo "Kök olarak çalıştırma: PREFIX belirtmeden kurulum /root altına gider; normal kullanıcı ile çalıştır." >&2
    exit 1
fi

PREFIX="${PREFIX:-$HOME/.local}"
BINDIR="$PREFIX/bin"
UNITDIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
APPDIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
DESKTOP_FILE="guvenli-temizlik.desktop"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

SCRIPTS=(guvenli-temizlik.sh guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py)
UNITS=(
    guvenli-temizlik-bildirim.service
    guvenli-temizlik-cop-kutusu.service
    guvenli-temizlik-cop-kutusu.timer
    guvenli-temizlik-envanter.service
    guvenli-temizlik-envanter.timer
    guvenli-temizlik-haftalik-temizlik.service
    guvenli-temizlik-haftalik-temizlik.timer
    guvenli-temizlik-kesif.service
    guvenli-temizlik-kesif.timer
)
TIMERS=(
    guvenli-temizlik-cop-kutusu.timer
    guvenli-temizlik-envanter.timer
    guvenli-temizlik-haftalik-temizlik.timer
    guvenli-temizlik-kesif.timer
)

reload_units() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user daemon-reload || echo "UYARI: systemctl --user daemon-reload başarısız oldu." >&2
    fi
}

if (( KALDIR == 1 )); then
    if command -v systemctl >/dev/null 2>&1; then
        for t in "${TIMERS[@]}"; do
            systemctl --user disable --now "$t" 2>/dev/null || true
        done
    fi
    rm -f "$BINDIR/guvenli-temizlik" "$BINDIR/guvenli-temizlik-safe-delete.py" \
          "$BINDIR/guvenli-temizlik-envanter.py" "$BINDIR/guvenli-temizlik-ui"
    for u in "${UNITS[@]}"; do
        rm -f "$UNITDIR/$u"
    done
    rm -f "$APPDIR/$DESKTOP_FILE"
    reload_units
    echo "Kaldırıldı: $BINDIR/guvenli-temizlik ve ilgili birimler/başlatıcı."
    exit 0
fi

for f in "${SCRIPTS[@]}"; do
    if [[ ! -f "$SCRIPT_DIR/$f" ]]; then
        echo "Eksik dosya: $f" >&2
        exit 1
    fi
done
for u in "${UNITS[@]}"; do
    if [[ ! -f "$SCRIPT_DIR/systemd/$u" ]]; then
        echo "Eksik dosya: systemd/$u" >&2
        exit 1
    fi
done
if [[ ! -f "$SCRIPT_DIR/packaging/$DESKTOP_FILE" ]]; then
    echo "Eksik dosya: packaging/$DESKTOP_FILE" >&2
    exit 1
fi

mkdir -p "$BINDIR" "$UNITDIR" "$APPDIR"

install -m 0755 "$SCRIPT_DIR/guvenli-temizlik.sh" "$BINDIR/guvenli-temizlik"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-safe-delete.py" "$BINDIR/guvenli-temizlik-safe-delete.py"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-envanter.py" "$BINDIR/guvenli-temizlik-envanter.py"
echo "Kuruldu: $BINDIR/guvenli-temizlik (+ yardımcı betikler)"

UI_SRC="${GUVENLI_TEMIZLIK_UI_BIN:-$SCRIPT_DIR/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui}"
if [[ -f $UI_SRC ]]; then
    install -m 0755 "$UI_SRC" "$BINDIR/guvenli-temizlik-ui"
    echo "Kuruldu: $BINDIR/guvenli-temizlik-ui"
else
    echo "UYARI: arayüz ikilisi bulunamadı ($UI_SRC); arayüz için: (cd guvenli-temizlik-ui && wails build)"
fi

for u in "${UNITS[@]}"; do
    install -m 0644 "$SCRIPT_DIR/systemd/$u" "$UNITDIR/$u"
done
echo "Kuruldu: systemd kullanıcı birimleri ($UNITDIR)"

install -m 0644 "$SCRIPT_DIR/packaging/$DESKTOP_FILE" "$APPDIR/$DESKTOP_FILE"
echo "Kuruldu: masaüstü başlatıcısı ($APPDIR/$DESKTOP_FILE)"

reload_units

if (( ZAMANLAYICILAR == 1 )); then
    if command -v systemctl >/dev/null 2>&1; then
        for t in "${TIMERS[@]}"; do
            systemctl --user enable --now "$t" || echo "UYARI: $t etkinleştirilemedi." >&2
        done
        echo "Etkinleştirildi: ${TIMERS[*]}"
    else
        echo "UYARI: systemctl bulunamadı; zamanlayıcılar etkinleştirilemedi."
    fi
else
    echo "İpucu: zamanlayıcıları etkinleştirmek için: guvenli-temizlik --kurulum --zamanlayicilar"
fi

if [[ ":$PATH:" != *":$BINDIR:"* ]]; then
    echo "PATH içinde değilse: export PATH=\"$BINDIR:\$PATH\""
fi
echo "İpucu: parolasız sudo ölçümü için (tek seferlik): sudo install -m 0440 systemd/guvenli-temizlik.sudoers /etc/sudoers.d/guvenli-temizlik"
