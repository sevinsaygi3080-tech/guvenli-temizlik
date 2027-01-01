#!/usr/bin/env bash
# Çökme öncesi durum görüntüsü fixture testi: onceki_durum_* fonksiyonları
# ana betikten olduğu gibi çıkarılıp sahte durum dizinleriyle koşulur.
# Kanıtlar: görüntü plan + keşif geçmişi + envanter durumunu manifest ile
# kopyalar; eksik dosyalar atlanır; temizleme dizini komple kaldırır.
#
# Yalıtım: sahte XDG_STATE_HOME altında koşar; gerçek ev dizinine dokunmaz.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../" && pwd)"
script="$root/guvenli-temizlik.sh"

work="$(mktemp -d)"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*" >&2; }

# Fonksiyonları betikten olduğu gibi çıkar (docker fixture deseni).
fns="$work/fonksiyonlar.sh"
{
    awk '/^onceki_durum_dizini\(\) \{/,/^\}/' "$script"
    awk '/^onceki_durum_al\(\) \{/,/^\}/' "$script"
    awk '/^onceki_durum_temizle\(\) \{/,/^\}/' "$script"
} >"$fns"
grep -q "^onceki_durum_al()" "$fns" || fail "onceki_durum_al çıkarılamadı"
grep -q "^onceki_durum_temizle()" "$fns" || fail "onceki_durum_temizle çıkarılamadı"

export XDG_STATE_HOME="$work/durum"
ui_dir="$XDG_STATE_HOME/guvenli-temizlik-ui"
script_dir="$XDG_STATE_HOME/guvenli-temizlik"
mkdir -p "$ui_dir" "$script_dir"

printf 'plan-icerik\n' >"$ui_dir/plan.tsv"
printf 'kesif-icerik\n' >"$ui_dir/kesif-son.json"
printf 'envanter-icerik\n' >"$script_dir/envanter.tsv"

# shellcheck disable=SC1090
source "$fns"

onceki_durum_al "$ui_dir/plan.tsv"
snap="$(onceki_durum_dizini "$ui_dir/plan.tsv")"
[[ -d $snap ]] || fail "görüntü dizini oluşmadı: $snap"
[[ $(wc -l <"$snap/manifest.tsv") -eq 3 ]] ||
    fail "manifest 3 satır olmalı: $(cat "$snap/manifest.tsv")"
cmp -s "$ui_dir/plan.tsv" "$snap/plan.tsv" || fail "plan kopyası tutmuyor"
cmp -s "$ui_dir/kesif-son.json" "$snap/kesif-son.json" || fail "keşif kopyası tutmuyor"
cmp -s "$script_dir/envanter.tsv" "$snap/envanter.tsv" || fail "envanter kopyası tutmuyor"
grep -q "envanter.tsv" "$snap/manifest.tsv" || fail "manifest envanter hedefini içermeli"
pass "görüntü alma (plan + keşif + envanter, manifest ile)"

# Eksik kaynaklar atlanır, hata vermez.
rm -f "$ui_dir/kesif-son.json"
onceki_durum_al "$ui_dir/plan.tsv"
[[ ! -e $snap/kesif-son.json ]] || fail "eksik keşif görüntüsü oluşmamalı"
[[ -e $snap/plan.tsv ]] || fail "plan görüntüsü yeniden alınmalı"
pass "eksik kaynak atlama"

onceki_durum_temizle "$ui_dir/plan.tsv"
[[ ! -e $snap ]] || fail "temizleme dizini kaldırmalı"
pass "görüntü temizleme"

echo "PASS: onceki-durum fixture" >&2
