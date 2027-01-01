#!/usr/bin/env bash
# Klasör izleri fixture testi: geri-alindi/silindi/haric olaylarının
# türetme mantığı (iz_haric_dizinler) + uçtan uca kanıtlar:
#   1) geri alma sonrası klasör silme önerisi taramasından dışlanır,
#   2) --geri-al koşumu klasor-izleri.tsv'ye geri-alindi satırı yazar.
#
# Yalıtım: sahte HOME/XDG altında koşar; gerçek ev dizinine dokunmaz.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../" && pwd)"
script="$root/guvenli-temizlik.sh"

work="$(mktemp -d)"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*" >&2; }

export HOME="$work/ev"
export XDG_STATE_HOME="$work/durum"
export XDG_CONFIG_HOME="$work/yapilandirma"
mkdir -p "$HOME" "$XDG_STATE_HOME/guvenli-temizlik" "$XDG_CONFIG_HOME"
export IZLER_FILE="$XDG_STATE_HOME/guvenli-temizlik/klasor-izleri.tsv"

# --- 1) Türetme birimi: fonksiyonlar betikten olduğu gibi -------------------
fns="$work/fonksiyonlar.sh"
{
    awk '/^iz_kaydi_yaz\(\) \{/,/^\}/' "$script"
    awk '/^iz_cop_ozgun_yollar\(\) \{/,/^\}/' "$script"
    awk '/^iz_haric_dizinler\(\) \{/,/^\}/' "$script"
} >"$fns"
grep -q "^iz_haric_dizinler()" "$fns" || fail "iz_haric_dizinler çıkarılamadı"
# shellcheck disable=SC1090
source "$fns"

iz_kaydi_yaz geri-alindi "$HOME/korunan/a.bin" geri-alma
iz_kaydi_yaz silindi "$HOME/korunan/c.bin" kalici-silme
iz_kaydi_yaz geri-alindi "$HOME/korunan/d.bin" geri-alma
iz_kaydi_yaz haric "$HOME/elle" kullanici
iz_kaydi_yaz haric-kaldir "$HOME/elle" kullanici
iz_kaydi_yaz silindi "$HOME/acik/x.bin" kalici-silme
# Geçersiz yollar yazılmamalı (göreli yol / sekme içeren yol).
iz_kaydi_yaz haric "goreli/yol" kullanici
iz_kaydi_yaz haric "$(printf '/tmp/a\tb')" kullanici

haric_liste=$(iz_haric_dizinler | LC_ALL=C sort)
[[ $haric_liste == "$HOME/korunan" ]] ||
    fail "türetme yalnızca korunan'ı korumalı: [$haric_liste]"
pass "türetme: son olay kazanır, dosya olayları dizine eşlenir"

# --- 2) Uçtan uca: geri alınan klasör big önerisinde yok --------------------
mkdir -p "$HOME/korunan" "$HOME/acik"
printf 'korunan-icerik\n%.0s' {1..200} >"$HOME/korunan/buyuk.bin"   # ~3 KB
printf 'acik-icerik\n%.0s' {1..200} >"$HOME/acik/buyuk.bin"
rm -f "$IZLER_FILE"
iz_kaydi_yaz geri-alindi "$HOME/korunan/buyuk.bin" geri-alma

plan="$work/plan.tsv"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --plan "$plan" --sadece big >/dev/null 2>&1
grep -q "$HOME/acik/buyuk.bin" "$plan" || fail "acik dosyası planda olmalı"
if grep -q "$HOME/korunan/buyuk.bin" "$plan"; then
    fail "geri alınan klasörün dosyası planda olmamalı"
fi
pass "geri alınan klasör silme önerisi dışında"

# --- 3) Uçtan uca: --geri-al iz satırı yazar --------------------------------
sess="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/20261224-000000"
mkdir -p "$sess" "$HOME/projeler"
hedef="$HOME/projeler/geri-donen.bin"
printf 'geri-donen-icerik\n%.0s' {1..50} >"$sess/kopya.bin"
python3 - "$HOME" "$sess/kopya.bin" "$hedef" "$sess/manifest.tsv" <<'PY'
import os, sys
home, quar, orig, manifest = sys.argv[1:5]
st = os.stat(quar)
hs = os.stat(home)
with open(manifest, "w", encoding="utf-8") as fh:
    fh.write("\t".join([
        orig, quar, str(st.st_size), str(st.st_mtime_ns), str(st.st_ctime_ns),
        str(st.st_dev), str(st.st_ino), str(hs.st_dev), str(hs.st_ino),
    ]) + "\n")
PY
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --geri-al "$sess" >/dev/null 2>&1
[[ -f $hedef ]] || fail "geri alma hedefi oluşmalı"
grep -q "geri-alindi" "$IZLER_FILE" || fail "iz dosyasında geri-alindi kaydı olmalı"
grep -q "projeler/geri-donen.bin" "$IZLER_FILE" || fail "iz kaydı özgün yolu içermeli"
pass "geri alma iz kaydı yazar"

echo "PASS: klasor-izleri fixture" >&2
