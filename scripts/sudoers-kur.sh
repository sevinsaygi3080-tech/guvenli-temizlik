#!/usr/bin/env bash
# En az-yetki sudoers profilleri: hazır, visudo ile doğrulanabilir,
# tek komutla geri alınabilir kurulum/kaldırma.
#
# Kullanım:
#   sudoers-kur.sh                 etkileşimli menü (profil seçimi)
#   sudoers-kur.sh list            profilleri ve "yapamaz" özetlerini listele
#   sudoers-kur.sh dogrula PROFIL  şablonu rendering + visudo -c -f (kurmadan)
#   sudoers-kur.sh kur PROFIL      doğrula, yedekle, kur, genel visudo -c
#   sudoers-kur.sh kaldir          /etc/sudoers.d/guvenli-temizlik dosyasını kaldır
#
# Profiller (dar -> geniş):
#   olcum             ölçüm + prob: true, du
#   apt-cache         + apt clean/autoclean, journalctl vacuum, tmpfiles (DAR VARSAYILAN)
#   apt-snap-kaldirma + apt-get purge *, snap remove * (geniş kural; bilinçli opt-in)
#   tam               systemd/guvenli-temizlik.sudoers (repodaki varsayılan dosya; 1.0.42 ile dar)
#
# Kurulum bu betik çağrılmadıkça hiçbir kural kurulmaz. 1.0.42 öncesi
# kurulumda varsayılan dosya geniş kuralı (purge/snap jokerleri) içeriyordu;
# daraltıldı. Kurulu geniş kuralı olan sistemler dokunulmazsa aynı şekilde
# çalışmayı sürdürür; kaldırmak/değiştirmek tek komut: sudoers-kur.sh kur/kaldir.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -d $SCRIPT_DIR/../systemd/sudoers-profiles ]]; then
    PROFIL_DIR="$SCRIPT_DIR/../systemd/sudoers-profiles"
    TAM_DOSYA="$SCRIPT_DIR/../systemd/guvenli-temizlik.sudoers"
elif [[ -d $SCRIPT_DIR/systemd/sudoers-profiles ]]; then
    PROFIL_DIR="$SCRIPT_DIR/systemd/sudoers-profiles"
    TAM_DOSYA="$SCRIPT_DIR/systemd/guvenli-temizlik.sudoers"
elif [[ -d $SCRIPT_DIR/sudoers-profiles ]]; then
    PROFIL_DIR="$SCRIPT_DIR/sudoers-profiles"
    TAM_DOSYA="$SCRIPT_DIR/guvenli-temizlik.sudoers"
else
    echo "sudoers profilleri bulunamadı (beklenen: systemd/sudoers-profiles)" >&2
    exit 1
fi
DEST="${GT_SUDOERS_DEST:-/etc/sudoers.d/guvenli-temizlik}"
KULLANICI="$(id -un)"

visudo_bin() {
    # Tek yol bas: çağıranlar "| head -n 1" ile okur; çok satır + pipefail
    # SIGPIPE yarışına girer (erken kapanan boru yazıcıyı öldürür).
    local cand
    cand=$(command -v visudo 2>/dev/null || true)
    if [[ -n $cand ]]; then echo "$cand"; return 0; fi
    for cand in /usr/sbin/visudo /sbin/visudo; do
        if [[ -x $cand ]]; then echo "$cand"; return 0; fi
    done
    return 0
}

profil_dosya() {
    case $1 in
        olcum) echo "$PROFIL_DIR/olcum.sudoers" ;;
        apt-cache) echo "$PROFIL_DIR/apt-cache.sudoers" ;;
        apt-snap-kaldirma) echo "$PROFIL_DIR/apt-snap-kaldirma.sudoers" ;;
        tam) echo "$TAM_DOSYA" ;;
        *) return 1 ;;
    esac
}

profil_aciklama() {
    case $1 in
        olcum) echo "ölçüm+prob (true, du) — temizlik/kaldırma yok" ;;
        apt-cache) echo "ölçüm + haftalık temizlik (apt clean, journal, tmpfiles) — DAR VARSAYILAN; kaldırma yok" ;;
        apt-snap-kaldirma) echo "geniş kural: apt-cache + apt-get purge/snap remove (bilinçli opt-in)" ;;
        tam) echo "repodaki varsayılan dosya (systemd/guvenli-temizlik.sudoers; 1.0.42 ile dar)" ;;
    esac
}

