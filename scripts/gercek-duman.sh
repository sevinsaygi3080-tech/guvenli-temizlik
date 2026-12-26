#!/usr/bin/env bash
# Fiziksel arm64 (Raspberry Pi / gerçek masaüstü) duman kiti.
#
# QEMU/emülasyon CI'nın doğrulayamadığı son halkayı tek komutla sınar:
# gerçek systemd kullanıcı oturumu (D-Bus + timer'lar), XDG ortamı,
# sudoers en az-yetki davranışı (NEGATIVE test: dar kural purge'u REDDETMELİ),
# ve gerçek masaüstü DISPLAY'sinde arayüz açılışı.
#
# Kullanım (gerçek makinede, normal kullanıcı + sudo):
#   bash scripts/gercek-duman.sh            # repo çalıştırma ağacından
#   bash /usr/share/doc/guvenli-temizlik/gercek-duman.sh   # .deb kurulumundan
# Rapor: $HOME/guvenli-temizlik-gercek-duman-raporu.txt
#
# Güvenlik: hiçbir kullanıcı dosyası silinmez; yalnız salt okunur/simülasyon
# komutları ve zamanlayıcı etkinleştirme yapılır. sudoers değişikliği
# sudoers-kur.sh üzerinden yedekli yapılır ve betik sonunda eski durumuna
# döndürülür (test başında kural yoksa kaldırılır).
set -uo pipefail

SUDOERSD=/etc/sudoers.d/guvenli-temizlik
RAPOR="${HOME:-/tmp}/guvenli-temizlik-gercek-duman-raporu.txt"
PASS=0
FAIL=0
SKIP=0

log() { printf '%s\n' "$*" | tee -a "$RAPOR"; }
ok()   { PASS=$((PASS + 1)); log "  [GEÇTİ] $*"; }
bad()  { FAIL=$((FAIL + 1)); log "  [KALDI] $*"; }
sk()   { SKIP=$((SKIP + 1)); log "  [ATLADI] $*"; }

: >"$RAPOR"
log "=== guvenli-temizlik gerçek donanım dumanı: $(date '+%F %T') ==="

# --- 0) Gerçek donanım mi? ---------------------------------------------------
log "-- 0. Ortam"
if [[ -e /.dockerenv || -f /run/systemd/container ]]; then
    log "  UYARI: konteyner algılandı; bu kit gerçek donanım iddiasını ölçer,"
    log "         konteynerde yalnız kısmi sinyal üretir."
fi
makine=$(uname -m)
log "  mimari: $makine, kernel: $(uname -r)"
if virt=$(command -v systemd-detect-virt) && "$virt" >/dev/null 2>&1; then
    v=$("$virt" 2>/dev/null || echo "?")
    if [[ $v == none ]]; then ok "systemd-detect-virt: none (fiziksel makine)"
    else bad "sanallaştırma/konteyner algılandı ($v) — gerçek donanım dumanı bu koşuda kanıt sayılmaz"; fi
else
    sk "systemd-detect-virt yok"
fi
[[ $makine == aarch64 || $makine == armv8* ]] && ok "arm64/aarch64 donanım" || log "  NOT: mimari $makine (kit arm64 iddiası için yazıldı; amd64'te de koşulabilir)"

# --- 1) Kurulum biçimi -------------------------------------------------------
log "-- 1. Komutlar"
GT=""
_repo_script="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)/guvenli-temizlik.sh"
if [[ -f $_repo_script ]]; then
    GT="$_repo_script"
    log "  repo betiği kullanılacak: $GT"
elif command -v guvenli-temizlik >/dev/null 2>&1; then
    GT="$(command -v guvenli-temizlik)"
    ok "PATH'ten guvenli-temizlik: $GT"
else
    bad "guvenli-temizlik bulunamadı (deb kurulu mu? PATH?)"; exit 1
fi
ver=$(bash "$GT" --version 2>&1) || { bad "--version başarısız"; exit 1; }
grep -qE "guvenli-temizlik [0-9]" <<<"$ver" && ok "sürüm: $ver" || bad "sürüm çıktısı tanınmadı: $ver"
if dpkg-query -W guvenli-temizlik >/dev/null 2>&1; then
    ok "deb paketi kurulu: $(dpkg-query -W -f '${Version} (${Architecture})' guvenli-temizlik 2>/dev/null)"
else
    log "  NOT: deb paketi kurulu değil (kaynak/betik kurulumu)"
fi
"$GT" --dogrula >"$RAPOR.dogrula" 2>&1 && grep -q "Yapılandırma doğrulama: OK" "$RAPOR.dogrula" \
    && ok "--dogrula OK" || { bad "--dogrula başarısız/OK demedi"; tail -20 "$RAPOR.dogrula"; }
