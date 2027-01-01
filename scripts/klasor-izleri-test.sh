#!/usr/bin/env bash
# Klasör izleri fixture testi: geri-alindi/silindi/haric olaylarının
# türetmesi (iki izlek: elle işaret / geri-alma koruması) ve uçtan uca
# kanıtlar:
#   1) birim türetme (son olay + izlek bağımsızlığı + ev kökü koruması),
#   2) geri alınan klasör silme önerisi taramasından dışlanır,
#   3) --geri-al koşumu klasor-izleri.tsv'ye geri-alindi satırı yazar,
#   4) glob karakterli dizin adı yalnızca kendisini dışlar,
#   5) budama etkin hariç durumunu korur (eski işaret kaybolmaz),
#   6) geri yüklenip sonra oturumu boşaltılan dosya korumayı düşürmez,
#   7) kısmi geri alma: başarılı kayıtlar izlenir, çıkış kodu korunur.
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

# Manifest yardımcısı: $1 çiftler dosyası (TAB ile ayrılmış özgün<TAB>karantina
# satırları), $2 manifest yolu.
manifest_yaz() {
    python3 - "$HOME" "$2" "$1" <<'PY'
import os, sys
home, manifest, pairs_path = sys.argv[1], sys.argv[2], sys.argv[3]
hs = os.stat(home)
rows = []
with open(pairs_path, encoding="utf-8") as fh:
    for line in fh:
        line = line.rstrip("\n")
        if not line:
            continue
        orig, quar = line.split("\t")
        st = os.stat(quar)
        rows.append("\t".join([
            orig, quar, str(st.st_size), str(st.st_mtime_ns), str(st.st_ctime_ns),
            str(st.st_dev), str(st.st_ino), str(hs.st_dev), str(hs.st_ino),
        ]))
with open(manifest, "w", encoding="utf-8") as fh:
    fh.write("".join(r + "\n" for r in rows))
PY
}

# --- 1) Türetme birimi: fonksiyonlar betikten olduğu gibi -------------------
fns="$work/fonksiyonlar.sh"
awk '/^iz_kaydi_yaz\(\) \{/,/^step_id_for_label\(\)/' "$script" | sed '$d' >"$fns"
grep -q "^iz_haric_dizinler()" "$fns" || fail "iz_haric_dizinler çıkarılamadı"
grep -q "^iz_sikistir()" "$fns" || fail "iz_sikistir çıkarılamadı"
# shellcheck disable=SC1090
source "$fns"

iz_kaydi_yaz geri-alindi "$HOME/korunan/a.bin" geri-alma
iz_kaydi_yaz silindi "$HOME/korunan/c.bin" kalici-silme
iz_kaydi_yaz geri-alindi "$HOME/korunan/d.bin" geri-alma
iz_kaydi_yaz haric "$HOME/elle" kullanici
iz_kaydi_yaz haric-kaldir "$HOME/elle" kullanici
iz_kaydi_yaz silindi "$HOME/acik/x.bin" kalici-silme
# Elle işaret, aynı dizindeki kalıcı silmeyle düşmemeli (ayrı izlek).
iz_kaydi_yaz haric "$HOME/manuel" kullanici
iz_kaydi_yaz silindi "$HOME/manuel/x.bin" kalici-silme
# haric-kaldir geri-alma korumasını da sıfırlar (kullanıcı açıkça kaldırır).
iz_kaydi_yaz geri-alindi "$HOME/gone/a.bin" geri-alma
iz_kaydi_yaz haric-kaldir "$HOME/gone" kullanici
# Ev kökündeki dosya olayı tüm evi gizlememeli.
iz_kaydi_yaz geri-alindi "$HOME/dogan.bin" geri-alma
# Geçersiz yollar yazılmamalı (göreli yol / sekme içeren yol).
iz_kaydi_yaz haric "goreli/yol" kullanici
iz_kaydi_yaz haric "$(printf '/tmp/a\tb')" kullanici

