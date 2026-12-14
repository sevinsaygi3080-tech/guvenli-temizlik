#!/usr/bin/env bash
# Geri alma tatbikatı: silme (çöp karantinası) + geri alma turunun byte-byte
# doğrulanması. Kullanıcının temel kuralı "temizlenince gerçekten silinsin"
# olduğu için bu test iki yönü de kanıtlar:
#   1) çöpe taşıma sonrası özgün yol gerçekten yok,
#   2) geri alma sonrası içerik (sha256), boyut, izinler ve mtime aynı.
# Ayrıca reddedilmesi gerekenler: değişmiş dosya, sembolik bağ, hedef zaten
# varken geri alma, kurcalanmış (hash'i değişmiş) karantina kopyası ve farklı
# HOME ile geri alma denemesi.
#
# Yalıtım: sahte HOME/XDG altında koşar; gerçek ev dizinine dokunmaz.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/guvenli-temizlik.sh"
helper="$root/guvenli-temizlik-safe-delete.py"

work=$(mktemp -d)
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

export HOME="$work/ev"
export XDG_STATE_HOME="$work/durum"
export XDG_CONFIG_HOME="$work/yapilandirma"
mkdir -p "$HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*" >&2; }

sha() { sha256sum -- "$1" | awk '{print $1}'; }

# --- 1) Uçtan uca: plan -> apply --cop-kutusu -> --geri-al -------------------
mkdir -p "$HOME/projeler/arsiv"
hedef="$HOME/projeler/arsiv/önemli rapor (2026).bin"
printf 'geri-alma-tatbikat-icerigi\n%.0s' {1..300} > "$hedef"   # ~7,8 KB
chmod 0640 "$hedef"
touch -d '2024-03-04 05:06:07' "$hedef"
hash_once=$(sha "$hedef")
boyut_once=$(stat -c %s -- "$hedef")
mod_once=$(stat -c %a -- "$hedef")
mtime_once=$(stat -c %Y -- "$hedef")

plan="$work/plan.tsv"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --plan "$plan" --sadece big >/dev/null 2>&1 \
    || fail "plan üretilemedi"
[[ -s $plan ]] || fail "plan dosyası boş"

cop="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --apply "$plan" --cop-kutusu "$cop" >/dev/null 2>&1 \
    || fail "apply --cop-kutusu başarısız"

[[ ! -e $hedef ]] || fail "çöpe taşımadan sonra özgün yol hâlâ var (gerçekten silinmedi)"
pass "çöpe taşıma sonrası özgün yol yok"

oturum=$(find "$cop" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort | tail -n 1)
[[ -n $oturum && -f $oturum/manifest.tsv ]] || fail "çöp oturumu/manifest bulunamadı"
[[ $(sha "$oturum/projeler/arsiv/önemli rapor (2026).bin") == "$hash_once" ]] \
    || fail "karantina kopyasının içeriği bozuk"

# Üst dizini sil: geri alma yeniden oluşturmalı.
rm -rf -- "$HOME/projeler"

env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --geri-al "$oturum" >"$work/geri-al.out" 2>&1 \
    || { cat "$work/geri-al.out" >&2; fail "--geri-al başarısız"; }

[[ -f $hedef ]] || fail "geri alma sonrası dosya yok"
[[ $(sha "$hedef") == "$hash_once" ]] || fail "geri alınan içerik byte-byte aynı değil (sha256 uyuşmuyor)"
[[ $(stat -c %s -- "$hedef") == "$boyut_once" ]] || fail "geri alınan boyut farklı"
[[ $(stat -c %a -- "$hedef") == "$mod_once" ]] || fail "geri alınan izinler farklı ($(stat -c %a -- "$hedef") != $mod_once)"
[[ $(stat -c %Y -- "$hedef") == "$mtime_once" ]] || fail "geri alınan mtime farklı"
pass "uçtan uca geri alma: içerik+izin+mtime korunuyor, üst dizin yeniden oluştu"

# --- 2) Değişmiş dosya çöpe alınmaz -------------------------------------------
degisken="$HOME/degisken.bin"
printf 'onceki-icerik' > "$degisken"
snap=$(python3 "$helper" snapshot "$HOME" "$degisken") || fail "snapshot alınamadı"
printf '%s' '-sonradan-degisti' >> "$degisken"
sessiz="$work/sessiz-degisken"
mkdir -p "$sessiz"
# shellcheck disable=SC2086
if python3 "$helper" trash "$HOME" "$degisken" $snap "$sessiz" >/dev/null 2>&1; then
    fail "değişmiş dosya çöpe alındı (alınmamalıydı)"
