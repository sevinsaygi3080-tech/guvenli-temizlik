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

if [[ -z ${PREFIX:-} && -z ${HOME:-} ]]; then
    echo "HOME tanımlı değil ve PREFIX verilmedi; kurulum yeri belirlenemiyor." >&2
    exit 1
fi
PREFIX="${PREFIX:-$HOME/.local}"
# Göreli PREFIX çağrı dizinine göre mutlaklaştırılır; böylece kaldırma ve
# PATH ipucu, kurulumun yapıldığı dizinden bağımsız aynı yeri gösterir.
[[ $PREFIX == /* ]] || PREFIX="$PWD/$PREFIX"
while [[ $PREFIX == */ && $PREFIX != / ]]; do PREFIX=${PREFIX%/}; done
BINDIR="$PREFIX/bin"

# XDG dizinleri betik ve arayüzle aynı kurala uyar: göreli ya da boş değer
# yok sayılır, HOME altındaki varsayılana düşülür. (Göreli değer olduğu
# gibi kullanılsaydı birimler çağrı dizinin altına kurulur, systemd hiç
# görmezdi.)
xdg_abs() {
    local value
    value=${!1:-}
    if [[ $value == /* ]]; then
        while [[ $value == */ && $value != / ]]; do value=${value%/}; done
        printf '%s' "$value"
        return 0
    fi
    if [[ -z ${HOME:-} ]]; then
        echo "$1 mutlak yol değil ve HOME tanımlı değil; dizin belirlenemiyor." >&2
        return 1
    fi
    printf '%s' "$HOME/$2"
}
UNITDIR="$(xdg_abs XDG_CONFIG_HOME .config)/systemd/user" || exit 1
APPDIR="$(xdg_abs XDG_DATA_HOME .local/share)/applications" || exit 1
DESKTOP_FILE="guvenli-temizlik.desktop"

# Sembolik bağlantı üzerinden çağrıldıysak gerçek dizini bul (örn. .deb
# düzeninde /usr/lib/guvenli-temizlik/install.sh).
_script_path="${BASH_SOURCE[0]}"
if command -v readlink >/dev/null 2>&1; then
    _resolved=$(readlink -f -- "$_script_path" 2>/dev/null) && _script_path=$_resolved
fi
SCRIPT_DIR=$(cd -- "$(dirname -- "$_script_path")" && pwd -P)
unset _script_path _resolved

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
    echo "İpucu: tam ayak izi (sudoers parçası + durum/config/çöp katmanları) için: scripts/kaldir.sh --rapor"
    exit 0
fi

for f in "${SCRIPTS[@]}"; do
    if [[ ! -f "$SCRIPT_DIR/$f" ]]; then
        echo "Eksik dosya: $f" >&2
        exit 1
    fi
done
# Birim ve başlatıcı kaynak dizinleri iki düzende de aranır: kaynak ağacı
# (systemd/, packaging/) ve .deb (/usr/lib/systemd/user,
# /usr/share/applications). .deb düzeni SCRIPT_DIR'e göre de çözülür; böylece
# paket kökü /usr dışında bir yere açılsa da (test, konteyner) kurulum çalışır.
UNIT_SRC=""
for d in "$SCRIPT_DIR/systemd" "$SCRIPT_DIR/../systemd/user" "/usr/lib/systemd/user"; do
    if [[ -f $d/guvenli-temizlik-envanter.service ]]; then
        UNIT_SRC=$d
        break
    fi
done
if [[ -z $UNIT_SRC ]]; then
    echo "Birim kaynak dizini bulunamadı (systemd/, ../systemd/user ya da /usr/lib/systemd/user)." >&2
    exit 1
fi
DESKTOP_SRC=""
for f in "$SCRIPT_DIR/packaging/$DESKTOP_FILE" "$SCRIPT_DIR/../../share/applications/$DESKTOP_FILE" "/usr/share/applications/$DESKTOP_FILE"; do
    if [[ -f $f ]]; then
        DESKTOP_SRC=$f
        break
    fi
done
if [[ -z $DESKTOP_SRC ]]; then
    echo "Eksik dosya: $DESKTOP_FILE (packaging/, ../../share/applications ya da /usr/share/applications)." >&2
    exit 1
fi

mkdir -p "$BINDIR" "$UNITDIR" "$APPDIR"

install -m 0755 "$SCRIPT_DIR/guvenli-temizlik.sh" "$BINDIR/guvenli-temizlik"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-safe-delete.py" "$BINDIR/guvenli-temizlik-safe-delete.py"
install -m 0755 "$SCRIPT_DIR/guvenli-temizlik-envanter.py" "$BINDIR/guvenli-temizlik-envanter.py"
echo "Kuruldu: $BINDIR/guvenli-temizlik (+ yardımcı betikler)"

# Ortam değişkeni açıkça verildiyse tek aday odur (yoksa uyarı basılır);
# aksi halde .deb düzeni ve derleme çıktısı sırayla denenir.
UI_SRC=""
if [[ -n ${GUVENLI_TEMIZLIK_UI_BIN:-} ]]; then
    UI_SRC=$GUVENLI_TEMIZLIK_UI_BIN
else
    for cand in "$SCRIPT_DIR/guvenli-temizlik-ui" \
        "$SCRIPT_DIR/../../bin/guvenli-temizlik-ui" \
        "$SCRIPT_DIR/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui"; do
        if [[ -f $cand ]]; then
            UI_SRC=$cand
            break
        fi
    done
fi
if [[ -n $UI_SRC && -f $UI_SRC ]]; then
    install -m 0755 "$UI_SRC" "$BINDIR/guvenli-temizlik-ui"
    echo "Kuruldu: $BINDIR/guvenli-temizlik-ui"
else
    echo "UYARI: arayüz ikilisi bulunamadı; arayüz için: (cd guvenli-temizlik-ui && wails build)"
fi

for u in "${UNITS[@]}"; do
    install -m 0644 "$UNIT_SRC/$u" "$UNITDIR/$u"
done
echo "Kuruldu: systemd kullanıcı birimleri ($UNITDIR)"

install -m 0644 "$DESKTOP_SRC" "$APPDIR/$DESKTOP_FILE"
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
echo "İpucu: parolasız sudo dar varsayılan kural (ölçüm + haftalık temizlik; paket kaldırma YOK): $SCRIPT_DIR/scripts/sudoers-kur.sh kur apt-cache"
echo "İpucu: arayüzden paket/snap kaldırma gerekiyorsa geniş kural tek komut (bilinçli opt-in, geri alınabilir): $SCRIPT_DIR/scripts/sudoers-kur.sh kur apt-snap-kaldirma — tüm profiller: sudoers-kur.sh list"