cat "$RAPOR.dogrula" >>"$RAPOR" 2>/dev/null; rm -f "$RAPOR.dogrula"

# --- 2) Gerçek systemd kullanıcı oturumu + XDG -------------------------------
log "-- 2. systemd kullanıcı oturumu / XDG"
if [[ -z ${XDG_RUNTIME_DIR:-} || ! -d ${XDG_RUNTIME_DIR:-} ]]; then
    bad "XDG_RUNTIME_DIR tanımlı değil — gerçek grafik oturumda (veya SSH + loginctl enable-linger) koşun"
else
    ok "XDG_RUNTIME_DIR: $XDG_RUNTIME_DIR"
fi
if systemctl --user is-system-running >/dev/null 2>&1 || systemctl --user show -p LoadState systemd >/dev/null 2>&1; then
    ok "systemctl --user D-Bus'a erişebiliyor (gerçek oturum)"
else
    bad "systemctl --user erişilemedi — kullanıcı yöneticisi/oturum yok (cron/SSH-lingersız kalıntı ortamı)"
    sk "kalan zamanlayıcı denetimleri atlandı"; ZAMANLAYICI_ATLA=1
fi
if (( ${ZAMANLAYICI_ATLA:-0} == 0 )); then
    # Kesif birimini bir kez gerçek çalıştır; timer'ları etkinleştir.
    if systemctl --user list-unit-files 'guvenli-temizlik-kesif.service' >/dev/null 2>&1 \
        || systemctl --user cat guvenli-temizlik-kesif.service >/dev/null 2>&1; then
        timeout 300 systemctl --user start guvenli-temizlik-kesif.service 2>>"$RAPOR" \
            && ok "--kesif birimi gerçek oturumda koştu" || bad "--kesif birimi başarısız (journalctl --user -u guvenli-temizlik-kesif.service)"
        for t in kesif envanter cop-kutusu haftalik-temizlik; do
            if systemctl --user enable --now "guvenli-temizlik-$t.timer" 2>>"$RAPOR"; then
                sonrak=$(systemctl --user show -p NextElapsedTime --value "guvenli-temizlik-$t.timer" 2>/dev/null)
                [[ -n $sonrak && $sonrak != n/a ]] && ok "timer etkin: $t (sonraki: $sonrak)" || bad "timer $t etkin ama NextElapsedTime yok"
            else
                bad "timer $t etkinleştirilemedi (birim .deb ile geldi mi? /usr/lib/systemd/user)"
            fi
        done
    else
        bad "guvenli-temizlik-kesif.service kullanıcı birimleri görünmüyor (deb: /usr/lib/systemd/user altında olmalı)"
    fi
fi

# --- 3) sudoers en az-yetki davranışı (NEGATIVE test dâhil) ------------------
log "-- 3. sudoers (dar varsayılan + opt-in)"
# Zaman damgası önbelleği NOPASSWD iddiasını kirletir; sudo -k ile temizle ve
# kapsamı sudo -n -l yerine DOĞRUDAN komut denemeleriyle ölç (0440 dosya
# okunamayabilir; gerçek davranım kanalı sudur).
if ! command -v sudo >/dev/null 2>&1; then
    sk "sudo yok — sudoers denetimleri atlandı"