fi
[[ -f $degisken ]] || fail "değişmiş dosya silindi (silinmemeliydi)"
pass "değişmiş dosya çöpe alınmıyor ve yerinde duruyor"

# --- 3) Sembolik bağ reddedilir ------------------------------------------------
ln -s "$degisken" "$HOME/baglantili.bin"
if python3 "$helper" snapshot "$HOME" "$HOME/baglantili.bin" >/dev/null 2>&1; then
    fail "sembolik bağ için snapshot üretildi (üretilmemeliydi)"
fi
pass "sembolik bağ reddediliyor"

# --- 4) Boş dosya turu (helper doğrudan) ---------------------------------------
bos="$HOME/bos.bin"
: > "$bos"
bsnap=$(python3 "$helper" snapshot "$HOME" "$bos") || fail "boş dosya snapshot alınamadı"
bsess="$work/cop-bos"
mkdir -p "$bsess"
# shellcheck disable=SC2086
python3 "$helper" trash "$HOME" "$bos" $bsnap "$bsess" >/dev/null 2>&1 || fail "boş dosya çöpe alınamadı"
[[ ! -e $bos ]] || fail "boş dosya çöpe taşındıktan sonra hâlâ var"
python3 "$helper" restore "$HOME" "$bsess" >/dev/null 2>&1 || fail "boş dosya geri alınamadı"
[[ -f $bos && ! -s $bos ]] || fail "boş dosya geri alınamadı/boş değil"
pass "boş dosya çöp turu çalışıyor"

# --- 5) Hedef varken geri alma: üzerine yazılmaz, karantina korunur -------------
printf 'yeni-icerik' > "$HOME/hedef-var.bin"
hsnap=$(python3 "$helper" snapshot "$HOME" "$HOME/hedef-var.bin") || fail "snapshot alınamadı"
hsess="$work/cop-hedef"
mkdir -p "$hsess"
# shellcheck disable=SC2086
python3 "$helper" trash "$HOME" "$HOME/hedef-var.bin" $hsnap "$hsess" >/dev/null 2>&1 \
    || fail "hedef-var çöpe alınamadı"
printf 'baska-biri-yazdi' > "$HOME/hedef-var.bin"
python3 "$helper" restore "$HOME" "$hsess" >"$work/hedef.out" 2>&1 || true
[[ $(cat "$HOME/hedef-var.bin") == "baska-biri-yazdi" ]] \
    || fail "hedef varken geri alma üzerine yazdı"
[[ -f $hsess/hedef-var.bin ]] || fail "hedef varken geri almada karantina kopyası kayboldu"
pass "hedef varken geri alma üzerine yazmıyor, karantinayı koruyor"

# --- 6) Kurcalanmış karantina kopyası geri alınmaz ------------------------------
kurb="$HOME/kurcalanacak.bin"
printf 'saglam-icerik' > "$kurb"
ksnap=$(python3 "$helper" snapshot "$HOME" "$kurb") || fail "snapshot alınamadı"
ksess="$work/cop-kurcalama"
mkdir -p "$ksess"
# shellcheck disable=SC2086
python3 "$helper" trash "$HOME" "$kurb" $ksnap "$ksess" >/dev/null 2>&1 \
    || fail "kurcalanacak dosya çöpe alınamadı"
printf 'X' >> "$ksess/kurcalanacak.bin"
python3 "$helper" restore "$HOME" "$ksess" >"$work/kurcalama.out" 2>&1 || true
[[ ! -e $kurb ]] || fail "kurcalanmış karantina dosyası geri alındı (alınmamalıydı)"
pass "hash'i değişmiş karantina kopyası geri alınmıyor"

# --- 7) Farklı HOME ile geri alma reddedilir ------------------------------------
baska_ev="$work/baska-ev"
mkdir -p "$baska_ev"
python3 "$helper" restore "$baska_ev" "$hsess" >"$work/baska.out" 2>&1 || true
[[ ! -e $baska_ev/hedef-var.bin ]] || fail "farklı HOME'a geri alma yazdı"
pass "farklı HOME ile geri alma reddediliyor"

echo "Geri alma tatbikatı: OK" >&2
