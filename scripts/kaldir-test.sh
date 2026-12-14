#!/usr/bin/env bash
# scripts/kaldir.sh hedefli testi (çevrimdışı, sahte HOME).
# Kanıtlar: yazılım katmanı her zaman söker; durum/config yalnız --durum ile
# silinir; ÇÖP İÇERİĞİ --cop olmadan tek baytı bile görmez; --rapor hiçbir
# şey silmez; iz denetimi kalıntı bırakmaz.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/gt-kaldir.XXXXXX")
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

fail() { echo "KALDIR TESTİ BAŞARISIZ: $*" >&2; exit 1; }

kur_sahne() {
    local H=$1
    export HOME="$H"
    # Yalıtım: sahte HOME'da gerçek systemd kullanıcı yöneticisine/gerçek
    # /etc/sudoers.d'a dokunulmasın.
    export XDG_RUNTIME_DIR="$H/runtime"
    mkdir -p "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
    export GT_SUDOERS_DEST="$H/etc-sudoers/guvenli-temizlik"
    export XDG_CONFIG_HOME="$H/.config"
    export XDG_STATE_HOME="$H/.local/state"
    export XDG_DATA_HOME="$H/.local/share"
    mkdir -p "$XDG_CONFIG_HOME/systemd/user" "$XDG_DATA_HOME/applications" \
        "$H/.local/bin" "$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/oturum-1/files" \
        "$XDG_STATE_HOME/guvenli-temizlik/arsiv" "$XDG_STATE_HOME/guvenli-temizlik-ui"
    printf '[Service]\nExecStart=%s/.local/bin/guvenli-temizlik --kesif\n' "$H" \
        >"$XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.service"
    printf '[Unit]\nDescription=t\n[Timer]\nOnUnitActiveSec=1d\n' \
        >"$XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.timer"
    printf 'x\n' >"$XDG_DATA_HOME/applications/guvenli-temizlik.desktop"
    printf '#!/bin/sh\n' >"$H/.local/bin/guvenli-temizlik"
    printf '#!/bin/sh\n' >"$H/.local/bin/guvenli-temizlik-ui"
    printf 'durum\n' >"$XDG_STATE_HOME/guvenli-temizlik/envanter.tsv"
    printf 'eski\n' >"$XDG_STATE_HOME/guvenli-temizlik/arsiv/envanter-0000000001.tsv"
    printf 'devam\n' >"$XDG_STATE_HOME/guvenli-temizlik/devam.nokta"
    printf 'Gizli Dosya\n' >"$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/oturum-1/files/gizli.txt"
    printf 'MIN_FILE_BYTES=1\n' >"$XDG_CONFIG_HOME/guvenli-temizlik.conf"
    # sudoers: test hedefi (--evet kurulumda GT_SUDOERS_DEST ile taşınır)
    mkdir -p "$H/etc-sudoers"
}

# --- 1) --rapor hiçbir şey silmez -------------------------------------------
H="$tmp/h1"; kur_sahne "$H"
out="$tmp/rapor.out"
bash scripts/kaldir.sh --rapor >"$out" 2>&1 || fail "--rapor sıfır olmayan çıkış"
grep -q "bulundu: birim:" "$out" || fail "--rapor birimleri listelemedi"
grep -q "Rapor modu: hiçbir şey silinmedi" "$out" || fail "--rapor modu silme yaptığını söylemedi"
[[ -f $XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.service ]] || fail "--rapor birim dosyasını sildi!"
[[ -f $XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/oturum-1/files/gizli.txt ]] || fail "--rapor çöp dosyasına dokundu!"
[[ -f $XDG_STATE_HOME/guvenli-temizlik/envanter.tsv ]] || fail "--rapor durum sildi!"