else
    sudo -k 2>/dev/null || true
    geri_al=0
    du_izin() { sudo -k 2>/dev/null; sudo -n du -s /etc/hostname >/dev/null 2>&1; }
    purge_izin() {
        sudo -k 2>/dev/null
        local perr
        perr=$(sudo -n apt-get purge -s -- gt-yokboyle-paket 2>&1)
        if grep -qiE 'sudo:.*(password|not in the sudoers|not allowed)' <<<"$perr"; then
            return 1   # sudo reddetti
        fi
        # sudo geçirdiyse apt konuşur (paket yoksa 'bulunamadı' bile kabul demektir)
        grep -qiE 'bulunamadı|okunuyor|Reading|E:' <<<"$perr" && return 0
        return 1
    }
    if ! du_izin; then
        # Ölçüm kapalı: kural ya hiç yok ya bozuk. Yoksa apt-cache kur, dene, geri al.
        if [[ -e $SUDOERSD ]]; then
            bad "sudo -n du reddedildi ama kural dosyası var — GT kuralı bozuk/etkisiz (sudo -n -l ile denetleyin)"
        else
            KUR=""
            for aday in "$(dirname "${BASH_SOURCE[0]:-$0}")/sudoers-kur.sh" \
                        /usr/share/doc/guvenli-temizlik/sudoers-kur.sh \
                        "$(dirname "${BASH_SOURCE[0]:-$0}")/../scripts/sudoers-kur.sh"; do
                [[ -f $aday ]] && { KUR=$aday; break; }
            done
            if [[ -n $KUR ]] && bash "$KUR" kur apt-cache >>"$RAPOR" 2>&1; then
                ok "apt-cache dar kuralı kurulabildi (test sonrası geri alınacak)"
                geri_al=1
            else
                sk "parolasız kural yok ve apt-cache kurulamadı — sudoers denetimleri atlandı"
            fi
        fi
    else
        ok "sudo -n du kabul (ölçüm/kesif parolasız açık)"
    fi
    if (( geri_al == 1 )) || du_izin; then
        if purge_izin; then
            if [[ -r $SUDOERSD ]] && ! grep -q 'apt-get purge' < <(grep -v '^[[:space:]]*#' "$SUDOERSD"); then
                bad "EN AZ-YETKİ İHLALİ: kurulan dosya purge içermiyor ama purge parolasız geçti (genel NOPASSWD ALL?) — bu makine dar varsayılan iddiası için uygun değil"
            else
                ok "mevcut kapsam GENİŞ: apt-get purge parolasız kabul (apt-snap-kaldirma opt-in davranışı)"
                log "  Öneri: dara çekmek için scripts/sudoers-kur.sh kur apt-cache"
            fi
        else
            if [[ -r $SUDOERSD ]] && grep -q 'apt-get purge' < <(grep -v '^[[:space:]]*#' "$SUDOERSD"); then
                bad "geniş kural satırı var ama purge parolasız reddediliyor (satır/kullanıcı uyuşmazlığı — visudo -c denetleyin)"
            else
                ok "NEGATIVE: apt-get purge parolasız REDDEDİLDİ (en az-yetki kapsamı doğrulandı)"
            fi
        fi
    fi
    if (( geri_al == 1 )); then
        sudo -k 2>/dev/null
        if sudo rm -f "$SUDOERSD" 2>/dev/null; then log "  (test kuralı geri alındı; başta yoktu)"; else sk "test kuralı elle kaldırılmalı: sudo rm $SUDOERSD"; fi
    fi
fi

# --- 4) Arayüz açılışı -------------------------------------------------------
log "-- 4. Arayüz (Wails)"
UI=""
for aday in guvenli-temizlik-ui /usr/bin/guvenli-temizlik-ui; do
    command -v "$aday" >/dev/null 2>&1 && { UI=$(command -v "$aday"); break; }
done
if [[ -z $UI ]]; then sk "guvenli-temizlik-ui ikilisi yok"; 
elif [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
    sk "DISPLAY/WAYLAND_DISPLAY yok — grafik oturumda koşun (Xvfb CI'da zaten doğrulandı)"
else
    log "  masaüstü: ${DISPLAY:-$WAYLAND_DISPLAY}; ikili: $UI"
    timeout 60 "$UI" >"$RAPOR.ui" 2>&1 &
    ui_pid=$!
    sleep 20
    if kill -0 "$ui_pid" 2>/dev/null; then
        ok "arayüz gerçek masaüstünde 20 sn ayakta"
        kill "$ui_pid" 2>/dev/null
    else
        wait "$ui_pid" 2>/dev/null
        rc=$?
        if grep -qi panic "$RAPOR.ui"; then bad "arayüz panikle düştü"; cat "$RAPOR.ui"
        else bad "arayüz erken sonlandı (rc=$rc)"; tail -20 "$RAPOR.ui"; fi
    fi
fi

# --- 5) Envanter/çöp uçtan uca ----------------------------------------------
log "-- 5. Envanter + çöp kutusu"
"$GT" --envanter >"$RAPOR.env" 2>&1 && ok "--envanter gerçek ev dizininde koştu" || { bad "--envanter başarısız"; tail -20 "$RAPOR.env"; }
"$GT" --cop-kutusu-durum >"$RAPOR.cop" 2>&1 && grep -q "Bekleyen oturum sayısı" "$RAPOR.cop" && ok "--cop-kutusu-durum raporladı" || bad "--cop-kutusu-durum başarısız"

# --- Özet --------------------------------------------------------------------
log "=== ÖZET: $PASS geçti, $FAIL kaldı, $SKIP atlandı ==="
log "Rapor: $RAPOR (yardımcı çıktılar: $RAPOR.env, $RAPOR.cop, $RAPOR.ui)"
[[ $FAIL -eq 0 ]] || exit 1
