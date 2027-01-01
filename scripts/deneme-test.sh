#!/usr/bin/env bash
# Deneme kaydı fixture testi (21.3): --apply koşusu, planın uygulama öncesi
# yazılı beklentisini (big/dup satır boyutları toplamı) ve gerçekleşen
# kazancı denemeler.tsv'ye yan yana yazar; hüküm düz karşılaştırmadır.
# Kanıtlar:
#   1) tam uygulama: beklenen == gerçekleşen -> "tuttu", makbuz satırı var,
#   2) eskimiş satır: gerçekleşen < beklenen -> "tutmadı",
#   3) aynı planın ikinci koşusu yeni kayıt yazmaz (koşu > 1 koruması),
#   4) satırsız plan kayıt yazmaz,
#   5) kesintili koşunun bekleyen kaydı sonraki koşuda "belirlenemiyor"a
#      çevrilir,
#   6) çöp modu gerçekleşeni boş bırakır (hüküm belirlenemiyor).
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
DENEMELER="$XDG_STATE_HOME/guvenli-temizlik/denemeler.tsv"

run_script() {
    env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
        MIN_FILE_BYTES=1024 "$script" "$@"
}

deneme_son() {
    # Son kaydın alanları: beklenen<TAB>gerceklesen<TAB>hukum
    tail -n 1 "$DENEMELER" 2>/dev/null | awk -F'\t' '{print $2 "\t" $3 "\t" $4}'
}

# --- 1) Tam uygulama ---------------------------------------------------------
mkdir -p "$HOME/a" "$HOME/b"
printf 'x%.0s' {1..3000} >"$HOME/a/big.bin"
printf 'x%.0s' {1..3000} >"$HOME/b/big.bin"
plan="$work/plan1.tsv"
run_script --plan "$plan" --sadece big >/dev/null 2>&1
run_script --apply "$plan" >"$work/apply1.out" 2>&1
[[ ! -e $HOME/a/big.bin && ! -e $HOME/b/big.bin ]] || fail "dosyalar silinmeli"
[[ -f $DENEMELER ]] || fail "denemeler.tsv oluşmalı"
son=$(deneme_son)
[[ $son == $'6000\t6000\ttuttu' ]] || fail "beklenen 6000/6000 tuttu olmalı: [$son]"
grep -qF "deneme: beklenen" "$work/apply1.out" || fail "makbuzda deneme satırı olmalı"
pass "tam uygulama: beklenen==gerçekleşen, hüküm tuttu"

# --- 2) Eskimiş satır ---------------------------------------------------------
mkdir -p "$HOME/c"
printf 'x%.0s' {1..3000} >"$HOME/c/iyi.bin"
printf 'x%.0s' {1..3000} >"$HOME/c/eski.bin"
plan2="$work/plan2.tsv"
run_script --plan "$plan2" --sadece big >/dev/null 2>&1
printf 'y' >>"$HOME/c/eski.bin"
run_script --apply "$plan2" >"$work/apply2.out" 2>&1
[[ ! -e $HOME/c/iyi.bin ]] || fail "iyi dosya silinmeli"
[[ -f $HOME/c/eski.bin ]] || fail "eskimiş dosya silinmemeli"
son=$(deneme_son)
[[ $son == $'6000\t3000\ttutmadı' ]] || fail "beklenen 6000/3000 tutmadı olmalı: [$son]"
pass "eskimiş satır: gerçekleşen eksik, hüküm tutmadı"

# --- 3) İkinci koşu kayıt yazmaz ---------------------------------------------
satir_once=$(wc -l <"$DENEMELER")
set +e
run_script --apply "$plan2" >/dev/null 2>&1
set -e
satir_sonra=$(wc -l <"$DENEMELER")
[[ $satir_once -eq 2 && $satir_sonra -eq 2 ]] ||
    fail "ikinci koşu kayıt yazmamalı: $satir_once -> $satir_sonra"
pass "devam koşusu deneme kaydı yazmaz"

# --- 4) Satırsız plan kayıt yazmaz -------------------------------------------
export HOME2="$work/ev2"
mkdir -p "$HOME2"
env HOME="$HOME2" XDG_STATE_HOME="$work/durum2" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --plan "$work/plan3.tsv" --sadece big >/dev/null 2>&1
env HOME="$HOME2" XDG_STATE_HOME="$work/durum2" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --apply "$work/plan3.tsv" >/dev/null 2>&1
[[ ! -e $work/durum2/guvenli-temizlik/denemeler.tsv ]] ||
    fail "satırsız plan deneme kaydı yazmamalı"
pass "satırsız plan kayıtsız"

# --- 5) Kesintili koşunun bekleyen kaydı -------------------------------------
# Koşu kayıt tamamlanmadan kesilirse bekleyen kayıt kalır; sonraki koşu onu
# gerçekleşeni ölçülememiş, hükmü belirlenemiyor olarak kesinleştirir.
DENEME_BEKLIYOR="$XDG_STATE_HOME/guvenli-temizlik/denemeler.tsv.bekleniyor"
printf '2026-01-01 09:00:00\t6000\n' >"$DENEME_BEKLIYOR"
set +e
run_script --apply "$plan2" >/dev/null 2>&1
set -e
[[ ! -e $DENEME_BEKLIYOR ]] || fail "bekleyen kayıt temizlenmedi"
grep -q $'\t6000\t\tbelirlenemiyor$' "$DENEMELER" ||
    fail "kesintili koşu belirlenemiyor olarak yazılmadı: $(tail -n 1 "$DENEMELER")"
pass "kesintili koşunun bekleyen kaydı belirsizleşir"

# --- 6) Çöp modu -------------------------------------------------------------
# Çöp kutusuna taşınan baytlar diskten kazanılmamıştır; deneme kaydı sürer
# ama gerçekleşen hücre boş, hüküm belirlenemiyor olur.
set +e
run_script --apply "$plan2" --cop-kutusu >/dev/null 2>&1
set -e
[[ ! -e $DENEME_BEKLIYOR ]] || fail "çöp koşusu bekleyen kayıt bıraktı"
son=$(deneme_son)
[[ $son == $'6000\t\tbelirlenemiyor' ]] ||
    fail "çöp modu gerçekleşeni boş bırakmalı: [$son]"

pass "çöp modu boş gerçekleşen ve belirsiz hüküm"
echo "PASS: deneme fixture" >&2