# --- 2) varsayılan (--evet, --durum yok): yalnız yazılım --------------------
H="$tmp/h2"; kur_sahne "$H"
out="$tmp/yaz.out"
bash scripts/kaldir.sh --evet >"$out" 2>&1 || fail "yazılım kaldırma başarısız: $(cat "$out")"
[[ ! -e $XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.service ]] || fail "birim kaldı"
[[ ! -e $XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.timer ]] || fail "timer kaldı"
[[ ! -e $XDG_DATA_HOME/applications/guvenli-temizlik.desktop ]] || fail "başlatıcı kaldı"
[[ ! -e $HOME/.local/bin/guvenli-temizlik ]] || fail "binary kaldı"
[[ ! -e $HOME/.local/bin/guvenli-temizlik-ui ]] || fail "ui binary kaldı"
[[ -f $XDG_STATE_HOME/guvenli-temizlik/envanter.tsv ]] || fail "durum silindi (--durum yoktu)!"
[[ -f $XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/oturum-1/files/gizli.txt ]] || fail "ÇÖP SİLİNDİ (--cop yoktu)!"
[[ -f $XDG_CONFIG_HOME/guvenli-temizlik.conf ]] || fail "config silindi (--durum yoktu)"
grep -q "İZ BIRAKMADAN KALDIRILDI\|durum dizinleri korundu" "$out" || fail "özet satırı yok: $(tail -3 "$out")"

# --- 3) --durum (çopsuz): durum gider, ÇÖP KALIR -----------------------------
H="$tmp/h3"; kur_sahne "$H"
out="$tmp/dur.out"
bash scripts/kaldir.sh --evet --durum >"$out" 2>&1 || fail "--durum kaldırma başarısız: $(cat "$out")"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik-ui ]] || fail "ui durumu kalmış"
[[ ! -e $XDG_CONFIG_HOME/guvenli-temizlik.conf ]] || fail "config kalmış"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik/envanter.tsv ]] || fail "envanter durumu kalmış"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik/arsiv ]] || fail "arşiv kalmış"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik/devam.nokta ]] || fail "devam noktası kalmış"
[[ -f $XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/oturum-1/files/gizli.txt ]] || fail "ÇÖP SİLİNDİ (--cop yoktu)!"
grep -q "ÇÖP KUTUSU korundu" "$out" || fail "çöp koruma özeti yok"

# --- 4) --durum --cop: her şey gider -----------------------------------------
H="$tmp/h4"; kur_sahne "$H"
out="$tmp/cop.out"
bash scripts/kaldir.sh --evet --durum --cop >"$out" 2>&1 || fail "--cop kaldırma başarısız: $(cat "$out")"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik ]] || fail "durum dizini kalmış"
[[ ! -e $XDG_STATE_HOME/guvenli-temizlik/cop-kutusu ]] || fail "çöp kalmış"
grep -q "İZ BIRAKMADAN KALDIRILDI" "$out" || fail "temiz kaldırma özeti yok: $(tail -3 "$out")"

# --- 5) sudoers parçası kaldırılır (GT_SUDOERS_DEST ile test edilebilir) -----
H="$tmp/h5"; kur_sahne "$H"
mkdir -p "$H/etc-sudoers"
printf '%s ALL=(root) NOPASSWD: /usr/bin/true\n' "$(id -un)" >"$H/etc-sudoers/guvenli-temizlik"
out="$tmp/sud.out"
env GT_SUDOERS_DEST="$H/etc-sudoers/guvenli-temizlik" \
    bash scripts/kaldir.sh --evet >"$out" 2>&1 || fail "sudoers kaldırmalıydı: $(cat "$out")"
[[ ! -e $H/etc-sudoers/guvenli-temizlik ]] || fail "sudoers parçası kalmış"

# --- 6) boş ortam: tekrar kaldırma hatasız 0 döner ----------------------
H="$tmp/h6"; mkdir -p "$H"
export HOME="$H" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$H/.local/state" XDG_DATA_HOME="$H/.local/share"
export XDG_RUNTIME_DIR="$H/runtime" GT_SUDOERS_DEST="$H/etc-sudoers/guvenli-temizlik"
bash scripts/kaldir.sh --evet >"$tmp/bos.out" 2>&1 || fail "boş evde kaldırma başarısız oldu"
grep -q "Denetim" "$tmp/bos.out" || fail "denetim bölümü yok"

echo "Kaldırma yolu testi: OK"
