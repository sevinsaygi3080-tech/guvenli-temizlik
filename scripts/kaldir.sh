#!/usr/bin/env bash
# Tam kaldırma yolu: zamanlayıcılar, kullanıcı birimleri, binaryler,
# masaüstü başlatıcısı, sudoers parçası ve (isteğe bağlı) durum/config
# ayak izlerini tek komutla söker.
#
# Kullanım:
#   scripts/kaldir.sh                yalnız YAZILIM katmanı (birimler/
#                                    binary/başlatıcı/sudoers); durum ve
#                                    çöp KORUNUR
#   scripts/kaldir.sh --durum        + durum dizinleri ve config silinir
#                                    (çöp kutusu içeriği yine korunur)
#   scripts/kaldir.sh --durum --cop  çöp kutusu içeriği de silinir
#   scripts/kaldir.sh --rapor        hiçbir şey silmeden envanter çıkarır
#   scripts/kaldir.sh --evet ...     onay sormaz; --cop verilmeden çöp
#                                    asla silinmez
#
# Güvenlik ilkeleri:
#   - Çöp kutusu kullanıcı verisidir: --cop olmadan TEK BAYTI SİLİNMEZ;
#     --evet tek başına çöpü kapsamaz.
#   - dpkg paketi algılanırsa --evet ile apt remove denenir; değilse komut
#     olarak önerilir.
#   - sudoers parçası sudoers-kur.sh kaldir ile (yedek /var/backups'ta
#     kalacak biçimde) sökülür.
set -euo pipefail

DURUM=0
COP=0
EVET=0
RAPOR=0
for a in "$@"; do
    case "$a" in
        --durum) DURUM=1 ;;
        --cop) COP=1 ;;
        --evet) EVET=1 ;;
        --rapor) RAPOR=1 ;;
        -h|--help|--yardim)
            sed -n '2,24p' "$0" | sed 's/^#\{1\} \{0,1\}//'
            exit 0 ;;
        *) echo "Bilinmeyen seçenek: $a (--yardim)" >&2; exit 2 ;;
    esac
done
if [[ -z ${HOME:-} ]]; then
    echo "HOME tanımlı değil." >&2
    exit 1