haric_liste=$(iz_haric_dizinler | LC_ALL=C sort)
beklenen=$(printf '%s\n%s\n' "$HOME/korunan" "$HOME/manuel" | LC_ALL=C sort)
[[ $haric_liste == "$beklenen" ]] ||
    fail "türetme korunan+manuel vermeli: [$haric_liste]"
pass "türetme: iki izlek bağımsız, ev kökü atlanır, son olay kazanır"

# --- 2) Uçtan uca: geri alınan klasör big önerisinde yok --------------------
mkdir -p "$HOME/korunan" "$HOME/acik"
printf 'korunan-icerik\n%.0s' {1..200} >"$HOME/korunan/buyuk.bin"   # ~3 KB
printf 'acik-icerik\n%.0s' {1..200} >"$HOME/acik/buyuk.bin"
rm -f "$IZLER_FILE"
iz_kaydi_yaz geri-alindi "$HOME/korunan/buyuk.bin" geri-alma

plan="$work/plan.tsv"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --plan "$plan" --sadece big >/dev/null 2>&1
grep -qF "$HOME/acik/buyuk.bin" "$plan" || fail "acik dosyası planda olmalı"
if grep -qF "$HOME/korunan/buyuk.bin" "$plan"; then
    fail "geri alınan klasörün dosyası planda olmamalı"
fi
pass "geri alınan klasör silme önerisi dışında"

# --- 3) Uçtan uca: --geri-al iz satırı yazar --------------------------------
sess="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/20261224-000000"
mkdir -p "$sess" "$HOME/projeler"
hedef="$HOME/projeler/geri-donen.bin"
printf 'geri-donen-icerik\n%.0s' {1..50} >"$sess/kopya.bin"
printf '%s\t%s\n' "$hedef" "$sess/kopya.bin" >"$work/ciftler.tsv"
manifest_yaz "$work/ciftler.tsv" "$sess/manifest.tsv"
rm -f "$IZLER_FILE"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --geri-al "$sess" >/dev/null 2>&1
[[ -f $hedef ]] || fail "geri alma hedefi oluşmalı"
grep -q "geri-alindi" "$IZLER_FILE" || fail "iz dosyasında geri-alindi kaydı olmalı"
grep -qF "projeler/geri-donen.bin" "$IZLER_FILE" || fail "iz kaydı özgün yolu içermeli"
pass "geri alma iz kaydı yazar"

# --- 4) Glob karakterli dizin yalnızca kendini dışlar ------------------------------
rm -f "$IZLER_FILE"
mkdir -p "$HOME/weird[1]" "$HOME/weird1"
printf 'x%.0s' {1..3000} >"$HOME/weird[1]/buyuk.bin"
printf 'x%.0s' {1..3000} >"$HOME/weird1/buyuk.bin"
iz_kaydi_yaz geri-alindi "$HOME/weird[1]/buyuk.bin" geri-alma
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    MIN_FILE_BYTES=1024 "$script" --plan "$plan" --sadece big >/dev/null 2>&1
grep -qF "$HOME/weird1/buyuk.bin" "$plan" || fail "weird1 dosyası planda olmalı"
if grep -qF "weird[1]/buyuk.bin" "$plan"; then
    fail "glob dizini öneri dışı kalmalı"
fi
pass "glob karakterli dizin desene dönüşmez"

# --- 5) Budama etkin hariç durumunu korur -----------------------------------
rm -f "$IZLER_FILE"
iz_kaydi_yaz haric "$HOME/eski" kullanici
uzun=$(printf 'x%.0s' {1..260})
for i in {1..300}; do
    iz_kaydi_yaz silindi "$HOME/tasma/$uzun-$i.bin" kalici-silme
done
haric_liste=$(iz_haric_dizinler)
[[ $haric_liste == "$HOME/eski" ]] ||
    fail "budama sonrası eski işaret korunmalı: [$haric_liste]"