# Şablonu etkin kullanıcı adıyla işler. tam dosyasında kullanıcı satırı
# depoda yazıldığı gibidir; yalnızca "elma ALL=(" öneki etkin kullanıcıya
# çevrilir (komut listesi değişmez).
render_profil() {
    local dosya=$1
    GT_USER=$KULLANICI awk '
        { sub(/@GT_USER@/, ENVIRON["GT_USER"])
          sub(/^elma ALL=\(/, ENVIRON["GT_USER"] " ALL=(")
          print }' "$dosya"
}

yapamaz_satirlari() {
    awk '/^# YAPAMAZ:/{f=1; next} /^# Kurulum:/{f=0} f && /^#   -/{print}' "$1"
}

# Hedef dizin yazılabilirse sudo'suz çalış (test/yapılandırılabilir kurulum);
# değilse sudo kullan.
priv() {
    local hedef_dizin
    hedef_dizin="$(dirname "$DEST")"
    if [[ -w $hedef_dizin ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

dogrula() {
    local profil=$1 dosya tmp visudo
    dosya="$(profil_dosya "$profil")" || {
        echo "Bilinmeyen profil: $profil (olcum|apt-cache|apt-snap-kaldirma|tam)" >&2
        return 2
    }
    tmp="$(mktemp)"
    render_profil "$dosya" >"$tmp"
    grep -E '^[A-Za-z_][^ ]* ALL=\(root\)' "$tmp" || {
        echo "FAIL: $profil kural satırı üretilemedi" >&2
        rm -f "$tmp"
        return 1
    }
    visudo="$(visudo_bin | head -n 1)"
    if [[ -z $visudo ]]; then
        echo "visudo bulunamadı; sözdizimi doğrulanamadı (kurulum engellendi)." >&2
        rm -f "$tmp"
        return 2
    fi
    if ! "$visudo" -c -f "$tmp" >/dev/null 2>&1; then
        echo "FAIL: $profil visudo sözdizimi denetimini geçemedi:" >&2
        "$visudo" -c -f "$tmp" >&2 || true
        rm -f "$tmp"
        return 1
    fi
    echo "OK: $profil visudo sözdizimi geçerli (kullanıcı: $KULLANICI)"
    yapamaz_satirlari "$dosya" | sed 's/^#   -/  yapamaz:/' || true
    rm -f "$tmp"
}

kur() {
    local profil=$1 dosya tmp visudo yedek
    dosya="$(profil_dosya "$profil")" || {
        echo "Bilinmeyen profil: $profil (olcum|apt-cache|apt-snap-kaldirma|tam)" >&2
        return 2
    }
    dogrula "$profil" >/dev/null
    tmp="$(mktemp)"
    render_profil "$dosya" >"$tmp"
    chmod 0440 "$tmp"
    if [[ -e $DEST ]]; then
        yedek="/var/backups/guvenli-temizlik.sudoers-$(date '+%Y%m%d%H%M%S')"
        if priv install -m 0440 "$DEST" "$yedek" 2>/dev/null; then
            echo "Mevcut kural yedeklendi: $yedek"
        else
            echo "UYARI: mevcut kural yedeklenemedi ($yedek); yine de $profil kurulacak." >&2
        fi
    fi
    priv install -m 0440 "$tmp" "$DEST"
    rm -f "$tmp"
    visudo="$(visudo_bin | head -n 1)"
    if [[ -n $visudo ]]; then
        if [[ $DEST == /etc/sudoers.d/guvenli-temizlik ]]; then
            if ! "$visudo" -c >/dev/null 2>&1; then
                echo "FAIL: kurulum sonrası genel visudo -c başarısız; kural geri alınıyor." >&2
                priv rm -f "$DEST" || true
                return 1
            fi
        else
            "$visudo" -c -f "$DEST" >/dev/null 2>&1 || {
                echo "FAIL: kurulan dosya visudo denetimini geçemedi; geri alınıyor." >&2
                priv rm -f "$DEST" || true
                return 1
            }
        fi
    fi
    echo "Kuruldu: $profil -> $DEST (kipler 0440)"
    yapamaz_satirlari "$dosya" | sed 's/^#   -/  yapamaz:/' || true
    echo "Geri alma: bu betikle 'kaldir' ya da başka profil kurun."
}

kaldir() {
    if [[ -e $DEST ]]; then
        priv rm -f "$DEST"
        echo "Kaldırıldı: $DEST"
    else
        echo "Kural dosyası yok: $DEST"
    fi
}

list_profil() {
    local p
    for p in olcum apt-cache apt-snap-kaldirma tam; do
        printf '%s — %s\n' "$p" "$(profil_aciklama "$p")"
        yapamaz_satirlari "$(profil_dosya "$p")" | sed 's/^#   -/    /' || true
    done
}

menu() {
    if [[ ! -t 0 ]]; then
        echo "Menü etkileşimli uçbirim ister; komut satırı kullanımına bakın (list|dogrula|kur|kaldir)." >&2
        return 2
    fi
    echo "Sudoers profili seçin (varsayılan tam kural değişmez; dar profil gerekmedikçe kurulmaz):"
    list_profil
    printf 'Profil adı (iptal için boş): '
    local secim=""
    IFS= read -r secim || secim=""
    [[ -n $secim ]] || { echo "iptal edildi"; return 0; }
    kur "$secim"
}

cmd="${1:-menu}"
case $cmd in
    list) list_profil ;;
    dogrula) dogrula "${2:?profil gerekli}" ;;
    kur) kur "${2:?profil gerekli}" ;;
    kaldir) kaldir ;;
    menu) menu ;;
    *) echo "kullanım: sudoers-kur.sh [list|dogrula PROFIL|kur PROFIL|kaldir]" >&2; exit 2 ;;
esac