fi
if [[ -z ${XDG_CONFIG_HOME:-} || $XDG_CONFIG_HOME != /* ]]; then XDG_CONFIG_HOME="$HOME/.config"; fi
if [[ -z ${XDG_STATE_HOME:-} || $XDG_STATE_HOME != /* ]]; then XDG_STATE_HOME="$HOME/.local/state"; fi
if [[ -z ${XDG_DATA_HOME:-} || $XDG_DATA_HOME != /* ]]; then XDG_DATA_HOME="$HOME/.local/share"; fi

UNITDIR="$XDG_CONFIG_HOME/systemd/user"
APPDIR="$XDG_DATA_HOME/applications"
BINDIR="${PREFIX:-$HOME/.local}/bin"
SUDOERSD="${GT_SUDOERS_DEST:-/etc/sudoers.d/guvenli-temizlik}"  # test/özel hedef desteği
DEVAM="$XDG_STATE_HOME/guvenli-temizlik/devam.nokta"
TIMERS=(
    guvenli-temizlik-cop-kutusu.timer
    guvenli-temizlik-envanter.timer
    guvenli-temizlik-haftalik-temizlik.timer
    guvenli-temizlik-kesif.timer
)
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

BULUNDU=0
found() { BULUNDU=$((BULUNDU + 1)); echo "  bulundu: $1"; }
note() { echo "  NOT: $1"; }
del_done() { echo "  silindi: $1"; }
skip() { echo "  korundu: $1"; }

human() {
    awk -v b="$1" 'BEGIN {
        if (b >= 1073741824) printf "%.1f GB", b/1073741824
        else if (b >= 1048576) printf "%.1f MB", b/1048576
        else printf "%d B", b
    }'
}

cop_kok="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu"
cop_session=0
cop_bytes=0
if [[ -d $cop_kok ]]; then
    while IFS= read -r -d '' _d; do
        cop_session=$((cop_session + 1))
    done < <(find "$cop_kok" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
    cop_bytes=$(du -sb -- "$cop_kok" 2>/dev/null | cut -f1) || cop_bytes=0
    if [[ ! $cop_bytes =~ ^[0-9]+$ ]]; then cop_bytes=0; fi
fi

echo "=== guvenli-temizlik kaldırma envanteri ==="
echo "Yazılım katmanı:"
for u in "${UNITS[@]}"; do
    if [[ -e "$UNITDIR/$u" ]]; then found "birim: $UNITDIR/$u"; fi
done
if command -v systemctl >/dev/null 2>&1; then
    for t in "${TIMERS[@]}"; do
        # Yalnız "enabled" etkin sayılır; statik birimler rc=0 döndürür.
        _durum=$(systemctl --user is-enabled "$t" 2>/dev/null) || _durum=""
        if [[ $_durum == enabled ]]; then
            found "etkin timer: $t"
        fi
    done
fi
if [[ -e "$APPDIR/guvenli-temizlik.desktop" ]]; then found "başlatıcı: $APPDIR/guvenli-temizlik.desktop"; fi
for f in guvenli-temizlik guvenli-temizlik-ui guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
    if [[ -e "$BINDIR/$f" ]]; then found "binary: $BINDIR/$f"; fi
done
if [[ -e $SUDOERSD ]]; then found "sudoers parçası: $SUDOERSD"; fi
paket_kurulu=0
if command -v dpkg-query >/dev/null 2>&1 && dpkg-query -W guvenli-temizlik >/dev/null 2>&1; then
    paket_kurulu=1
    found "dpkg paketi: guvenli-temizlik ($(dpkg-query -W -f '${Version}' guvenli-temizlik 2>/dev/null || echo '?'))"
fi
durum_etiket="KORUNACAK"
if (( DURUM == 1 )); then durum_etiket="SİLİNECEK"; fi
echo "Durum katmanı (--durum; bu koşuda: $durum_etiket):"
for d in "$XDG_STATE_HOME/guvenli-temizlik" "$XDG_STATE_HOME/guvenli-temizlik-ui"; do
    if [[ -d $d ]]; then
        found "durum dizini: $d ($(du -sh -- "$d" 2>/dev/null | cut -f1 || echo '?'))"
    fi
done
if [[ -e "$XDG_CONFIG_HOME/guvenli-temizlik.conf" ]]; then found "config: $XDG_CONFIG_HOME/guvenli-temizlik.conf"; fi
if [[ -e $DEVAM ]]; then found "devam noktası: $DEVAM"; fi
if (( cop_session > 0 )); then
    found "ÇÖP KUTUSU: $cop_session oturum, $(human "$cop_bytes") — kullanıcı verisi"
    if (( COP == 0 )); then
        echo "  Çöp içeriği koruma politikası gereği bu koşuda SİLİNMEZ (--cop gerekli)."
    fi
fi

if (( RAPOR == 1 )); then
    echo "Rapor modu: hiçbir şey silinmedi."
    exit 0
fi

echo
if (( EVET == 0 )); then
    printf 'Yazılım katmanı kaldırılsın mı? [g/E]: '
    read -r ans || ans=""
    if [[ $ans =~ ^[gG]$ ]]; then echo "Vazgeçildi."; exit 0; fi
    if (( DURUM == 1 )); then
        if (( cop_session > 0 && COP == 0 )); then
            echo "UYARI: --durum verdiniz ama çöp kutusunda $cop_session oturum ($(human "$cop_bytes")) var; içeriği KORUNUR (silme için ayrıca --cop)."
        fi
        printf 'Durum dizinleri ve config de silinsin mi? [g/E]: '
        read -r ans2 || ans2=""
        if [[ $ans2 =~ ^[gG]$ ]]; then DURUM=0; fi
    fi
    if (( DURUM == 1 && COP == 1 && cop_session > 0 )); then
        echo "SON UYARI: çöp kutusu içeriği ($(human "$cop_bytes")) DA kalıcı silinecek."
        printf 'Emin misiniz? Geri alınamaz. [s/N]: '
        read -r ans3 || ans3=""
        if [[ ! $ans3 =~ ^[sS] ]]; then COP=0; echo "Çöp korundu."; fi
    fi
fi

echo "=== Kaldırılıyor ==="

# 1) Zamanlayıcılar + birimler
if command -v systemctl >/dev/null 2>&1; then
    for t in "${TIMERS[@]}"; do
        systemctl --user disable --now "$t" 2>/dev/null || true
    done
fi
for u in "${UNITS[@]}"; do
    if [[ -e "$UNITDIR/$u" ]]; then
        rm -f -- "$UNITDIR/$u" && del_done "$UNITDIR/$u"
    fi
done
if command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload 2>/dev/null || true
fi

# 2) Binaryler + başlatıcı
for f in guvenli-temizlik guvenli-temizlik-ui guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
    if [[ -e "$BINDIR/$f" ]]; then
        rm -f -- "$BINDIR/$f" && del_done "$BINDIR/$f"
    fi
done
if [[ -e "$APPDIR/guvenli-temizlik.desktop" ]]; then
    rm -f -- "$APPDIR/guvenli-temizlik.desktop" && del_done "$APPDIR/guvenli-temizlik.desktop"
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPDIR" 2>/dev/null || true
    fi
fi

# 3) sudoers parçası
if [[ -e $SUDOERSD ]]; then
    _kur="$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sudoers-kur.sh"
    if [[ -f $_kur ]] && bash "$_kur" kaldir; then
        del_done "$SUDOERSD"
    elif rm -f -- "$SUDOERSD" 2>/dev/null; then
        del_done "$SUDOERSD"
    else
        note "sudoers parçası root altında; kaldırma: sudo rm $SUDOERSD"
    fi
fi

# 4) dpkg paketi
if (( paket_kurulu == 1 )); then
    if (( EVET == 1 )) && command -v apt-get >/dev/null 2>&1; then
        if [[ $EUID -eq 0 ]]; then
            DEBIAN_FRONTEND=noninteractive apt-get remove -y guvenli-temizlik \
                || note "apt remove başarısız: sudo apt remove guvenli-temizlik"
        elif command -v sudo >/dev/null 2>&1 && sudo apt-get remove -y guvenli-temizlik; then
            del_done "dpkg paketi"
        else
            note "dpkg paketi kaldırılamadı: sudo apt remove guvenli-temizlik"
        fi
    else
        note "dpkg paketi kurulu — sistem dosyaları için: sudo apt remove guvenli-temizlik"
    fi
fi

# 5) Durum + config (yalnız --durum)
if (( DURUM == 1 )); then
    for d in "$XDG_STATE_HOME/guvenli-temizlik-ui" "$XDG_CONFIG_HOME/guvenli-temizlik.conf"; do
        if [[ -e $d ]]; then
            rm -rf -- "$d" && del_done "$d"
        fi
    done
    main_state="$XDG_STATE_HOME/guvenli-temizlik"
    if [[ -d $main_state ]]; then
        if (( COP == 1 )); then
            rm -rf -- "$main_state" && del_done "$main_state"
        else
            find "$main_state" -mindepth 1 -maxdepth 1 ! -name cop-kutusu -exec rm -rf -- {} + 2>/dev/null \
                && del_done "$main_state (çöp kutusu hariç)"
            skip "$cop_kok"
        fi
    fi
else
    if [[ -d $XDG_STATE_HOME/guvenli-temizlik || -d $XDG_STATE_HOME/guvenli-temizlik-ui ]]; then
        skip "durum dizinleri (--durum ile silinir)"
    fi
fi

# 6) İz denetimi
echo "=== Denetim ==="
kaldir_temiz=1
for d in "$UNITDIR"/guvenli-temizlik-* "$APPDIR/guvenli-temizlik.desktop" "$BINDIR"/guvenli-temizlik*; do
    if [[ -e $d ]]; then
        echo "  KALINTI: $d"
        kaldir_temiz=0
    fi
done
if [[ -e $SUDOERSD ]]; then
    echo "  KALINTI: $SUDOERSD (sudo rm gerekli olabilir)"
    kaldir_temiz=0
fi
if (( paket_kurulu == 1 )) && command -v dpkg-query >/dev/null 2>&1 \
    && dpkg-query -W guvenli-temizlik >/dev/null 2>&1; then
    echo "  Paket hâlâ kurulu: sudo apt remove guvenli-temizlik"
    kaldir_temiz=0
fi
if (( kaldir_temiz == 1 )); then
    if (( DURUM == 0 )); then
        echo "  Yazılım izi temiz; durum dizinleri korundu (--durum ile silinir)."
    elif (( COP == 0 && cop_session > 0 )); then
        echo "  Yazılım + durum temiz; ÇÖP KUTUSU korundu ($cop_session oturum, $(human "$cop_bytes"))."
    else
        echo "  İZ BIRAKMADAN KALDIRILDI."
    fi
fi
if (( kaldir_temiz == 0 )); then
    exit 1
fi