satir=$(wc -l <"$IZLER_FILE")
(( satir < 300 )) || fail "budama satır sayısını azaltmalı: $satir"
perm=$(stat -c%a "$IZLER_FILE" 2>/dev/null || true)
[[ -z $perm || $perm == 600 ]] || fail "budanmış iz dosyası 0600 olmalı: $perm"
pass "budama: eski haric işareti toplu silme gürültüsünde kaybolmaz"

# --- 6) Geri yüklenip oturumu boşaltılan dosya korumayı düşürmez ------------
sess2="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/20261224-000001"
mkdir -p "$sess2" "$HOME/koruA" "$HOME/acikB"
printf 'a-icerik\n%.0s' {1..40} >"$sess2/qa.bin"
printf 'b-icerik\n%.0s' {1..40} >"$sess2/qb.bin"
{
    printf '%s\t%s\n' "$HOME/koruA/a.bin" "$sess2/qa.bin"
    printf '%s\t%s\n' "$HOME/acikB/b.bin" "$sess2/qb.bin"
} >"$work/ciftler2.tsv"
manifest_yaz "$work/ciftler2.tsv" "$sess2/manifest.tsv"
rm -f "$IZLER_FILE"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --geri-al "$sess2" >/dev/null 2>&1
[[ -f $HOME/koruA/a.bin && -f $HOME/acikB/b.bin ]] || fail "iki dosya da geri alınmalı"
# A'nın karantina kopyası geri konur (hâlâ çöpte sayılır); B'ninki yok.
cp -- "$HOME/koruA/a.bin" "$sess2/qa.bin"
env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    GUVENLI_TEMIZLIK_UI=1 "$script" --cop-kutusu-bosalt --evet >/dev/null 2>&1
haric_liste=$(iz_haric_dizinler | LC_ALL=C sort)
[[ $haric_liste == "$HOME/acikB" ]] ||
    fail "yalnızca geri yüklenmiş B korunmalı: [$haric_liste]"
pass "oturum boşaltma: geri yüklennen korunur, karantinadaki düşer"

# --- 7) Kısmi geri alma: başarılı kayıt izlenir, yardımcının kodu korunur ---
sess3="$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu/20261224-000002"
mkdir -p "$sess3" "$HOME/ok"
printf 'blok-dosya\n' >"$HOME/blok"   # B'nin üst dizini dosya: geri alma düşer
printf 'a2-icerik\n%.0s' {1..40} >"$sess3/qa2.bin"
printf 'b2-icerik\n%.0s' {1..40} >"$sess3/qb2.bin"
{
    printf '%s\t%s\n' "$HOME/ok/a.bin" "$sess3/qa2.bin"
    printf '%s\t%s\n' "$HOME/blok/yol.bin" "$sess3/qb2.bin"
} >"$work/ciftler3.tsv"
manifest_yaz "$work/ciftler3.tsv" "$sess3/manifest.tsv"
rm -f "$IZLER_FILE"
set +e
restore_out=$(env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    "$script" --geri-al "$sess3" 2>&1)
restore_rc=$?
set -e
[[ $restore_rc -eq 1 ]] || fail "kısmi geri almada çıkış kodu 1 olmalı: $restore_rc"
[[ $restore_out == *"Geri alındı: $HOME/ok/a.bin"* ]] ||
    fail "başarılı geri alma çıktısı görünmeli: $restore_out"
[[ -f $HOME/ok/a.bin ]] || fail "A geri alınmış olmalı"
grep -qF "geri-alindi" "$IZLER_FILE" || fail "kısmi geri almada iz kaydı olmalı"
grep -qF "$HOME/ok/a.bin" "$IZLER_FILE" || fail "A'nın iz kaydı olmalı"
pass "kısmi geri alma: iz + çıktı + kod korunur"

echo "PASS: klasor-izleri fixture" >&2
