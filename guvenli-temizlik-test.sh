#!/usr/bin/env bash
set -Eeuo pipefail

# Üçlü eşleşme testi: --dry-run, gerçek mod (stub home_files, exit=124 → home_files
# döndürür exit=2) ve yeniden doğrulama. Üç çıktının birebir aynı olmasını bekler.
#
# Neyin bozulacağını söyleyen kısa not:
#  - Test, üç ekran çıktısının birebir eşleşmesini kılar; başlık/prompt
#    eklenirse fark yaratır ve FAIL yapar.
#  - Ayrıca hiçbir çıktı boş olamaz ve beklenen bölüm başlıkları bulunmalıdır:
#    boş çıktı ile boş çıktı "birebir aynı" olur ve test yanlış PASS verirdi.
#  - Test, tek bir geçici HOME/XDG_STATE_HOME altında çalıştırılır; gerçek
#    ev dizinini dokunmaz; stub home_files gerçek find'ı değiştirmez.
#
# Test tasarımı:
#  - Senaryo 1: --dry-run + stub (exit 124 → home_files exit 2)
#  - Senaryo 2: Gerçek mod + stub (exit 124), stdin kapatılmış (confirm başarısız)
#  - Senaryo 3: --dry-run + stub (exit 124) — Senaryo 1 ile aynı, idempotentlik kontrolü
#
# Beklenen eşleşme:
#  - Senaryo 1 ve 3 tamamen aynı çıktı üretir (idempotentlik)
#  - Senaryo 1 ve 2'de adım 8 ve 9 (timeout etkilenmiş adımlar) aynı çıktı üretir
#  - Adım 1-7, Senaryo 1 ve 2'de farklıdır (dry-run vs gerçek mod) — bu fark
#    beklenir ve test tarafından kontrol edilmez
#
# Test, şu durumlarda FAIL yapar:
#  - Çıktılardan biri boşsa ya da beklenen bölüm başlıkları eksikse (betik hiç
#    çalışmamış olabilir)
#  - Senaryo 1 ve 3 çıktıları farklıysa (idempotentlik bozulmuş)
#  - Senaryo 1 ve 2'de adım 14/15 çıktıları farklıysa (timeout yönetimi bozulmuş)

# Sınanan betiğin yolu: sed ile değiştirilmemiş asıl kopya, sinyal testinde
# (tarama stub'ı kullanılmadan) doğrudan çalıştırılır.
SRC_DIR=$(cd "$(dirname "$0")" && pwd)
SRC="$SRC_DIR/guvenli-temizlik.sh"
SAFE_DELETE="$SRC_DIR/guvenli-temizlik-safe-delete.py"

# --- ShellCheck denetimi -----------------------------------------------------
# Üç betik statik olarak denetlenir; shellcheck hata ya da uyarı bildirirse test
# başarısız olur. -S warning: SC2xxx notları (ör. gereksiz $) kapsam dışıdır.
# Araç kurulu değilse denetim atlanır ve bu sessizce yutulmaz: çıktıda "SKIP"
# satırı görünür, testin geri kalanı yine çalışır.
# GUVENLI_TEMIZLIK_SHELLCHECK_ZORUNLU=1 ise araç yokluğu da başarısızdır (CI).
if command -v shellcheck >/dev/null 2>&1; then
    if ! shellcheck -S warning "$SRC" "$SRC_DIR/guvenli-temizlik-test.sh" \
        "$SRC_DIR/guvenli-temizlik-docker-test.sh"; then
        echo "FAIL: shellcheck hata/uyarı buldu" >&2
        exit 1
    fi
    echo "PASS: shellcheck hata/uyarı bulmadı (sürüm $(shellcheck --version | awk '/^version:/ { print $2 }'))" >&2
elif [[ ${GUVENLI_TEMIZLIK_SHELLCHECK_ZORUNLU:-0} == 1 ]]; then
    echo "FAIL: shellcheck kurulu değil ama GUVENLI_TEMIZLIK_SHELLCHECK_ZORUNLU=1 (kurulum: https://www.shellcheck.net)" >&2
    exit 1
else
    echo "SKIP: shellcheck kurulu değil, statik denetim atlandı (kurulum: https://www.shellcheck.net)" >&2
fi

TEST_HOME="$(mktemp -d)"
TEST_STATE="$TEST_HOME/.local/state"
mkdir -p "$TEST_STATE/guvenli-temizlik"

# Stub home_files: testler SCAN_STUB_STATUS ve SCAN_STUB_OUTPUT ile sonucu ayarlar.
cat > "$TEST_HOME/stub-home-files" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s' "${SCAN_STUB_OUTPUT:-}"
exit "${SCAN_STUB_STATUS:-124}"
STUBEOF
chmod +x "$TEST_HOME/stub-home-files"

# Stub docker + df: bu iki komut canlı sistem ölçümü yapar ve iki çalıştırma
# arasında değişebilir (ör. çalışan bir konteynerin yazılabilir katmanı büyür,
# kök dosya sisteminin dolu miktarı artar). Karşılaştırma bayt-bayt olduğu için
# sabit çıktı veren stub'lar kullanılır; aksi hâlde test aralıklı FAIL verir.
# Testin amacı dry-run/gerçek mod eşleşmesi ve timeout yönetimidir, docker ya da
# df ayrıştırması burada sınanmaz.
mkdir -p "$TEST_HOME/stub-bin"
cat > "$TEST_HOME/stub-bin/docker" <<'STUBEOF'
#!/usr/bin/env bash
exit 0
STUBEOF
cat > "$TEST_HOME/stub-bin/df" <<'STUBEOF'
#!/usr/bin/env bash
printf 'Dosya sistemi  Boyut  Dolu   Boş Kullanım%% Bağlanılan yer\n'
printf '/dev/stub        100G   50G   50G       50%% /\n'
STUBEOF
cat > "$TEST_HOME/stub-bin/du" <<'STUBEOF'
#!/bin/sh
for a in "$@"; do
    case "$a" in
        *apt/archives*) printf '12345678\t%s\n' "$a"; exit 0 ;;
    esac
done
exec /usr/bin/du "$@"
STUBEOF
chmod +x "$TEST_HOME/stub-bin/docker" "$TEST_HOME/stub-bin/df" "$TEST_HOME/stub-bin/du"
export PATH="$TEST_HOME/stub-bin:$PATH"

# Gerçek mod etkileşimli bir uçbirim (TTY) ister: stdin bir uçbirim değilse betik
# erken hata verir. Bu yüzden gerçek mod senaryoları bir PTY içinde (script)
# çalıştırılır. PTY satır sonlarını \r\n yapar; karşılaştırmalar için \r silinir.
# $1: çıktı dosyası, $2: stdin'e verilecek metin (boşsa her soruya "hayır"),
# $3...: komut.
# Not: stdin'i kapalı bırakmak PTY'de güvenilir bir EOF üretmiyor (ilk okumadan
# sonra bloke olabiliyor); bu yüzden onay istemlerine açıkça "h" yanıtı verilir.
run_real() {
    local out=$1 input=${2:-}
    shift 2
    if [[ -z $input ]]; then
        input=$(printf 'h\n%.0s' {1..40})
    fi
    # Girdi, PTY ayarı tamamlandıktan sonra verilir: erken gelen girdi arabellek
    # temizliğinde kaybolup betiği EOF ile baş başa bırakabilir (CI'da görüldü).
    # Komut, PTY'ye tek bir kabuk satırı olarak verilir; argümanlar boşluk
    # içerebildiği için (ör. geçici dizin yolu) %q ile tırnaklanır.
    local cmd
    printf -v cmd '%q ' "$@"
    { sleep 0.3; printf '%s\n' "$input" || true; } | script -q -e -c "$cmd" /dev/null | tr -d '\r' >"$out"
}

# Kopya ve değiştir: home_files içindeki timeout find çağrısını stub-home-files çağrısına dönüştür
cp "$SRC" "$TEST_HOME/guvenli-temizlik.sh"
cp "$SAFE_DELETE" "$TEST_HOME/guvenli-temizlik-safe-delete.py"
sed -i "s|timeout \"\$SCAN_TIMEOUT\" find|\"$TEST_HOME/stub-home-files\"|g" "$TEST_HOME/guvenli-temizlik.sh"

# Test çıktısını üç dosyaya ayır; cleanup ile temizlenecek
OUT1=$(mktemp)
OUT2=$(mktemp)
OUT3=$(mktemp)
trap 'rm -f "$OUT1" "$OUT2" "$OUT3"; rm -rf "$TEST_HOME" "${REAL_HOME:-}" "${REAL_OUT:-}"' EXIT
REAL_HOME=""
REAL_OUT=""

export HOME="$TEST_HOME"
export XDG_STATE_HOME="$TEST_STATE"

echo "Testing three-way equivalence..." >&2

# Senaryo 1: --dry-run + stub (exit 124)
echo "Senaryo 1: --dry-run + stub" >&2
"$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$OUT1" 2>&1 || true

# Senaryo 2: Gerçek mod + stub (exit 124), stdin kapatılmış
# Gerçek modda, stdin kapalı olduğunda confirm başarısız olur (okuma hatası),
# adımlar atlanır ("Atladı."). Ancak adımlar 14-15, stub nedeniyle timeout
# mesajlarını üretir ve confirm çağrılmaz (grup yok).
echo "Senaryo 2: Gerçek mod + stub, stdin=null (PTY)" >&2
run_real "$OUT2" "" "$TEST_HOME/guvenli-temizlik.sh" || true

# Senaryo 3: --dry-run + stub (exit 124) — Senaryo 1 ile aynı, idempotentlik kontrolü
echo "Senaryo 3: --dry-run + stub (tekrar)" >&2
"$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$OUT3" 2>&1 || true

# Senaryo 4: dosya sınırı (SCAN_MAX_FILES) — stub 3 satır basar, sınır 2:
# tarama kısmi (rc=4) sayılır ve dup adımı sınır mesajıyla atlanır.
echo "Senaryo 4: --dry-run + stub + SCAN_MAX_FILES=2" >&2
OUT4=$(mktemp)
SCAN_MAX_FILES=2 SCAN_STUB_STATUS=0 \
    SCAN_STUB_OUTPUT=$(printf '20000000\t1700000000\t%s/a.bin\n20000000\t1700000000\t%s/b.bin\n20000000\t1700000000\t%s/c.bin\n' "$TEST_HOME" "$TEST_HOME" "$TEST_HOME") \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$OUT4" 2>&1 || true
if ! grep -Fq "dosya sınırına ulaştı (SCAN_MAX_FILES=2)" "$OUT4"; then
    echo "FAIL: SCAN_MAX_FILES sınırı dup adımında bildirilmedi" >&2
    cat "$OUT4" >&2
    exit 1
fi
echo "PASS: SCAN_MAX_FILES sınırı taramayı kısmi sayıp adımı atlıyor" >&2
rm -f "$OUT4"

# Kontrol 0: çıktılar boş olamaz ve beklenen bölümleri içermelidir.
# Boş çıktı ile boş çıktı birebir aynı olacağı için, bu kontrol olmadan betik
# hiç çalışmasa bile aşağıdaki eşleşmeler PASS verirdi.
require_sections() {
    local file=$1 missing=0 heading
    shift
    for heading in "$@"; do
        if ! grep -Fxq "$heading" "$file"; then
            echo "FAIL: beklenen bölüm yok: '$heading' ($file)" >&2
            missing=1
        fi
    done
    return $missing
}

require_text() {
    local file=$1 text=$2
    if grep -Fq -- "$text" "$file"; then
        return 0
    fi
    echo "FAIL: beklenen metin yok: '$text' ($file)" >&2
    echo "--- dosya başlangıcı:" >&2
    sed -n '1,40p' "$file" >&2
    return 1
}

for out in "$OUT1" "$OUT2" "$OUT3"; do
    if [[ ! -s $out ]]; then
        echo "FAIL: çıktı boş: $out (senaryo hiç çalışmamış olabilir)" >&2
        exit 1
    fi
done

require_sections "$OUT1" "1. APT ÖNBELLEĞİ" "5. DOCKER" \
    "14. BİREBİR AYNI DOSYALAR" "15. BÜYÜK DOSYALAR" "KURU ÇALIŞTIRMA ÖZETİ" \
    || exit 1
require_sections "$OUT3" "1. APT ÖNBELLEĞİ" "14. BİREBİR AYNI DOSYALAR" \
    "KURU ÇALIŞTIRMA ÖZETİ" \
    || exit 1
require_sections "$OUT2" "1. APT ÖNBELLEĞİ" "15. BÜYÜK DOSYALAR" "TEMİZLİK SONRASI" \
    || exit 1
# Kontrol: 0 B ölçülen adımlar onay sormadan atlanmalı. TEST_HOME'da pip/uv
# önbelleği ve __pycache__ yok; bu iki ölçüm deterministik olarak 0 döner.
require_text "$OUT2" "Temizlenecek bir şey yok (0 B); sorulmadı." || exit 1
require_text "$OUT2" "atlandı (temizlenecek bir şey yok)" || exit 1
echo "PASS: 0 B adımlar onay sormadan atlandı" >&2
echo "PASS: üç çıktı da dolu ve beklenen bölümleri içeriyor" >&2

# Kontrol 1: Senaryo 1 ve 3 tamamen aynı olmalı (idempotentlik)
if ! diff -u "$OUT1" "$OUT3" >/dev/null 2>&1; then
    echo "FAIL: Senaryo 1 ve 3 idempotent değil" >&2
    echo "--- 1 vs 3 ---" >&2
    diff -u "$OUT1" "$OUT3" >&2 || true
    exit 1
fi
echo "PASS: Senaryo 1 ve 3 idempotent (birebir aynı)" >&2

# Kontrol 2: Senaryo 1 ve 2'de adımlar 14-15 aynı olmalı (timeout yönetimi)
# 14. ve 15. adımları çıkar: "14. BİREBİR AYNI DOSYALAR" başlığından
# bir sonraki section başlığına (KURU ÇALIŞTIRMA ÖZETİ veya TEMİZLİK SONRASI) kadar
extract_8_9() {
    local file=$1
    awk '
        /^14\. BİREBİR AYNI DOSYALAR$/ { in_section=1 }
        in_section && (/^KURU ÇALIŞTIRMA ÖZETİ$/ || /^TEMİZLİK SONRASI$/) { exit }
        in_section { print }
    ' "$file"
}

STEP8_9_1=$(extract_8_9 "$OUT1") || { echo "FAIL: 14/15 çıkarım hatası (senaryo 1)" >&2; exit 1; }
STEP8_9_2=$(extract_8_9 "$OUT2") || { echo "FAIL: 14/15 çıkarım hatası (senaryo 2)" >&2; exit 1; }

if diff -u <(printf '%s' "$STEP8_9_1") <(printf '%s' "$STEP8_9_2") >/dev/null 2>&1; then
    echo "PASS: Senaryo 1 ve 2'de adımlar 14-15 aynı (timeout yönetimi eşleşiyor)" >&2
else
    echo "FAIL: Senaryo 1 ve 2'de adımlar 14-15 farklı" >&2
    echo "--- Senaryo 1, adımlar 14-15 ---" >&2
    printf '%s\n' "$STEP8_9_1" >&2
    echo "--- Senaryo 2, adımlar 14-15 ---" >&2
    printf '%s\n' "$STEP8_9_2" >&2
    exit 1
fi

# Başarılı boş tarama, zaman aşımı ve kısmi çıktıyla başarısız tarama farklı
# raporlanmalı; zaman aşımı/hata halinde kısmi yollar hiçbir zaman işlenmemeli.
EMPTY_SCAN_OUT="$TEST_HOME/empty-scan.out"
LC_ALL=C env SCAN_STUB_STATUS=0 SCAN_STUB_OUTPUT="" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$EMPTY_SCAN_OUT" 2>&1 || true
require_text "$EMPTY_SCAN_OUT" "Tarama durumu: tamamlandı." || exit 1
require_text "$EMPTY_SCAN_OUT" "10.5 MB ve üzeri dosya bulunamadı." || exit 1
require_text "$EMPTY_SCAN_OUT" "Boyut eşiği: en az 10.5 MB" || exit 1
echo "PASS: başarılı boş tarama tamamlandı olarak raporlanıyor" >&2

PARTIAL_SCAN_PATH="$TEST_HOME/partial-scan.bin"
PARTIAL_SCAN_ROW=$'20000000\t1\t'"$PARTIAL_SCAN_PATH"$'\n'
TIMEOUT_SCAN_OUT="$TEST_HOME/timeout-scan.out"
LC_ALL=C env SCAN_STUB_STATUS=124 SCAN_STUB_OUTPUT="$PARTIAL_SCAN_ROW" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$TIMEOUT_SCAN_OUT" 2>&1 || true
require_text "$TIMEOUT_SCAN_OUT" "zaman aşımı; sonuçlar kısmi olabilir" || exit 1
require_text "$TIMEOUT_SCAN_OUT" "Tarama 60 saniyede tamamlanmadı; liste gösterilmedi." || exit 1
if grep -Fq "$PARTIAL_SCAN_PATH" "$TIMEOUT_SCAN_OUT"; then
    echo "FAIL: timeout partial output was treated as a complete result" >&2
    exit 1
fi

FAILED_SCAN_OUT="$TEST_HOME/failed-scan.out"
LC_ALL=C env SCAN_STUB_STATUS=7 SCAN_STUB_OUTPUT="$PARTIAL_SCAN_ROW" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$FAILED_SCAN_OUT" 2>&1 || true
require_text "$FAILED_SCAN_OUT" "tarama başarısız; sonuçlar kısmi olabilir" || exit 1
require_text "$FAILED_SCAN_OUT" "Ev dizini taraması başarısız oldu; eksik sonuçlarla dosyalar listelenmedi." || exit 1
if grep -Fq "$PARTIAL_SCAN_PATH" "$FAILED_SCAN_OUT"; then
    echo "FAIL: failed partial output was treated as a complete result" >&2
    exit 1
fi
echo "PASS: timeout and nonzero partial scans are distinguished and not processed" >&2

# Kontrol: --kategori yalnızca seçilen dup/big dosya kategorisini listeler;
# --dup-kategori takma adı aynı davranışı verir.
CAT_PDF="$TEST_HOME/category-belge.pdf"
CAT_JPG="$TEST_HOME/category-gorsel.jpg"
CAT_ROWS=$(printf '20971520\t1\t%s\n20971520\t1\t%s\n' "$CAT_PDF" "$CAT_JPG")
CAT_DOC_OUT="$TEST_HOME/category-doc.out"
LC_ALL=C env SCAN_STUB_STATUS=0 SCAN_STUB_OUTPUT="$CAT_ROWS" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big --kategori belgeler >"$CAT_DOC_OUT" 2>&1 || true
require_text "$CAT_DOC_OUT" "$CAT_PDF" || exit 1
if grep -Fq "$CAT_JPG" "$CAT_DOC_OUT"; then
    echo "FAIL: --kategori belgeler görsel dosyayı da listeledi" >&2
    exit 1
fi
CAT_IMG_OUT="$TEST_HOME/category-img.out"
LC_ALL=C env SCAN_STUB_STATUS=0 SCAN_STUB_OUTPUT="$CAT_ROWS" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big --dup-kategori gorseller >"$CAT_IMG_OUT" 2>&1 || true
require_text "$CAT_IMG_OUT" "$CAT_JPG" || exit 1
if grep -Fq "$CAT_PDF" "$CAT_IMG_OUT"; then
    echo "FAIL: --dup-kategori gorseller belge dosyasını da listeledi" >&2
    exit 1
fi
echo "PASS: --kategori ve --dup-kategori dosya kategorisi filtresi" >&2

# Gerçek silme adımları, tarama veya seçim isteminden önce Python 3 ve yardımcının
# varlığını doğrulamalı; eksiklikte dosyalar yerinde kalmalı ve hata yol gösterici olmalı.
PREFLIGHT_HOME="$TEST_HOME/preflight-home"
PREFLIGHT_STATE="$TEST_HOME/preflight-state"
MISSING_HELPER_DIR="$TEST_HOME/missing-helper"
mkdir -p "$PREFLIGHT_HOME" "$PREFLIGHT_STATE" "$MISSING_HELPER_DIR"
printf 'same' > "$PREFLIGHT_HOME/keep.bin"
printf 'same' > "$PREFLIGHT_HOME/duplicate.bin"
printf 'large' > "$PREFLIGHT_HOME/large.bin"
cp "$SRC" "$MISSING_HELPER_DIR/guvenli-temizlik.sh"

for step in dup big; do
    PREFLIGHT_OUT="$TEST_HOME/missing-helper-$step.out"
    run_real "$PREFLIGHT_OUT" "" env HOME="$PREFLIGHT_HOME" \
        XDG_STATE_HOME="$PREFLIGHT_STATE" MIN_FILE_BYTES=1 \
        "$MISSING_HELPER_DIR/guvenli-temizlik.sh" --sadece "$step" || true
    require_text "$PREFLIGHT_OUT" "Güvenli silme yardımcısı bulunamadı veya okunamıyor" || exit 1
    require_text "$PREFLIGHT_OUT" "dosyasını guvenli-temizlik.sh ile aynı dizine koy" || exit 1
    if grep -Fq "Silmek için numara" "$PREFLIGHT_OUT" || grep -Fq "Bu gruptaki" "$PREFLIGHT_OUT"; then
        echo "FAIL: $step deletion prompt appeared without its helper" >&2
        exit 1
    fi
    if [[ ! -f $PREFLIGHT_HOME/keep.bin || ! -f $PREFLIGHT_HOME/duplicate.bin || ! -f $PREFLIGHT_HOME/large.bin ]]; then
        echo "FAIL: $step preflight deleted a file without the helper" >&2
        exit 1
    fi
done

NO_PYTHON_BIN="$TEST_HOME/no-python-bin"
mkdir -p "$NO_PYTHON_BIN"
cat > "$NO_PYTHON_BIN/python3" <<'STUBEOF'
#!/usr/bin/env bash
exit 127
STUBEOF
chmod +x "$NO_PYTHON_BIN/python3"
NO_PYTHON_OUT="$TEST_HOME/no-python.out"
PATH="$NO_PYTHON_BIN:$PATH" run_real "$NO_PYTHON_OUT" "" env HOME="$PREFLIGHT_HOME" \
    XDG_STATE_HOME="$PREFLIGHT_STATE" MIN_FILE_BYTES=1 \
    "$SRC" --sadece big || true
require_text "$NO_PYTHON_OUT" "çalışır durumda Python 3 gerekli" || exit 1
if grep -Fq "Silmek için numara" "$NO_PYTHON_OUT"; then
    echo "FAIL: big deletion prompt appeared without a working Python 3" >&2
    exit 1
fi
if [[ ! -f $PREFLIGHT_HOME/large.bin ]]; then
    echo "FAIL: Python preflight deleted a file" >&2
    exit 1
fi
echo "PASS: missing helper/Python failures are actionable before deletion" >&2

# Kontrol: pahalı ölçüm (ev dizini taraması) onaydan ÖNCE çalışmamalı.
# pycache adımı "--pahalı" olarak işaretli; gerçek modda stdin kapalıyken (onay
# yok) __pycache__ taraması yapılmamalı, dry-run'da ise yapılmalı. İkinci koşu,
# kontrolün kendisinin boş olmadığını (stub'ın gerçekten görüldüğünü) kanıtlar.
FIND_STUB="$(mktemp -d)"
cat > "$FIND_STUB/find" <<'STUBEOF'
#!/usr/bin/env bash
if [[ -n ${FIND_LOG:-} ]]; then
    printf '%s\n' "$*" >> "$FIND_LOG"
fi
exit 0
STUBEOF
chmod +x "$FIND_STUB/find"

FIND_LOG_REAL="$TEST_HOME/find-real.log"
: > "$FIND_LOG_REAL"
PATH="$FIND_STUB:$PATH" FIND_LOG="$FIND_LOG_REAL" \
    run_real "$TEST_HOME/find-real.out" "" "$TEST_HOME/guvenli-temizlik.sh" || true

FIND_LOG_DRY="$TEST_HOME/find-dry.log"
: > "$FIND_LOG_DRY"
PATH="$FIND_STUB:$PATH" FIND_LOG="$FIND_LOG_DRY" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run >/dev/null 2>&1 || true
rm -rf "$FIND_STUB"

if grep -q '__pycache__' "$FIND_LOG_REAL" 2>/dev/null; then
    echo "FAIL: reddedilen pycache adımında ev dizini taraması yapıldı" >&2
    exit 1
fi
if ! grep -q '__pycache__' "$FIND_LOG_DRY" 2>/dev/null; then
    echo "FAIL: dry-run'da pycache ölçümü hiç yapılmadı (stub etkisiz, kontrol boş)" >&2
    exit 1
fi
echo "PASS: pahalı pycache taraması onaydan önce çalışmıyor" >&2

# Kontrol: --sadece/--atla seçimi ve geçersiz ad denetimi.
SEL_OUT="$TEST_HOME/sel.out"
SKIP_OUT="$TEST_HOME/skip.out"
SEL_REAL="$TEST_HOME/sel-real.out"
BAD_OUT="$TEST_HOME/bad.out"

"$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece apt >"$SEL_OUT" 2>&1 || true
"$TEST_HOME/guvenli-temizlik.sh" --dry-run --atla docker,pip >"$SKIP_OUT" 2>&1 || true
# Gerçek mod, stdin kapalı: yalnızca pycache sorulur, tek "Atlandı." çıkmalı.
# PTY'de onay istemi satır sonu içermez; bu yüzden "Atlandı." satır sonunda aranır.
run_real "$SEL_REAL" "" "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache || true

require_text "$SEL_OUT" "1. APT ÖNBELLEĞİ" || exit 1
require_text "$SEL_OUT" "seçilmedi" || exit 1
for heading in "2. ESKİ SİSTEM GÜNLÜKLERİ" "5. DOCKER" \
    "6. PYTHON PAKET ÖNBELLEKLERİ" "14. BİREBİR AYNI DOSYALAR" "15. BÜYÜK DOSYALAR"; do
    if grep -Fxq "$heading" "$SEL_OUT"; then
        echo "FAIL: --sadece apt iken seçilmeyen adım çalıştı: $heading" >&2
        exit 1
    fi
done

if grep -Fxq "5. DOCKER" "$SKIP_OUT" || grep -Fxq "6. PYTHON PAKET ÖNBELLEKLERİ" "$SKIP_OUT"; then
    echo "FAIL: --atla docker,pip ile atlanan adım çalıştı" >&2
    exit 1
fi
require_text "$SKIP_OUT" "1. APT ÖNBELLEĞİ" || exit 1
require_text "$SKIP_OUT" "seçilmedi" || exit 1

if grep -Fxq "1. APT ÖNBELLEĞİ" "$SEL_REAL"; then
    echo "FAIL: --sadece pycache iken APT adımı çalıştı" >&2
    exit 1
fi
SEL_REAL_ASKED=$(grep -c 'Atlandı\.$' "$SEL_REAL" || true)
if [[ $SEL_REAL_ASKED -ne 1 ]]; then
    echo "FAIL: --sadece pycache iken tek soru beklenirdi (bulunan: $SEL_REAL_ASKED)" >&2
    exit 1
fi

if "$TEST_HOME/guvenli-temizlik.sh" --sadece yok >"$BAD_OUT" 2>&1; then
    echo "FAIL: geçersiz adım adı kabul edildi" >&2
    exit 1
fi
require_text "$BAD_OUT" "Geçersiz adım adı: yok" || exit 1
require_text "$BAD_OUT" "pycache" || exit 1
echo "PASS: --sadece/--atla seçimi ve geçersiz ad denetimi" >&2

# Kontrol: üst dizin adı satır sonu içeren __pycache__, satır tabanlı
# listede bölünür; ilk parça (HOME altında) silinmemeli, gerçek
# __pycache__ silinmeli. Fixture bu yüzden ayrı HOME altında kurulur.
PYC_NL_HOME="$TEST_HOME/pyc-newline-home"
PYC_NL_OUT="$TEST_HOME/pyc-newline.out"
mkdir -p "$PYC_NL_HOME/prefix" "$PYC_NL_HOME/.config" "$PYC_NL_HOME/.local/state" \
    "$PYC_NL_HOME/$(printf 'prefix\nevil')/__pycache__"
printf 'keep-me\n' > "$PYC_NL_HOME/prefix/keep.txt"
printf 'x\n' > "$PYC_NL_HOME/$(printf 'prefix\nevil')/__pycache__/x.pyc"
run_real "$PYC_NL_OUT" "e" \
    env HOME="$PYC_NL_HOME" XDG_CONFIG_HOME="$PYC_NL_HOME/.config" \
    XDG_STATE_HOME="$PYC_NL_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache || true
if [[ ! -f $PYC_NL_HOME/prefix/keep.txt ]]; then
    echo "FAIL: satır sonu içeren üst dizin yanlışlıkla silindi (prefix/keep.txt yok)" >&2
    exit 1
fi
if [[ -e $PYC_NL_HOME/$(printf 'prefix\nevil')/__pycache__ ]]; then
    echo "FAIL: satır sonu içeren üst dizindeki __pycache__ silinmedi" >&2
    exit 1
fi
echo "PASS: satır sonu içeren yolda __pycache__ güvenliği" >&2
rm -rf "$PYC_NL_HOME"

# Kontrol: gerçek temizlik adımı Makbuz satırı basar ve önce/sonra baytları
# günlüğe işler (plan makbuzuyla aynı kanıt zinciri).
PYC_RC_HOME="$TEST_HOME/pyc-receipt-home"
PYC_RC_OUT="$TEST_HOME/pyc-receipt.out"
mkdir -p "$PYC_RC_HOME/proj/__pycache__" "$PYC_RC_HOME/.config" "$PYC_RC_HOME/.local/state"
printf 'xxxxxx\n' > "$PYC_RC_HOME/proj/__pycache__/a.pyc"
run_real "$PYC_RC_OUT" "e" \
    env HOME="$PYC_RC_HOME" XDG_CONFIG_HOME="$PYC_RC_HOME/.config" \
    XDG_STATE_HOME="$PYC_RC_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache || true
if [[ -e $PYC_RC_HOME/proj/__pycache__ ]]; then
    echo "FAIL: makbuz fixture'ında __pycache__ silinmedi" >&2
    exit 1
fi
require_text "$PYC_RC_OUT" "Makbuz: önce " || exit 1
require_text "$PYC_RC_OUT" ", sonra " || exit 1
require_text "$PYC_RC_HOME/.local/state/guvenli-temizlik/temizlik.log" "önce " || exit 1
# Konsolide blok: stdout'ta tek blok ve adım özet satırları; günlükte tek yazış.
require_text "$PYC_RC_OUT" "=== Silme makbuzu ===" || exit 1
require_text "$PYC_RC_OUT" "Makbuz özeti:" || exit 1
require_text "$PYC_RC_OUT" "=== Silme makbuzu sonu ===" || exit 1
require_text "$PYC_RC_HOME/.local/state/guvenli-temizlik/temizlik.log" "=== Silme makbuzu ===" || exit 1
if [[ $(grep -c '=== Silme makbuzu ===' "$PYC_RC_HOME/.local/state/guvenli-temizlik/temizlik.log") != 1 ]]; then
    echo "FAIL: günlükte silme makbuzu bloğu tek olmalı" >&2
    exit 1
fi
echo "PASS: temizlik adımı makbuzu (önce/sonra + günlük)" >&2
rm -rf "$PYC_RC_HOME"

# Kontrol: adım günlüğü (islem-gunlugu-adimlar.tsv) her gerçek koşumda STEP_TABLE
# kimliğiyle terminal olay yazar; GUI adım kartları bunu okur. Dry-run yazmamalı.
JG_HOME="$TEST_HOME/journal-home"
JG_OUT="$TEST_HOME/journal.out"
JG_FILE="$JG_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
mkdir -p "$JG_HOME/proj/__pycache__" "$JG_HOME/.config" "$JG_HOME/.local/state"
printf 'xxxxxx\n' > "$JG_HOME/proj/__pycache__/a.pyc"
# Dry-run hiçbir kayıt yazmamalı.
"$TEST_HOME/guvenli-temizlik.sh" --sadece pycache --dry-run </dev/null >"$JG_OUT" 2>&1 || true
if [[ -e $JG_FILE ]]; then
    echo "FAIL: dry-run adım günlüğüne kayıt yazdı" >&2
    exit 1
fi
# Evet: basladi + bitti (kazanç ayrıntısıyla) adım kimliğiyle yazılmalı.
run_real "$JG_OUT" "e" \
    env HOME="$JG_HOME" XDG_CONFIG_HOME="$JG_HOME/.config" \
    XDG_STATE_HOME="$JG_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache || true
if [[ ! -r $JG_FILE ]]; then
    echo "FAIL: adım günlüğü oluşmadı (JG_FILE yok)" >&2
    exit 1
fi
grep -Eq $'^basladi\tpycache\t[0-9]{4}-' "$JG_FILE" || { echo "FAIL: basladi kaydı yok" >&2; cat "$JG_FILE" >&2; exit 1; }
grep -Eq $'^bitti\tpycache\t[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\tG6:' "$JG_FILE" || { echo "FAIL: bitti kaydı (kazanç) yok" >&2; exit 1; }
# Hayır: kodlu ayrıntı (G3) kaydı gelmeli. Denetim yalnız bu koşunun
# eklediği satırlara bakar; önceki koşunun kaydı sınamayı karşılayamaz.
JG_ONCE=$(wc -l <"$JG_FILE")
mkdir -p "$JG_HOME/proj/__pycache__"
printf 'yyyyyy\n' > "$JG_HOME/proj/__pycache__/b.pyc"
run_real "$JG_OUT" "h" \
    env HOME="$JG_HOME" XDG_CONFIG_HOME="$JG_HOME/.config" \
    XDG_STATE_HOME="$JG_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache || true
tail -n "+$((JG_ONCE + 1))" "$JG_FILE" | grep -Eq $'^atlandi\tpycache\t[0-9]{4}-.*\tG3$' || { echo "FAIL: atlandi (kullanıcı) kaydı yok" >&2; exit 1; }
echo "PASS: adım günlüğü (basladi/bitti/atlandi, dry-run sessiz)" >&2
rm -rf "$JG_HOME"

# Kontrol: pencere koşulu teşhisi (10.1) — kapalı pencere adım günlüğüne
# G7/G8/G9 ile yazılır ve ölçülen 0'dan (G1) ayrılır. Araç penceresi için
# PATH çiftliği npm/docker'ı dışlar; yol için taze ev (önbellek dizini yok);
# kaynak için daemon'a ulaşamayan docker stub'ı.
PENCERE_FARM="$TEST_HOME/pencere-farm"
mkdir -p "$PENCERE_FARM"
for _pencere_tool in /usr/bin/* /bin/*; do
    _pencere_name=${_pencere_tool##*/}
    [[ $_pencere_name == npm || $_pencere_name == docker ]] && continue
    [[ -e $PENCERE_FARM/$_pencere_name ]] || ln -s "$_pencere_tool" "$PENCERE_FARM/$_pencere_name" 2>/dev/null || true
done
PENCERE_HOME="$TEST_HOME/pencere-home"
mkdir -p "$PENCERE_HOME/.npm/_cacache" "$PENCERE_HOME/.config" "$PENCERE_HOME/.local/state"
printf 'blob' > "$PENCERE_HOME/.npm/_cacache/blob"
PENCERE_JOURNAL="$PENCERE_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
# Araç yok (npm): önbellek dizini VAR ama araç penceresi kapalı.
run_real "$TEST_HOME/pencere-npm.out" "h" \
    env PATH="$PENCERE_FARM" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece npm || true
require_text "$TEST_HOME/pencere-npm.out" "araç yok" || exit 1
require_text "$TEST_HOME/pencere-npm.out" "npm bulunamadı" || exit 1
grep -Eq $'^atlandi\tnpm\t[0-9]{4}-.*\tG7$' "$PENCERE_JOURNAL" || { echo "FAIL: npm araç yok kaydı (G7) yok" >&2; cat "$PENCERE_JOURNAL" >&2; exit 1; }
# Araç yok (docker): aynı çiftlikte.
run_real "$TEST_HOME/pencere-docker.out" "h" \
    env PATH="$PENCERE_FARM" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece docker || true
require_text "$TEST_HOME/pencere-docker.out" "docker bulunamadı" || exit 1
grep -Eq $'^atlandi\tdocker\t[0-9]{4}-.*\tG7$' "$PENCERE_JOURNAL" || { echo "FAIL: docker araç yok kaydı (G7) yok" >&2; cat "$PENCERE_JOURNAL" >&2; exit 1; }
echo "PASS: araç penceresi kapalı adımlar G7 ile atlanıyor" >&2
# Yol yok (pip): taze evde pip/uv önbellek dizini yok. Dry-run önce:
# pencere açıkça söylenir, ölçülen 0 gibi görünmez ve günlük yazılmaz.
PENCERE_YOL_HOME="$TEST_HOME/pencere-yol-home"
mkdir -p "$PENCERE_YOL_HOME/.config" "$PENCERE_YOL_HOME/.local/state"
env HOME="$PENCERE_YOL_HOME" XDG_CONFIG_HOME="$PENCERE_YOL_HOME/.config" \
    XDG_STATE_HOME="$PENCERE_YOL_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece pip >"$TEST_HOME/pencere-pip-dry.out" 2>&1 || true
require_text "$TEST_HOME/pencere-pip-dry.out" "pencere kapalı: yol yok" || exit 1
if [[ -e $PENCERE_YOL_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv ]]; then
    echo "FAIL: dry-run pencere teşhisi adım günlüğüne yazdı" >&2
    exit 1
fi
run_real "$TEST_HOME/pencere-pip.out" "h" \
    env HOME="$PENCERE_YOL_HOME" XDG_CONFIG_HOME="$PENCERE_YOL_HOME/.config" \
    XDG_STATE_HOME="$PENCERE_YOL_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece pip || true
require_text "$TEST_HOME/pencere-pip.out" "yol yok" || exit 1
PENCERE_YOL_JOURNAL="$PENCERE_YOL_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
grep -Eq $'^atlandi\tpip\t[0-9]{4}-.*\tG8$' "$PENCERE_YOL_JOURNAL" || { echo "FAIL: pip yol yok kaydı (G8) yok" >&2; cat "$PENCERE_YOL_JOURNAL" >&2; exit 1; }
echo "PASS: yol penceresi kapalı adım G8 ile atlanıyor (dry-run sessiz)" >&2
# Kaynak yok (docker daemon): docker var ama daemon'a ulaşılamıyor.
PENCERE_DOCKER_BIN="$TEST_HOME/pencere-docker-bin"
mkdir -p "$PENCERE_DOCKER_BIN"
cat > "$PENCERE_DOCKER_BIN/docker" <<'STUBEOF'
#!/bin/sh
case "${1:-}" in
    info) exit 1 ;;
esac
exit 0
STUBEOF
chmod +x "$PENCERE_DOCKER_BIN/docker"
run_real "$TEST_HOME/pencere-docker-kaynak.out" "h" \
    env PATH="$PENCERE_DOCKER_BIN:$PATH" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece docker || true
require_text "$TEST_HOME/pencere-docker-kaynak.out" "kaynak yok" || exit 1
grep -Eq $'^atlandi\tdocker\t[0-9]{4}-.*\tG9$' "$PENCERE_JOURNAL" || { echo "FAIL: docker kaynak yok kaydı (G9) yok" >&2; cat "$PENCERE_JOURNAL" >&2; exit 1; }
echo "PASS: kaynak penceresi kapalı adım (daemon yok) G9 ile atlanıyor" >&2
# Araç penceresi apt-get'i yetersiz sayar: do_apt `apt` çalıştırır. Çiftlikten
# apt kaldırılır (apt-get kalır); adım G7 ile atlanır, onay sonrası G4 olmaz.
rm -f "$PENCERE_FARM/apt"
run_real "$TEST_HOME/pencere-apt.out" "e" \
    env PATH="$PENCERE_FARM" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece apt || true
require_text "$TEST_HOME/pencere-apt.out" "apt bulunamadı" || exit 1
grep -Eq $'^atlandi\tapt\t[0-9]{4}-.*\tG7$' "$PENCERE_JOURNAL" || { echo "FAIL: apt-get tek başına G7 üretebilirdi (apt yok)" >&2; cat "$PENCERE_JOURNAL" >&2; exit 1; }
echo "PASS: apt yokken (apt-get olsa da) adım G7 ile atlanıyor" >&2
# find yoksa oldlogs/aptlists ölçülemeyen adımlar gibi görünmez: G7.
rm -f "$PENCERE_FARM/find"
run_real "$TEST_HOME/pencere-oldlogs.out" "e" \
    env PATH="$PENCERE_FARM" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece oldlogs || true
require_text "$TEST_HOME/pencere-oldlogs.out" "find bulunamadı" || exit 1
grep -Eq $'^atlandi\toldlogs\t[0-9]{4}-.*\tG7$' "$PENCERE_JOURNAL" || { echo "FAIL: find yokken oldlogs G7 kaydı yok" >&2; exit 1; }
run_real "$TEST_HOME/pencere-aptlists.out" "e" \
    env PATH="$PENCERE_FARM" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece aptlists || true
grep -Eq $'^atlandi\taptlists\t[0-9]{4}-.*\tG7$' "$PENCERE_JOURNAL" || { echo "FAIL: find yokken aptlists G7 kaydı yok" >&2; exit 1; }
echo "PASS: find yokken oldlogs/aptlists G7 ile atlanıyor" >&2
# Yapılandırılmış npm önbelleği (NPM_CONFIG_CACHE) varsayılan yokken de
# pencereyi açık tutar: teşhis G8 demez, adım ölçülemeyen olarak sorulur
# (kullanıcı hayırı G3 yazar). npm yoksa senaryo atlanır.
if command -v npm >/dev/null 2>&1; then
    PENCERE_NPM_HOME="$TEST_HOME/pencere-npm-home"
    mkdir -p "$PENCERE_NPM_HOME/ozel-onbellek" "$PENCERE_NPM_HOME/.config" "$PENCERE_NPM_HOME/.local/state"
    run_real "$TEST_HOME/pencere-npm-env.out" "h" \
        env HOME="$PENCERE_NPM_HOME" NPM_CONFIG_CACHE="$PENCERE_NPM_HOME/ozel-onbellek" \
        XDG_CONFIG_HOME="$PENCERE_NPM_HOME/.config" XDG_STATE_HOME="$PENCERE_NPM_HOME/.local/state" \
        "$TEST_HOME/guvenli-temizlik.sh" --sadece npm || true
    PENCERE_NPM_JOURNAL="$PENCERE_NPM_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
    if grep -Eq $'^atlandi\tnpm\t[0-9]{4}-.*\tG8$' "$PENCERE_NPM_JOURNAL" 2>/dev/null; then
        echo "FAIL: NPM_CONFIG_CACHE varken npm G8 (yol yok) yazıldı" >&2
        cat "$PENCERE_NPM_JOURNAL" >&2; exit 1
    fi
    grep -Eq $'^atlandi\tnpm\t[0-9]{4}-.*\tG3$' "$PENCERE_NPM_JOURNAL" || { echo "FAIL: yapılandırılmış önbellekte adım sorulmalıydı (G3 yok)" >&2; cat "$PENCERE_NPM_JOURNAL" >&2; exit 1; }
    rm -rf "$PENCERE_NPM_HOME"
    echo "PASS: NPM_CONFIG_CACHE varken yol penceresi açık (G8 yok)" >&2
else
    echo "SKIP: npm yok; yapılandırılmış önbellek senaryosu atlandı" >&2
fi
# Yoklama yan-etkisizliği: npm kurulu ve hiç önbellek yokken kuru koşu
# yolu kapalı saymalı ve ~/.npm DİZİNİNİ OLUŞTURMAMALI (npm config get
# cache çağrılsaydı dizin sessizce doğardı). Etkileşimli koşu da G8
# yazar, sormaz.
if command -v npm >/dev/null 2>&1; then
    PENCERE_NPM2_HOME="$TEST_HOME/pencere-npm2-home"
    mkdir -p "$PENCERE_NPM2_HOME/.config" "$PENCERE_NPM2_HOME/.local/state"
    env -u NPM_CONFIG_CACHE HOME="$PENCERE_NPM2_HOME" \
        XDG_CONFIG_HOME="$PENCERE_NPM2_HOME/.config" XDG_STATE_HOME="$PENCERE_NPM2_HOME/.local/state" \
        "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece npm >"$TEST_HOME/pencere-npm-dry2.out" 2>&1 || true
    require_text "$TEST_HOME/pencere-npm-dry2.out" "pencere kapalı: yol yok" || exit 1
    if [[ -e $PENCERE_NPM2_HOME/.npm ]]; then
        echo "FAIL: kuru koşu ~/.npm dizinini oluşturdu (yoklama yan etkili)" >&2
        exit 1
    fi
    run_real "$TEST_HOME/pencere-npm2.out" "h" \
        env -u NPM_CONFIG_CACHE HOME="$PENCERE_NPM2_HOME" \
        XDG_CONFIG_HOME="$PENCERE_NPM2_HOME/.config" XDG_STATE_HOME="$PENCERE_NPM2_HOME/.local/state" \
        "$TEST_HOME/guvenli-temizlik.sh" --sadece npm || true
    PENCERE_NPM2_JOURNAL="$PENCERE_NPM2_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
    grep -Eq $'^atlandi\tnpm\t[0-9]{4}-.*\tG8$' "$PENCERE_NPM2_JOURNAL" || { echo "FAIL: etkileşimli koşuda npm G8 yazmadı" >&2; cat "$PENCERE_NPM2_JOURNAL" >&2; exit 1; }
    if [[ -e $PENCERE_NPM2_HOME/.npm ]]; then
        echo "FAIL: etkileşimli koşu ~/.npm dizinini oluşturdu" >&2
        exit 1
    fi
    rm -rf "$PENCERE_NPM2_HOME"
    echo "PASS: npm yoklaması yan-etkisiz (dizin oluşmuyor, G8)" >&2
else
    echo "SKIP: npm yok; yan-etkisiz yoklama senaryosu atlandı" >&2
fi
# Asılı daemon yoklamayı sınırlı tutar: info 30 sn uyusa da koşu G9 ile
# biter (sınırsız olsaydı iki yoklama 60 sn sürerdi).
cat > "$PENCERE_DOCKER_BIN/docker" <<'STUBEOF'
#!/bin/sh
case "${1:-}" in
    info) sleep 30 ;;
esac
exit 0
STUBEOF
chmod +x "$PENCERE_DOCKER_BIN/docker"
PENCERE_T0=$(date +%s)
run_real "$TEST_HOME/pencere-docker-asili.out" "h" \
    env PATH="$PENCERE_DOCKER_BIN:$PATH" HOME="$PENCERE_HOME" \
    XDG_CONFIG_HOME="$PENCERE_HOME/.config" XDG_STATE_HOME="$PENCERE_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece docker || true
PENCERE_T1=$(date +%s)
grep -Eq $'^atlandi\tdocker\t[0-9]{4}-.*\tG9$' "$PENCERE_JOURNAL" || { echo "FAIL: asılı daemon G9 yazmadı" >&2; cat "$PENCERE_JOURNAL" >&2; exit 1; }
if (( PENCERE_T1 - PENCERE_T0 >= 25 )); then
    echo "FAIL: asılı daemon yoklaması sınırlı değil (${PENCERE_T1}sn) — koşu 25 sn sürdü" >&2
    exit 1
fi
echo "PASS: asılı daemon sınırlı yoklamayla G9 veriyor" >&2
rm -rf "$PENCERE_HOME" "$PENCERE_YOL_HOME" "$PENCERE_FARM" "$PENCERE_DOCKER_BIN"

# Kontrol: işlem günlüğü ayrıntı kodları (M9) — etkileşimli big koşusu
# secildi/basladi/bitti satırlarına I15/I14/I9 yazar (bayt yükü sayı);
# --islem-gunlugu gösterimi kodu insan diline çevirir. Eski serbest
# metin ve alan sayısı bozuk kod aynen gösterilir.
M9_HOME="$TEST_HOME/m9-home"
mkdir -p "$M9_HOME/proj" "$M9_HOME/.config" "$M9_HOME/.local/state"
head -c 8192 /dev/zero > "$M9_HOME/proj/buyuk.bin"
run_real "$TEST_HOME/m9.out" "1" \
    env HOME="$M9_HOME" XDG_CONFIG_HOME="$M9_HOME/.config" \
    XDG_STATE_HOME="$M9_HOME/.local/state" MIN_FILE_BYTES=4096 \
    "$SRC" --sadece big || true
M9_JOURNAL="$M9_HOME/.local/state/guvenli-temizlik/islem-gunlugu-big.tsv"
[[ -r $M9_JOURNAL ]] || { echo "FAIL: big işlem günlüğü yok" >&2; exit 1; }
grep -Eq $'^secildi\tbig\t.*\tI15:[0-9]+$' "$M9_JOURNAL" || { echo "FAIL: secildi I15:<bayt> yazmadı" >&2; cat "$M9_JOURNAL" >&2; exit 1; }
grep -Eq $'^basladi\tbig\t.*\tI14$' "$M9_JOURNAL" || { echo "FAIL: basladi I14 yazmadı" >&2; cat "$M9_JOURNAL" >&2; exit 1; }
grep -Eq $'^bitti\tbig\t.*\tI9:[0-9]+$' "$M9_JOURNAL" || { echo "FAIL: bitti I9:<bayt> yazmadı" >&2; cat "$M9_JOURNAL" >&2; exit 1; }
echo "PASS: işlem günlüğü ayrıntıları kodlu yazılıyor (I15/I14/I9)" >&2
rm -rf "$M9_HOME"

# Göster çevirisi: kod -> etiket; eski metin ve bozuk kod ham.
M9_FIX="$TEST_HOME/m9-fixture.tsv"
cat > "$M9_FIX" <<'FIXEOF'
# islem-gunlugu	2
# kaynak	plan
# baglam	plan-uygula
# baslangic	2026-01-01 10:00:00
# durum	suruyor
secildi	big	/ev/a	I15:6000
basladi	big	/ev/a	I14
hata	big	/ev/b	I12
secildi	dup	/ev/c	I15:-
hata	dup	/ev/d	izin yok
hata	plan	/ev/e	I9
hata	plan	/ev/f	I9:1024
FIXEOF
env HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$SRC" --islem-gunlugu "$M9_FIX" >"$TEST_HOME/m9-goster.out" 2>&1 || true
require_text "$TEST_HOME/m9-goster.out" "[KALDI] dup  /ev/c  (seçildi (ölçülemedi))" || exit 1
require_text "$TEST_HOME/m9-goster.out" "[HATA]  big  /ev/b  (silinemedi)" || exit 1
require_text "$TEST_HOME/m9-goster.out" "[HATA]  dup  /ev/d  (izin yok)" || exit 1
require_text "$TEST_HOME/m9-goster.out" "[HATA]  plan  /ev/e  (I9)" || exit 1
require_text "$TEST_HOME/m9-goster.out" "[HATA]  plan  /ev/f  (I9:1024)" || exit 1
if grep -Fq "I12" "$TEST_HOME/m9-goster.out"; then
    echo "FAIL: ham I12 kodu gösterime sızdı" >&2
    exit 1
fi
echo "PASS: gösterim kodları çeviriyor, eski/bozuk ayrıntı ham kalıyor" >&2

# Kontrol: adım günlüğü G-kodu çözümü (9) — --adim-gunlugu gösterimi
# kodu insan diline çevirir (M6 tablosu); durum/alan sayısı uymayan
# kod ve eski serbest metin ham kalır; adım başına son olay gösterilir.
ADIM_FIX="$TEST_HOME/adim-fixture.tsv"
cat > "$ADIM_FIX" <<'FIXEOF'
# islem-gunlugu	2
bitti	dup	2026-01-01 10:00:00	G6:2048
atlandi	dup	2026-01-02 10:00:00	G3
hata	apt	2026-01-01 11:00:00	G4:3:1024
atlandi	npm	2026-01-01 12:00:00	G7
atlandi	pip	2026-01-01 12:30:00	G2:512
atlandi	coredump	2026-01-01 12:40:00	G9
atlandi	aptlists	2026-01-01 12:50:00	G8
atlandi	crash	2026-01-01 13:00:00	G1
bitti	big	2026-01-01 13:10:00	G6:-
hata	pycache	2026-01-01 13:20:00	G5:-
atlandi	oldlogs	2026-01-01 13:30:00	0 B, sorulmadı
bitti	journal	2026-01-01 13:40:00	G9
atlandi	tmpfiles	2026-01-01 13:50:00	G2
hata	docker	2026-01-01 14:00:00	G4:1:-1
basladi	cache	2026-01-01 14:10:00	
FIXEOF
env HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$SRC" --adim-gunlugu "$ADIM_FIX" >"$TEST_HOME/adim-goster.out" 2>&1 || true
require_text "$TEST_HOME/adim-goster.out" "kullanıcı atladı" || exit 1
require_text "$TEST_HOME/adim-goster.out" "çıkış kodu 3; kazanç 1.0 KB" || exit 1
require_text "$TEST_HOME/adim-goster.out" "araç yok" || exit 1
require_text "$TEST_HOME/adim-goster.out" "eşik altı: 512 B" || exit 1
require_text "$TEST_HOME/adim-goster.out" "kaynak yok" || exit 1
require_text "$TEST_HOME/adim-goster.out" "yol yok" || exit 1
require_text "$TEST_HOME/adim-goster.out" "ölçülen 0 B" || exit 1
require_text "$TEST_HOME/adim-goster.out" "kazanç ölçülemedi" || exit 1
require_text "$TEST_HOME/adim-goster.out" "ölçüm arttı; kazanç ölçülemedi" || exit 1
require_text "$TEST_HOME/adim-goster.out" "(0 B, sorulmadı)" || exit 1
require_text "$TEST_HOME/adim-goster.out" "(G9)" || exit 1
require_text "$TEST_HOME/adim-goster.out" "(G2)" || exit 1
require_text "$TEST_HOME/adim-goster.out" "(G4:1:-1)" || exit 1
require_text "$TEST_HOME/adim-goster.out" "başladı (yarıda kesildi)" || exit 1
if grep -Fq "G6:2048" "$TEST_HOME/adim-goster.out" || grep -Fq "(G7)" "$TEST_HOME/adim-goster.out"; then
    echo "FAIL: ham/ezilmiş G kodu gösterime sızdı" >&2
    exit 1
fi
env HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$SRC" --adim-gunlugu "$TEST_HOME/olmayan-adim.tsv" >"$TEST_HOME/adim-yok.out" 2>&1 || true
require_text "$TEST_HOME/adim-yok.out" "Adım günlüğü yok" || exit 1
echo "PASS: adım günlüğü gösterimi G kodlarını çözüyor, bozuk/eski ayrıntı ham kalıyor" >&2

# dup çöp modunda taşındı (I10), silindi (I9) değil: kayıt kurtarılabilir
# taşımayı kalıcı silmeden ayırır.
M9D_HOME="$TEST_HOME/m9dup-home"
M9D_STATE="$TEST_HOME/m9dup-state"
mkdir -p "$M9D_HOME/proj" "$M9D_HOME/.config" "$M9D_STATE/guvenli-temizlik/cop-kutusu"
head -c 8192 /dev/urandom > "$M9D_HOME/proj/a.bin"
cp "$M9D_HOME/proj/a.bin" "$M9D_HOME/proj/b.bin"
run_real "$TEST_HOME/m9dup.out" $'\n2' \
    env HOME="$M9D_HOME" XDG_CONFIG_HOME="$M9D_HOME/.config" \
    XDG_STATE_HOME="$M9D_STATE" MIN_FILE_BYTES=4096 \
    "$SRC" --cop-kutusu "$M9D_STATE/guvenli-temizlik/cop-kutusu" --sadece dup || true
M9D_JOURNAL="$M9D_STATE/guvenli-temizlik/islem-gunlugu-dup.tsv"
grep -Eq $'^bitti\tdup\t.*\tI10:[0-9]+$' "$M9D_JOURNAL" || { echo "FAIL: dup çöp modunda I10 yazmadı" >&2; cat "$M9D_JOURNAL" >&2; exit 1; }
if grep -Eq $'^bitti\tdup\t.*\tI9(:|$)' "$M9D_JOURNAL"; then
    echo "FAIL: dup çöp modunda I9 (kalıcı silme) yazıldı" >&2
    exit 1
fi
echo "PASS: dup çöp modu I10 yazıyor (I9 değil)" >&2
rm -rf "$M9D_HOME" "$M9D_STATE"

# Kontrol: etkileşimli büyük dosya adımı da makbuz üretir; silinen yol
# ikinci kez denetlenir ve log satırı doğrulanan sayısını taşır.
BIG_RC_HOME="$TEST_HOME/big-receipt-home"
BIG_RC_OUT="$TEST_HOME/big-receipt.out"
mkdir -p "$BIG_RC_HOME/proj" "$BIG_RC_HOME/.config" "$BIG_RC_HOME/.local/state"
head -c 8192 /dev/zero > "$BIG_RC_HOME/proj/buyuk.bin"
run_real "$BIG_RC_OUT" "1" \
    env HOME="$BIG_RC_HOME" XDG_CONFIG_HOME="$BIG_RC_HOME/.config" \
    XDG_STATE_HOME="$BIG_RC_HOME/.local/state" MIN_FILE_BYTES=4096 \
    "$SRC" --sadece big || true
if [[ -e $BIG_RC_HOME/proj/buyuk.bin ]]; then
    echo "FAIL: etkileşimli büyük adım seçilen dosyayı silmedi" >&2
    exit 1
fi
require_text "$BIG_RC_OUT" "Doğrulama: 1/1 yol artık yok" || exit 1
require_text "$BIG_RC_HOME/.local/state/guvenli-temizlik/temizlik.log" "doğrulanan 1" || exit 1
echo "PASS: etkileşimli büyük adım makbuzu" >&2
rm -rf "$BIG_RC_HOME"

# Kontrol: etkileşimli aynı-içerik adımı da makbuz üretir; tutulan kopya kalır.
DUP_RC_HOME="$TEST_HOME/dup-receipt-home"
DUP_RC_OUT="$TEST_HOME/dup-receipt.out"
mkdir -p "$DUP_RC_HOME/proj" "$DUP_RC_HOME/.config" "$DUP_RC_HOME/.local/state"
head -c 8192 /dev/urandom > "$DUP_RC_HOME/proj/a.bin"
cp "$DUP_RC_HOME/proj/a.bin" "$DUP_RC_HOME/proj/b.bin"
run_real "$DUP_RC_OUT" $'\n2' \
    env HOME="$DUP_RC_HOME" XDG_CONFIG_HOME="$DUP_RC_HOME/.config" \
    XDG_STATE_HOME="$DUP_RC_HOME/.local/state" MIN_FILE_BYTES=4096 \
    "$SRC" --sadece dup || true
if [[ ! -f $DUP_RC_HOME/proj/a.bin || -e $DUP_RC_HOME/proj/b.bin ]]; then
    echo "FAIL: etkileşimli dup tutulanı koruyup kopyayı silmedi (a=$(test -f "$DUP_RC_HOME/proj/a.bin" && echo var || echo yok), b=$(test -e "$DUP_RC_HOME/proj/b.bin" && echo var || echo yok))" >&2
    exit 1
fi
require_text "$DUP_RC_OUT" "Doğrulama: 1/1 yol artık yok" || exit 1
echo "PASS: etkileşimli dup adımı makbuzu" >&2
rm -rf "$DUP_RC_HOME"

# Kontrol: hardlink aynı inode'dur; ikinci adı kopya sayılmaz (tasarruf
# şişmesin, adı silmek alan açmaz). Grup {a, c} olmalı: b (hardlink) kalır,
# gerçek kopya c silinir.
HL_HOME="$TEST_HOME/dup-hardlink-home"
HL_OUT="$TEST_HOME/dup-hardlink.out"
mkdir -p "$HL_HOME/proj" "$HL_HOME/.config" "$HL_HOME/.local/state"
head -c 8192 /dev/urandom > "$HL_HOME/proj/a.bin"
ln "$HL_HOME/proj/a.bin" "$HL_HOME/proj/b.bin"
cp "$HL_HOME/proj/a.bin" "$HL_HOME/proj/c.bin"
touch -d '2020-01-01' "$HL_HOME/proj/a.bin" "$HL_HOME/proj/b.bin"
touch -d '2021-01-01' "$HL_HOME/proj/c.bin"
run_real "$HL_OUT" $'\n2' \
    env HOME="$HL_HOME" XDG_CONFIG_HOME="$HL_HOME/.config" \
    XDG_STATE_HOME="$HL_HOME/.local/state" MIN_FILE_BYTES=4096 \
    "$SRC" --sadece dup || true
if [[ ! -f $HL_HOME/proj/a.bin || ! -f $HL_HOME/proj/b.bin || -e $HL_HOME/proj/c.bin ]]; then
    echo "FAIL: hardlink dup davranışı yanlış (a=$(test -f "$HL_HOME/proj/a.bin" && echo var || echo yok), b=$(test -f "$HL_HOME/proj/b.bin" && echo var || echo yok), c=$(test -e "$HL_HOME/proj/c.bin" && echo var || echo yok))" >&2
    exit 1
fi
require_text "$HL_OUT" "Doğrulama: 1/1 yol artık yok" || exit 1
echo "PASS: dup hardlink inode tekilleştirme (tasarruf şişmez)" >&2
rm -rf "$HL_HOME"

# Kontrol: big/dup aday satırları nötr risk sinyalleri taşır: yol sınıfı
# (indirme/proje/ev), yaş/atime, kopya/aynı-boyut sayısı. Karar kullanıcıda;
# sinyal yalnızca bağlamdır, silme davranışını değiştirmez.
SIG_HOME="$TEST_HOME/sinyal-home"
SIG_OUT="$TEST_HOME/sinyal.out"
SIG_DUP_OUT="$TEST_HOME/sinyal-dup.out"
mkdir -p "$SIG_HOME/Downloads" "$SIG_HOME/proje" "$SIG_HOME/.config" "$SIG_HOME/.local/state"
printf '{}' > "$SIG_HOME/proje/package.json"
head -c 20000 /dev/zero > "$SIG_HOME/Downloads/buyuk.iso"
head -c 20000 /dev/zero > "$SIG_HOME/proje/video.mp4"
cp "$SIG_HOME/proje/video.mp4" "$SIG_HOME/proje/kopya.mp4"
touch -d '10 days ago' "$SIG_HOME/Downloads/buyuk.iso"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SIG_HOME" TMPDIR="$SIG_HOME" \
    MIN_FILE_BYTES=4096 bash "$SRC" --dry-run --sadece big >"$SIG_OUT" 2>&1 </dev/null || {
    echo "FAIL: sinyal big kuru koşusu başarısız oldu" >&2; exit 1; }
require_text "$SIG_OUT" "indirme · kullanıcı yükleme · yaş 10g" || exit 1
require_text "$SIG_OUT" "proje · yaş 0g" || exit 1
require_text "$SIG_OUT" "3 aynı boyutta aday" || exit 1
require_text "$SIG_OUT" "aynı klasör" || exit 1
require_text "$SIG_OUT" "kullanıcı yüklemesi / yeniden indirilebilir — silinebilir" || exit 1
require_text "$SIG_OUT" "aynı klasörde çokluk — kopya temizliği önerilir" || exit 1
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SIG_HOME" TMPDIR="$SIG_HOME" \
    MIN_FILE_BYTES=4096 bash "$SRC" --dry-run --sadece dup >"$SIG_DUP_OUT" 2>&1 </dev/null || {
    echo "FAIL: sinyal dup kuru koşusu başarısız oldu" >&2; exit 1; }
require_text "$SIG_DUP_OUT" "3 kopya" || exit 1
require_text "$SIG_DUP_OUT" "proje" || exit 1
echo "PASS: big/dup aday sinyalleri (sınıf/yaş/kopya)" >&2
rm -rf "$SIG_HOME"

# Kontrol: tüm argüman hataları stderr'e yazılmalı, stdout temiz kalmalı
# (stdout yönlendirilip ayrıştırılırsa hata mesajı veri sanılmasın).
ARG_OUT="$TEST_HOME/arg.err.out"
ARG_ERR="$TEST_HOME/arg.err.err"
check_arg_error() {
    local label=$1 expect=$2
    shift 2
    if "$TEST_HOME/guvenli-temizlik.sh" "$@" >"$ARG_OUT" 2>"$ARG_ERR"; then
        echo "FAIL: $label kabul edildi (hata beklenirdi)" >&2
        return 1
    fi
    if [[ -s $ARG_OUT ]]; then
        echo "FAIL: $label hatası stdout'a yazıldı" >&2
        return 1
    fi
    require_text "$ARG_ERR" "$expect" || return 1
}

check_arg_error "--min (değer yok)" "--min için boyut gerekli" --min || exit 1
check_arg_error "--min abc" "Geçersiz --min değeri: abc" --min abc || exit 1
check_arg_error "bilinmeyen seçenek" "Bilinmeyen seçenek: --yokboyle" --yokboyle || exit 1
check_arg_error "--sadece (değer yok)" "--sadece için en az bir adım adı gerekli" --sadece || exit 1
check_arg_error "--sadece yok" "Geçersiz adım adı: yok" --sadece yok || exit 1
echo "PASS: argüman hataları yalnızca stderr'e yazılıyor" >&2

# Kontrol: --evet yıkıcı adımları onaysız çalıştıran iç bayraktır; yalnızca
# arayüzün ayarladığı GUVENLI_TEMIZLIK_UI=1 ile kabul edilmelidir. Aksi hâlde
# komut satırından sessizce temizlik yapılabilirdi (önceki TTY güvencesi kalkardı).
EVET_GATE_OUT="$TEST_HOME/evet-gate.out"
EVET_GATE_ERR="$TEST_HOME/evet-gate.err"
if env -u GUVENLI_TEMIZLIK_UI HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece npm --evet \
    >"$EVET_GATE_OUT" 2>"$EVET_GATE_ERR"; then
    echo "FAIL: --evet arayüz katılımı olmadan kabul edildi" >&2
    exit 1
fi
if [[ -s $EVET_GATE_OUT ]]; then
    echo "FAIL: --evet kapısı stdout'a yazdı" >&2
    exit 1
fi
require_text "$EVET_GATE_ERR" "--evet yalnızca arayüz tarafından kullanılabilir" || exit 1
echo "PASS: --evet arayüz katılımı olmadan reddediliyor" >&2

# Pozitif kontrol: arayüz katılımıyla --evet onay sormadan çalışmalı, böylece
# tek tıkla temizleme akışı bozulmaz. npm komutu stub'lanır; geçici ev dizini
# dışına dokunulmaz.
EVET_BIN="$TEST_HOME/evet-bin"
mkdir -p "$EVET_BIN"
cat > "$EVET_BIN/npm" <<'STUBEOF'
#!/bin/sh
rm -rf "$HOME/.npm/_cacache"
STUBEOF
chmod +x "$EVET_BIN/npm"
EVET_HOME="$TEST_HOME/evet-home"
mkdir -p "$EVET_HOME/.npm/_cacache"
printf 'blob' > "$EVET_HOME/.npm/_cacache/blob"
EVET_OK_OUT="$TEST_HOME/evet-ok.out"
if ! PATH="$EVET_BIN:$PATH" HOME="$EVET_HOME" XDG_STATE_HOME="$TEST_STATE" \
    GUVENLI_TEMIZLIK_UI=1 "$TEST_HOME/guvenli-temizlik.sh" --sadece npm --evet \
    >"$EVET_OK_OUT" 2>&1; then
    echo "FAIL: arayüz katılımıyla --evet başarısız oldu" >&2
    cat "$EVET_OK_OUT" >&2 || true
    exit 1
fi
if [[ -e $EVET_HOME/.npm/_cacache/blob ]]; then
    echo "FAIL: arayüz katılımıyla --evet temizliği çalıştırmadı" >&2
    exit 1
fi
echo "PASS: arayüz katılımıyla --evet onay sormadan temizliyor" >&2

# Kontrol: açıkça istenen yardım stdout'a yazılmalı ve 0 ile çıkmalı.
HELP_OUT="$TEST_HOME/help.out"
HELP_ERR="$TEST_HOME/help.err"
for opt in --help --yardim; do
    if ! "$TEST_HOME/guvenli-temizlik.sh" "$opt" >"$HELP_OUT" 2>"$HELP_ERR"; then
        echo "FAIL: $opt sıfır olmayan kodla çıktı" >&2
        exit 1
    fi
    if [[ -s $HELP_ERR ]]; then
        echo "FAIL: $opt çıktısı stderr'e de yazıldı" >&2
        exit 1
    fi
    require_text "$HELP_OUT" "Kullanım:" || exit 1
    require_text "$HELP_OUT" "--sadece ADIMLAR" || exit 1
    # --dry-run ve --min de açıklanmalı: yardım metni seçenek listesini eksik
    # bırakırsa kullanıcı bu iki seçeneği keşfedemez.
    require_text "$HELP_OUT" "--dry-run" || exit 1
    require_text "$HELP_OUT" "hiçbir şey silinmez" || exit 1
    require_text "$HELP_OUT" "--min BOYUT" || exit 1
    require_text "$HELP_OUT" "boyut ve üzerindeki adımlar sorulur" || exit 1
done
echo "PASS: --help/--yardim stdout'a yazıp 0 ile çıkıyor (--dry-run ve --min dahil)" >&2

# Kontrol: yardım metni ile man sayfasının seçenek listeleri senkron kalır.
# İki yön de denetlenir: yardımda olup man'da olmayan seçenek kullanıcının
# keşfedemediği, man'da olup gerçekte olmayan seçenek hayalet seçenektir.
# --zamanlayicilar/--kaldır install.sh seçenekleridir; man'da --kurulum
# açıklamasında geçtikleri için ters yönde izin listesindedir.
MAN_PAGE="$(cd -- "$(dirname -- "$0")" && pwd)/man/guvenli-temizlik.1"
if [[ ! -f $MAN_PAGE ]]; then
    echo "FAIL: man sayfası bulunamadı: $MAN_PAGE" >&2
    exit 1
fi
# Man tarafı `\-` kaçışlarıyla normalize edilir; iki yön de düz
# seçenek belirteçleriyle karşılaştırılır (yerel ayardan bağımsız:
# belirteçler UTF-8 sınıfıyla çıkarılır).
MAN_NORM="$(sed 's/\\-/-/g' "$MAN_PAGE")"
OPT_RE='--[A-Za-z0-9_çğıöşüÇĞİÖŞÜ-]+'
for opt in $(LC_ALL=C.UTF-8 grep -oE -- "$OPT_RE" "$HELP_OUT" | sort -u); do
    # Here-string: `printf | grep -q` erken çıkışta SIGPIPE üretip pipefail
    # yüzünden eşleşme varken bile FAIL verdirebiliyordu.
    if ! grep -qF -- "$opt" <<<"$MAN_NORM"; then
        echo "FAIL: yardım seçeneği man sayfasında yok: $opt" >&2
        exit 1
    fi
done
for opt in $(printf '%s' "$MAN_NORM" | LC_ALL=C.UTF-8 grep -oE -- "$OPT_RE" | sort -u); do
    case $opt in
        --zamanlayicilar | --kaldır) continue ;;
    esac
    if ! grep -qF -- "$opt" "$HELP_OUT"; then
        echo "FAIL: man sayfasındaki seçenek yardımda yok (hayalet olabilir): $opt" >&2
        exit 1
    fi
done
echo "PASS: yardım metni ile man seçenek listeleri senkron" >&2
require_text "$HELP_OUT" "--dup-kategori" || exit 1
require_text "$MAN_PAGE" "dup/big için dosya kategorisi filtresi" || exit 1
if grep -Fq "(bellek, çekirdek gibi)" "$MAN_PAGE"; then
    echo "FAIL: man --kategori açıklaması güncel olmayan bellek/çekirdek metnini içeriyor" >&2
    exit 1
fi
# --- Tamamlama + İngilizce özet senkronu (madde 12) ----------------------
# Bash/zsh tamamlama bayrakları --help ile, adım listeleri STEP_TABLE ve
# ATLA eylemleriyle aynı kalmalı; tamamlamanın kendisi de işlevsel sınanır.
for _cf in "$SRC_DIR/completions/guvenli-temizlik.bash" "$SRC_DIR/completions/_guvenli-temizlik"; do
    if [[ ! -f $_cf ]]; then
        echo "FAIL: tamamlama dosyası bulunamadı: $_cf" >&2; exit 1
    fi
done
for _opt in $(printf '%s' "$HELP_OUT" | grep -oE -- "$OPT_RE" | sort -u); do
    grep -Fq -- "$_opt" "$SRC_DIR/completions/guvenli-temizlik.bash" || { echo "FAIL: bayrak bash tamamlamasında yok: $_opt" >&2; exit 1; }
    grep -Fq -- "$_opt" "$SRC_DIR/completions/_guvenli-temizlik" || { echo "FAIL: bayrak zsh tamamlamasında yok: $_opt" >&2; exit 1; }
done
for _step in $(sed -n '/^STEP_TABLE=(/,/^)/p' "$SRC" | grep -oE '"[a-z]+:' | tr -d '":' | sort -u); do
    grep -Fq -- "$_step" "$SRC_DIR/completions/guvenli-temizlik.bash" || { echo "FAIL: adım bash tamamlamasında yok: $_step" >&2; exit 1; }
    grep -Fq -- "$_step" "$SRC_DIR/completions/_guvenli-temizlik" || { echo "FAIL: adım zsh tamamlamasında yok: $_step" >&2; exit 1; }
done
COMP_OUT="$(bash -c '
    shopt -s progcomp
    source "$1"
    COMP_WORDS=(guvenli-temizlik --sadece "apt,j"); COMP_CWORD=2; _guvenli_temizlik
    printf "%s\n" "${COMPREPLY[*]}"
' _ "$SRC_DIR/completions/guvenli-temizlik.bash")"
[[ $COMP_OUT == "apt,journal" ]] || { echo "FAIL: bash tamamlama virgül adımı: $COMP_OUT" >&2; exit 1; }
COMP_OUT="$(bash -c '
    shopt -s progcomp
    source "$1"
    COMP_WORDS=(guvenli-temizlik --ka); COMP_CWORD=1; _guvenli_temizlik
    printf "%s\n" "${COMPREPLY[*]}"
' _ "$SRC_DIR/completions/guvenli-temizlik.bash")"
[[ $COMP_OUT == *"--kategori"* ]] || { echo "FAIL: bash tamamlama bayrak öneki: $COMP_OUT" >&2; exit 1; }
echo "PASS: kabuk tamamlama bayrak/adım senkronu ve işlevsel sınama" >&2
require_text "$SRC_DIR/README.en.md" "Safe Disk Cleanup" || exit 1
require_text "$SRC_DIR/README.en.md" "--dry-run" || exit 1
require_text "$SRC_DIR/README.md" "README.en.md" || exit 1
echo "PASS: İngilizce özet (README.en.md) mevcut ve bağlı" >&2
# --- Yapılandırma şeması senkronu (config-schema.tsv tek kaynak) ---------
# Her anahtar için: man ENVIRONMENT + --dogrula çıktısı + conf yükleme
# (işlevsel) + şemadaki yüzeyler (readme/ayarlar/go) denetlenir; sayısal
# anahtarlarda varsayılan ve aralık sınırları işlevsel olarak sınanır.
SCHEMA_FILE="$SRC_DIR/config-schema.tsv"
if [[ ! -f $SCHEMA_FILE ]]; then
    echo "FAIL: config-schema.tsv yok" >&2; exit 1
fi
SCHEMA_HOME="$TEST_HOME/schema-home"
SCHEMA_CFG="$TEST_HOME/schema-cfg"
mkdir -p "$SCHEMA_HOME" "$SCHEMA_CFG"
# Temiz ortamda varsayılan --dogrula ve --ayarlar çıktıları (birer kez).
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SCHEMA_HOME" bash "$SRC" --dogrula \
    >"$TEST_HOME/schema-dogrula-default.out" 2>&1 </dev/null || true
# --ayarlar etkileşimli menüdür (TTY kapısı): PTY ile '9' (çıkış) gönderilir.
python3 - "$SRC" "$SCHEMA_HOME" "$TEST_HOME/schema-ayarlar.out" <<'PY'
import os, pty, select, subprocess, sys, time
src, home, out_path = sys.argv[1:4]
env = os.environ.copy()
env['HOME'] = home
env.pop('XDG_CONFIG_HOME', None)
env.pop('XDG_STATE_HOME', None)
master, slave = pty.openpty()
p = subprocess.Popen([src, '--ayarlar'], stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True)
os.close(slave)
time.sleep(1.0)
buf = b''
try:
    os.write(master, b'9\n')
except OSError:
    pass
deadline = time.time() + 10
while time.time() < deadline and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.3)
    if r:
        try:
            data = os.read(master, 4096)
        except OSError:
            break
        if not data:
            break
        buf += data
try:
    while True:
        r, _, _ = select.select([master], [], [], 0.3)
        if not r:
            break
        data = os.read(master, 4096)
        if not data:
            break
        buf += data
except OSError:
    pass
p.wait(timeout=5)
with open(out_path, 'wb') as f:
    f.write(buf)
PY
while IFS=$'\t' read -r s_key s_def s_min s_max s_unit s_surfaces s_env s_ui s_desc; do
    [[ -z ${s_key:-} || $s_key == \#* ]] && continue
    [[ -n ${s_unit:-} ]] || { echo "FAIL: şema birim sütunu boş: $s_key" >&2; exit 1; }
    [[ -n ${s_desc:-} ]] || { echo "FAIL: şema açıklama sütunu boş: $s_key" >&2; exit 1; }
    # Ortam değişkeni sütunu: env yüzeyi varsa anahtarla aynı, yoksa '-'.
    case ",$s_surfaces," in
        *,env,*)
            [[ $s_env == "$s_key" ]] || { echo "FAIL: env yüzeyli anahtarın ORTAM sütunu anahtarla aynı olmalı: $s_key (ortam=$s_env)" >&2; exit 1; }
            ;;
        *)
            [[ $s_env == "-" ]] || { echo "FAIL: env yüzeyi olmayan anahtarın ORTAM sütunu '-' olmalı: $s_key" >&2; exit 1; }
            ;;
    esac
    # UI görünürlüğü: grafik (Wails) ayar yüzeyi = go yüzeyi.
    case "$s_ui" in
        evet|hayir) ;;
        *) echo "FAIL: UI_GORUNUR evet/hayir olmalı: $s_key ($s_ui)" >&2; exit 1 ;;
    esac
    case ",$s_surfaces," in
        *,go,*)
            [[ $s_ui == "evet" ]] || { echo "FAIL: go yüzeyli anahtar UI_GORUNUR=evet olmalı: $s_key" >&2; exit 1; }
            ;;
        *)
            [[ $s_ui == "hayir" ]] || { echo "FAIL: go yüzeyi olmayan anahtar UI_GORUNUR=hayir olmalı: $s_key" >&2; exit 1; }
            ;;
    esac
    # Yüzey: man + dogrula (tüm anahtarlar)
    grep -Fq "$s_key" "$MAN_PAGE" || { echo "FAIL: anahtar man ENVIRONMENT'ta yok: $s_key" >&2; exit 1; }
    grep -Fq "$s_key=" "$TEST_HOME/schema-dogrula-default.out" || { echo "FAIL: anahtar --dogrula çıktısında yok: $s_key" >&2; exit 1; }
    # Varsayılan değeri --dogrula ile karşılaştır (sayısal/metín sabitler)
    if [[ $s_def != "-" ]]; then
        grep -Fq "$s_key=$s_def" "$TEST_HOME/schema-dogrula-default.out" || { echo "FAIL: varsayılan sapması $s_key (şema: $s_def)" >&2; exit 1; }
    fi
    case ",$s_surfaces," in
        *,readme,*) grep -Fq "$s_key" "$SRC_DIR/README.md" || { echo "FAIL: anahtar README'de yok: $s_key" >&2; exit 1; } ;;
    esac
    case ",$s_surfaces," in
        *,ayarlar,*) grep -Fq "$s_key" "$TEST_HOME/schema-ayarlar.out" || { echo "FAIL: anahtar --ayarlar çıktısında yok: $s_key" >&2; exit 1; } ;;
    esac
    case ",$s_surfaces," in
        *,go,*) grep -rq "\"$s_key\"" "$SRC_DIR/guvenli-temizlik-ui" --include='*.go' || { echo "FAIL: anahtar Go kaynaklarında yok: $s_key" >&2; exit 1; } ;;
    esac
    # conf yüklemesi işlevsel: conf değeri --dogrula'ya yansımalı.
    # (Ortam bu anahtarı önceden tanımlıysa conf ezilmez; ortam temizlenir.)
    case ",$s_surfaces," in
        *,conf,*)
            case "$s_key" in
                ATLA) s_testval="dup" ;;
                TRASH_DIR) s_testval="/tmp/semtest-cop" ;;
                KORUNAN) s_testval="semtest-korunan" ;;
                DOCKER_KORU_IMAJLAR) s_testval="semtest-img" ;;
                HARIC) s_testval="semtest-haric" ;;
                DUP_HASH) s_testval="full" ;;
                *)
                    s_testval=$((10#$s_def + 1))
                    if [[ $s_max != "-" ]] && (( s_testval > s_max )); then s_testval=$s_def; fi
                    ;;
            esac
            printf '%s=%s\n' "$s_key" "$s_testval" > "$SCHEMA_CFG/guvenli-temizlik.conf"
            env -u XDG_STATE_HOME -u "$s_key" XDG_CONFIG_HOME="$SCHEMA_CFG" HOME="$SCHEMA_HOME" \
                bash "$SRC" --dogrula >"$TEST_HOME/schema-dogrula-conf.out" 2>&1 </dev/null || true
            grep -Fq "$s_key=$s_testval" "$TEST_HOME/schema-dogrula-conf.out" || { echo "FAIL: conf değeri yansımadı: $s_key=$s_testval" >&2; exit 1; }
            ;;
    esac
    # Aralık sınırları işlevsel (env yoluyla): alt sınır altı ve üst sınır üstü reddedilir.
    if [[ $s_min != "-" && $s_min -gt 0 ]]; then
        rc=0
        env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SCHEMA_HOME" "$s_key=$((s_min - 1))" \
            bash "$SRC" --dogrula >"$TEST_HOME/schema-range.out" 2>&1 </dev/null || rc=$?
        if (( rc == 0 )); then echo "FAIL: $s_key alt sınır altı kabul edildi ($((s_min - 1)) < $s_min)" >&2; exit 1; fi
        grep -Fq "arasında olmalı" "$TEST_HOME/schema-range.out" || { echo "FAIL: $s_key aralık hatası metni yok" >&2; exit 1; }
    fi
    if [[ $s_max != "-" ]]; then
        rc=0
        env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SCHEMA_HOME" "$s_key=$((s_max + 1))" \
            bash "$SRC" --dogrula >"$TEST_HOME/schema-range.out" 2>&1 </dev/null || rc=$?
        if (( rc == 0 )); then echo "FAIL: $s_key üst sınır üstü kabul edildi ($((s_max + 1)) > $s_max)" >&2; exit 1; fi
        grep -Fq "arasında olmalı" "$TEST_HOME/schema-range.out" || { echo "FAIL: $s_key aralık hatası metni yok" >&2; exit 1; }
    elif [[ $s_min != "-" ]]; then
        # Üst sınırsız anahtar: büyük değer kabul edilmeli (MIN-only denetimi regresyonu).
        rc=0
        env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$SCHEMA_HOME" "$s_key=12345" \
            bash "$SRC" --dogrula >"$TEST_HOME/schema-range.out" 2>&1 </dev/null || rc=$?
        if (( rc != 0 )); then echo "FAIL: $s_key üst sınırsız: 12345 reddedildi" >&2; exit 1; fi
    fi
done < "$SCHEMA_FILE"
# Ters sürüklenme: --dogrula'nın bastığı her yapılandırma anahtarı şemada olmalı.
while IFS= read -r _dline; do
    _dkey=${_dline%%=*}
    _dkey=${_dkey#"${_dkey%%[![:space:]]*}"}
    [[ $_dkey =~ ^[A-Z][A-Z0-9_]+$ ]] || continue
    if ! awk -F'\t' '!/^#/ && NF {print $1}' "$SCHEMA_FILE" | grep -Fxq "$_dkey"; then
        echo "FAIL: --dogrula anahtarı şemada yok (ters sürüklenme): $_dkey" >&2
        exit 1
    fi
done < <(grep -E '^[[:space:]]+[A-Z][A-Z0-9_]+=' "$TEST_HOME/schema-dogrula-default.out" || true)
# Ters sürüklenme: şemada go yüzeyi olmayan hiçbir anahtar Go tarafından okunmamalı
# (zaten Go testi yapıyor) — burada sadece şema iç tutarlılığını pekiştir.
while IFS=$'\t' read -r s_key _sdef _smin _smax _sunit s_surfaces s_env s_ui _sdesc; do
    [[ -z ${s_key:-} || $s_key == \#* ]] && continue
    case ",$s_surfaces," in *,env,*) ;; *) continue ;; esac
    [[ $s_env == "$s_key" ]] || { echo "FAIL: şema iç tutarsızlık (env): $s_key" >&2; exit 1; }
done < "$SCHEMA_FILE"
# Bilinen anahtar listesi (yükleyici uyarısı) şemayla aynı küme olmalı
# (EXCLUDE, HARIC'in geriye dönük takma adıdır ve şemada ayrı satır taşımaz).
_known_list=$(sed -n '/^CONFIG_KNOWN_KEYS=(/,/^)/p' "$SRC" | tr -d '()' | awk '{for(i=1;i<=NF;i++) print $i}' | grep -Fxv CONFIG_KNOWN_KEYS= | LC_ALL=C sort -u)
_schema_keys=$(awk -F'\t' '!/^#/ && NF {print $1}' "$SCHEMA_FILE" | LC_ALL=C sort -u)
_schema_plus=$(printf '%s\n%s\n' "$_schema_keys" EXCLUDE | LC_ALL=C sort -u)
if [[ $_known_list != "$_schema_plus" ]]; then
    echo "FAIL: CONFIG_KNOWN_KEYS şemayla uyuşmuyor" >&2
    diff <(printf '%s\n' "$_schema_plus") <(printf '%s\n' "$_known_list") >&2 || true
    exit 1
fi
echo "PASS: CONFIG_KNOWN_KEYS şema kümesiyle aynı" >&2
# Şema sürümü tek kaynak: betik STATE_SCHEMA_VERSION = envanter SCHEMA_VERSION.
_bash_sema=$(sed -n 's/^STATE_SCHEMA_VERSION=\([0-9][0-9]*\).*/\1/p' "$SRC" | head -n 1)
_py_sema=$(sed -n 's/^SCHEMA_VERSION = \([0-9][0-9]*\).*/\1/p' "$SRC_DIR/guvenli-temizlik-envanter.py" | head -n 1)
if [[ -z $_bash_sema || $_bash_sema != "$_py_sema" ]]; then
    echo "FAIL: şema sürümü uyumsuz (betik: ${_bash_sema:-yok}, envanter: ${_py_sema:-yok})" >&2
    exit 1
fi
echo "PASS: durum şema sürümü senkronu ($_bash_sema)" >&2
echo "PASS: yapılandırma şeması senkronu (config-schema.tsv)" >&2

# Kontrol: silme semantiği matrisi README ve man'de aynı adımları listeler
# (Go StepInfo Semantics alanıyla aynı kaynak varsayımı testlerde kilitlidir).
sed -n '/### Silme semantiği matrisi/,/^## /p' "$SRC_DIR/README.md" > "$TEST_HOME/semantics-readme.txt"
for step_id in apt journal tmpfiles npm docker pip pycache cache crash coredump oldlogs aptlists browsercache dup big; do
    if ! grep -Fq "\`$step_id\`" "$TEST_HOME/semantics-readme.txt"; then
        echo "FAIL: adım README semantik matrisinde yok: $step_id" >&2
        exit 1
    fi
done
require_text "$MAN_PAGE" "Silme semantiği" || exit 1
require_text "$MAN_PAGE" "Salt okunur; hiçbir şey silinmez" || exit 1
# Matris kilidi: bash SEMANTICS_TABLE (tek kaynak), Go StepInfo sabitleri,
# README satır anahtar sözcükleri ve man metni aynı haritayı taşımalı.
require_text "$TEST_HOME/semantics-readme.txt" "geçici karantina" || exit 1
require_text "$TEST_HOME/semantics-readme.txt" "Asla dokunma" || exit 1
require_text "$TEST_HOME/semantics-readme.txt" "KALICI" || exit 1
require_text "$MAN_PAGE" "Asla dokunma" || exit 1
require_text "$MAN_PAGE" "geçici karantina" || exit 1
sed -n '/^SEMANTICS_TABLE=(/,/^)/p' "$SRC_DIR/guvenli-temizlik.sh" > "$TEST_HOME/semantics-bash.txt"
sem_expected() {
    case "$1" in
        apt|npm|pip|pycache|cache|aptlists|browsercache) echo "yeniden-indirilebilir" ;;
        journal|tmpfiles|crash|coredump|oldlogs) echo "gerçek-silme" ;;
        docker) echo "komut-kaldırma" ;;
        dup|big) echo "kullanıcı-dosya" ;;
        *) echo "" ;;
    esac
}
sem_go_key() {
    # Go sabit adı -> anahtar (app.go const tanımlarından)
    local cname="$1" val=""
    val=$(LC_ALL=C grep -oE "Semantics${cname} = \"[^\"]+\"" "$SRC_DIR/guvenli-temizlik-ui/app.go" | \
        sed -E 's/.*"([^"]+)"/\1/')
    printf '%s' "$val"
}
for step_id in apt journal tmpfiles npm docker pip pycache cache crash coredump oldlogs aptlists browsercache dup big; do
    want=$(sem_expected "$step_id")
    if ! grep -Fq "\"$step_id:$want\"" "$TEST_HOME/semantics-bash.txt"; then
        echo "FAIL: bash SEMANTICS_TABLE sapıyor: $step_id -> $want" >&2
        exit 1
    fi
    # LC_ALL=C: tr_TR collation'da [A-Za-z] 'i'yi kaçırır (SemanticsUserFile).
    go_const=$(LC_ALL=C grep -oE "\{ID: \"$step_id\", Label: \"[^\"]*\", Semantics: Semantics[A-Za-z]+\}" \
        "$SRC_DIR/guvenli-temizlik-ui/app.go" | LC_ALL=C grep -oE 'Semantics[A-Za-z]+' | head -1)
    go_key=$(sem_go_key "${go_const#Semantics}")
    if [[ $go_key != "$want" ]]; then
        echo "FAIL: Go adım semantiği sapıyor: $step_id bash=$want go=$go_key" >&2
        exit 1
    fi
done
# README satır anahtar sözcükleri (adım bazında anlam kilidi).
sem_readme_row() { grep -F "| \`$1\`" "$TEST_HOME/semantics-readme.txt" | head -1; }
[[ $(sem_readme_row apt) == *"Yeniden indirilir"* ]] || { echo "FAIL: README apt satırı" >&2; exit 1; }
[[ $(sem_readme_row journal) == *"Geri getirilemez"* ]] || { echo "FAIL: README journal satırı" >&2; exit 1; }
[[ $(sem_readme_row docker) == *"Komutla kaldırma"* ]] || { echo "FAIL: README docker satırı" >&2; exit 1; }
if ! grep -Fq "| \`dup\`, \`big\` | Onaylı KALICI silme" "$TEST_HOME/semantics-readme.txt"; then
    echo "FAIL: README dup/big satırı KALICI vurgusunu taşımıyor" >&2
    exit 1
fi
echo "PASS: silme semantiği matrisi README/man senkronu" >&2

# Kontrol: CLI yüzeyi senkronu — ayrıştırıcı ↔ --help ↔ README.
# Kaynak gerçek: parse_args case etiketleridir. Yardım/man senkronu yukarıda
# kilitli; burada kod ile belgeler arasındaki iki halka denetlenir:
#  - ayrıştırıcıdaki her seçenek yardımda olmalı (--evet hariç: yalnızca
#    arayüzün ayarladığı katılım bayrağı, bilinçli olarak gizli);
#  - yardımda olup ayrıştırıcıda olmayan seçenek hayalet demektir;
#  - yardımda olup README'de hiç geçmeyen seçenek keşfedilemez;
#  - README 'Kullanım' bölümünde olup ayrıştırıcıda olmayan seçenek de
#    hayalet demektir (izin listesi: --disk-usage journalctl metninde geçer,
#    --zamanlayicilar/--kaldır install.sh'e iletilen seçeneklerdir).
# Ayrıca STEP_TABLE kimlikleri README 'Adım adları' satırıyla aynı olmalıdır.
CLI_DIR="$TEST_HOME/cli-sync"
mkdir -p "$CLI_DIR"
# Harfle başlayan belirteçler: README tablolarındaki --- ayırıcıları
# seçenek sayılmaz.
CLI_RE='--[A-Za-zçğıöşüÇĞİÖŞÜ][A-Za-z0-9_çğıöşüÇĞİÖŞÜ-]*'
sed -n '/^parse_args() {$/,/^parse_args /p' "$SRC_DIR/guvenli-temizlik.sh" \
    | grep -E '^[[:space:]]+--[a-z-]+([[:space:]]*\|[[:space:]]*--[a-z-]+)*\)' \
    | LC_ALL=C.UTF-8 grep -oE -- "$CLI_RE" | sort -u > "$CLI_DIR/parser.txt"
LC_ALL=C.UTF-8 grep -oE -- "$CLI_RE" "$HELP_OUT" | sort -u > "$CLI_DIR/help.txt"
sed -n '/^## Kullanım$/,/^## Birebir/p' "$SRC_DIR/README.md" \
    | LC_ALL=C.UTF-8 grep -oE -- "$CLI_RE" | sort -u > "$CLI_DIR/readme.txt"
for opt in $(comm -23 "$CLI_DIR/parser.txt" "$CLI_DIR/help.txt"); do
    if [[ $opt != --evet ]]; then
        echo "FAIL: ayrıştırıcı seçeneği yardımda yok: $opt" >&2
        exit 1
    fi
done
for opt in $(comm -13 "$CLI_DIR/parser.txt" "$CLI_DIR/help.txt"); do
    echo "FAIL: yardımda olup ayrıştırıcıda olmayan (hayalet) seçenek: $opt" >&2
    exit 1
done
while read -r opt; do
    [[ -n $opt ]] || continue
    if ! grep -Fq -e "$opt" "$SRC_DIR/README.md"; then
        echo "FAIL: yardım seçeneği README'de hiç geçmiyor: $opt" >&2
        exit 1
    fi
done < "$CLI_DIR/help.txt"
for opt in $(comm -23 "$CLI_DIR/readme.txt" "$CLI_DIR/parser.txt"); do
    case $opt in
        --disk-usage | --zamanlayicilar | --kaldır) continue ;;
    esac
    echo "FAIL: README 'Kullanım' bölümünde olup ayrıştırıcıda olmayan seçenek: $opt" >&2
    exit 1
done
sed -n '/^STEP_TABLE=(/,/^)/p' "$SRC_DIR/guvenli-temizlik.sh" \
    | grep -oE '"[a-z]+:' | tr -d '":' | sort -u > "$CLI_DIR/steps-table.txt"
sed -n '/^Adım adları:/,/^$/p' "$SRC_DIR/README.md" \
    | grep -oE '`[a-z]+`' | tr -d '`' | sort -u > "$CLI_DIR/steps-readme.txt"
if ! diff -q "$CLI_DIR/steps-table.txt" "$CLI_DIR/steps-readme.txt" >/dev/null; then
    echo "FAIL: README 'Adım adları' listesi STEP_TABLE ile uyumsuz:" >&2
    diff "$CLI_DIR/steps-table.txt" "$CLI_DIR/steps-readme.txt" >&2 || true
    exit 1
fi
echo "PASS: CLI yüzeyi senkronu (ayrıştırıcı/yardım/README + adım adları)" >&2

# Kontrol: betik sembolik bağlantı üzerinden (.deb düzeni:
# /usr/bin/guvenli-temizlik -> ../lib/guvenli-temizlik/guvenli-temizlik.sh)
# çalışınca SCRIPT_DIR gerçek dizini bulmalı; bulunmazsa yardımcılar
# kaybolur ve ortam doktoru "Yardımcı yok" uyarısı basar.
LINK_LIB="$TEST_HOME/link-lib"
LINK_BIN="$TEST_HOME/link-bin"
mkdir -p "$LINK_LIB" "$LINK_BIN"
cp "$SRC_DIR/guvenli-temizlik.sh" "$SRC_DIR/guvenli-temizlik-safe-delete.py" \
    "$SRC_DIR/guvenli-temizlik-envanter.py" "$LINK_LIB/"
ln -s "../link-lib/guvenli-temizlik.sh" "$LINK_BIN/guvenli-temizlik"
if ! LINK_OUT="$(env HOME="$TEST_HOME" "$LINK_BIN/guvenli-temizlik" --dogrula 2>&1)"; then
    echo "FAIL: sembolik bağlantı üzerinden --dogrula çalışmadı" >&2
    exit 1
fi
if grep -q "Yardımcı yok" <<<"$LINK_OUT"; then
    echo "FAIL: sembolik bağlantı üzerinden yardımcılar bulunamadı (SCRIPT_DIR çözümü bozuk)" >&2
    exit 1
fi
grep -q '\[OK\] Yardımcı' <<<"$LINK_OUT" || {
    echo "FAIL: doktor yardımcısı OK satırı yok" >&2
    exit 1
}
echo "PASS: sembolik bağlantı üzerinden SCRIPT_DIR çözümü" >&2

# Kontrol: .deb düzeni (usr/lib/guvenli-temizlik + usr/bin + usr/lib/systemd/user)
# ortam doktorunda doğru tanınmalı. Bu düzen gerçek /usr'a kurulmadan taklit
# edilir: doktor yolları SCRIPT_DIR'e göre çözemezse arayüz/kurulu betik
# "yok" sanılır ve birimler sürekli "güncel değil" uyarısı verir.
DEB_ROOT="$TEST_HOME/deb-root"
DEB_LIB="$DEB_ROOT/usr/lib/guvenli-temizlik"
DEB_BIN="$DEB_ROOT/usr/bin"
DEB_UNIT="$DEB_ROOT/usr/lib/systemd/user"
DEB_HOME="$TEST_HOME/deb-home"
mkdir -p "$DEB_LIB" "$DEB_BIN" "$DEB_UNIT" "$DEB_HOME/.config/systemd/user"
cp "$SRC_DIR/guvenli-temizlik.sh" "$SRC_DIR/guvenli-temizlik-safe-delete.py" \
    "$SRC_DIR/guvenli-temizlik-envanter.py" "$DEB_LIB/"
# .deb üretimi birimlerdeki %h/.local/bin yolunu /usr/bin'e çevirir.
for _svc in "$SRC_DIR"/systemd/guvenli-temizlik-*.service; do
    sed 's|%h/.local/bin/guvenli-temizlik|/usr/bin/guvenli-temizlik|g' \
        "$_svc" >"$DEB_UNIT/${_svc##*/}"
done
unset _svc
cp "$SRC_DIR"/systemd/guvenli-temizlik-*.timer "$DEB_UNIT/"
cp "$DEB_UNIT"/guvenli-temizlik-*.service "$DEB_UNIT"/guvenli-temizlik-*.timer \
    "$DEB_HOME/.config/systemd/user/"
ln -s ../lib/guvenli-temizlik/guvenli-temizlik.sh "$DEB_BIN/guvenli-temizlik"
printf '#!/bin/sh\nexit 0\n' >"$DEB_BIN/guvenli-temizlik-ui"
chmod +x "$DEB_BIN/guvenli-temizlik-ui"
if ! DEB_OUT="$(env HOME="$DEB_HOME" "$DEB_BIN/guvenli-temizlik" --dogrula 2>&1)"; then
    echo "FAIL: .deb düzeninde --dogrula çalışmadı" >&2
    exit 1
fi
grep -q '\[OK\] Arayüz ikilisi bulundu' <<<"$DEB_OUT" || {
    echo "FAIL: .deb düzeninde arayüz ikilisi bulunamadı" >&2
    exit 1
}
grep -q '\[OK\] Kurulu betik' <<<"$DEB_OUT" || {
    echo "FAIL: .deb düzeninde kurulu betik bulunamadı" >&2
    exit 1
}
if grep -q 'Birim güncel değil' <<<"$DEB_OUT"; then
    echo "FAIL: .deb düzeninde birimler yanlış kaynakla karşılaştırıldı" >&2
    exit 1
fi
echo "PASS: .deb düzeni ortam doktorunda tanınıyor" >&2

# --- Sudoers profilleri: şablonlar, visudo doğrulama, kur/kaldır turu -----
SUDOERS_KUR="$SRC_DIR/scripts/sudoers-kur.sh"
for _sp in olcum apt-cache apt-snap-kaldirma; do
    [[ -f $SRC_DIR/systemd/sudoers-profiles/$_sp.sudoers ]] || {
        echo "FAIL: sudoers profili yok: $_sp" >&2; exit 1; }
    grep -q '@GT_USER@' "$SRC_DIR/systemd/sudoers-profiles/$_sp.sudoers" || {
        echo "FAIL: $_sp profilinde @GT_USER@ yer tutucusu yok" >&2; exit 1; }
    grep -q '^# YAPAMAZ:' "$SRC_DIR/systemd/sudoers-profiles/$_sp.sudoers" || {
        echo "FAIL: $_sp profilinde YAPAMAZ listesi yok" >&2; exit 1; }
done
VISUDO_BIN="$(command -v visudo 2>/dev/null || true)"
[[ -n $VISUDO_BIN ]] || { [[ -x /usr/sbin/visudo ]] && VISUDO_BIN=/usr/sbin/visudo; }
if [[ -n $VISUDO_BIN ]]; then
    for _sp in olcum apt-cache apt-snap-kaldirma tam; do
        _sp_out="$(bash "$SUDOERS_KUR" dogrula "$_sp" 2>&1)" || {
            echo "FAIL: sudoers-kur dogrula $_sp başarısız: $_sp_out" >&2; exit 1; }
        grep -q "$(id -un) ALL=(root)" <<<"$_sp_out" || {
            echo "FAIL: $_sp kullanıcı adıyla işlenmedi: $_sp_out" >&2; exit 1; }
        if grep -q '@GT_USER@' <<<"$_sp_out"; then
            echo "FAIL: $_sp yer tutucusu çıktıda kaldı" >&2; exit 1
        fi
    done
    _tam_cmds="$(bash "$SUDOERS_KUR" dogrula tam 2>/dev/null | grep 'ALL=(root)' | sed 's/.*NOPASSWD: //')"
    _def_cmds="$(grep 'ALL=(root)' "$SRC_DIR/systemd/guvenli-temizlik.sudoers" | sed 's/.*NOPASSWD: //')"
    [[ $_tam_cmds == "$_def_cmds" ]] || {
        echo "FAIL: tam profil varsayılan kuraldan saptı" >&2; exit 1; }
    # DAR VARSAYILAN kilidi (1.0.42): kurulum dosyasının ETKİN satırı
    # (yorum hariç) kaldırma jokerleri taşımaz; açıklamada geçmesi sorun değil.
    grep -v '^#' "$SRC_DIR/systemd/guvenli-temizlik.sudoers" | grep -q 'apt-get purge\|snap remove' && {
        echo "FAIL: varsayılan sudoers dosyası dar değil (etkin satırda apt-get purge/snap remove var)" >&2; exit 1; }
    grep -v '^#' "$SRC_DIR/systemd/guvenli-temizlik.sudoers" | grep -q 'apt clean' || {
        echo "FAIL: varsayılan sudoers dosyası apt clean içermiyor (haftalık temizlik bozulur)" >&2; exit 1; }
    # Geniş kural yalnız profil olarak ve opt-in açıklamayla sürer.
    grep -q 'apt-get purge' "$SRC_DIR/systemd/sudoers-profiles/apt-snap-kaldirma.sudoers" || {
        echo "FAIL: apt-snap-kaldirma profili geniş kuralı kaybetmiş" >&2; exit 1; }
    grep -q 'opt-in' "$SRC_DIR/systemd/sudoers-profiles/apt-snap-kaldirma.sudoers" || {
        echo "FAIL: apt-snap-kaldirma profili opt-in olarak etiketlenmemiş" >&2; exit 1; }
    _olcum_out="$(bash "$SUDOERS_KUR" dogrula olcum 2>/dev/null)"
    grep -q 'yapamaz:.*apt-get purge' <<<"$_olcum_out" || {
        echo "FAIL: olcum profili yapamaz listesini basmadı" >&2; exit 1; }
    SUDOERS_DEST_DIR="$TEST_HOME/sudoers-dest"
    mkdir -p "$SUDOERS_DEST_DIR"
    env GT_SUDOERS_DEST="$SUDOERS_DEST_DIR/guvenli-temizlik" \
        bash "$SUDOERS_KUR" kur apt-cache >"$TEST_HOME/sudoers-kur.out" 2>&1 || {
        echo "FAIL: sudoers-kur kur apt-cache başarısız oldu" >&2; exit 1; }
    [[ $(stat -c %a "$SUDOERS_DEST_DIR/guvenli-temizlik") == 440 ]] || {
        echo "FAIL: kurulan sudoers dosyası 0440 değil" >&2; exit 1; }
    grep -q 'apt clean' "$SUDOERS_DEST_DIR/guvenli-temizlik" || {
        echo "FAIL: apt-cache profili apt clean içermiyor" >&2; exit 1; }
    if grep -v '^#' "$SUDOERS_DEST_DIR/guvenli-temizlik" | grep -q 'apt-get purge'; then
        echo "FAIL: apt-cache profili purge içeriyor (dar profil bozulmuş)" >&2; exit 1
    fi
    env GT_SUDOERS_DEST="$SUDOERS_DEST_DIR/guvenli-temizlik" \
        bash "$SUDOERS_KUR" kaldir >"$TEST_HOME/sudoers-kaldir.out" 2>&1 || {
        echo "FAIL: sudoers-kur kaldir başarısız oldu" >&2; exit 1; }
    [[ ! -e $SUDOERS_DEST_DIR/guvenli-temizlik ]] || {
        echo "FAIL: sudoers-kur kaldir dosyayı silmedi" >&2; exit 1; }
    echo "PASS: sudoers profilleri (visudo doğrulama + kur/kaldır turu)" >&2
else
    echo "PASS: sudoers profilleri (visudo yok; şablon denetimiyle yetinildi)" >&2
fi

# Kontrol: .deb düzenindeki install.sh, birim ve masaüstü kaynaklarını
# SCRIPT_DIR'e göre bulup (paket kökü /usr dışında olsa bile) kurmalı.
cp "$SRC_DIR/install.sh" "$DEB_LIB/install.sh"
mkdir -p "$DEB_ROOT/usr/share/applications"
cp "$SRC_DIR/packaging/guvenli-temizlik.desktop" "$DEB_ROOT/usr/share/applications/"
DEB_STUB="$TEST_HOME/deb-stub"
DEB_INSTALL_HOME="$TEST_HOME/deb-install-home"
mkdir -p "$DEB_STUB" "$DEB_INSTALL_HOME"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$DEB_INSTALL_HOME/systemctl.log" >"$DEB_STUB/systemctl"
chmod +x "$DEB_STUB/systemctl"
if ! env -i HOME="$DEB_INSTALL_HOME" PATH="$DEB_STUB:/usr/bin:/bin" \
    PREFIX="$DEB_INSTALL_HOME/prefix" \
    bash "$DEB_LIB/install.sh" --zamanlayicilar >"$DEB_INSTALL_HOME/kurulum.out" 2>&1; then
    echo "FAIL: .deb düzeni install.sh başarısız" >&2
    exit 1
fi
for _f in guvenli-temizlik guvenli-temizlik-safe-delete.py \
    guvenli-temizlik-envanter.py guvenli-temizlik-ui; do
    if [[ ! -x $DEB_INSTALL_HOME/prefix/bin/$_f ]]; then
        echo "FAIL: .deb düzeni kurulumunda eksik: prefix/bin/$_f" >&2
        exit 1
    fi
done
unset _f
if [[ ! -f $DEB_INSTALL_HOME/.config/systemd/user/guvenli-temizlik-envanter.timer ]]; then
    echo "FAIL: .deb düzeni kurulumunda zamanlayıcı birimi yok" >&2
    exit 1
fi
grep -q '/usr/bin/guvenli-temizlik --envanter' \
    "$DEB_INSTALL_HOME/.config/systemd/user/guvenli-temizlik-envanter.service" || {
    echo "FAIL: .deb biriminin ExecStart yolu paket düzenine çevrilmemiş" >&2
    exit 1
}
if [[ ! -f $DEB_INSTALL_HOME/.local/share/applications/guvenli-temizlik.desktop ]]; then
    echo "FAIL: .deb düzeni kurulumunda masaüstü başlatıcısı yok" >&2
    exit 1
fi
echo "PASS: .deb düzeni install.sh ile kuruluyor" >&2

# Kontrol: root uyarısı da stderr'e gitmeli, stdout boş kalmalı.
# EUID bash'te salt-okunur olduğu için gerçek root, kullanıcı ad alanıyla
# (unshare --map-root-user) taklit edilir; betik bu uyarıdan sonra hiçbir ölçüm
# ya da silme yapmadan çıkar. Ad alanı desteklenmiyorsa test atlanır.
ROOT_OUT="$TEST_HOME/root.out"
ROOT_ERR="$TEST_HOME/root.err"
if unshare --user --map-root-user true 2>/dev/null; then
    if unshare --user --map-root-user env HOME="$TEST_HOME" \
        "$TEST_HOME/guvenli-temizlik.sh" >"$ROOT_OUT" 2>"$ROOT_ERR"; then
        echo "FAIL: root iken betik hata vermeden çalıştı" >&2
        exit 1
    fi
    if [[ -s $ROOT_OUT ]]; then
        echo "FAIL: root uyarısı stdout'a yazıldı" >&2
        exit 1
    fi
    require_text "$ROOT_ERR" "normal kullanıcı olarak çalıştır" || exit 1
    echo "PASS: root uyarısı yalnızca stderr'e yazılıyor" >&2
else
    echo "SKIP: root uyarısı testi (kullanıcı ad alanı kullanılamıyor)" >&2
fi

# Kontrol: etkileşimli mod, stdin bir uçbirim değilken erken ve açık hata
# vermeli. Aksi hâlde hiçbir onay okunamaz ve her adım sessizce "Atlandı."
# olurdu. (--dry-run, --plan ve --apply bu kapıya takılmaz; onlar onay sormaz.)
NOTTY_OUT="$TEST_HOME/notty.out"
NOTTY_ERR="$TEST_HOME/notty.err"
if "$TEST_HOME/guvenli-temizlik.sh" </dev/null >"$NOTTY_OUT" 2>"$NOTTY_ERR"; then
    echo "FAIL: TTY yokken gerçek mod hata vermeden çalıştı" >&2
    exit 1
fi
if [[ -s $NOTTY_OUT ]]; then
    echo "FAIL: TTY hatası stdout'a yazıldı" >&2
    exit 1
fi
require_text "$NOTTY_ERR" "bir uçbirim (TTY) gerektirir" || exit 1
echo "PASS: gerçek mod TTY olmadan çalışmayı reddediyor" >&2

# Kontrol: HOME boş ya da kök dizin ("\"/\") ise betik hiçbir ölçüm/silme
# yapmadan durmalı (HOME=/ iken ev dizini adımları /usr altına uzanırdı).
for bad_home in "" "/" "//" "///"; do
    if env HOME="$bad_home" "$TEST_HOME/guvenli-temizlik.sh" </dev/null \
        >"$NOTTY_OUT" 2>"$NOTTY_ERR"; then
        echo "FAIL: HOME='$bad_home' iken betik çalıştı" >&2
        exit 1
    fi
    if [[ -s $NOTTY_OUT ]]; then
        echo "FAIL: HOME='$bad_home' hatası stdout'a yazıldı" >&2
        exit 1
    fi
    require_text "$NOTTY_ERR" "HOME" || exit 1
done
echo "PASS: HOME boş ya da kök dizinken betik duruyor" >&2

# Kontrol: göreli XDG kökleri yoksayılır (betik ve arayüz aynı yollara
# bakar); mutlak değerler sondaki eğik çizgiler kırpılarak kullanılır.
XDG_HOME_TEST="$TEST_HOME/xdg-home"
mkdir -p "$XDG_HOME_TEST"
XDG_OUT="$TEST_HOME/xdg-rel.out"
env HOME="$XDG_HOME_TEST" XDG_CONFIG_HOME="relative/cfg" XDG_STATE_HOME="relative/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$XDG_OUT" 2>&1 || true
require_text "$XDG_OUT" "$XDG_HOME_TEST/.config/guvenli-temizlik.conf" || exit 1
require_text "$XDG_OUT" "$XDG_HOME_TEST/.local/state/guvenli-temizlik" || exit 1
if grep -q 'relative/' "$XDG_OUT"; then
    echo "FAIL: göreli XDG kökü kullanıldı" >&2
    exit 1
fi
env HOME="$XDG_HOME_TEST" XDG_CONFIG_HOME="$TEST_HOME/xdgcfg//" \
    "$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$XDG_OUT" 2>&1 || true
require_text "$XDG_OUT" "$TEST_HOME/xdgcfg/guvenli-temizlik.conf" || exit 1
if grep -q 'xdgcfg//' "$XDG_OUT"; then
    echo "FAIL: sondaki eğik çizgi kırpılmadı" >&2
    exit 1
fi
echo "PASS: göreli XDG kökleri yoksayılıyor, sondaki eğik çizgiler kırpılıyor" >&2

# Kontrol: göreli çöp kutusu dizini sessizce çalışma dizinine göre
# yorumlanmak yerine açık hatayla durur (gerçek mod PTY ile çalıştırılır;
# --cop-kutusu kuru çalıştırmayla birleştirilemediğinden).
TRASH_REL_OUT="$TEST_HOME/trash-rel.out"
run_real "$TRASH_REL_OUT" "" env HOME="$XDG_HOME_TEST" \
    "$TEST_HOME/guvenli-temizlik.sh" --cop-kutusu relative/trash --sadece big || true
require_text "$TRASH_REL_OUT" "mutlak yol olmalı" || exit 1
echo "PASS: göreli çöp kutusu dizini açık hatayla reddediliyor" >&2

# Kontrol: tehlikeli çöp kutusu kökleri (/, /home, $HOME, /tmp, HOME dışı)
# açıkça reddedilir; trash_cleanup/prune_trash_capacity rm -rf kullandığı
# için bu sınır kritiktir.
for bad_trash in / /home "$XDG_HOME_TEST" /tmp /var/lib/nottrash; do
    TRASH_BAD_OUT="$TEST_HOME/trash-bad.out"
    run_real "$TRASH_BAD_OUT" "" env HOME="$XDG_HOME_TEST" \
        "$TEST_HOME/guvenli-temizlik.sh" --cop-kutusu "$bad_trash" --sadece big || true
    require_text "$TRASH_BAD_OUT" "özel bir alt dizin olmalı" || exit 1
    run_real "$TRASH_BAD_OUT" "" env HOME="$XDG_HOME_TEST" \
        "$TEST_HOME/guvenli-temizlik.sh" --cop-kutusu-temizle "$bad_trash" || true
    require_text "$TRASH_BAD_OUT" "özel bir alt dizin olmalı" || exit 1
done
echo "PASS: tehlikeli çöp kutusu kökleri reddediliyor" >&2

# Kontrol: sudo yoksa pencere koşulu teşhisi (10.1) adımı kaynak penceresi
# kapalı diye G9 ile atlar: anlaşılmaz bir "command not found" ya da sahte
# bir hata yerine açık mesaj, kayıtlı atlama ve sıfır çıkış kodu. (Önceki
# sözleşme — onay sonrası G4 hata + çıkış 1 — teşhisin getirdiği
# ön-denetime göre güncellendi; sudo PATH'te yoksa adım hiç sorulmaz.)
SUDO_STUB="$TEST_HOME/nosudo-bin"
mkdir -p "$SUDO_STUB"
for cmd in bash cut awk date mkdir cat df dirname apt apt-get; do
    real_bin=$(command -v "$cmd" 2>/dev/null) || continue
    ln -sf "$real_bin" "$SUDO_STUB/$cmd"
done
# Araç penceresi açık kalsın diye apt stub'ı: gerçek apt yoksa da teşhis
# araçtan değil kaynaktan (sudo) konuşsun.
for cmd in apt apt-get; do
    if [[ ! -e $SUDO_STUB/$cmd ]]; then
        printf '#!/bin/sh\nexit 0\n' > "$SUDO_STUB/$cmd"
        chmod +x "$SUDO_STUB/$cmd"
    fi
done
cat > "$SUDO_STUB/du" <<'STUBEOF'
#!/bin/sh
printf '104857600\t%s\n' "$1"
STUBEOF
chmod +x "$SUDO_STUB/du"
if [[ -e $SUDO_STUB/sudo ]]; then
    echo "FAIL: sudo stub klasöründe sudo var (kontrol boş olurdu)" >&2
    exit 1
fi
SUDO_OUT="$TEST_HOME/nosudo.out"
SUDO_HOME="$TEST_HOME/nosudo-home"
mkdir -p "$SUDO_HOME/.config" "$SUDO_HOME/.local/state"
# Çıkış kodu run_real üzerinden değil özetten doğrulanır: pencere atlama
# girdiyi okumaz; betik erken çıkar ve besleyici SIGPIPE (141) alabilir.
run_real "$SUDO_OUT" "e" env PATH="$SUDO_STUB" HOME="$SUDO_HOME" \
    XDG_CONFIG_HOME="$SUDO_HOME/.config" XDG_STATE_HOME="$SUDO_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece apt || true
require_text "$SUDO_OUT" "başarısız: 0" || { echo "FAIL: pencere kapalı atlama özeti başarısız 0 demiyor" >&2; exit 1; }
require_text "$SUDO_OUT" "pencere kapalı" || exit 1
require_text "$SUDO_OUT" "sudo bulunamadı" || exit 1
if grep -Eq "başarısız: [1-9]|başarısız \(çıkış kodu" "$SUDO_OUT"; then
    echo "FAIL: pencere kapalı atlama hata gibi raporlandı" >&2
    exit 1
fi
SUDO_JOURNAL="$SUDO_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
# /var/cache/apt/archives test makinesinde yoksa yol penceresi (G8) önce
# gelir; varsa sudo kaynağı (G9). İkisi de atlandi + pencere kodudur.
if [[ -d /var/cache/apt/archives ]]; then
    grep -Eq $'^atlandi\tapt\t[0-9]{4}-.*\tG9$' "$SUDO_JOURNAL" || { echo "FAIL: sudo yokken G9 (kaynak) kaydı yok" >&2; cat "$SUDO_JOURNAL" >&2; exit 1; }
else
    grep -Eq $'^atlandi\tapt\t[0-9]{4}-.*\tG8$' "$SUDO_JOURNAL" || { echo "FAIL: arşiv dizini yokken G8 (yol) kaydı yok" >&2; cat "$SUDO_JOURNAL" >&2; exit 1; }
fi
echo "PASS: sudo yokken adım pencere teşhisiyle atlanıyor (G8/G9)" >&2
rm -rf "$SUDO_HOME"

# Kontrol: docker builder prune ikinci bir onay istememeli ("-f"); aksi hâlde
# gerçek modda temizlik kendi onayından sonra Docker'ın sorusunda asılı kalır.
if ! grep -Fq "docker builder prune -a -f" \
    "$TEST_HOME/guvenli-temizlik.sh"; then
    echo "FAIL: docker builder prune -a -f olmadan çağrılıyor" >&2
    exit 1
fi
echo "PASS: docker builder prune ikinci onay sormuyor (-f)" >&2

# --- Günlük, seçenek kaydı ve sinyal davranışları --------------------------
LOG_PATH="$TEST_STATE/guvenli-temizlik/temizlik.log"
LOG_ROT="$LOG_PATH.1"

# Kontrol: 1 MiB'ı geçen günlük döndürülmeli (tek yedek) ve yeni günlük boş
# başlamış olmalı; aksi hâlde günlük her çalıştırmada biraz daha büyür.
: > "$LOG_PATH"
printf 'ESKI-GUNLUK-ISARETI\n' >> "$LOG_PATH"
yes 'eski-gunluk-satiri' 2>/dev/null | head -c 1200000 >> "$LOG_PATH" || true
if (( $(wc -c <"$LOG_PATH") < 1048576 )); then
    echo "FAIL: döndürme testi için günlük yeterince büyütülemedi" >&2
    exit 1
fi
run_real "$TEST_HOME/log.out" "" "$TEST_HOME/guvenli-temizlik.sh" --sadece pip || true
if [[ ! -f $LOG_ROT ]]; then
    echo "FAIL: büyük günlük döndürülmedi (temizlik.log.1 yok)" >&2
    exit 1
fi
require_text "$LOG_ROT" "eski-gunluk-satiri" || exit 1
if grep -Fq 'eski-gunluk-satiri' "$LOG_PATH"; then
    echo "FAIL: yeni günlük eski satırları da içeriyor (döndürme yapılmamış)" >&2
    exit 1
fi
if (( $(wc -c <"$LOG_PATH") >= 1048576 )); then
    echo "FAIL: yeni günlük hâlâ döndürme eşiğinin üstünde" >&2
    exit 1
fi
echo "PASS: günlük 1 MiB'ı geçince döndürülüyor (temizlik.log.1)" >&2

# Kontrol: seçenekler günlüğe yazılmalı (sonradan hangi ayarlarla çalıştığı
# yalnızca günlükten anlaşılabilsin).
require_text "$LOG_PATH" "Seçenekler:" || exit 1
require_text "$LOG_PATH" "--sadece=pip" || exit 1
echo "PASS: seçenekler günlüğe yazılıyor" >&2

# Kontrol: SIGINT/SIGTERM betiği sessizce kesmemeli; hangi sinyalle kesildiğini
# yazıp 130/143 ile çıkmalı. Betik bloke hâldeyken (yavaş find stub'ı içinde)
# sinyal alınır; betik TTY istediği ve sinyal tüm süreç grubuna gitmesi gerektiği
# için çalıştırma bir PTY + yeni oturum içinde python3 ile yapılır.
SLOW_BIN="$TEST_HOME/slow-bin"
mkdir -p "$SLOW_BIN"
cat > "$SLOW_BIN/find" <<'STUBEOF'
#!/bin/sh
sleep 30
STUBEOF
chmod +x "$SLOW_BIN/find"

check_signal() {
    local sig=$1 expect_code=$2 out rc
    out="$TEST_HOME/sig-$sig.out"
    rc=$(PATH="$SLOW_BIN:$PATH" python3 - "$SRC" "$out" "$sig" <<'PY'
import os, pty, select, signal, subprocess, sys, time
src, out, name = sys.argv[1:4]
master, slave = pty.openpty()
with open(out, 'wb') as fo:
    p = subprocess.Popen([src, '--sadece', 'big'], stdin=slave, stdout=slave,
                         stderr=slave, start_new_session=True)
    os.close(slave)
    time.sleep(3)
    os.killpg(os.getpgid(p.pid), getattr(signal, 'SIG' + name))
    rc = p.wait()
    buf = b''
    while True:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
    try:
        os.close(master)
    except OSError:
        pass
    fo.write(buf)
sys.stdout.write(str(rc))
PY
)
    if [[ $rc -ne $expect_code ]]; then
        echo "FAIL: SIG$sig için çıkış kodu $expect_code beklenirdi (bulunan: $rc)" >&2
        return 1
    fi
    require_text "$out" "Kesildi (SIG$sig)" || return 1
    require_text "$LOG_PATH" "Kesildi (SIG$sig)" || return 1
    echo "PASS: SIG$sig yakalanıyor; mesaj ekrana ve günlüğe yazıldı, çıkış kodu $expect_code" >&2
}

if command -v python3 >/dev/null 2>&1; then
    check_signal INT 130 || exit 1
    check_signal TERM 143 || exit 1
else
    echo "SKIP: sinyal testi (python3 yok)" >&2
fi

# Kontrol: kesinti, adım günlüğünü ve yarım kalan işi bozmamalı.
#  T-A: onay sorusunda SIGINT — adım hiç çalışmamalı; asılı basladi kaydı ve
#       zincir bütünlüğü kalmalı, fixture silinmemeli.
#  T-B: temizlik sürerken SIGINT (docker stub temizlik komutunda uyur) —
#       basladi asılı kalmalı, terminal olay uydurulmamalı.
# Sürücü: PTY + yeni oturum + süreç grubuna sinyal (check_signal ile aynı desen).
if command -v python3 >/dev/null 2>&1; then
cat > "$TEST_HOME/drive_interrupt.py" <<'DRVPYEOF'
import os, pty, select, signal, subprocess, sys, time

out_path, signame, mark, send, settle = sys.argv[1:6]
cmd = sys.argv[6:]
master, slave = pty.openpty()
p = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                     start_new_session=True)
os.close(slave)
buf = b""

def pump(seconds, until=None):
    global buf
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.2)
        if master in r:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                return False
            if not chunk:
                return False
            buf += chunk
            if until and until.encode() in buf:
                return True
    return until is not None and until.encode() in buf

pump(25, mark)
if send != "-":
    os.write(master, send.encode())
if float(settle) > 0:
    time.sleep(float(settle))
try:
    os.killpg(os.getpgid(p.pid), getattr(signal, "SIG" + signame))
except (ProcessLookupError, PermissionError):
    pass
rc = p.wait()
pump(3)
try:
    os.close(master)
except OSError:
    pass
with open(out_path, "wb") as f:
    f.write(buf)
sys.stdout.write(str(rc))
DRVPYEOF

drive_sig() {
    local out=$1 sig=$2 mark=$3 send=$4 settle=$5
    shift 5
    python3 "$TEST_HOME/drive_interrupt.py" "$out" "$sig" "$mark" "$send" "$settle" "$@"
}

# Günlük zinciri: her olay satırının ardından # zincir satırı gelmeli ve
# dosya zincir satırıyla bitmelidir (yarım yazılmış kayıt kalmadığının kanıtı).
journal_chain_paired() {
    local f=$1 ev zinc
    ev=$(grep -vc '^# zincir' "$f" || true)
    zinc=$(grep -c '^# zincir' "$f" || true)
    [[ -n $ev && $ev == "$zinc" ]] || return 1
    [[ $(tail -n 1 "$f") == '# zincir'* ]]
}

step_journal_count() {
    # $1: dosya, $2: durum, $3: adım kimliği
    grep -Ec "^$2"$'\t'"$3"$'\t' "$1" || true
}

# --- T-A: onay sorusunda kesinti -------------------------------------------
SIGINT_HOME="$TEST_HOME/sigint-home"
mkdir -p "$SIGINT_HOME/proj/__pycache__" "$SIGINT_HOME/.config" "$SIGINT_HOME/.local/state"
printf 'xxxxxx\n' > "$SIGINT_HOME/proj/__pycache__/a.pyc"
SIGINT_JOURNAL="$SIGINT_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
rc=$(
    export HOME="$SIGINT_HOME" XDG_CONFIG_HOME="$SIGINT_HOME/.config" \
        XDG_STATE_HOME="$SIGINT_HOME/.local/state"
    drive_sig "$TEST_HOME/sigint-prompt.out" INT '[e/H]' - 0 \
        "$TEST_HOME/guvenli-temizlik.sh" --sadece pycache
)
if [[ $rc != 130 ]]; then
    echo "FAIL: onayda SIGINT çıkış kodu 130 olmalı (bulunan: $rc)" >&2
    tail -20 "$TEST_HOME/sigint-prompt.out" >&2
    exit 1
fi
require_text "$TEST_HOME/sigint-prompt.out" "kesilen adım: Python __pycache__ dizinleri" || exit 1
if [[ ! -f $SIGINT_HOME/proj/__pycache__/a.pyc ]]; then
    echo "FAIL: onay aşamasında kesilen adım fixture'ı sildi" >&2
    exit 1
fi
if [[ $(step_journal_count "$SIGINT_JOURNAL" basladi pycache) != 1 ]]; then
    echo "FAIL: kesintide tek basladi kaydı beklenirdi" >&2
    cat "$SIGINT_JOURNAL" >&2
    exit 1
fi
for st in bitti hata atlandi; do
    if [[ $(step_journal_count "$SIGINT_JOURNAL" "$st" pycache) != 0 ]]; then
        echo "FAIL: kesintide $st kaydı uydurulmamalı" >&2
        cat "$SIGINT_JOURNAL" >&2
        exit 1
    fi
done
journal_chain_paired "$SIGINT_JOURNAL" || { echo "FAIL: kesinti sonrası zincir bütünlüğü bozuldu" >&2; exit 1; }
require_text "$SIGINT_HOME/.local/state/guvenli-temizlik/temizlik.log" "Kesildi (SIGINT); adım: Python __pycache__ dizinleri" || exit 1
echo "PASS: onayda kesinti (130, asılı basladi, zincir sağlam, fixture sağlam)" >&2
rm -rf "$SIGINT_HOME"

# --- T-B: temizlik sürerken kesinti (yavaş docker temizliği) ----------------
SIGD_BIN="$TEST_HOME/sigd-bin"
SIGD_HOME="$TEST_HOME/sigd-home"
mkdir -p "$SIGD_BIN" "$SIGD_HOME/.config" "$SIGD_HOME/.local/state"
cat > "$SIGD_BIN/df.txt" <<'EOF'
Images space usage:

REPOSITORY   TAG   IMAGE ID   CREATED   SIZE   SHARED SIZE   UNIQUE SIZE   CONTAINERS

Containers space usage:

CONTAINER ID   IMAGE   COMMAND   LOCAL VOLUMES   SIZE   CREATED   STATUS   NAMES

Build cache usage: 1.5GB

CACHE ID    CACHE TYPE   SIZE     CREATED        LAST USED      USAGE   SHARED
aaaa        regular      500MB    2 weeks ago    3 days ago     0       true
EOF
cat > "$SIGD_BIN/docker" <<STUBEOF
#!/bin/sh
case "\$*" in
    *"builder prune"*) sleep 30 ;;
    *"system df -v"*) cat "$SIGD_BIN/df.txt" ;;
esac
exit 0
STUBEOF
chmod +x "$SIGD_BIN/docker"
SIGD_JOURNAL="$SIGD_HOME/.local/state/guvenli-temizlik/islem-gunlugu-adimlar.tsv"
rc=$(
    export HOME="$SIGD_HOME" XDG_CONFIG_HOME="$SIGD_HOME/.config" \
        XDG_STATE_HOME="$SIGD_HOME/.local/state" PATH="$SIGD_BIN:$PATH"
    drive_sig "$TEST_HOME/sigd-clean.out" INT '[e/H]' "$(printf 'e\n')" 2 \
        "$TEST_HOME/guvenli-temizlik.sh" --sadece docker
)
if [[ $rc != 130 ]]; then
    echo "FAIL: temizlikte SIGINT çıkış kodu 130 olmalı (bulunan: $rc)" >&2
    tail -20 "$TEST_HOME/sigd-clean.out" >&2
    exit 1
fi
require_text "$TEST_HOME/sigd-clean.out" "kesilen adım: Docker kullanılmayan imajlar ve build cache" || exit 1
if [[ $(step_journal_count "$SIGD_JOURNAL" basladi docker) != 1 ]]; then
    echo "FAIL: kesintide tek basladi (docker) kaydı beklenirdi" >&2
    cat "$SIGD_JOURNAL" >&2
    exit 1
fi
for st in bitti hata atlandi; do
    if [[ $(step_journal_count "$SIGD_JOURNAL" "$st" docker) != 0 ]]; then
        echo "FAIL: kesintide $st (docker) kaydı uydurulmamalı" >&2
        cat "$SIGD_JOURNAL" >&2
        exit 1
    fi
done
journal_chain_paired "$SIGD_JOURNAL" || { echo "FAIL: kesinti sonrası zincir bütünlüğü bozuldu (docker)" >&2; exit 1; }
echo "PASS: temizlik sürerken kesinti (130, asılı basladi, zincir sağlam)" >&2
rm -rf "$SIGD_BIN" "$SIGD_HOME"
else
    echo "SKIP: kesinti dayanıklılığı testi (python3 yok)" >&2
fi

# --- Eşikler, journal ölçümü ve örnek okuma azaltması -----------------------
TH="$TEST_HOME/thresh"
mkdir -p "$TH"

# Kontrol: MIN_FILE_BYTES ve BIG_LIST_LIMIT ortam değişkeniyle ayarlanabilmeli.
# 5 dosya var, sınır 2 → yalnızca 2 satır listelenir; MIN_FILE_BYTES=4096 ile
# (dosyalar 2048 bayt) hiçbir dosya listelenmez.
for i in 1 2 3 4 5; do
    head -c 2048 /dev/zero > "$TH/f$i.bin"
done
BIG_OUT="$TEST_HOME/big.out"
env HOME="$TH" MIN_FILE_BYTES=1024 BIG_LIST_LIMIT=2 \
    "$SRC" --dry-run --sadece big >"$BIG_OUT" 2>&1 || true
listed=$(grep -c '^ *[0-9][0-9]*)' "$BIG_OUT" 2>/dev/null || true)
if [[ $listed -ne 2 ]]; then
    echo "FAIL: BIG_LIST_LIMIT=2 iken $listed satır listelendi" >&2
    exit 1
fi
MIN_OUT="$TEST_HOME/big-min.out"
env HOME="$TH" MIN_FILE_BYTES=4096 "$SRC" --dry-run --sadece big >"$MIN_OUT" 2>&1 || true
require_text "$MIN_OUT" "ve üzeri dosya bulunamadı" || exit 1
echo "PASS: eşikler (MIN_FILE_BYTES/BIG_LIST_LIMIT) ortamdan ayarlanıyor" >&2

# Kontrol: HOME gizli bir dizin altındaysa tarama boş dönmemeli; gizli yol
# dışlaması HOME'a göredir, mutlak yol kalıbı tüm dosyaları elerdi.
HH="$TEST_HOME/.hidden-home"
mkdir -p "$HH/sub/.gizli" "$HH/.gizli2"
for i in 1 2 3; do head -c 2048 /dev/zero > "$HH/sub/h$i.bin"; done
head -c 2048 /dev/zero > "$HH/sub/.gizli/sakli.bin"
head -c 2048 /dev/zero > "$HH/.gizli2/sakli2.bin"
head -c 2048 /dev/zero > "$HH/.sakli.bin"
HID_OUT="$TEST_HOME/big-hidden.out"
env HOME="$HH" MIN_FILE_BYTES=1024 BIG_LIST_LIMIT=15 \
    "$SRC" --dry-run --sadece big >"$HID_OUT" 2>&1 || true
listed=$(grep -c '^ *[0-9][0-9]*)' "$HID_OUT" 2>/dev/null || true)
if [[ $listed -ne 3 ]]; then
    echo "FAIL: gizli HOME altında $listed satır listelendi (3 bekleniyor)" >&2
    exit 1
fi
if grep -q 'sakli' "$HID_OUT"; then
    echo "FAIL: gizli yol dosyası listeye girdi" >&2
    exit 1
fi
echo "PASS: gizli HOME altında tarama çalışıyor, gizli yollar dışlanıyor" >&2

# Kontrol: HOME sondaki eğik çizgi(ler)le verilirse kırpılır ve tarama
# (HOME önek karşılaştırmaları) bozulmadan çalışır.
SUB_OUT="$TEST_HOME/big-trailslash.out"
env HOME="$TH//" MIN_FILE_BYTES=1024 BIG_LIST_LIMIT=15 \
    "$SRC" --dry-run --sadece big >"$SUB_OUT" 2>&1 || true
listed=$(grep -c '^ *[0-9][0-9]*)' "$SUB_OUT" 2>/dev/null || true)
if [[ $listed -ne 5 ]]; then
    echo "FAIL: sondaki eğik çizgili HOME ile $listed satır listelendi (5 bekleniyor)" >&2
    exit 1
fi
echo "PASS: sondaki eğik çizgili HOME kırpılıyor, tarama çalışıyor" >&2

# Kontrol: HOME'un kendi yolunda node_modules bileşeni varsa tarama boş
# dönmemeli; HOME altındaki node_modules ise yine dışlanmalı.
NH="$TEST_HOME/node_modules/fakehome"
mkdir -p "$NH/proj" "$NH/proj/node_modules/pkg" "$NH/venv"
head -c 2048 /dev/zero > "$NH/proj/normal.bin"
head -c 2048 /dev/zero > "$NH/proj/node_modules/pkg/dep.bin"
head -c 2048 /dev/zero > "$NH/venv/sanal.bin"
NM_OUT="$TEST_HOME/big-nodemodules.out"
env HOME="$NH" MIN_FILE_BYTES=1024 BIG_LIST_LIMIT=15 \
    "$SRC" --dry-run --sadece big >"$NM_OUT" 2>&1 || true
listed=$(grep -c '^ *[0-9][0-9]*)' "$NM_OUT" 2>/dev/null || true)
if [[ $listed -ne 1 ]]; then
    echo "FAIL: node_modules'lu HOME altında $listed satır listelendi (1 bekleniyor)" >&2
    exit 1
fi
if grep -qE 'dep\.bin|sanal\.bin' "$NM_OUT"; then
    echo "FAIL: node_modules/venv dosyası listeye girdi" >&2
    exit 1
fi
echo "PASS: node_modules HOME altında tarama çalışıyor, alt node_modules dışlanıyor" >&2

# Kontrol: LOG_MAX_BYTES ortamdan ayarlanabilmeli (8192 bayt eşiği; adım
# sayısı arttıkça koşu günlüğü sabit satırlarla büyür, tavan ona göre seçilir).
: > "$LOG_PATH"
printf 'ESKI-LOG-%s\n' "$(head -c 8300 /dev/zero | tr '\0' 'x')" >> "$LOG_PATH"
if (( $(wc -c <"$LOG_PATH") < 8192 )); then
    echo "FAIL: döndürme testi için günlük yeterince büyütülemedi" >&2
    exit 1
fi
run_real "$TEST_HOME/log-param.out" "" \
    env LOG_MAX_BYTES=8192 "$TEST_HOME/guvenli-temizlik.sh" --sadece pip || true
if [[ ! -f $LOG_ROT ]]; then
    echo "FAIL: LOG_MAX_BYTES=8192 iken günlük döndürülmedi" >&2
    exit 1
fi
require_text "$LOG_ROT" "ESKI-LOG-" || exit 1
if (( $(wc -c <"$LOG_PATH") >= 8192 )); then
    echo "FAIL: yeni günlük hâlâ 8192 bayt eşiğinin üstünde" >&2
    exit 1
fi
echo "PASS: LOG_MAX_BYTES ortamdan ayarlanıyor" >&2

# Kontrol: journal ölçümü journalctl --disk-usage sonucunu kullanmalı ve
# virgüllü ondalığı da ayrıştırmalı (du'ya düşmemeli).
JBIN="$TEST_HOME/jbin"
mkdir -p "$JBIN"
cat > "$JBIN/journalctl" <<'STUBEOF'
#!/bin/sh
printf 'Archived and active journals take up 1,5G in the file system.\n'
STUBEOF
cat > "$JBIN/du" <<'STUBEOF'
#!/bin/sh
printf '999999999999\t/x\n'
STUBEOF
chmod +x "$JBIN/journalctl" "$JBIN/du"
JOUT="$TEST_HOME/journal.out"
PATH="$JBIN:$PATH" LC_ALL=C env HOME="$TH" \
    "$SRC" --dry-run --sadece journal >"$JOUT" 2>&1 || true
require_text "$JOUT" "Tahmini kazanç: 1.5 GB" || exit 1
# Virgül yerine nokta içeren çıktı da ayrıştırılmalı.
cat > "$JBIN/journalctl" <<'STUBEOF'
#!/bin/sh
printf 'Archived and active journals take up 512M in the file system.\n'
STUBEOF
JOUT2="$TEST_HOME/journal2.out"
PATH="$JBIN:$PATH" LC_ALL=C env HOME="$TH" \
    "$SRC" --dry-run --sadece journal >"$JOUT2" 2>&1 || true
require_text "$JOUT2" "Tahmini kazanç: 512.0 MB" || exit 1
echo "PASS: journal ölçümü journalctl --disk-usage'ı kullanıyor (du'ya düşmez)" >&2

# Kontrol: journalctl yoksa ya da çıktı ayrıştırılamazsa dizin boyutlarına düşülür.
rm -f "$JBIN/journalctl"
JOUT3="$TEST_HOME/journal3.out"
PATH="$JBIN:$PATH" LC_ALL=C env HOME="$TH" \
    "$SRC" --dry-run --sadece journal >"$JOUT3" 2>&1 || true
# Düşüş yolunda bir hata mesajı olmamalı; çıktı "0 B" olabilir (dizin yok) —
# sadece komutun çökmemesi ve "Tahmini kazanç" satırı olması yeterli.
require_text "$JOUT3" "Tahmini kazanç:" || exit 1
echo "PASS: journalctl yoksa dizin boyutlarına düşülüyor" >&2

# Kontrol: birebir aynı dosya gruplamasında küçük dosyalar (size <= SAMPLE_BYTES)
# yalnızca baş kısmı okunur; tail çağrısı yapılmaz. Büyük dosyalarda hem baş hem
# son okunur.
DBIN="$TEST_HOME/dbin"
mkdir -p "$DBIN"
real_head=$(command -v head)
real_tail=$(command -v tail)
cat > "$DBIN/head" <<STUBEOF
#!/bin/sh
printf 'head %s\n' "\$*" >> "\$SAMPLE_LOG"
exec "$real_head" "\$@"
STUBEOF
cat > "$DBIN/tail" <<STUBEOF
#!/bin/sh
printf 'tail %s\n' "\$*" >> "\$SAMPLE_LOG"
exec "$real_tail" "\$@"
STUBEOF
chmod +x "$DBIN/head" "$DBIN/tail"
DH="$TEST_HOME/dh"
mkdir -p "$DH"
head -c 200 /dev/zero > "$DH/kucuk-a.bin"
cp "$DH/kucuk-a.bin" "$DH/kucuk-b.bin"
head -c 200000 /dev/urandom > "$DH/buyuk-a.bin"
cp "$DH/buyuk-a.bin" "$DH/buyuk-b.bin"
SAMPLE_LOG="$TEST_HOME/sample.log"
: > "$SAMPLE_LOG"
DOUT="$TEST_HOME/dup-sample.out"
PATH="$DBIN:$PATH" SAMPLE_LOG="$SAMPLE_LOG" env HOME="$DH" MIN_FILE_BYTES=64 \
    "$SRC" --dry-run --sadece dup >"$DOUT" 2>&1 || true
heads=$(grep -c '^head -c' "$SAMPLE_LOG" 2>/dev/null || true)
tails=$(grep -c '^tail -c' "$SAMPLE_LOG" 2>/dev/null || true)
groups=$(grep -c '^  Aynı içerik:' "$DOUT" 2>/dev/null || true)
if [[ $heads -ne 4 ]]; then
    echo "FAIL: head -c çağrı sayısı 4 beklenirdi (bulunan: $heads)" >&2
    exit 1
fi
if [[ $tails -ne 2 ]]; then
    echo "FAIL: tail -c çağrı sayısı 2 beklenirdi (bulunan: $tails)" >&2
    exit 1
fi
if [[ $groups -ne 2 ]]; then
    echo "FAIL: 2 grup listelenmeli (bulunan: $groups)" >&2
    exit 1
fi
echo "PASS: küçük dosyalar tek okuma, büyük dosyalar baş+son okuma (head=$heads tail=$tails)" >&2

# --- Yeni maddeler: tarama kapsamı, JSON raporu -----------------------------
# Kontrol: tarama kapsamı ve sınırları dup/big adımlarında açıkça raporlanmalı.
SCOPE_OUT="$TEST_HOME/scope.out"
env HOME="$TH" "$SRC" --dry-run --sadece dup >/dev/null 2>&1 || true
env HOME="$TH" "$SRC" --dry-run --sadece big >"$SCOPE_OUT" 2>&1 || true
require_text "$SCOPE_OUT" "Tarama kapsamı:" || exit 1
require_text "$SCOPE_OUT" "Dışarıda:" || exit 1
echo "PASS: tarama kapsamı ve dışarıda bırakılanlar raporlanıyor" >&2

# Kontrol: kuru çalıştırmada --json geçerli bir JSON raporu yazmalı ve metin
# çıktıya dokunmamalı (toplam satırı hâlâ var).
JSON_OUT="$TEST_HOME/report.json"
JSON_STDOUT="$TEST_HOME/json-stdout.out"
env HOME="$TH" "$SRC" --dry-run --json "$JSON_OUT" >"$JSON_STDOUT" 2>&1 || true
python3 - "$JSON_OUT" "$JSON_STDOUT" <<'PY'
import json, sys
path, out_path = sys.argv[1], sys.argv[2]
with open(path) as f:
    d = json.load(f)
assert 'total_bytes' in d and 'steps' in d
assert isinstance(d['steps'], list) and len(d['steps']) > 0
for s in d['steps']:
    assert 'name' in s and 'estimate' in s
with open(out_path) as f:
    text = f.read()
assert 'TOPLAM (ölçülebilen)' in text
PY
echo "PASS: --json geçerli JSON üretiyor, metin çıktı korunuyor" >&2

# --- --kesif: salt okunur sistem şişmesi taraması ---------------------------
# Ayrı geçici HOME/XDG_STATE_HOME kullanılır. du/journalctl stub'lanır: test
# gerçek /var'ı (ör. GB'larca Docker dizini) taramaz; sabit ama birbirinden
# farklı boyutlarla hızlı ve deterministik kalır. Üç şey sınanır:
#  1) salt okunur: ev ve state dizinlerinde dosya silinmez, taşınmaz, değişmez,
#  2) --kesif --json geçerli, doğru alanlı ve büyükten küçüğe sıralı rapor yazar;
#     listede olmayan büyük dizinleri ekler (sabit noktaların atalarına iner),
#     sabit noktalarla çakışanı ve zaten sayılanın çocuğunu eklemez,
#  3) --kesif diğer modlarla birleştirilince reddedilir ve stdout boş kalır.
KESIF_HOME="$TEST_HOME/kesif-home"
KESIF_STATE="$TEST_HOME/kesif-state"
KESIF_JSON="$TEST_HOME/kesif-report.json"
KESIF_OUT="$TEST_HOME/kesif.out"
KESIF_BIN="$TEST_HOME/kesif-bin"
mkdir -p "$KESIF_HOME/.cache/kesif" "$KESIF_HOME/.cache/thumbnails" "$KESIF_HOME/.npm/_cacache" \
    "$KESIF_HOME/.local/share/Trash/files" "$KESIF_HOME/buyuk-klasor" \
    "$KESIF_HOME/kucuk-klasor" "$KESIF_STATE" "$KESIF_BIN"
printf 'onbellek-dokunma' > "$KESIF_HOME/.cache/kesif/cache.bin"
printf 'npm-dokunma' > "$KESIF_HOME/.npm/_cacache/npm.bin"
printf 'cop-dokunma' > "$KESIF_HOME/.local/share/Trash/files/cop.bin"
printf 'belge-dokunma' > "$KESIF_HOME/belge.bin"

# Sabit boyutlar bilerek farklı: sıralama doğrulaması boş yere geçemez.
cat > "$KESIF_BIN/du" <<'STUBEOF'
#!/bin/sh
path=""
depth=""
prev=""
for arg in "$@"; do
    case $prev in
        -d) depth=$arg ;;
    esac
    case $arg in
        -*) ;;
        *) path=$arg ;;
    esac
    prev=$arg
done
# du -d N gibi davran: N verilmemişse yalnızca dizinin kendisi yazılır.
depth=${depth:-0}
# Ev taraması: sabit noktanın atası (~/.local) kendisi rapora girmemeli, ama
# çakışmayan alt dizini (~/.local/share/depo) girmeli. Üst düzey bir dizin zaten
# rapora giriyorsa çocuğu ikinci kez sayılmamalı. Alt satırlar -d değerine bağlı:
# derinlik düşürülürse test bunu yakalar.
case $path in
    "$HOME/.local")
        printf '2000000000\t%s/.local\n' "$HOME"
        if [ "$depth" -ge 1 ]; then printf '1900000000\t%s/.local/share\n' "$HOME"; fi
        if [ "$depth" -ge 2 ]; then printf '800000000\t%s/.local/share/depo\n' "$HOME"; fi
        exit 0
        ;;
    "$HOME/buyuk-klasor")
        printf '900000000\t%s/buyuk-klasor\n' "$HOME"
        if [ "$depth" -ge 1 ]; then printf '850000000\t%s/buyuk-klasor/alt\n' "$HOME"; fi
        exit 0
        ;;
esac

# /var (derinlik 2) taraması: biri sabit noktanın atası (/var/lib/apt), biri
# gerçekten yeni (/var/lib/buyukdizin). Yalnızca ikincisi rapora girmeli.
if [ "$path" = "/var" ]; then
    printf '500000000\t/var/lib/apt\n'
    printf '700000000\t/var/lib/buyukdizin\n'
    exit 0
fi
case $path in
    */systemd/coredump) size=5000000 ;;
    */lib/flatpak) size=900000000 ;;
    */apt/lists) size=128000000 ;;
    */apt/archives) size=12345678 ;;
    */.cache|*/.cache/*)
        # İzin hatasına rağmen kısmi toplam yazılıyor: durum "partial" olmalı,
        # kısmi boyut tam "ok" gibi sunulmamalı (toplama girer ama işaretli).
        echo "du: cannot read directory '$path/alt': Permission denied" >&2
        printf '600000000\t%s\n' "$path"
        exit 1
        ;;
    # İzin dışı ölçüm hatası: du çıktı vermeden düşüyor, stderr'de izin mesajı
    # yok. Betik bunu "denied" değil "error" saymalı; yoksa kullanıcıyı
    # gereksiz yere root ile çalıştırmaya yönlendirir.
    */.npm) exit 1 ;;
    */buyuk-klasor) size=900000000 ;;
    # İzin hatası: du "Permission denied" yazıp düşüyor. Bu satır "denied"
    # olmalı; ayrıca kullanıcıya yetki önerisi gösterilmeli.
    */Trash)
        echo "du: cannot read directory '$path': Permission denied" >&2
        exit 1
        ;;
    */var/tmp) size=0 ;;
    # /var/log journald dizini dışlanarak ölçülmeli. Dışlama bayrağı gelmezse
    # farklı (yanlış) boyut döner; JSON kontrolü doğru olanı bekler.
    /var/log)
        case " $* " in
            *" --exclude=journal "*) printf '4000000\t/var/log\n' ;;
            *) printf '999999999\t/var/log\n' ;;
        esac
        exit 0
        ;;
    *) size=1000 ;;
esac
printf '%s\t%s\n' "$size" "$path"
STUBEOF
cat > "$KESIF_BIN/journalctl" <<'STUBEOF'
#!/bin/sh
printf 'Archived and active journals take up 7M in the file system.\n'
STUBEOF
chmod +x "$KESIF_BIN/du" "$KESIF_BIN/journalctl"

# Silme/taşınma kanıtı: çalıştırma öncesi tam kopya ile sonrası diff -r.
# (diff -r içerik, eklenen ve eksilen yolları karşılaştırır; mtime/atime
# karşılaştırmaz, okuma atime'ı zaten değişiklik sayılmamalı.)
cp -a "$KESIF_HOME" "$TEST_HOME/kesif-home-before"
cp -a "$KESIF_STATE" "$TEST_HOME/kesif-state-before"

if ! PATH="$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF_JSON" >"$KESIF_OUT" 2>&1; then
    echo "FAIL: --kesif sıfır olmayan kodla çıktı" >&2
    cat "$KESIF_OUT" >&2
    exit 1
fi
require_text "$KESIF_OUT" "SİSTEM ŞİŞMESİ KEŞFİ (salt okunur)" || exit 1
require_text "$KESIF_OUT" "hiçbir dosya silmez" || exit 1
# Ölçülemeyen satır tabloda boyut yerine "ölçülemedi" gösterir ve altta sayılır.
# İzin hatası ile yetki dışı ölçüm hatası ayrı sayılır ve ayrı öneri alır.
require_text "$KESIF_OUT" "ölçülemedi" || exit 1
require_text "$KESIF_OUT" "Yetki nedeniyle ölçülemeyen:" || exit 1
require_text "$KESIF_OUT" "Ölçüm hatası nedeniyle ölçülemeyen:" || exit 1
require_text "$KESIF_OUT" "yetki yok: bu konum okunamıyor" || exit 1
require_text "$KESIF_OUT" "ölçüm başarısız: boyut alınamadı" || exit 1
require_text "$KESIF_OUT" "Kısmen ölçülen:" || exit 1
require_text "$KESIF_OUT" "kısmi ölçüm:" || exit 1
# Ek tarama ev taramasında da kısmi kaldı (.cache stub'ı hata veriyor): rapor
# bunu bildirmeli; listede olmayan dizinler sessizce eksik kalmaz.
require_text "$KESIF_OUT" "ek tarama tamamlanamadı" || exit 1
# "root ile çalıştır" yalnızca izin hatası olan satırda geçmeli; genel ölçüm
# hatasında bu öneri yanlış yönlendirme olur.
python3 - "$KESIF_OUT" "$KESIF_HOME" <<'PY'
import sys
text_path, home = sys.argv[1], sys.argv[2]
with open(text_path) as handle:
    lines = handle.read().splitlines()
def detail_for(path):
    for index, line in enumerate(lines):
        if path in line and "ölçülemedi" in line:
            return lines[index + 1] if index + 1 < len(lines) else ""
    raise AssertionError(f"{path} satırı çıktıda yok")
npm_detail = detail_for(home + "/.npm")
assert "ölçüm başarısız" in npm_detail, npm_detail
assert "root" not in npm_detail, npm_detail
trash_detail = detail_for(home + "/.local/share/Trash")
assert "yetki yok" in trash_detail, trash_detail
assert "yükseltilmiş yetki" in trash_detail, trash_detail
PY
if ! diff -r "$TEST_HOME/kesif-home-before" "$KESIF_HOME" >&2; then
    echo "FAIL: --kesif ev dizininde dosya sildi, taşıdı ya da değiştirdi" >&2
    exit 1
fi
if ! diff -r "$TEST_HOME/kesif-state-before" "$KESIF_STATE" >&2; then
    echo "FAIL: --kesif XDG_STATE_HOME altında dosya oluşturdu ya da değiştirdi" >&2
    exit 1
fi
echo "PASS: --kesif salt okunur (ev dizini ve XDG_STATE_HOME değişmedi)" >&2

# JSON: geçerli, beklenen alanlarla, büyükten küçüğe sıralı; toplam yalnızca
# ölçülebilen (status=ok ya da partial) konumları kapsamalı. Ev önbelleği
# satırı, $HOME'un KESIF_SPOTS içinde doğru genişlediğini kanıtlar.
python3 - "$KESIF_JSON" "$KESIF_HOME" <<'PY'
import json, sys
path, home = sys.argv[1], sys.argv[2]
with open(path) as handle:
    report = json.load(handle)
assert report["schema_version"] == 1, report.get("schema_version")
assert isinstance(report["total_bytes"], int) and report["total_bytes"] > 0
spots = report["spots"]
assert isinstance(spots, list) and spots, "rapor boş"
required = {"path", "label", "hint", "step", "bytes", "status", "note"}
# Ek tarama durumu üst-seviye alandır: nokta taramanın tamamı kısmi kaldıysa
# doğru bildirilmeli (stub .cache'i ev ek taramasında da kısmi bırakıyor).
assert isinstance(report["extra_scan_partial"], bool)
assert report["extra_scan_partial"] is True, report["extra_scan_partial"]
for spot in spots:
    assert required <= set(spot), spot
    assert isinstance(spot["path"], str) and spot["path"], spot
    assert isinstance(spot["bytes"], int) and spot["bytes"] >= 0
    assert spot["status"] in ("ok", "partial", "denied", "error", "missing"), spot
    assert isinstance(spot["note"], str), spot
    assert spot["hint"], spot
sizes = [spot["bytes"] for spot in spots]
assert sizes == sorted(sizes, reverse=True), sizes
assert report["total_bytes"] == sum(
    spot["bytes"] for spot in spots if spot["status"] in ("ok", "partial")
)
cache = [spot for spot in spots if spot["path"] == home + "/.cache/thumbnails"]
assert cache, "geçici ev dizininin .cache/thumbnails satırı raporda yok"
# Stub kısmi toplam yazıyor: satır $HOME/.cache/thumbnails'i ölçmeli, ev dizinini ya da başka bir
# yolu değil (yanlış genişleme 1000 bayta düşer ve burada yakalanır).
assert cache[0]["bytes"] == 600000000, cache[0]
assert cache[0]["status"] == "partial", cache[0]
# Listede olmayan büyük dizinler: eşik üstü ikisi de raporda olmalı.
extra = [spot for spot in spots if spot["path"] in (home + "/buyuk-klasor", "/var/lib/buyukdizin")]
assert {spot["path"] for spot in extra} == {home + "/buyuk-klasor", "/var/lib/buyukdizin"}, extra
assert {spot["bytes"] for spot in extra} == {900000000, 700000000}, extra
assert all(spot["label"] == "Listede olmayan büyük dizin" for spot in extra), extra
# Eşik altı dizin, sabit noktanın atası ve sabit noktanın kendisi yinelenmemeli.
assert not [spot for spot in spots if spot["path"] == home + "/kucuk-klasor"]
assert not [spot for spot in spots if spot["path"] == "/var/lib/apt"]
assert sum(1 for spot in spots if spot["path"] == home + "/.cache/thumbnails") == 1, "sabit nokta iki kez sayıldı"
# İzin hatası status=denied, yetki dışı ölçüm hatası status=error olmalı; ikisi
# de boyut toplamına girmemeli ve arayüz bu satırlarda "ölçülemedi" yazar.
npm = [spot for spot in spots if spot["path"] == home + "/.npm"]
assert len(npm) == 1, npm
assert npm[0]["status"] == "error", npm[0]
assert npm[0]["bytes"] == 0, npm[0]
assert npm[0]["label"], npm[0]
trash = [spot for spot in spots if spot["path"] == home + "/.local/share/Trash"]
assert len(trash) == 1, trash
assert trash[0]["status"] == "denied", trash[0]
assert trash[0]["bytes"] == 0, trash[0]
assert trash[0]["label"], trash[0]
# Sabit noktanın atası kendisi yazılmaz; çakışmayan alt dizini yazılır.
assert not [spot for spot in spots if spot["path"] in (home + "/.local", home + "/.local/share")]
depo = [spot for spot in spots if spot["path"] == home + "/.local/share/depo"]
assert len(depo) == 1 and depo[0]["bytes"] == 800000000, depo
# Üst düzey dizin rapora girdiyse çocuğu ayrıca sayılmaz.
assert not [spot for spot in spots if spot["path"] == home + "/buyuk-klasor/alt"]
# Günlükler kalıcı ya da geçici tutulabildiği için satır bir dizin değil,
# ölçümün kaynağını göstermeli; olmayan bir /var/log/journal yolu boyutla
# birlikte gösterilmemeli. Stub 7 MB diyor.
journal = [spot for spot in spots if spot["path"] == "journalctl --disk-usage"]
assert journal, "günlük satırı ölçüm kaynağını göstermiyor"
assert journal[0]["status"] == "ok", journal[0]
assert journal[0]["bytes"] == 7000000, journal[0]
# Eski günlük satırı du ile ölçülür ama journald dizinini dışlar; dışlama
# kaybolursa stub 999999999 döner. Adım oldlogs: yalnızca rotasyonlu eski
# günlükler silinir, güncel günlükler ve journald kalır.
logs = [spot for spot in spots if spot["path"] == "/var/log"]
assert len(logs) == 1, logs
assert logs[0]["status"] == "ok", logs[0]
assert logs[0]["bytes"] == 4000000, logs[0]
assert logs[0]["step"] == "oldlogs", logs[0]
PY
echo "PASS: --kesif --json geçerli ve alanları doğru JSON üretiyor" >&2

# Kök alan ölçümünde sudo yinelemesi: /var/tmp kullanıcı du'suna kapalı ama
# parolasız sudo ile ölçülebilir olmalı; HOME altındaki Trash yinelemeye
# girmez ve denied kalır.
KESIF2_BIN="$TEST_HOME/kesif2-bin"
mkdir -p "$KESIF2_BIN"
sed 's|\*/var/tmp) size=0 ;;|*/var/tmp) echo "du: cannot read directory: Permission denied" >\&2; exit 1 ;;|' "$KESIF_BIN/du" >"$KESIF2_BIN/du"
cat >"$KESIF2_BIN/sudo" <<'STUBEOF'
#!/bin/sh
if [ "$1" = "-n" ]; then shift; fi
if [ "$1" = "true" ]; then exit 0; fi
if [ "$1" = "du" ]; then
    for last; do :; done
    printf '42424242\t%s\n' "$last"
    exit 0
fi
exec "$@"
STUBEOF
chmod +x "$KESIF2_BIN/du" "$KESIF2_BIN/sudo"
KESIF2_JSON="$TEST_HOME/kesif2-report.json"
if ! PATH="$KESIF2_BIN:$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF2_JSON" >"$TEST_HOME/kesif2.out" 2>&1; then
    echo "FAIL: --kesif (sudo yinelemeli) sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif2.out" >&2
    exit 1
fi
python3 - "$KESIF2_JSON" "$KESIF_HOME" <<'PY'
import json, sys
path, home = sys.argv[1], sys.argv[2]
with open(path) as handle:
    report = json.load(handle)
spots = report["spots"]
vartmp = [s for s in spots if s["path"] == "/var/tmp"]
assert len(vartmp) == 1, vartmp
assert vartmp[0]["status"] == "ok", vartmp[0]
assert vartmp[0]["bytes"] == 42424242, vartmp[0]
assert vartmp[0]["note"] == "sudo", vartmp[0]
trash = [s for s in spots if s["path"] == home + "/.local/share/Trash"]
assert len(trash) == 1 and trash[0]["status"] == "denied", trash
PY
echo "PASS: --kesif kök alanda parolasız sudo ölçüm yinelemesi yapar, ev alanında yapmaz" >&2

# Komutu olmayan ölçüm kaynakları (docker/journalctl kurulu değilse) "error"
# değil "missing" sayılır ve rapora listelenmez. PATH çiftliği gerçek araçların
# yurtlarından docker/journalctl'i dışlar; du stub'ı çiftliğe ayrıca konur.
KESIF_FARM="$TEST_HOME/kesif-farm"
mkdir -p "$KESIF_FARM"
for _kesif_tool in /usr/bin/* /bin/*; do
    _kesif_name=${_kesif_tool##*/}
    [[ $_kesif_name == docker || $_kesif_name == journalctl ]] && continue
    [[ -e $KESIF_FARM/$_kesif_name ]] || ln -s "$_kesif_tool" "$KESIF_FARM/$_kesif_name" 2>/dev/null || true
done
rm -f "$KESIF_FARM/du"
cp "$KESIF_BIN/du" "$KESIF_FARM/du"
chmod +x "$KESIF_FARM/du"
KESIF3_JSON="$TEST_HOME/kesif3-report.json"
if ! PATH="$KESIF_FARM" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF3_JSON" >"$TEST_HOME/kesif3.out" 2>&1; then
    echo "FAIL: --kesif (komutsuz çiftlik) sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif3.out" >&2
    exit 1
fi
require_text "$TEST_HOME/kesif3.out" "Bu sistemde bulunmayan:" || exit 1
python3 - "$KESIF3_JSON" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
paths = {s["path"] for s in report["spots"]}
assert "journalctl --disk-usage" not in paths, paths
assert "/var/lib/docker" not in paths, paths
PY
echo "PASS: --kesif komutu eksik kaynakları missing sayar ve listelemez" >&2

# Ölçüm kaynakları asılı kalırsa (journald/Docker daemon'ı takılırsa) keşif
# noktası zaman aşımı devreye girmeli: betik sonsuza dek beklememeli, nokta
# "error" sayılıp diğer noktalara devam edilmeli.
KESIF5_BIN="$TEST_HOME/kesif5-bin"
mkdir -p "$KESIF5_BIN"
printf '#!/bin/sh
sleep 5
' > "$KESIF5_BIN/journalctl"
printf '#!/bin/sh
sleep 5
' > "$KESIF5_BIN/docker"
chmod +x "$KESIF5_BIN/journalctl" "$KESIF5_BIN/docker"
KESIF5_JSON="$TEST_HOME/kesif5-report.json"
if ! PATH="$KESIF5_BIN:$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" KESIF_SPOT_TIMEOUT=1 \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF5_JSON" >"$TEST_HOME/kesif5.out" 2>&1; then
    echo "FAIL: --kesif (asılı ölçüm kaynakları) sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif5.out" >&2
    exit 1
fi
python3 - "$KESIF5_JSON" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
by_path = {s["path"]: s for s in report["spots"]}
assert by_path["journalctl --disk-usage"]["status"] == "error", by_path.get("journalctl --disk-usage")
assert "/var/lib/docker" in by_path, sorted(by_path)
assert by_path["/var/lib/docker"]["status"] == "error", by_path["/var/lib/docker"]
PY
echo "PASS: --kesif asılı journalctl/docker'ı zaman aşımıyla keser ve error sayar" >&2

# sudo du da kısmi toplam + stderr verebilir: hata varsa nokta "ok" değil
# "partial" işaretlenmeli; aksi hâlde eksik boyut sudo notuyla tam ölçüm gibi
# sunulurdu.
KESIF4_BIN="$TEST_HOME/kesif4-bin"
mkdir -p "$KESIF4_BIN"
cp "$KESIF2_BIN/du" "$KESIF4_BIN/du"
cat >"$KESIF4_BIN/sudo" <<'STUBEOF'
#!/bin/sh
if [ "$1" = "-n" ]; then shift; fi
if [ "$1" = "true" ]; then exit 0; fi
if [ "$1" = "du" ]; then
    for last; do :; done
    echo "du: cannot read directory '$last/alt': Permission denied" >&2
    printf '42424242\t%s\n' "$last"
    exit 1
fi
exec "$@"
STUBEOF
chmod +x "$KESIF4_BIN/du" "$KESIF4_BIN/sudo"
KESIF4_JSON="$TEST_HOME/kesif4-report.json"
if ! PATH="$KESIF4_BIN:$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF4_JSON" >"$TEST_HOME/kesif4.out" 2>&1; then
    echo "FAIL: --kesif (kısmi sudo) sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif4.out" >&2
    exit 1
fi
python3 - "$KESIF4_JSON" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
vartmp = [s for s in report["spots"] if s["path"] == "/var/tmp"]
assert len(vartmp) == 1, vartmp
assert vartmp[0]["status"] == "partial", vartmp[0]
assert vartmp[0]["bytes"] == 42424242, vartmp[0]
assert vartmp[0]["note"] == "sudo", vartmp[0]
PY
echo "PASS: --kesif sudo ölçümü hata verirse noktayı partial işaretler (ok değil)" >&2

# Ek tarama tamamlanınca uyarı çıkmamalı ve KESIF_EXTRA_LIMIT uygulanmalı:
# sessiz stub'larla iki aday varken limit 1 yalnızca en büyüğünü bırakmalı.
KESIF6_BIN="$TEST_HOME/kesif6-bin"
mkdir -p "$KESIF6_BIN"
cat >"$KESIF6_BIN/du" <<'STUBEOF'
#!/bin/sh
path=""
for arg in "$@"; do
    case $arg in
        -*) ;;
        *) path=$arg ;;
    esac
done
if [ "$path" = "/var" ]; then
    printf '700000000\t/var/lib/buyukdizin\n'
    exit 0
fi
case $path in
    "$HOME/buyuk-klasor")
        printf '900000000\t%s/buyuk-klasor\n' "$HOME"
        printf '850000000\t%s/buyuk-klasor/alt\n' "$HOME"
        exit 0
        ;;
esac
printf '1000\t%s\n' "$path"
STUBEOF
chmod +x "$KESIF6_BIN/du"
KESIF6_JSON="$TEST_HOME/kesif6-report.json"
if ! PATH="$KESIF6_BIN:$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" KESIF_EXTRA_LIMIT=1 \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF6_JSON" >"$TEST_HOME/kesif6.out" 2>&1; then
    echo "FAIL: --kesif (tam ek tarama) sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif6.out" >&2
    exit 1
fi
if grep -q "ek tarama tamamlanamadı" "$TEST_HOME/kesif6.out"; then
    echo "FAIL: tam ek taramada gereksiz kısmi uyarısı çıktı" >&2
    exit 1
fi
python3 - "$KESIF6_JSON" "$KESIF_HOME" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
assert report["extra_scan_partial"] is False, report["extra_scan_partial"]
extras = [s for s in report["spots"] if s["label"] == "Listede olmayan büyük dizin"]
assert [s["path"] for s in extras] == [sys.argv[2] + "/buyuk-klasor"], extras
PY
echo "PASS: --kesif tam ek taramada uyarı vermez ve KESIF_EXTRA_LIMIT uygulanır" >&2

# KESIF_EXTRA_LIMIT sınırları: üst sınır (100) kabul edilir, alt/üst dışı
# değerler (0, 101) sessizce kırpılmak yerine açık hatayla reddedilir.
KESIF6B_JSON="$TEST_HOME/kesif6b-report.json"
if ! PATH="$KESIF6_BIN:$KESIF_BIN:$PATH" env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" KESIF_EXTRA_LIMIT=100 \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF6B_JSON" >"$TEST_HOME/kesif6b.out" 2>&1; then
    echo "FAIL: KESIF_EXTRA_LIMIT=100 (üst sınır) kabul edilmedi" >&2
    cat "$TEST_HOME/kesif6b.out" >&2
    exit 1
fi
for bad_limit in 0 101; do
    if env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" KESIF_EXTRA_LIMIT="$bad_limit" \
        "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF6B_JSON" >"$TEST_HOME/kesif6b.out" 2>&1; then
        echo "FAIL: KESIF_EXTRA_LIMIT=$bad_limit reddedilmedi" >&2
        exit 1
    fi
    require_text "$TEST_HOME/kesif6b.out" 'KESIF_EXTRA_LIMIT 1 ile 100 arasında olmalı' || exit 1
done
echo "PASS: KESIF_EXTRA_LIMIT üst sınırı kabul edilir, aralık dışı değerler reddedilir" >&2

# KESIF_SPOTS yolları $HOME'dan türetilir; boşluk içeren bir ev dizini
# alanlara bölünüp yanlış ölçülmemeli (fuzz: boşluklu HOME).
KESIF_SP_HOME="$TEST_HOME/kesif home"
KESIF_SP_STATE="$TEST_HOME/kesif-sp-state"
KESIF_SP_JSON="$TEST_HOME/kesif-sp-report.json"
cp -a "$KESIF_HOME" "$KESIF_SP_HOME"
mkdir -p "$KESIF_SP_STATE"
if ! PATH="$KESIF_BIN:$PATH" env HOME="$KESIF_SP_HOME" XDG_STATE_HOME="$KESIF_SP_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF_SP_JSON" >"$TEST_HOME/kesif-sp.out" 2>&1; then
    echo "FAIL: boşluklu HOME ile --kesif sıfır olmayan kodla çıktı" >&2
    cat "$TEST_HOME/kesif-sp.out" >&2
    exit 1
fi
python3 - "$KESIF_SP_JSON" "$KESIF_SP_HOME" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
cache = [s for s in report["spots"] if s["path"] == sys.argv[2] + "/.cache/thumbnails"]
assert len(cache) == 1, [s["path"] for s in report["spots"] if "kesif home" in s["path"]]
assert cache[0]["status"] == "partial", cache[0]
PY
echo "PASS: boşluk içeren HOME KESIF_SPOTS'ta doğru genişler" >&2

# UI ilerleme olayı (KESIF_PROGRESS): sabit noktalar ölçüldükçe, ölçüm bitmeden
# satır satır yazılmalı; sayılar 1..N tekil olmalı; sabit noktalardan sonra ek
# tarama aşaması ayrı bir satırla bildirilmeli. UI modu kapalıyken satır çıkmaz.
KESIF_UI_BIN="$TEST_HOME/kesif-ui-bin"
mkdir -p "$KESIF_UI_BIN"
cat > "$KESIF_UI_BIN/du" <<STUBEOF
#!/bin/sh
case " \$* " in
    *"/systemd/coredump"*) sleep 0.4 ;;
esac
exec "$KESIF_BIN/du" "\$@"
STUBEOF
chmod +x "$KESIF_UI_BIN/du"
python3 - "$TEST_HOME/guvenli-temizlik.sh" "$KESIF_UI_BIN" "$KESIF_BIN" "$KESIF_HOME" "$KESIF_STATE" "$KESIF_OUT" <<'PY'
import os, re, subprocess, sys
script, ui_bin, kesif_bin, home, state, plain_out = sys.argv[1:]
env = dict(os.environ, HOME=home, XDG_STATE_HOME=state, GUVENLI_TEMIZLIK_UI="1",
           PATH=ui_bin + ":" + kesif_bin + ":" + os.environ.get("PATH", ""))
proc = subprocess.Popen(["bash", script, "--kesif"], stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT, text=True, env=env)
lines = []
seen_while_running = False
while True:
    line = proc.stdout.readline()
    if not line:
        break
    line = line.rstrip("\n")
    lines.append(line)
    if re.match(r"^KESIF_PROGRESS \d+/", line) and proc.poll() is None:
        seen_while_running = True
rc = proc.wait()
assert rc == 0, (rc, lines[-5:])
assert seen_while_running, "ilerleme satırı ancak süreç bitince okunabildi"
nums, total = [], None
for line in lines:
    m = re.match(r"^KESIF_PROGRESS (\d+)/(\d+) (.+)$", line)
    if m:
        nums.append(int(m.group(1)))
        total = int(m.group(2))
assert total and sorted(nums) == list(range(1, total + 1)), (total, nums)
phase = [i for i, line in enumerate(lines) if line.startswith("KESIF_PROGRESS ek tarama:")]
assert len(phase) == 1, lines
numbered = [i for i, line in enumerate(lines) if re.match(r"^KESIF_PROGRESS \d+/", line)]
first_table = next(i for i, line in enumerate(lines) if line.startswith("BOYUT"))
assert max(numbered) < phase[0] < first_table, lines
assert "KESIF_PROGRESS" not in open(plain_out, encoding="utf-8").read(), "UI dışı çalıştırmada ilerleme satırı çıktı"
PY
echo "PASS: --kesif UI ilerlemesi ölçüm sırasında akar, 1..N tekil ve ek tarama aşaması ayrı bildirilir" >&2

# Geçersiz KESIF_* ayarları (yapılandırma/ortam) sessizce timeout'a çöp
# geçirip taramayı düşürmemeli: diğer ayarlarla aynı kapıdan reddedilmeli.
KESIF7_JSON="$TEST_HOME/kesif7-report.json"
if env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" KESIF_SPOT_TIMEOUT=abc KESIF_EXTRA_LIMIT=yok \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$KESIF7_JSON" >"$TEST_HOME/kesif7.out" 2>&1; then
    echo "FAIL: geçersiz KESIF_* ayarları reddedilmedi" >&2
    exit 1
fi
require_text "$TEST_HOME/kesif7.out" 'KESIF_SPOT_TIMEOUT tam sayı olmalı' || exit 1
require_text "$TEST_HOME/kesif7.out" 'KESIF_EXTRA_LIMIT tam sayı olmalı' || exit 1
echo "PASS: geçersiz KESIF_* ayarları anlaşılır hatayla reddediliyor" >&2

# Taslak koruma: KESIF_SPOTS satırları tam 5 alanlı (ipuçlarında alan ayırıcı
# | geçemez) ve adım kimlikleri STEP_TABLE'da var olmalı; Go tarafındaki
# planSteps listesi de betiğin adım tablosuyla tutarlı kalmalı.
if ! python3 - "$SRC" <<'PY'
import os, re, sys
script = open(sys.argv[1], encoding="utf-8").read()
step_block = re.search(r"STEP_TABLE=\((.*?)\n\)", script, re.S).group(1)
step_ids = set(re.findall(r'"([a-z]+):', step_block))
spot_block = re.search(r"KESIF_SPOTS=\((.*?)\n\)", script, re.S).group(1)
for row in re.findall(r'"([^"]*)"', spot_block):
    fields = row.split("|")
    assert len(fields) == 5, row
    assert not fields[4] or fields[4] in step_ids, row
assert os.path.exists("guvenli-temizlik-ui/app.go"), "app.go bulunamadı (repo kökünden çalıştırılmalı)"
appgo = open("guvenli-temizlik-ui/app.go", encoding="utf-8").read()
plan_ids = set(re.findall(r'"([a-z]+)"', re.search(r"var planSteps = \[\]string\{([^}]*)\}", appgo).group(1)))
assert plan_ids <= step_ids, plan_ids
assert plan_ids == {"dup", "big"}, plan_ids
PY
then
    echo "FAIL: KESIF_SPOTS/STEP_TABLE/planSteps tutarlılığı bozuldu" >&2
    exit 1
fi
echo "PASS: kesif adım kimlikleri ve planSteps betikle tutarlı" >&2

# Yeni regenerable adımlar kuru çalışmada görünmeli: cache fikstürü (yalnızca
# yeniden oluşan önbellekler) ölçülür, sistem adımları (crash/coredump/oldlogs/
# aptlists) bölüm başlıklarıyla listelenir. Ayrı ev fikstürü kullanılır ki
# sonraki taramalar kirlenmesin.
YENI_HOME=$(mktemp -d)
mkdir -p "$YENI_HOME/.cache/thumbnails" "$YENI_HOME/.cache/fontconfig" \
    "$YENI_HOME/.cache/mesa_shader_cache" "$YENI_HOME/.cache/go-build"
head -c 4096 /dev/zero | tr '\0' 'x' > "$YENI_HOME/.cache/thumbnails/fikstur.bin"
printf 'shader-fiksturu\n' > "$YENI_HOME/.cache/mesa_shader_cache/fikstur.bin"
mkdir -p "$YENI_HOME/.cache/mozilla/firefox/testprofil.default/cache2" \
    "$YENI_HOME/.cache/chromium/Default/Cache" "$YENI_HOME/.cache/chromium/Default/Code Cache"
head -c 2048 /dev/zero | tr '\0' 'z' > "$YENI_HOME/.cache/mozilla/firefox/testprofil.default/cache2/fikstur.bin"
YENI_ADIM_OUT="$TEST_HOME/yeni-adim.out"
env HOME="$YENI_HOME" XDG_STATE_HOME="$TEST_STATE" XDG_CACHE_HOME="$YENI_HOME/.cache" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece cache,crash,coredump,oldlogs,aptlists,browsercache \
    >"$YENI_ADIM_OUT" 2>&1 || true
require_text "$YENI_ADIM_OUT" "8. YENİDEN OLUŞAN KULLANICI ÖNBELLEKLERİ" || exit 1
require_text "$YENI_ADIM_OUT" "9. ÇÖKME RAPORLARI" || exit 1
require_text "$YENI_ADIM_OUT" "10. ÇEKİRDEK DÖKÜMLERİ" || exit 1
require_text "$YENI_ADIM_OUT" "11. ESKİ (ROTASYONLU) GÜNLÜKLER" || exit 1
require_text "$YENI_ADIM_OUT" "12. APT PAKET LİSTELERİ" || exit 1
require_text "$YENI_ADIM_OUT" "13. TARAYICI ÖNBELLEKLERİ" || exit 1
require_text "$YENI_ADIM_OUT" "Kuru çalıştırma: Tarayıcı önbellekleri temizlenirdi" || exit 1
require_text "$YENI_ADIM_OUT" "Kuru çalıştırma: Yeniden oluşan kullanıcı önbellekleri temizlenirdi" || exit 1
rm -rf "$YENI_HOME"
echo "PASS: yeni regenerable adımlar kuru çalışmada görünüyor" >&2

# Tarayıcı keşif noktası hassasiyeti: üretici dizinin tamamı değil yalnızca
# önbellek alt dizinleri ölçülür (Bookmarks gibi önbellek dışı içerik noktayı
# şişirmemeli); dizini olmayan üretici missing sayılıp JSON'a girmez.
KESIF_TAR_HOME=$(mktemp -d)
mkdir -p "$KESIF_TAR_HOME/.cache/chromium/Default/Cache" \
    "$KESIF_TAR_HOME/.cache/chromium/Default/Code Cache"
head -c 100000 /dev/zero | tr '\0' 'c' > "$KESIF_TAR_HOME/.cache/chromium/Default/Cache/f.bin"
head -c 600000 /dev/zero | tr '\0' 'b' > "$KESIF_TAR_HOME/.cache/chromium/Default/Bookmarks"
env HOME="$KESIF_TAR_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif --json "$TEST_HOME/kesif-tarayici.json" \
    >/dev/null 2>&1 || true
python3 - "$TEST_HOME/kesif-tarayici.json" "$KESIF_TAR_HOME" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
home = sys.argv[2]
chromium = [s for s in report["spots"] if s["path"] == home + "/.cache/chromium"]
assert len(chromium) == 1, chromium
assert chromium[0]["status"] == "ok", chromium[0]
assert chromium[0]["step"] == "browsercache", chromium[0]
# Yalnızca Cache (~100 KB) sayılmalı; Bookmarks (600 KB) toplamı şişirmemeli.
assert 100000 <= chromium[0]["bytes"] < 300000, chromium[0]
# Firefox dizini yok: nokta missing sayılıp rapora girmemeli.
assert not [s for s in report["spots"] if s["path"].endswith("/.cache/mozilla/firefox")]
PY
rm -rf "$KESIF_TAR_HOME"
echo "PASS: tarayıcı keşif noktası yalnızca önbellek alt dizinlerini ölçüyor" >&2

# Diğer modlarla birleşim reddedilmeli; hata stderr'e, stdout boş kalmalı.
KESIF_CONFLICT_OUT="$TEST_HOME/kesif-conflict.out"
KESIF_CONFLICT_ERR="$TEST_HOME/kesif-conflict.err"
check_kesif_conflict() {
    local label=$1
    shift
    if env HOME="$KESIF_HOME" XDG_STATE_HOME="$KESIF_STATE" \
        "$TEST_HOME/guvenli-temizlik.sh" --kesif "$@" \
        >"$KESIF_CONFLICT_OUT" 2>"$KESIF_CONFLICT_ERR"; then
        echo "FAIL: --kesif $label ile birlikte kabul edildi" >&2
        return 1
    fi
    if [[ -s $KESIF_CONFLICT_OUT ]]; then
        echo "FAIL: --kesif $label hatası stdout'a yazıldı" >&2
        return 1
    fi
    require_text "$KESIF_CONFLICT_ERR" "--kesif diğer modlarla birlikte kullanılamaz." || return 1
}

check_kesif_conflict "--dry-run" --dry-run || exit 1
check_kesif_conflict "--plan" --plan "$TEST_HOME/kesif-bos-plan.tsv" || exit 1
check_kesif_conflict "--apply" --apply "$TEST_HOME/kesif-bos-plan.tsv" || exit 1
check_kesif_conflict "--ayarlar" --ayarlar || exit 1
check_kesif_conflict "--cop-kutusu" --cop-kutusu || exit 1
check_kesif_conflict "--devam" --devam || exit 1
check_kesif_conflict "--dogrula" --dogrula || exit 1
echo "PASS: --kesif diğer modlarla birleştirilince reddediliyor" >&2

# --- Seçili ev dosyalarının güvenli silinmesi -------------------------------
DELETE_HOME="$TEST_HOME/delete-home"
DELETE_OUTSIDE="$TEST_HOME/delete-outside"
mkdir -p "$DELETE_HOME/nested" "$DELETE_OUTSIDE"

snapshot_file() {
    python3 "$SAFE_DELETE" snapshot "$1" "$2"
}

delete_snapshot() {
    local home=$1 path=$2 snapshot=$3 keeper=${4:-}
    local home_device home_inode size device inode mtime ctime links
    IFS=$'\t' read -r home_device home_inode size device inode mtime ctime links <<<"$snapshot"
    if [[ -n $keeper ]]; then
        python3 "$SAFE_DELETE" delete "$home" "$path" \
            "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links" "$keeper"
    else
        python3 "$SAFE_DELETE" delete "$home" "$path" \
            "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links"
    fi
}

EXPECTED_FILE="$DELETE_HOME/expected.bin"
printf 'expected' > "$EXPECTED_FILE"
EXPECTED_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$EXPECTED_FILE") || exit 1
delete_snapshot "$DELETE_HOME" "$EXPECTED_FILE" "$EXPECTED_SNAPSHOT" \
    2>"$TEST_HOME/safe-delete-expected.err" || {
    echo "FAIL: unchanged selected file was not deleted" >&2
    exit 1
}
if [[ -e $EXPECTED_FILE ]]; then
    echo "FAIL: unchanged selected file still exists" >&2
    exit 1
fi

REPLACED_FILE="$DELETE_HOME/replaced.bin"
printf 'original' > "$REPLACED_FILE"
REPLACED_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$REPLACED_FILE") || exit 1
mv "$REPLACED_FILE" "$REPLACED_FILE.old"
printf 'replaced' > "$REPLACED_FILE"
if delete_snapshot "$DELETE_HOME" "$REPLACED_FILE" "$REPLACED_SNAPSHOT" \
    2>"$TEST_HOME/safe-delete-replaced.err"; then
    echo "FAIL: a replaced selected file was deleted" >&2
    exit 1
fi
if [[ ! -f $REPLACED_FILE ]] || ! grep -Fxq 'replaced' "$REPLACED_FILE"; then
    echo "FAIL: replacement file was lost" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-replaced.err" "değişmiş veya değiştirilmiş" || exit 1

KEEP_FILE="$DELETE_HOME/keep.bin"
CHANGED_DUP="$DELETE_HOME/changed-duplicate.bin"
printf 'same' > "$KEEP_FILE"
printf 'same' > "$CHANGED_DUP"
CHANGED_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$CHANGED_DUP") || exit 1
printf 'nope' > "$CHANGED_DUP"
if delete_snapshot "$DELETE_HOME" "$CHANGED_DUP" "$CHANGED_SNAPSHOT" "$KEEP_FILE" \
    2>"$TEST_HOME/safe-delete-changed.err"; then
    echo "FAIL: changed duplicate was deleted" >&2
    exit 1
fi
if [[ ! -f $CHANGED_DUP ]]; then
    echo "FAIL: changed duplicate was lost" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-changed.err" "değişmiş veya değiştirilmiş" || exit 1

MISMATCH_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$CHANGED_DUP") || exit 1
if delete_snapshot "$DELETE_HOME" "$CHANGED_DUP" "$MISMATCH_SNAPSHOT" "$KEEP_FILE" \
    2>"$TEST_HOME/safe-delete-mismatch.err"; then
    echo "FAIL: file no longer matching its keeper was deleted" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-mismatch.err" "aday dosya tutulan dosyayla artık aynı değil" || exit 1

GOOD_DUP="$DELETE_HOME/good-duplicate.bin"
printf 'same' > "$GOOD_DUP"
GOOD_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$GOOD_DUP") || exit 1
delete_snapshot "$DELETE_HOME" "$GOOD_DUP" "$GOOD_SNAPSHOT" "$KEEP_FILE" \
    2>"$TEST_HOME/safe-delete-good-duplicate.err" || {
    echo "FAIL: unchanged duplicate matching the retained file was not deleted" >&2
    exit 1
}
if [[ -e $GOOD_DUP || ! -f $KEEP_FILE ]]; then
    echo "FAIL: duplicate cleanup removed the wrong file" >&2
    exit 1
fi

OUTSIDE_FILE="$DELETE_OUTSIDE/outside.bin"
printf 'outside' > "$OUTSIDE_FILE"
OUTSIDE_GUARD="$DELETE_HOME/outside-guard.bin"
printf 'guard' > "$OUTSIDE_GUARD"
OUTSIDE_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$OUTSIDE_GUARD") || exit 1
if delete_snapshot "$DELETE_HOME" "$OUTSIDE_FILE" "$OUTSIDE_SNAPSHOT" \
    2>"$TEST_HOME/safe-delete-outside.err"; then
    echo "FAIL: out-of-HOME file was deleted" >&2
    exit 1
fi
if [[ ! -f $OUTSIDE_FILE ]]; then
    echo "FAIL: out-of-HOME file was lost" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-outside.err" "HOME dizininin dışında" || exit 1

SWAPPED_FILE="$DELETE_HOME/nested/swapped.bin"
SWAPPED_OUTSIDE="$DELETE_OUTSIDE/swapped.bin"
printf 'inside' > "$SWAPPED_FILE"
printf 'outside' > "$SWAPPED_OUTSIDE"
SWAPPED_SNAPSHOT=$(snapshot_file "$DELETE_HOME" "$SWAPPED_FILE") || exit 1
mv "$DELETE_HOME/nested" "$DELETE_HOME/nested-original"
ln -s "$DELETE_OUTSIDE" "$DELETE_HOME/nested"
if delete_snapshot "$DELETE_HOME" "$SWAPPED_FILE" "$SWAPPED_SNAPSHOT" \
    2>"$TEST_HOME/safe-delete-symlink.err"; then
    echo "FAIL: file behind a swapped symlink parent was deleted" >&2
    exit 1
fi
if [[ ! -f $SWAPPED_OUTSIDE || ! -f "$DELETE_HOME/nested-original/swapped.bin" ]]; then
    echo "FAIL: symlink-swap test lost a file" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-symlink.err" "Silinmedi:" || exit 1
echo "PASS: changed, replaced, out-of-HOME, and symlink-swapped files are preserved; valid targets delete" >&2

ROOT_SWAP_HOME="$TEST_HOME/root-swap-home"
ROOT_SWAP_FILE="$ROOT_SWAP_HOME/same-inode.bin"
mkdir -p "$ROOT_SWAP_HOME"
printf 'anchored' > "$ROOT_SWAP_FILE"
ROOT_SWAP_SNAPSHOT=$(snapshot_file "$ROOT_SWAP_HOME" "$ROOT_SWAP_FILE") || exit 1
mv "$ROOT_SWAP_HOME" "$ROOT_SWAP_HOME.original"
mkdir "$ROOT_SWAP_HOME"
ln "$ROOT_SWAP_HOME.original/same-inode.bin" "$ROOT_SWAP_FILE"
if delete_snapshot "$ROOT_SWAP_HOME" "$ROOT_SWAP_FILE" "$ROOT_SWAP_SNAPSHOT" \
    2>"$TEST_HOME/safe-delete-home-swap.err"; then
    echo "FAIL: file under a replaced HOME directory was deleted" >&2
    exit 1
fi
if [[ ! -f $ROOT_SWAP_FILE || ! -f "$ROOT_SWAP_HOME.original/same-inode.bin" ]]; then
    echo "FAIL: HOME-swap test lost a file" >&2
    exit 1
fi
require_text "$TEST_HOME/safe-delete-home-swap.err" "HOME dizini seçildikten sonra değiştirilmiş" || exit 1
echo "PASS: selected HOME directory identity is pinned" >&2

# --- Gerçek mod silme güvenlik testleri (izole HOME) -----------------------
# Bu bölüm betiği GERÇEK modda, geçici bir HOME üzerinde çalıştırır ve
# tarama ile silme arasındaki mutasyonların atlandığını doğrular. Hiçbir
# gerçek ev dizinine dokunulmaz.

run_real_mutate() {
    # $1: çıktı dosyası, $2: HOME, $3: adım, $4: prompt işareti, $5: mutasyon komutu, $6: gönderilecek metin
    local out=$1 home=$2 step=$3 marker=$4 mutate=$5 send=$6
    MIN_FILE_BYTES="${MIN_FILE_BYTES:-64}" python3 - "$SRC" "$out" "$home" "$step" "$marker" "$mutate" "$send" <<'PY'
import os, pty, select, subprocess, sys, time
src, outpath, home, step, marker, mutate, send = sys.argv[1:8]
env = os.environ.copy()
env['HOME'] = home
master, slave = pty.openpty()
p = subprocess.Popen([src, '--sadece', step], stdin=slave, stdout=slave, stderr=slave, start_new_session=True, env=env)
os.close(slave)
buf = b''
deadline = time.time() + 20
prompt_seen = False
while time.time() < deadline and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if marker.encode() in buf:
            prompt_seen = True
            break
if prompt_seen and mutate:
    os.system(mutate)
    time.sleep(0.5)
if send:
    try:
        os.write(master, send.encode())
    except OSError:
        pass
deadline2 = time.time() + 20
while time.time() < deadline2 and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
time.sleep(0.5)
while True:
    r, _, _ = select.select([master], [], [], 0.3)
    if not r:
        break
    try:
        chunk = os.read(master, 65536)
    except OSError:
        break
    if not chunk:
        break
    buf += chunk
if p.poll() is None:
    try:
        os.killpg(os.getpgid(p.pid), 9)
    except Exception:
        pass
    p.wait()
rc = p.returncode
with open(outpath, 'wb') as f:
    f.write(buf)
print(rc)
PY
}

REAL_HOME=$(mktemp -d)
REAL_OUT=$(mktemp -d)
export MIN_FILE_BYTES=64

check_real_case() {
    local label=$1 out=$2 path=$3
    if ! grep -Fq "Dosya silinmedi" "$out"; then
        echo "FAIL: $label -> 'Dosya silinmedi' bulunamadı" >&2
        cat "$out" >&2
        return 1
    fi
    if [[ ! -e $path ]]; then
        echo "FAIL: $label -> hedef dosya silindi/kayboldu: $path" >&2
        return 1
    fi
    echo "PASS: $label (atlandı, dosya korundu)" >&2
    return 0
}

# dup: boyut mutasyonu
mkdir -p "$REAL_HOME/dupcase"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/dupcase/keep.bin"
cp "$REAL_HOME/dupcase/keep.bin" "$REAL_HOME/dupcase/dup.bin"
# Sıralama mtime'a göre: en eski kopya 1 numara olmalı ki seçim testi
# hangi dosyayı hedeflediğini bilsin.
touch -t 202001010000 "$REAL_HOME/dupcase/keep.bin"
touch -t 202001020000 "$REAL_HOME/dupcase/dup.bin"
DUP_OUT="$REAL_OUT/dup-size.out"
run_real_mutate "$DUP_OUT" "$REAL_HOME/dupcase" dup "Tutulacak kopya numarası" \
    "printf 'X' >> \"$REAL_HOME/dupcase/dup.bin\"" $'1\n2\n' >/dev/null 2>&1 || true
check_real_case "dup boyut mutasyonu" "$DUP_OUT" "$REAL_HOME/dupcase/dup.bin" || exit 1

# dup: sembolik bağlantı takası
mkdir -p "$REAL_HOME/dupswap"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/dupswap/keep.bin"
cp "$REAL_HOME/dupswap/keep.bin" "$REAL_HOME/dupswap/dup.bin"
touch -t 202001010000 "$REAL_HOME/dupswap/keep.bin"
touch -t 202001020000 "$REAL_HOME/dupswap/dup.bin"
DUP_SWAP_OUT="$REAL_OUT/dup-swap.out"
run_real_mutate "$DUP_SWAP_OUT" "$REAL_HOME/dupswap" dup "Tutulacak kopya numarası" \
    "mv \"$REAL_HOME/dupswap/dup.bin\" \"$REAL_HOME/dupswap/dup.bin.real\" && ln -s \"$REAL_HOME/dupswap/dup.bin.real\" \"$REAL_HOME/dupswap/dup.bin\"" $'1\n2\n' >/dev/null 2>&1 || true
check_real_case "dup sembolik bağlantı takası" "$DUP_SWAP_OUT" "$REAL_HOME/dupswap/dup.bin" || exit 1
if [[ ! -f "$REAL_HOME/dupswap/dup.bin.real" ]]; then
    echo "FAIL: dup sembolik bağlantı takası -> orijinal dosya kayboldu" >&2
    exit 1
fi

# dup: taşınmış hedef
mkdir -p "$REAL_HOME/dupmove"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/dupmove/keep.bin"
cp "$REAL_HOME/dupmove/keep.bin" "$REAL_HOME/dupmove/dup.bin"
touch -t 202001010000 "$REAL_HOME/dupmove/keep.bin"
touch -t 202001020000 "$REAL_HOME/dupmove/dup.bin"
DUP_MOVE_OUT="$REAL_OUT/dup-move.out"
run_real_mutate "$DUP_MOVE_OUT" "$REAL_HOME/dupmove" dup "Tutulacak kopya numarası" \
    "mv \"$REAL_HOME/dupmove/dup.bin\" \"$REAL_HOME/dupmove/dup.bin.moved\"" $'1\n2\n' >/dev/null 2>&1 || true
check_real_case "dup taşınmış hedef" "$DUP_MOVE_OUT" "$REAL_HOME/dupmove/dup.bin.moved" || exit 1

# dup: tutulacak kopya ve silinecekler ayrı ayrı seçilebilmeli. Üç kopyada
# 2 numara tutulur, 1 ve 3 silinir; tutulanın gerçekten 2 numaralı dosya olduğu
# çıktıdaki listeden doğrulanır.
mkdir -p "$REAL_HOME/dupselect"
for i in 1 2 3; do
    head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/dupselect/kopya$i.bin"
    touch -t "2020010${i}0000" "$REAL_HOME/dupselect/kopya$i.bin"
done
DUP_SELECT_OUT="$REAL_OUT/dup-select.out"
run_real_mutate "$DUP_SELECT_OUT" "$REAL_HOME/dupselect" dup \
    "Tutulacak kopya numarası" "" $'2\n1,3\n' >/dev/null 2>&1 || true
kept=$(grep -E '^ +2\) ' "$DUP_SELECT_OUT" 2>/dev/null | awk 'NR == 1' | tr -d '\r' \
    | sed -E 's/^ +[0-9]+\) //; s/ \(sinyaller: .*\)$//')
if [[ -z $kept || ! -f $kept ]]; then
    echo "FAIL: seçilen tutulacak kopya korunmadı: '$kept'" >&2
    cat "$DUP_SELECT_OUT" >&2
    exit 1
fi
remaining=$(compgen -G "$REAL_HOME/dupselect/*.bin" | wc -l || true)
if [[ $remaining -ne 1 ]]; then
    echo "FAIL: seçilen kopyalar silinmedi (kalan dosya: $remaining)" >&2
    cat "$DUP_SELECT_OUT" >&2
    exit 1
fi
echo "PASS: dup adımında tutulacak kopya ve silinecekler seçilebiliyor" >&2

# dup: seçim yapılmazsa (Enter/Enter) hiçbir kopya silinmemeli.
mkdir -p "$REAL_HOME/dupnoop"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/dupnoop/a.bin"
cp "$REAL_HOME/dupnoop/a.bin" "$REAL_HOME/dupnoop/b.bin"
DUP_NOOP_OUT="$REAL_OUT/dup-noop.out"
run_real_mutate "$DUP_NOOP_OUT" "$REAL_HOME/dupnoop" dup "Tutulacak kopya numarası" "" $'\n\n' >/dev/null 2>&1 || true
kept_count=$(compgen -G "$REAL_HOME/dupnoop/*.bin" | wc -l || true)
if [[ $kept_count -ne 2 ]]; then
    echo "FAIL: seçim yapılmadığı hâlde kopya silindi (kalan: $kept_count)" >&2
    cat "$DUP_NOOP_OUT" >&2
    exit 1
fi
require_text "$DUP_NOOP_OUT" "Hiçbir kopya silinmedi." || exit 1
echo "PASS: dup adımında seçim yapılmazsa hiçbir kopya silinmiyor" >&2

# big: boyut mutasyonu
mkdir -p "$REAL_HOME/bigcase"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/bigcase/big.bin"
BIG_OUT="$REAL_OUT/big-size.out"
run_real_mutate "$BIG_OUT" "$REAL_HOME/bigcase" big "Silmek için numara" \
    "printf 'X' >> \"$REAL_HOME/bigcase/big.bin\"" $'1\n' >/dev/null 2>&1 || true
check_real_case "big boyut mutasyonu" "$BIG_OUT" "$REAL_HOME/bigcase/big.bin" || exit 1

# big: sembolik bağlantı takası
mkdir -p "$REAL_HOME/bigswap"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/bigswap/big.bin"
BIG_SWAP_OUT="$REAL_OUT/big-swap.out"
run_real_mutate "$BIG_SWAP_OUT" "$REAL_HOME/bigswap" big "Silmek için numara" \
    "mv \"$REAL_HOME/bigswap/big.bin\" \"$REAL_HOME/bigswap/big.bin.real\" && ln -s \"$REAL_HOME/bigswap/big.bin.real\" \"$REAL_HOME/bigswap/big.bin\"" $'1\n' >/dev/null 2>&1 || true
check_real_case "big sembolik bağlantı takası" "$BIG_SWAP_OUT" "$REAL_HOME/bigswap/big.bin" || exit 1

# big: taşınmış hedef
mkdir -p "$REAL_HOME/bigmove"
head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/bigmove/big.bin"
BIG_MOVE_OUT="$REAL_OUT/big-move.out"
run_real_mutate "$BIG_MOVE_OUT" "$REAL_HOME/bigmove" big "Silmek için numara" \
    "mv \"$REAL_HOME/bigmove/big.bin\" \"$REAL_HOME/bigmove/big.bin.moved\"" $'1\n' >/dev/null 2>&1 || true
check_real_case "big taşınmış hedef" "$BIG_MOVE_OUT" "$REAL_HOME/bigmove/big.bin.moved" || exit 1

# big: virgülle ayrılmış çoklu seçim (1,2,3) — üç dosya da silinmeli.
# Yalnızca ilk virgülü ayırıcı sayan eski ayrıştırma "1,2,3" girdisinde
# "2,3" parçasını geçersiz sayıp 2 ve 3'ü sessizce atlıyordu.
mkdir -p "$REAL_HOME/bigmulti"
for i in 1 2 3; do
    head -c 100 /dev/zero | tr '\0' 'x' > "$REAL_HOME/bigmulti/big$i.bin"
done
BIG_MULTI_OUT="$REAL_OUT/big-multi.out"
run_real_mutate "$BIG_MULTI_OUT" "$REAL_HOME/bigmulti" big "Silmek için numara" "" $'1,2,3\n' >/dev/null 2>&1 || true
deleted=$(grep -c 'Silindi:' "$BIG_MULTI_OUT" 2>/dev/null || true)
if [[ ${deleted:-0} -ne 3 ]]; then
    echo "FAIL: '1,2,3' seçiminde 3 dosya silinmeliydi (silinen: ${deleted:-0})" >&2
    cat "$BIG_MULTI_OUT" >&2
    exit 1
fi
if compgen -G "$REAL_HOME/bigmulti/*.bin" >/dev/null; then
    echo "FAIL: çoklu seçim sonrası silinmemiş dosya kaldı" >&2
    exit 1
fi
echo "PASS: büyük dosyalarda virgüllü çoklu seçim (1,2,3) tüm seçilenleri siliyor" >&2

# cleanup
rm -rf "$REAL_HOME" "$REAL_OUT"

# --- Plan / uygula modu ------------------------------------------------------
# --plan adayları ve dosya özetlerini yazar (hiçbir şey silmez), --apply yalnızca
# plandaki ve hâlâ değişmemiş yolları siler. İkisi de TTY istemez; bu yüzden
# testler stdin kapalı çalıştırılır (etkileşimli mod TTY olmadan durur).
PLAN_HOME=$(mktemp -d)
PLAN_STATE=$(mktemp -d)
PLAN_A="$TEST_HOME/plan-a.txt"
PLAN_B="$TEST_HOME/plan-b.txt"
PLAN_ERR_OUT="$TEST_HOME/plan-fail.out"

plan_run() {
    local out=$1
    shift
    env HOME="$PLAN_HOME" XDG_STATE_HOME="$PLAN_STATE" MIN_FILE_BYTES=1024 \
        "$SRC" "$@" </dev/null >"$out" 2>&1
}

mkdir -p "$PLAN_HOME/proje"
head -c 4096 /dev/zero | tr '\0' 'a' > "$PLAN_HOME/proje/kopya-a.bin"
cp "$PLAN_HOME/proje/kopya-a.bin" "$PLAN_HOME/proje/kopya-b.bin"
head -c 8192 /dev/zero | tr '\0' 'b' > "$PLAN_HOME/proje/buyuk.bin"

if ! plan_run "$TEST_HOME/plan-a.out" --plan "$PLAN_A"; then
    echo "FAIL: --plan TTY olmadan çalışmadı" >&2
    cat "$TEST_HOME/plan-a.out" >&2
    exit 1
fi
if [[ ! -f $PLAN_A ]]; then
    echo "FAIL: --plan plan dosyasını yazmadı" >&2
    exit 1
fi
if [[ $(stat -c %a "$PLAN_A") != 600 ]]; then
    echo "FAIL: plan dosyası 0600 izinleriyle yazılmadı" >&2
    exit 1
fi
require_text "$PLAN_A" "# guvenli-temizlik plan v1" || exit 1
PLAN_NESTED="$TEST_HOME/yeni/derin/plan.tsv"
if ! plan_run "$TEST_HOME/plan-nested.out" --plan "$PLAN_NESTED" --sadece dup; then
    echo "FAIL: --plan olmayan üst dizine yazamadı" >&2
    cat "$TEST_HOME/plan-nested.out" >&2
    exit 1
fi
[[ -f $PLAN_NESTED ]] || { echo "FAIL: iç içe plan dosyası oluşmadı" >&2; exit 1; }
require_text "$PLAN_NESTED" "# guvenli-temizlik plan v1" || exit 1
echo "PASS: --plan eksik üst dizini oluşturur" >&2
require_text "$PLAN_A" $'home\t'"$PLAN_HOME" || exit 1
require_text "$PLAN_A" "# durum: yazildi" || exit 1
require_text "$PLAN_A" "# ozet"$'\tkosu=0\tsatir=0' || exit 1
if ! awk -F'\t' '
    $1 == "dup" || $1 == "big" {
        entries++
        if (NF != 13) bad = 1
        for (i = 4; i <= 11; i++) if ($i !~ /^[0-9]+$/) bad = 1
        if ($12 == "" || $13 == "") bad = 1
    }
    END { exit (bad || entries == 0) ? 1 : 0 }
' "$PLAN_A"; then
    echo "FAIL: plan satırları 8 sayısal özet + sinyal/öneri kuyruğu içermiyor" >&2
    cat "$PLAN_A" >&2
    exit 1
fi
if ! awk -F'\t' '$1 == "dup" { if ($12 !~ /kopya/) bad = 1 } END { exit bad }' "$PLAN_A"; then
    echo "FAIL: dup satırının sinyal kuyruğunda kopya bilgisi yok" >&2
    cat "$PLAN_A" >&2
    exit 1
fi
dup_entries=$(awk -F'\t' '$1 == "dup"' "$PLAN_A" | wc -l)
if [[ $dup_entries -ne 1 ]]; then
    echo "FAIL: tek kopya grubu beklenirdi (bulunan: $dup_entries)" >&2
    exit 1
fi
big_paths=$(awk -F'\t' '$1 == "big" { print $3 }' "$PLAN_A")
if [[ $big_paths != "$PLAN_HOME/proje/buyuk.bin" ]]; then
    echo "FAIL: kopya adımındaki dosyalar büyük dosya adımında yinelenmemeli: $big_paths" >&2
    exit 1
fi
if [[ ! -f $PLAN_HOME/proje/kopya-a.bin || ! -f $PLAN_HOME/proje/kopya-b.bin \
    || ! -f $PLAN_HOME/proje/buyuk.bin ]]; then
    echo "FAIL: --plan bir dosya sildi" >&2
    exit 1
fi
KEEPER=$(awk -F'\t' '$1 == "dup" { print $2 }' "$PLAN_A")
DUP_PATH=$(awk -F'\t' '$1 == "dup" { print $3 }' "$PLAN_A")
if [[ -z $KEEPER || -z $DUP_PATH || $KEEPER == "$DUP_PATH" ]] \
    || [[ $KEEPER != "$PLAN_HOME"/* || $DUP_PATH != "$PLAN_HOME"/* ]]; then
    echo "FAIL: plan dosyasındaki kopya satırı geçersiz (tutulan=$KEEPER silinecek=$DUP_PATH)" >&2
    exit 1
fi
echo "PASS: --plan adayları ve dosya özetlerini yazıyor, hiçbir şey silmiyor" >&2

# Plandan sonra değişen kopya silinmemeli; değişmeyen büyük dosya silinmeli.
printf 'X' >> "$DUP_PATH"
if ! plan_run "$TEST_HOME/plan-apply.out" --apply "$PLAN_A"; then
    echo "FAIL: --apply TTY olmadan çalışmadı" >&2
    cat "$TEST_HOME/plan-apply.out" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-apply.out" "Plandan sonra değişmiş, silinmedi: $DUP_PATH" || exit 1
require_text "$TEST_HOME/plan-apply.out" "Silindi: $PLAN_HOME/proje/buyuk.bin" || exit 1
require_text "$TEST_HOME/plan-apply.out" "Doğrulama: 1/1 yol artık yok" || exit 1
if [[ ! -f $DUP_PATH || ! -f $KEEPER ]]; then
    echo "FAIL: --apply değişmiş kopyayı ya da tutulan dosyayı sildi" >&2
    exit 1
fi
if [[ -e $PLAN_HOME/proje/buyuk.bin ]]; then
    echo "FAIL: --apply plandaki değişmemiş büyük dosyayı silmedi" >&2
    exit 1
fi
# Yaşam döngüsü özeti ilk uygulamada plana kalıcı yazılmalı (uygulandi).
require_text "$PLAN_A" "# durum: uygulandi" || exit 1
require_text "$PLAN_A" "kosu=1" || exit 1
require_text "$PLAN_A" "satir=2" || exit 1
require_text "$PLAN_A" "silinen=1" || exit 1
require_text "$PLAN_A" "eski=1" || exit 1
require_text "$TEST_HOME/plan-apply.out" "Plan yaşam döngüsü: durum=uygulandi koşu=1 satır=2 silinen=1 eski=1 atlanan=0 hatalı=0" || exit 1
# --apply da konsolide makbuz bloğunu stdout'a basar (plan satırı + doğrulama).
require_text "$TEST_HOME/plan-apply.out" "=== Silme makbuzu ===" || exit 1
require_text "$TEST_HOME/plan-apply.out" "Makbuz özeti: plan: silinen 1 yol" || exit 1
require_text "$TEST_HOME/plan-apply.out" "doğrulanan 1/1" || exit 1
# Aynı plan ikinci kez uygulanınca hiçbir şey silinmemeli (artık eskimiş satırlar).
if ! plan_run "$TEST_HOME/plan-apply2.out" --apply "$PLAN_A"; then
    echo "FAIL: --apply ikinci kez eskimiş planla çalışmadı" >&2
    cat "$TEST_HOME/plan-apply2.out" >&2
    exit 1
fi
if grep -Fq "Silindi:" "$TEST_HOME/plan-apply2.out"; then
    echo "FAIL: eskimiş plan ikinci uygulamada yeniden sildi" >&2
    exit 1
fi
if grep -Fq "Doğrulama:" "$TEST_HOME/plan-apply2.out"; then
    echo "FAIL: silme yokken doğrulama makbuzu basıldı" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-apply2.out" "Artık doğrulanamıyor" || exit 1
echo "PASS: --apply yalnızca plandaki ve hâlâ değişmemiş yolları işliyor" >&2

# Plan ayrıştırıcı fuzz (8): rastgele bozuk plan satırları ne betiği
# düşürmeli ne de silme üretebilmelidir. Tohum GT_FUZZ_SEED (varsayılan 1)
# ile deterministiktir; geniş tarama için tohum/sayı değiştirilir
# (GT_FUZZ_N). Nöbetçi dosyalar: hiçbiri silinmemeli.
FUZZ_HOME=$(mktemp -d)
FUZZ_STATE=$(mktemp -d)
FUZZ_OUTSIDE=$(mktemp -d)
mkdir -p "$FUZZ_HOME/alt"
printf 'nöbetçi (asla silinmemeli)\n' > "$FUZZ_HOME/keep.txt"
printf 'hedef\n' > "$FUZZ_HOME/hedef.txt"
printf 'dışarıda\n' > "$FUZZ_OUTSIDE/dis.txt"
FUZZ_PLAN="$FUZZ_HOME/fuzz-plan.tsv"
python3 - "$FUZZ_PLAN" "$FUZZ_HOME" "$FUZZ_OUTSIDE" "${GT_FUZZ_N:-300}" "${GT_FUZZ_SEED:-1}" <<'PYEOF'
import random, sys
plan, home, outside = sys.argv[1], sys.argv[2], sys.argv[3]
n, seed = int(sys.argv[4]), int(sys.argv[5])
random.seed(seed)
print("SEED", seed, "N", n, file=sys.stderr)
keep, hedef, dis = f"{home}/keep.txt", f"{home}/hedef.txt", f"{outside}/dis.txt"
def nums(k):
    return [random.choice(["0", "1", "42", "4096", "99999999999999999999999999", "-3", "x", ""]) for _ in range(k)]
lines = ["# guvenli-temizlik plan v1", f"home\t{home}", "created\t2026-01-01 00:00:00"]
for _ in range(n):
    kind = random.random()
    if kind < 0.35:  # yapısal alanlar, rastgele sayılar
        step = random.choice(["dup", "big", "big", "dup", "apt", ""])
        path = random.choice([hedef, keep, dis, f"{home}/yok.txt", "/etc/hostname"])
        keeper = random.choice(["-", "-", keep, "/etc/passwd", dis])
        lines.append("\t".join([step, keeper, path] + nums(random.randint(6, 10))))
    elif kind < 0.55:  # tamamen rastgele satır
        alphabet = "abc\t dupbig0123#=/.-_+eE\x01é"
        lines.append("".join(random.choice(alphabet) for _ in range(random.randint(0, 100))))
    elif kind < 0.75:  # başlık taklidi
        lines.append(random.choice([
            "# durum:\tbozuk", "# fark\tkosu=abc\teklenen=-9",
            "# ozet\tkosu=999999999999999999", "# rmdir\t", "#", "##", "#home\t" + home]))
    elif kind < 0.9:  # neredeyse geçerli (anlık görüntü tutmaz -> eski)
        lines.append("\t".join(["big", "-", hedef] + nums(8)))
    else:  # uzun satır
        lines.append("\t".join(["dup", "-", hedef] + nums(8)) + "\t" + "z" * random.randint(200, 4000))
with open(plan, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
PYEOF
FUZZ_RC=0
timeout 180 env HOME="$FUZZ_HOME" XDG_STATE_HOME="$FUZZ_STATE" "$SRC" --apply "$FUZZ_PLAN" </dev/null >"$TEST_HOME/plan-fuzz.out" 2>&1 || FUZZ_RC=$?
if [[ $FUZZ_RC -ne 0 && $FUZZ_RC -ne 1 ]]; then
    # Bozuk satırlar başarısız sayılır ve betik rc=1 ile biter; başka
    # çıkış (124 zaman aşımı, çökme) fuzz başarısızlığıdır.
    echo "FAIL: fuzz planı --apply rc=$FUZZ_RC ile bitti (0 ya da 1 beklenir)" >&2
    tail -30 "$TEST_HOME/plan-fuzz.out" >&2
    exit 1
fi
if [[ ! -f $FUZZ_HOME/keep.txt || ! -f $FUZZ_HOME/hedef.txt || ! -f $FUZZ_OUTSIDE/dis.txt ]]; then
    echo "FAIL: fuzz planı silme üretti (nöbetçi dosyalar yok oldu)" >&2
    exit 1
fi
if grep -Fq "Silindi:" "$TEST_HOME/plan-fuzz.out"; then
    echo "FAIL: fuzz planında hiçbir satır silme üretememeliydi" >&2
    grep -F "Silindi:" "$TEST_HOME/plan-fuzz.out" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-fuzz.out" "Geçersiz plan satırı, atlandı" || exit 1
# Sahte "# ozet" başlığı yaşam döngüsü sayısını şişirememeli (fuzz bulgusu):
if grep -Fq "koşu=1000000000000000000" "$TEST_HOME/plan-fuzz.out"; then
    echo "FAIL: sahte # ozet başlığı koşu sayısını şişirdi" >&2
    exit 1
fi
echo "PASS: plan ayrıştırıcı fuzz (bozuk satırlar silme üretmiyor, betik düşmüyor)" >&2

# Günlük görüntüleyici fuzz (2): rastgele bozuk günlük satırları betiği
# düşürmemeli, gömülü komutları çalıştırmamalı ve devasa bayt yükleri
# taşmayla biçimlenmemeli (ham kalmalı). Tohum GT_FUZZ_SEED.
VIEW_FUZZ_HOME=$(mktemp -d)
VIEW_FUZZ_STATE=$(mktemp -d)
printf 'nöbetçi\n' > "$VIEW_FUZZ_HOME/keep.txt"
VIEW_MARKER="$VIEW_FUZZ_HOME/pwned-marker"
VIEW_ADIM="$VIEW_FUZZ_HOME/adim-fuzz.tsv"
VIEW_ISLEM="$VIEW_FUZZ_HOME/islem-fuzz.tsv"
python3 - "$VIEW_ADIM" "$VIEW_ISLEM" "$VIEW_MARKER" "${GT_FUZZ_N:-300}" "${GT_FUZZ_SEED:-1}" <<'PYEOF'
import random, sys
adim_path, islem_path, marker = sys.argv[1], sys.argv[2], sys.argv[3]
n, seed = int(sys.argv[4]), int(sys.argv[5])
random.seed(seed)
print("SEED", seed, "N", n, file=sys.stderr)
def digits():
    k = random.choice([0, 1, 5, 18, 19, 25, 100, 4000])
    return "9" * k if k else "-"
def aline(status, tail):
    return "\t".join([status, "apt", "2026-01-01 10:00:00", tail])
adim, islem = [], []
for _ in range(n):
    kind = random.random()
    if kind < 0.3:
        adim.append(aline("bitti", f"G6:{digits()}"))
        islem.append("\t".join(["bitti", "apt", "/home/x", f"I9:{digits()}"]))
    elif kind < 0.5:
        adim.append(aline(random.choice(["bitti", "atlandi", "hata", "basladi"]),
                          random.choice([f"G2:{digits()}", f"G4:1:{digits()}", f"G5:{digits()}", "G6:-"])))
        islem.append("\t".join([random.choice(["bitti", "hata", "atlandi"]), "pip", "/home/y",
                                 random.choice([f"I10:{digits()}", "I12:x", "I15"])]))
    elif kind < 0.7:  # komut gömme denemeleri (çalıştırılmamalı)
        payload = random.choice([f"$(touch {marker})", f"`touch {marker}`", f"x;touch {marker}"])
        adim.append(aline("hata", payload))
        islem.append("\t".join(["hata", "dup", payload, "I12"]))
    elif kind < 0.85:  # tamamen rastgele satır
        alphabet = "abc\t dupbigGIX0123456789.:#=/.-_+eE\x01é"
        junk = "".join(random.choice(alphabet) for _ in range(random.randint(0, 120)))
        adim.append(junk)
        islem.append(junk)
    else:  # uzun satır
        adim.append(aline("bitti", "G6:42") + "\t" + "z" * random.randint(200, 3000))
        islem.append(random.choice(["# durum\tbozuk", "# sonuc\tbitti", "# ozet\tkoşu=999"]))
# Her iki dosyada da devasa-yuk satiri ham kalmali (18 basamak siniri):
adim.append(aline("bitti", "G6:" + "9" * 19))
islem.append("\t".join(["bitti", "apt", "/home/x", "I9:" + "9" * 19]))
with open(adim_path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(adim) + "\n")
with open(islem_path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(islem) + "\n")
PYEOF
VIEW_RC=0
timeout 120 env HOME="$VIEW_FUZZ_HOME" XDG_STATE_HOME="$VIEW_FUZZ_STATE" "$SRC" --adim-gunlugu "$VIEW_ADIM" </dev/null >"$TEST_HOME/view-fuzz-adim.out" 2>&1 || VIEW_RC=$?
if [[ $VIEW_RC -ne 0 ]]; then echo "FAIL: --adim-gunlugu fuzz rc=$VIEW_RC" >&2; tail -30 "$TEST_HOME/view-fuzz-adim.out" >&2; exit 1; fi
VIEW_RC=0
timeout 120 env HOME="$VIEW_FUZZ_HOME" XDG_STATE_HOME="$VIEW_FUZZ_STATE" "$SRC" --islem-gunlugu "$VIEW_ISLEM" </dev/null >"$TEST_HOME/view-fuzz-islem.out" 2>&1 || VIEW_RC=$?
if [[ $VIEW_RC -ne 0 ]]; then echo "FAIL: --islem-gunlugu fuzz rc=$VIEW_RC" >&2; tail -30 "$TEST_HOME/view-fuzz-islem.out" >&2; exit 1; fi
if [[ ! -f $VIEW_FUZZ_HOME/keep.txt || -e $VIEW_MARKER ]]; then
    echo "FAIL: görüntüleyici fuzz ya nöbetçiyi sildi ya komut çalıştırdı" >&2
    exit 1
fi
if grep -Fq "inf TB" "$TEST_HOME/view-fuzz-adim.out" "$TEST_HOME/view-fuzz-islem.out"; then
    echo "FAIL: devasa bayt yükü inf olarak biçimlendi" >&2
    exit 1
fi
if grep -Fq "command not found" "$TEST_HOME/view-fuzz-adim.out" "$TEST_HOME/view-fuzz-islem.out"; then
    echo "FAIL: görüntüleyici girdiyi komut gibi yorumladı" >&2
    exit 1
fi
require_text "$TEST_HOME/view-fuzz-adim.out" "G6:999999999999999999" || exit 1
echo "PASS: günlük görüntüleyici fuzz (bozuk satırlar betiği düşürmüyor, komut çalışmıyor, devasa yük ham kalıyor)" >&2
require_text "$PLAN_A" "# durum: eskimis" || exit 1
require_text "$PLAN_A" "kosu=2" || exit 1
require_text "$PLAN_A" "eski=2" || exit 1
require_text "$TEST_HOME/plan-apply2.out" "Plan yaşam döngüsü: durum=eskimis koşu=2 satır=2 silinen=0 eski=2 atlanan=0 hatalı=0" || exit 1
echo "PASS: plan yaşam döngüsü özeti yazılıyor (yazildi > uygulandi > eskimis)" >&2

# Kontrol: --apply ortasında kesinti planı ve günlüğü bozmamalı; yeniden
# uygulama, önceki günlüğün hash zincirini doğrulayıp tamamlamalı. Silme
# yardımcısı ilk çağrısında uyuyan python3 stub'ı kesinti noktasını
# deterministik yapar (sinyal tüm süreç grubuna gider, uyku da kesilir).
if command -v python3 >/dev/null 2>&1; then
PLAN_C_HOME=$(mktemp -d)
PLAN_C_STATE=$(mktemp -d)
PLAN_C="$TEST_HOME/plan-c.txt"
PLAN_C_JOURNAL="$PLAN_C.islem.tsv"
SLOWPY_BIN="$TEST_HOME/slowpy-bin"
mkdir -p "$SLOWPY_BIN" "$PLAN_C_HOME/kesinti"
head -c 4096 /dev/zero | tr '\0' 'd' > "$PLAN_C_HOME/kesinti/buyuk-c1.bin"
head -c 8192 /dev/zero | tr '\0' 'e' > "$PLAN_C_HOME/kesinti/buyuk-c2.bin"
plan_c_run() {
    local out=$1
    shift
    env HOME="$PLAN_C_HOME" XDG_STATE_HOME="$PLAN_C_STATE" MIN_FILE_BYTES=1024 \
        "$SRC" "$@" </dev/null >"$out" 2>&1
}
if ! plan_c_run "$TEST_HOME/plan-c.out" --plan "$PLAN_C"; then
    echo "FAIL: kesinti testi planı oluşturulamadı" >&2
    cat "$TEST_HOME/plan-c.out" >&2
    exit 1
fi
cat > "$SLOWPY_BIN/python3" <<STUBEOF
#!/bin/sh
# Yalnızca gerçek silme çağrısında uyu; snapshot doğrulaması anında geçmeli
# (yoksa basladi hiç yazılmadan kesinti olur ve nokta kaybolur).
case "\$2" in
    trash|delete)
        if [ ! -e "$TEST_HOME/slowpy-done" ]; then
            : > "$TEST_HOME/slowpy-done"
            sleep 10
        fi
        ;;
esac
exec "$(command -v python3)" "\$@"
STUBEOF
chmod +x "$SLOWPY_BIN/python3"
rm -f "$TEST_HOME/slowpy-done"
rc=$(
    export HOME="$PLAN_C_HOME" XDG_STATE_HOME="$PLAN_C_STATE" MIN_FILE_BYTES=1024 \
        PATH="$SLOWPY_BIN:$PATH"
    drive_sig "$TEST_HOME/plan-c-int.out" INT 'PLAN UYGULANMASI' - 2 \
        "$SRC" --apply "$PLAN_C"
)
if [[ $rc != 130 ]]; then
    echo "FAIL: apply ortasında SIGINT çıkış kodu 130 olmalı (bulunan: $rc)" >&2
    tail -20 "$TEST_HOME/plan-c-int.out" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-c-int.out" "Kesildi (SIGINT)" || exit 1
require_text "$PLAN_C" "# durum: yarim" || exit 1
if [[ ! -f $PLAN_C_HOME/kesinti/buyuk-c1.bin || ! -f $PLAN_C_HOME/kesinti/buyuk-c2.bin ]]; then
    echo "FAIL: kesintiye uğrayan apply dosyaları silmemeliydi" >&2
    exit 1
fi
grep -Eq $'^# durum\tsuruyor$' "$PLAN_C_JOURNAL" || { echo "FAIL: kesinti sonrası günlük durumu suruyor olmalı" >&2; exit 1; }
if grep -Eq $'^# sonuc\t' "$PLAN_C_JOURNAL"; then
    echo "FAIL: kesintide sonuc mührü basılmamalı" >&2
    exit 1
fi
if [[ $(grep -c $'^basladi\t' "$PLAN_C_JOURNAL" || true) != 1 ]]; then
    echo "FAIL: kesintide tek basladi (silme) kaydı beklenirdi" >&2
    cat "$PLAN_C_JOURNAL" >&2
    exit 1
fi
journal_chain_paired "$PLAN_C_JOURNAL" || { echo "FAIL: apply kesintisi sonrası zincir bütünlüğü bozuldu" >&2; exit 1; }
if ! plan_c_run "$TEST_HOME/plan-c-resume.out" --apply "$PLAN_C"; then
    echo "FAIL: kesinti sonrası devam uygulaması çalışmadı" >&2
    cat "$TEST_HOME/plan-c-resume.out" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-c-resume.out" "Önceki işlem günlüğü yarım kalmış görünüyor" || exit 1
require_text "$TEST_HOME/plan-c-resume.out" "hash zinciri doğrulandı (" || exit 1
if [[ -e $PLAN_C_HOME/kesinti/buyuk-c1.bin || -e $PLAN_C_HOME/kesinti/buyuk-c2.bin ]]; then
    echo "FAIL: devam uygulaması dosyaları silmeliydi" >&2
    exit 1
fi
require_text "$PLAN_C" "# durum: uygulandi" || exit 1
require_text "$PLAN_C" "kosu=2" || exit 1
require_text "$PLAN_C" "silinen=2" || exit 1
grep -Eq $'^# sonuc\tuygulandi' "$PLAN_C_JOURNAL" || { echo "FAIL: tamamlanan uygulamada sonuc mührü yok" >&2; exit 1; }
echo "PASS: apply kesintisi sonrası zincir doğrulandı, uygulama tamamlandı" >&2
rm -rf "$PLAN_C_HOME" "$PLAN_C_STATE" "$SLOWPY_BIN"
else
    echo "SKIP: apply kesinti testi (python3 yok)" >&2
fi

# Bozuk satır içeren uygulama yarim durumuyla mühürlenir ve 1 ile çıkar.
printf 'bozuk\tsatir\n' >> "$PLAN_A"
rc=0
plan_run "$TEST_HOME/plan-apply3.out" --apply "$PLAN_A" || rc=$?
if (( rc == 0 )); then
    echo "FAIL: bozuk plan satırı çıkış kodu 0 verdi" >&2; exit 1
fi
require_text "$PLAN_A" "# durum: yarim" || exit 1
require_text "$PLAN_A" "kosu=3" || exit 1
require_text "$PLAN_A" "hata=1" || exit 1
require_text "$TEST_HOME/plan-apply3.out" "durum=yarim koşu=3" || exit 1
echo "PASS: bozuk satırlı plan yarim durumuyla mühürleniyor" >&2

# Kopya adımı: plan + uygula kopyayı silmeli, tutulan dosyayı korumalı.
rm -rf "$PLAN_HOME/proje"
mkdir -p "$PLAN_HOME/proje"
head -c 4096 /dev/zero | tr '\0' 'c' > "$PLAN_HOME/proje/tut.bin"
cp "$PLAN_HOME/proje/tut.bin" "$PLAN_HOME/proje/kopya.bin"
if ! plan_run "$TEST_HOME/plan-b.out" --plan "$PLAN_B" --sadece dup; then
    echo "FAIL: --plan --sadece dup çalışmadı" >&2
    cat "$TEST_HOME/plan-b.out" >&2
    exit 1
fi
KEEPER_B=$(awk -F'\t' '$1 == "dup" { print $2 }' "$PLAN_B")
DUP_B=$(awk -F'\t' '$1 == "dup" { print $3 }' "$PLAN_B")
if [[ -z $KEEPER_B || -z $DUP_B || $KEEPER_B == "$DUP_B" ]]; then
    echo "FAIL: --sadece dup planı geçerli bir kopya satırı yazmadı" >&2
    cat "$PLAN_B" >&2
    exit 1
fi
if ! plan_run "$TEST_HOME/plan-b-apply.out" --apply "$PLAN_B"; then
    echo "FAIL: --apply kopya planını uygulamadı" >&2
    cat "$TEST_HOME/plan-b-apply.out" >&2
    exit 1
fi
require_text "$TEST_HOME/plan-b-apply.out" "Silindi: $DUP_B" || exit 1
require_text "$TEST_HOME/plan-b-apply.out" "Doğrulama: 1/1 yol artık yok" || exit 1
if [[ ! -f $KEEPER_B || -e $DUP_B ]]; then
    echo "FAIL: --apply kopyayı silip tutulanı korumadı (tutulan=$KEEPER_B kopya=$DUP_B)" >&2
    exit 1
fi
echo "PASS: --apply kopyayı siliyor, plandaki tutulan dosyayı koruyor" >&2

# Eski biçim plan (11 alan, sinyal kuyruğu yok) da uygulanabilmeli:
# kuyruk 12-13. alanlarda, yokluğu silme kararını etkilemez.
rm -rf "$PLAN_HOME/proje"
mkdir -p "$PLAN_HOME/proje"
head -c 4096 /dev/zero | tr '\0' 'd' > "$PLAN_HOME/proje/tut2.bin"
cp "$PLAN_HOME/proje/tut2.bin" "$PLAN_HOME/proje/kopya2.bin"
if ! plan_run "$TEST_HOME/plan-old-gen.out" --plan "$PLAN_B" --sadece dup; then
    echo "FAIL: eski biçim testi için --plan çalışmadı" >&2
    cat "$TEST_HOME/plan-old-gen.out" >&2
    exit 1
fi
PLAN_OLD="$TEST_HOME/plan-old.txt"
awk -F'\t' 'BEGIN { OFS = "\t" } NF > 11 { NF = 11 } { print }' "$PLAN_B" > "$PLAN_OLD"
if awk -F'\t' '$1 == "dup" && NF != 11 { bad = 1 } END { exit bad }' "$PLAN_OLD"; then
    :
else
    echo "FAIL: eski biçim plan hazırlanırken alanlar kırpılamadı" >&2
    cat "$PLAN_OLD" >&2
    exit 1
fi
if ! plan_run "$TEST_HOME/plan-old-apply.out" --apply "$PLAN_OLD"; then
    echo "FAIL: --apply eski biçim (11 alanlı) planı uygulamadı" >&2
    cat "$TEST_HOME/plan-old-apply.out" >&2
    exit 1
fi
KEEPER_OLD=$(awk -F'\t' '$1 == "dup" { print $2 }' "$PLAN_OLD")
DUP_OLD=$(awk -F'\t' '$1 == "dup" { print $3 }' "$PLAN_OLD")
if [[ -z $KEEPER_OLD || -z $DUP_OLD || $KEEPER_OLD == "$DUP_OLD" ]] \
    || [[ ! -f $KEEPER_OLD || -e $DUP_OLD ]]; then
    echo "FAIL: --apply eski biçim planda kopyayı silip tutulanı korumadı" >&2
    echo "--- plan-old-apply.out ---" >&2
    cat "$TEST_HOME/plan-old-apply.out" >&2
    echo "--- plan-old.txt ---" >&2
    cat "$PLAN_OLD" >&2
    ls -la "$PLAN_HOME/proje" >&2
    exit 1
fi
echo "PASS: --apply eski biçim (kuyruksuz) planı da uyguluyor" >&2

# Plan/uygula argüman ve plan dosyası kapıları.
plan_expect_fail() {
    local label=$1 expect=$2
    shift 2
    local rc=0
    set +e
    env HOME="$PLAN_HOME" XDG_STATE_HOME="$PLAN_STATE" "$SRC" "$@" \
        </dev/null >"$PLAN_ERR_OUT" 2>&1
    rc=$?
    set -e
    if (( rc == 0 )); then
        echo "FAIL: $label -> hata beklenirken 0 ile çıktı" >&2
        cat "$PLAN_ERR_OUT" >&2
        return 1
    fi
    require_text "$PLAN_ERR_OUT" "$expect" || return 1
    echo "PASS: $label" >&2
}

plan_expect_fail "--plan dosyasız" "--plan için dosya yolu gerekli" --plan || exit 1
plan_expect_fail "--plan + --apply" "--plan ve --apply birlikte kullanılamaz" \
    --plan "$PLAN_B" --apply "$PLAN_B" || exit 1
plan_expect_fail "--dry-run + --plan" "--dry-run, --plan ya da --apply ile birlikte kullanılamaz" \
    --dry-run --plan "$PLAN_B" || exit 1
plan_expect_fail "olmayan plan dosyası" "Plan dosyası okunamıyor" \
    --apply "$TEST_HOME/olmayan-plan.txt" || exit 1
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "home" { $2 = "/tmp/baska-ev" } { print }' \
    "$PLAN_B" >"$TEST_HOME/plan-other-home.txt"
plan_expect_fail "başka ev dizini için plan" "Plan başka bir ev dizini için yazılmış" \
    --apply "$TEST_HOME/plan-other-home.txt" || exit 1

rm -rf "$PLAN_HOME" "$PLAN_STATE" "$TEST_HOME/plan-other-home.txt"

# --- Ayar doğrulaması -------------------------------------------------------
# Sayısal olmayan ya da aralık dışı bir ayar sessizce tehlikeli davranışa
# dönüşmemeli: MIN_FILE_BYTES=abc awk karşılaştırmasında 0 sayılıp tüm
# dosyaları listelerdi. Betik çalışmaya başlamadan açık hata verip durmalı.
BAD_HOME=$(mktemp -d)
mkdir -p "$BAD_HOME/.config"
BAD_OUT=$(mktemp)

check_bad_setting() {
    local label=$1 expected=$2
    shift 2
    local rc=0
    : >"$BAD_OUT"
    set +e
    env HOME="$BAD_HOME" XDG_CONFIG_HOME="$BAD_HOME/.config" "$@" \
        "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$BAD_OUT" 2>&1
    rc=$?
    set -e
    if (( rc == 0 )); then
        echo "FAIL: $label -> geçersiz ayarla betik 0 ile çıktı" >&2
        cat "$BAD_OUT" >&2
        return 1
    fi
    if ! grep -Fq "$expected" "$BAD_OUT"; then
        echo "FAIL: $label -> beklenen mesaj yok: $expected" >&2
        cat "$BAD_OUT" >&2
        return 1
    fi
    if grep -Fq "Tahmini kazanç" "$BAD_OUT"; then
        echo "FAIL: $label -> ayar hatasına rağmen adımlar çalıştı" >&2
        return 1
    fi
    echo "PASS: $label" >&2
}

check_bad_setting "MIN_FILE_BYTES sayısal değil" \
    "MIN_FILE_BYTES tam sayı olmalı" MIN_FILE_BYTES=abc || exit 1
check_bad_setting "BIG_LIST_LIMIT aralık dışı" \
    "BIG_LIST_LIMIT 1 ile 100000 arasında olmalı" BIG_LIST_LIMIT=0 || exit 1
printf 'SCAN_TIMEOUT=dakika\n' > "$BAD_HOME/.config/guvenli-temizlik.conf"
check_bad_setting "yapılandırma dosyasında SCAN_TIMEOUT sayısal değil" \
    "SCAN_TIMEOUT tam sayı olmalı" || exit 1
: > "$BAD_HOME/.config/guvenli-temizlik.conf"

# Sınır değerler kabul edilmeli (0 bayt eşiği ve 0 derinlik geçerli).
BAD_BOUNDARY_RC=0
set +e
env HOME="$BAD_HOME" XDG_CONFIG_HOME="$BAD_HOME/.config" \
    MIN_FILE_BYTES=0 SCAN_DEPTH=0 SCAN_TIMEOUT=86400 \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$BAD_OUT" 2>&1
BAD_BOUNDARY_RC=$?
set -e
if (( BAD_BOUNDARY_RC != 0 )); then
    echo "FAIL: sınır değerler (MIN_FILE_BYTES=0, SCAN_DEPTH=0) reddedildi" >&2
    cat "$BAD_OUT" >&2
    exit 1
fi
echo "PASS: sınır ayar değerleri (0 bayt eşiği, 0 derinlik) kabul ediliyor" >&2

rm -rf "$BAD_HOME" "$BAD_OUT"

# --- Yapılandırma dosyası önceliği -------------------------------------------
# Gerçek mod testleri MIN_FILE_BYTES'i ortama ihraç etmiş olabilir; yapılandırma
# önceliği sınaması için bu ortam değişkenlerini temizle.
unset MIN_FILE_BYTES SCAN_DEPTH BIG_LIST_LIMIT LOG_MAX_BYTES SCAN_TIMEOUT 2>/dev/null || true
CFG_HOME=$(mktemp -d)
mkdir -p "$CFG_HOME/.config"
printf 'SCAN_DEPTH=2\nMIN_FILE_BYTES=1\n' > "$CFG_HOME/.config/guvenli-temizlik.conf"

CFG_OUT=$(mktemp)
HOME="$CFG_HOME" XDG_CONFIG_HOME="$CFG_HOME/.config" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$CFG_OUT" 2>&1 || true
require_text "$CFG_OUT" "en fazla 2 dizin derinliği" || exit 1
require_text "$CFG_OUT" "Boyut eşiği: en az 1 B" || exit 1
echo "PASS: yapılandırma dosyası eşikleri ve tarama derinliğini uyguluyor" >&2

CFG_OVERRIDE_OUT=$(mktemp)
HOME="$CFG_HOME" XDG_CONFIG_HOME="$CFG_HOME/.config" SCAN_DEPTH=4 MIN_FILE_BYTES=10485760 \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece big >"$CFG_OVERRIDE_OUT" 2>&1 || true
require_text "$CFG_OVERRIDE_OUT" "en fazla 4 dizin derinliği" || exit 1
# Ondalık ayracı yerelden gelir (tr_TR virgül, C noktası); ikisini de kabul et.
if ! grep -Eq "Boyut eşiği: en az 10[.,]5 MB" "$CFG_OVERRIDE_OUT"; then
    echo "FAIL: beklenen metin yok: 'Boyut eşiği: en az 10,5 MB' ($CFG_OVERRIDE_OUT)" >&2
    sed -n '1,40p' "$CFG_OVERRIDE_OUT" >&2
    exit 1
fi

# --- Tanınmayan yapılandırma anahtarı uyarısı --------------------------------
# Yazım hatalı anahtar sessizce düşürülmemeli: doctor'da [UYARI] + öneri.
printf 'DURATION_MAX_BYTES=999\nBILINMEYEN_ANAHTAR_XYZ=1\n' > "$CFG_HOME/.config/guvenli-temizlik.conf"
CFG_UNKNOWN_OUT=$(mktemp)
HOME="$CFG_HOME" XDG_CONFIG_HOME="$CFG_HOME/.config" \
    "$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$CFG_UNKNOWN_OUT" 2>&1 || true
require_text "$CFG_UNKNOWN_OUT" "tanınmayan anahtarlar" || exit 1
require_text "$CFG_UNKNOWN_OUT" "DURATION_MAX_BYTES" || exit 1
require_text "$CFG_UNKNOWN_OUT" "DURUM_MAX_BYTES" || exit 1
require_text "$CFG_UNKNOWN_OUT" "BILINMEYEN_ANAHTAR_XYZ" || exit 1
echo "PASS: tanınmayan yapılandırma anahtarları doctor'da uyarı + öneri ile gösteriliyor" >&2
: > "$CFG_HOME/.config/guvenli-temizlik.conf"

# --- Plan şema bekçisi ---------------------------------------------------------
# Daha yeni şemayla yazılmış plan uygulanmaz (sessizce yanlış okunmaz).
PLAN_SCHEMA_FILE=$(mktemp)
{
    printf '# guvenli-temizlik plan v99\n'
    printf 'home\t%s\n' "$CFG_HOME"
    printf 'created\t2026-01-01 00:00:00\n'
} > "$PLAN_SCHEMA_FILE"
PLAN_SCHEMA_RC=0
set +e
HOME="$CFG_HOME" XDG_CONFIG_HOME="$CFG_HOME/.config" \
    "$TEST_HOME/guvenli-temizlik.sh" --apply "$PLAN_SCHEMA_FILE" >"$CFG_UNKNOWN_OUT" 2>&1
PLAN_SCHEMA_RC=$?
set -e
if (( PLAN_SCHEMA_RC == 0 )); then
    echo "FAIL: v99 şemalı plan uygulandı (uygulanmamalıydı)" >&2
    exit 1
fi
require_text "$CFG_UNKNOWN_OUT" "Plan şeması desteklenmiyor" || exit 1
echo "PASS: desteklenmeyen plan şeması uygulanmıyor" >&2
rm -f "$PLAN_SCHEMA_FILE" "$CFG_UNKNOWN_OUT"

# --- Plan farkı (önceki plana göre) --------------------------------------------
PD_HOME=$(mktemp -d)
PD_PLAN=$(mktemp)
PD_OUT=$(mktemp)
mkdir -p "$PD_HOME/proj"
head -c 3000 /dev/zero > "$PD_HOME/proj/a.bin"
env HOME="$PD_HOME" XDG_STATE_HOME="$PD_HOME/state" XDG_CONFIG_HOME="$PD_HOME/.config" MIN_FILE_BYTES=1024 \
    "$SRC" --plan "$PD_PLAN" --sadece big >"$PD_OUT" 2>&1 || true
require_text "$PD_PLAN" "a.bin" || exit 1
# İkinci plandan önce: a büyür (boyutu değişen), b eklenir (yeni).
head -c 500 /dev/zero >> "$PD_HOME/proj/a.bin"
head -c 2000 /dev/zero > "$PD_HOME/proj/b.bin"
env HOME="$PD_HOME" XDG_STATE_HOME="$PD_HOME/state" XDG_CONFIG_HOME="$PD_HOME/.config" MIN_FILE_BYTES=1024 \
    "$SRC" --plan "$PD_PLAN" --sadece big >"$PD_OUT" 2>&1 || true
require_text "$PD_OUT" "Önceki plana göre fark" || exit 1
require_text "$PD_PLAN" "# fark" || exit 1
if ! grep -Eq $'^# fark\teklenen=1\teklenen_bayt=2000\tcikan=0\tcikan_bayt=0\tdegisen=1$' "$PD_PLAN"; then
    echo "FAIL: plan fark satırı beklenenden farklı" >&2
    grep '^# fark' "$PD_PLAN" >&2
    exit 1
fi
echo "PASS: plan farkı eklenen/değişen olarak hesaplanıyor" >&2

# Hash zincirli işlem günlüğü (Madde 15): apply sonrası her olayın ardından
# artan sıralı zincir satırı bulunur; bağımsız yeniden hesaplama doğrular,
# tek karakterlik kurcalama yakalanır.
env HOME="$PD_HOME" XDG_STATE_HOME="$PD_HOME/state" XDG_CONFIG_HOME="$PD_HOME/.config" \
    "$SRC" --apply "$PD_PLAN" >"$PD_OUT" 2>&1 || true
PD_GUNLUK="$PD_PLAN.islem.tsv"
[[ -r $PD_GUNLUK ]] || { echo "FAIL: apply işlem günlüğü yok" >&2; exit 1; }
grep -Eq '^# zincir[[:space:]]+1[[:space:]]+[0-9a-f]{64}[[:space:]]' "$PD_GUNLUK" || { echo "FAIL: günlükte zincir satırı yok" >&2; exit 1; }
PD_ZINCIR_PY=$(mktemp)
cat >"$PD_ZINCIR_PY" <<'PYEOF'
import hashlib, sys
path = sys.argv[1]
prev = "guvenli-temizlik-zincir-v1"
seq = 0
bekleyen = None
for satirno, satir in enumerate(open(path, encoding="utf-8", errors="surrogateescape"), 1):
    satir = satir.rstrip("\n")
    if satir.startswith("# zincir"):
        parca = satir.split("\t")
        if len(parca) != 4 or bekleyen is None:
            sys.exit(2)
        _t, s, h, p = parca
        beklenen = hashlib.sha256((prev + "\t" + bekleyen).encode()).hexdigest()
        if int(s) != seq + 1 or h != beklenen or p != prev:
            sys.exit(3)
        prev = h; seq += 1; bekleyen = None
    else:
        if bekleyen is not None:
            sys.exit(4)
        bekleyen = satir
if bekleyen is not None or seq == 0:
    sys.exit(5)
print(f"zincir-ok:{seq}")
PYEOF
python3 "$PD_ZINCIR_PY" "$PD_GUNLUK" >/dev/null || { echo "FAIL: zincir bağımsız doğrulamada bozuldu" >&2; exit 1; }
cp "$PD_GUNLUK" "$PD_GUNLUK.bak"
# İlk olay satırında tek karakter değiştir: zincir kırılmalı.
python3 - "$PD_GUNLUK" <<'PYEOF2'
import sys
p = sys.argv[1]
satirlar = open(p, encoding="utf-8").read().splitlines()
for i, s in enumerate(satirlar):
    if s.startswith("secildi"):
        satirlar[i] = s.replace("secildi", "secildx", 1)
        break
open(p, "w", encoding="utf-8").write("\n".join(satirlar) + "\n")
PYEOF2
if python3 "$PD_ZINCIR_PY" "$PD_GUNLUK" >/dev/null 2>&1; then
    echo "FAIL: kurcalanmış günlük zincirden geçiyor" >&2; exit 1
fi
mv "$PD_GUNLUK.bak" "$PD_GUNLUK"
echo "PASS: işlem günlüğü hash zinciri kurcalamayı yakalıyor" >&2
rm -f "$PD_ZINCIR_PY"
rm -rf "$PD_HOME" "$PD_PLAN" "$PD_OUT"

# --- İmza doğrulama + imzalı güncelleme ---------------------------------------
# Sahte release: test anahtarıyla imzalanmış kaynak arşivi. Doğrulama
# geçmeden hiçbir şey değişmemeli; geçince betik+dosyalar atomik güncellenmeli.
if command -v openssl >/dev/null 2>&1 && command -v tar >/dev/null 2>&1; then
    GT_IMG_TMP=$(mktemp -d)
    mkdir -p "$GT_IMG_TMP/bin" "$GT_IMG_TMP/assets" "$GT_IMG_TMP/srcroot/guvenli-temizlik-v9.9.9" "$GT_IMG_TMP/ev"
    cp "$SRC_DIR/guvenli-temizlik.sh" "$GT_IMG_TMP/bin/guvenli-temizlik.sh"
    cp "$SRC_DIR/guvenli-temizlik-safe-delete.py" "$SRC_DIR/guvenli-temizlik-envanter.py" "$GT_IMG_TMP/bin/"
    cp "$GT_IMG_TMP/bin/guvenli-temizlik.sh" "$GT_IMG_TMP/srcroot/guvenli-temizlik-v9.9.9/guvenli-temizlik.sh"
    cp "$GT_IMG_TMP/bin/guvenli-temizlik-safe-delete.py" "$GT_IMG_TMP/bin/guvenli-temizlik-envanter.py" "$GT_IMG_TMP/srcroot/guvenli-temizlik-v9.9.9/"
    sed -i 's/^SCRIPT_VERSION=".*"/SCRIPT_VERSION="9.9.9"/' "$GT_IMG_TMP/srcroot/guvenli-temizlik-v9.9.9/guvenli-temizlik.sh"
    tar -czf "$GT_IMG_TMP/assets/guvenli-temizlik-v9.9.9-src.tar.gz" -C "$GT_IMG_TMP/srcroot" guvenli-temizlik-v9.9.9
    openssl genpkey -algorithm ed25519 -out "$GT_IMG_TMP/test.key" >/dev/null 2>&1
    openssl pkey -in "$GT_IMG_TMP/test.key" -pubout -out "$GT_IMG_TMP/assets/SHA256SUMS.pub"
    (cd "$GT_IMG_TMP/assets" && sha256sum guvenli-temizlik-v9.9.9-src.tar.gz > SHA256SUMS \
        && openssl pkeyutl -sign -inkey "$GT_IMG_TMP/test.key" -rawin -in SHA256SUMS -out SHA256SUMS.sig)
    python3 - "$GT_IMG_TMP/assets/release.json" <<'PY'
import json, sys
names = ["guvenli-temizlik-v9.9.9-src.tar.gz", "SHA256SUMS", "SHA256SUMS.sig", "SHA256SUMS.pub"]
d = {"tag_name": "v9.9.9", "assets": [
    {"name": n, "browser_download_url": "https://example.invalid/" + n} for n in names]}
open(sys.argv[1], "w").write(json.dumps(d))
PY
    GT_IMG_OUT=$(mktemp)
    set +e
    env HOME="$GT_IMG_TMP/ev" XDG_STATE_HOME="$GT_IMG_TMP/durum" XDG_CONFIG_HOME="$GT_IMG_TMP/ev/.config" \
        GT_RELEASE_PUBKEY="$GT_IMG_TMP/assets/SHA256SUMS.pub" \
        GT_GUNCELLE_RELEASE_JSON="$GT_IMG_TMP/assets/release.json" \
        GT_GUNCELLE_ASSET_DIR="$GT_IMG_TMP/assets" \
        bash "$GT_IMG_TMP/bin/guvenli-temizlik.sh" --guncelle >"$GT_IMG_OUT" 2>&1
    GT_IMG_RC=$?
    set -e
    if (( GT_IMG_RC != 0 )); then
        echo "FAIL: imzalı güncelleme reddedildi (rc=$GT_IMG_RC)" >&2; cat "$GT_IMG_OUT" >&2; exit 1
    fi
    grep -q '^SCRIPT_VERSION="9.9.9"' "$GT_IMG_TMP/bin/guvenli-temizlik.sh" || {
        echo "FAIL: güncelleme sonrası sürüm 9.9.9 değil" >&2; exit 1; }
    find "$GT_IMG_TMP/durum" -name 'guncelle-yedek-*' -type d | grep -q . || {
        echo "FAIL: güncelleme yedeği oluşmadı" >&2; exit 1; }
    echo "PASS: imzalı güncelleme doğrulandı, yedek alındı, sürüm güncellendi" >&2
    # --imza-dogrula (dosyalar aynı dizinde: özetler de denetlenir)
    env GT_RELEASE_PUBKEY="$GT_IMG_TMP/assets/SHA256SUMS.pub" \
        bash "$GT_IMG_TMP/bin/guvenli-temizlik.sh" --imza-dogrula "$GT_IMG_TMP/assets/SHA256SUMS" >"$GT_IMG_OUT" 2>&1 || {
        echo "FAIL: --imza-dogrula başarısız" >&2; cat "$GT_IMG_OUT" >&2; exit 1; }
    require_text "$GT_IMG_OUT" "İmza geçerli" || exit 1
    require_text "$GT_IMG_OUT" "Özetler de doğrulandı" || exit 1
    echo "PASS: --imza-dogrula imza+özetleri doğruluyor" >&2
    # Kurcalama: arşiv değiştirilirse (özet tutmaz) güncelleme durur, betik aynı kalır.
    cp "$SRC_DIR/guvenli-temizlik.sh" "$GT_IMG_TMP/bin/guvenli-temizlik.sh"
    printf 'kurcalama' >> "$GT_IMG_TMP/assets/guvenli-temizlik-v9.9.9-src.tar.gz"
    set +e
    env HOME="$GT_IMG_TMP/ev" XDG_STATE_HOME="$GT_IMG_TMP/durum" XDG_CONFIG_HOME="$GT_IMG_TMP/ev/.config" \
        GT_RELEASE_PUBKEY="$GT_IMG_TMP/assets/SHA256SUMS.pub" \
        GT_GUNCELLE_RELEASE_JSON="$GT_IMG_TMP/assets/release.json" \
        GT_GUNCELLE_ASSET_DIR="$GT_IMG_TMP/assets" \
        bash "$GT_IMG_TMP/bin/guvenli-temizlik.sh" --guncelle >"$GT_IMG_OUT" 2>&1
    GT_IMG_RC=$?
    set -e
    if (( GT_IMG_RC == 0 )); then
        echo "FAIL: kurcalanmış arşivle güncelleme yapıldı" >&2; exit 1
    fi
    if grep -q '^SCRIPT_VERSION="9.9.9"' "$GT_IMG_TMP/bin/guvenli-temizlik.sh"; then
        echo "FAIL: kurcalama sonrası betik güncellendi" >&2; exit 1
    fi
    echo "PASS: kurcalanmış arşiv reddediliyor, betik değişmiyor" >&2
    # Gömülü açık anahtar ile release-signing.pub aynı olmalı.
    grep -A 2 'BEGIN PUBLIC KEY' "$SRC" | head -n 3 | sed -e "s/^RELEASE_PUBKEY_PEM='//" -e "s/'$//" > "$GT_IMG_TMP/embedded.pub"
    cmp -s "$GT_IMG_TMP/embedded.pub" "$SRC_DIR/release-signing.pub" || {
        echo "FAIL: gömülü RELEASE_PUBKEY_PEM, release-signing.pub ile uyuşmuyor" >&2; exit 1; }
    echo "PASS: gömülü release açık anahtarı dosyayla senkron" >&2
    rm -rf "$GT_IMG_TMP" "$GT_IMG_OUT"
else
    echo "SKIP: imza/güncelleme testi için openssl+tar gerekli" >&2
fi

# --- Ayarlar ekranı ---------------------------------------------------------
# --ayarlar yalnızca ayar/karar geçmişini gösterir ve yapılandırmayı yazar;
# temizlik yapmaz, TTY ister (etkileşimli modla aynı kapı).
AYAR_HOME=$(mktemp -d)
AYAR_CONF=$(mktemp -d)
AYAR_STATE=$(mktemp -d)
AYAR_OUT="$TEST_HOME/ayarlar.out"
AYAR_NOTTY_ERR="$TEST_HOME/ayarlar-notty.err"
mkdir -p "$AYAR_STATE/guvenli-temizlik"
printf 'MIN_FILE_BYTES=10485760\n# korunacak yorum\n' > "$AYAR_CONF/guvenli-temizlik.conf"
printf '%s\tpycache\thayır\t2\n' "$(date '+%Y-%m-%d %H:%M:%S')" \
    > "$AYAR_STATE/guvenli-temizlik/kararlar.tsv"

if env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_CONF" XDG_STATE_HOME="$AYAR_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar </dev/null >/dev/null 2>"$AYAR_NOTTY_ERR"; then
    echo "FAIL: --ayarlar TTY olmadan çalıştı" >&2
    exit 1
fi
require_text "$AYAR_NOTTY_ERR" "bir uçbirim (TTY) gerektirir" || exit 1

# 1) eşik yaz, 2) "hayır" denilen adımı ATLA'ya ekle, 4) geçmişi temizle, 5) çık.
run_real "$AYAR_OUT" $'1\n100M\n2\n4\n7\n' \
    env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_CONF" XDG_STATE_HOME="$AYAR_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar || true
require_text "$AYAR_OUT" "Python __pycache__ dizinleri (1 kez)" || exit 1
require_text "$AYAR_OUT" "olarak kaydedildi." || exit 1
require_text "$AYAR_OUT" "Karar geçmişi temizlendi." || exit 1
require_text "$AYAR_CONF/guvenli-temizlik.conf" "MIN_FILE_BYTES=100000000" || exit 1
require_text "$AYAR_CONF/guvenli-temizlik.conf" "ATLA=pycache" || exit 1
require_text "$AYAR_CONF/guvenli-temizlik.conf" "# korunacak yorum" || exit 1
if [[ -s $AYAR_STATE/guvenli-temizlik/kararlar.tsv ]]; then
    echo "FAIL: --ayarlar karar geçmişini temizlemedi" >&2
    exit 1
fi

# ATLA yapılandırmadan okunmalı: pycache artık sorulmadan atlanır.
AYAR_SKIP_OUT="$TEST_HOME/ayarlar-skip.out"
env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_CONF" XDG_STATE_HOME="$AYAR_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece pycache >"$AYAR_SKIP_OUT" 2>&1 || true
require_text "$AYAR_SKIP_OUT" "Atlanacak adımlar (--atla): pycache" || exit 1
if grep -Fxq "7. PYTHON DERLEME ARTIKLARI" "$AYAR_SKIP_OUT"; then
    echo "FAIL: ATLA'daki adım yine de çalıştı" >&2
    exit 1
fi
echo "PASS: --ayarlar eşiği yazıyor, hayır denilen adımları kalıcı atlıyor, geçmişi temizliyor" >&2

# 3. seçenek: ATLA listesinden tek adım çıkar, sonra "t" ile tümünü sıfırla.
AYAR_ATLA_CONF=$(mktemp -d)
AYAR_ATLA_STATE=$(mktemp -d)
printf 'ATLA=pycache docker\n# korunacak yorum\n' > "$AYAR_ATLA_CONF/guvenli-temizlik.conf"
AYAR_ATLA_OUT="$TEST_HOME/ayarlar-atla.out"
AYAR_ATLA_RESET_OUT="$TEST_HOME/ayarlar-atla-reset.out"
run_real "$AYAR_ATLA_OUT" $'3\n1\n5\n' \
    env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_ATLA_CONF" XDG_STATE_HOME="$AYAR_ATLA_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar || true
require_text "$AYAR_ATLA_OUT" "Docker kullanılmayan imajlar" || exit 1
require_text "$AYAR_ATLA_OUT" "Kalan kalıcı atlanan adımlar: docker" || exit 1
require_text "$AYAR_ATLA_CONF/guvenli-temizlik.conf" "ATLA=docker" || exit 1
require_text "$AYAR_ATLA_CONF/guvenli-temizlik.conf" "# korunacak yorum" || exit 1

run_real "$AYAR_ATLA_RESET_OUT" $'3\nt\n5\n' \
    env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_ATLA_CONF" XDG_STATE_HOME="$AYAR_ATLA_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar || true
require_text "$AYAR_ATLA_RESET_OUT" "Kalıcı atlama listesi sıfırlandı." || exit 1
if grep -Eq '^ATLA=.+$' "$AYAR_ATLA_CONF/guvenli-temizlik.conf"; then
    echo "FAIL: --ayarlar ATLA listesini sıfırlamadı" >&2
    exit 1
fi

# Sıfırlanan liste yapılandırmadan okunmalı: adım artık atlanmıyor.
AYAR_ATLA_RUN_OUT="$TEST_HOME/ayarlar-atla-run.out"
env HOME="$AYAR_HOME" XDG_CONFIG_HOME="$AYAR_ATLA_CONF" XDG_STATE_HOME="$AYAR_ATLA_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run --sadece docker >"$AYAR_ATLA_RUN_OUT" 2>&1 || true
if grep -Fq "Atlanacak adımlar (--atla): docker" "$AYAR_ATLA_RUN_OUT"; then
    echo "FAIL: sıfırlanan ATLA listesindeki adım yine de atlandı" >&2
    exit 1
fi
echo "PASS: --ayarlar ATLA listesinden adım çıkarıyor ve listeyi sıfırlıyor" >&2
rm -rf "$AYAR_ATLA_CONF" "$AYAR_ATLA_STATE"
rm -rf "$AYAR_HOME" "$AYAR_CONF" "$AYAR_STATE"
echo "PASS: ortam değişkeni yapılandırma dosyasını geçersiz kılıyor" >&2

rm -rf "$CFG_HOME" "$CFG_OUT" "$CFG_OVERRIDE_OUT"

# --- flock kilidi: ikinci süreç başarısız olur --------------------------------
SLOW_STUB="$TEST_HOME/slow-home-files"
cat > "$SLOW_STUB" <<'STUBEOF'
#!/bin/sh
sleep 2
exit 124
STUBEOF
chmod +x "$SLOW_STUB"

# Yavaş kopya, stub'lanmış kopyadan üretilmeli: doğrudan $SRC'den kopyalanınca
# aşağıdaki sed hiçbir şeyle eşleşmiyor, ilk süreç yavaş stub'ı kullanmıyor ve
# kilidi ikinci süreç denemeden önce bırakabiliyordu (aralıklı FAIL).
cp "$TEST_HOME/guvenli-temizlik.sh" "$TEST_HOME/guvenli-temizlik-slow.sh"
cp "$SAFE_DELETE" "$TEST_HOME/guvenli-temizlik-safe-delete.py"
sed -i "s|\"$TEST_HOME/stub-home-files\"|\"$SLOW_STUB\"|g" "$TEST_HOME/guvenli-temizlik-slow.sh"
if ! grep -Fq "$SLOW_STUB" "$TEST_HOME/guvenli-temizlik-slow.sh"; then
    echo "FAIL: yavaş kopya stub'ı kullanmıyor; kilit testi güvenilir değil" >&2
    exit 1
fi

LOCK_FIRST_OUT=$(mktemp)
LOCK_SECOND_OUT=$(mktemp)
HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    timeout 10 "$TEST_HOME/guvenli-temizlik-slow.sh" --dry-run >"$LOCK_FIRST_OUT" 2>&1 &
first_pid=$!
sleep 1
set +e
HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_STATE" \
    "$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$LOCK_SECOND_OUT" 2>&1
second_rc=$?
set -e
wait "$first_pid" || true

if (( second_rc != 1 )); then
    echo "FAIL: kilitliyken ikinci süreç çıkış kodu 1 beklenirdi (bulunan: $second_rc)" >&2
    exit 1
fi
require_text "$LOCK_SECOND_OUT" "Başka bir guvenli-temizlik süreci çalışıyor" || exit 1
echo "PASS: kilitliyken ikinci süreç açık mesajla başarısız oluyor" >&2

rm -f "$LOCK_FIRST_OUT" "$LOCK_SECOND_OUT" "$SLOW_STUB" "$TEST_HOME/guvenli-temizlik-slow.sh"

echo "PASS: gerçek mod silme güvenlik testleri (mutasyon, symlink, taşınmış hedef) geçti" >&2
echo "PASS: Üçlü eşleşme doğrulandı (idempotentlik + timeout yönetimi)" >&2

# --- Çöp kutusu: helper trash/restore turu --------------------------------
TRASH_TEST_HOME="$TEST_HOME/trash-helper-home"
TRASH_TEST_STATE="$TEST_HOME/trash-helper-state"
mkdir -p "$TRASH_TEST_HOME" "$TRASH_TEST_STATE"
TRASH_SESSION="$TRASH_TEST_STATE/guvenli-temizlik/cop-kutusu/session-1"
mkdir -p "$TRASH_SESSION"

TRASH_FILE="$TRASH_TEST_HOME/trashme.bin"
printf 'trash-content-123' > "$TRASH_FILE"
TRASH_SNAP=$(python3 "$SAFE_DELETE" snapshot "$TRASH_TEST_HOME" "$TRASH_FILE") || {
    echo "FAIL: trash snapshot alınamadı" >&2; exit 1
}
# TRASH_SNAP bilerek bölünür: yardımcı özeti ayrı alanlar olarak alır.
# shellcheck disable=SC2086
if ! python3 "$SAFE_DELETE" trash "$TRASH_TEST_HOME" "$TRASH_FILE" $TRASH_SNAP "$TRASH_SESSION" \
    >"$TEST_HOME/trash-helper.out" 2>"$TEST_HOME/trash-helper.err"; then
    echo "FAIL: trash komutu başarısız" >&2
    cat "$TEST_HOME/trash-helper.err" >&2
    exit 1
fi
if [[ -e "$TRASH_FILE" ]]; then
    echo "FAIL: trash sonrası özgün dosya hâlâ var" >&2; exit 1
fi
if [[ ! -f "$TRASH_SESSION/trashme.bin" ]]; then
    echo "FAIL: çöp kutusunda dosya yok" >&2; exit 1
fi
if [[ ! -f "$TRASH_SESSION/manifest.tsv" ]]; then
    echo "FAIL: manifest.tsv yazılmadı" >&2; exit 1
fi
if ! grep -q "$TRASH_FILE" "$TRASH_SESSION/manifest.tsv"; then
    echo "FAIL: manifest özgün yolu içermiyor" >&2; exit 1
fi
if [[ "$(cat "$TRASH_SESSION/trashme.bin")" != "trash-content-123" ]]; then
    echo "FAIL: çöp kutusu içeriği bozuk" >&2; exit 1
fi
echo "PASS: helper trash dosyayı taşıyor, manifest yazıyor" >&2

# Geri alma
if ! python3 "$SAFE_DELETE" restore "$TRASH_TEST_HOME" "$TRASH_SESSION" \
    >"$TEST_HOME/trash-restore.out" 2>"$TEST_HOME/trash-restore.err"; then
    echo "FAIL: restore komutu başarısız" >&2
    cat "$TEST_HOME/trash-restore.err" >&2
    exit 1
fi
if [[ ! -f "$TRASH_FILE" ]]; then
    echo "FAIL: geri alma sonrası dosya yok" >&2; exit 1
fi
if [[ "$(cat "$TRASH_FILE")" != "trash-content-123" ]]; then
    echo "FAIL: geri alınan içerik bozuk" >&2; exit 1
fi
require_text "$TEST_HOME/trash-restore.out" "Geri alındı:" || exit 1
echo "PASS: helper restore dosyayı geri alıyor" >&2

# --- Çöp kutusu: temizlik modu (CLI) ---------------------------------------
TRASH_CLEAN_HOME="$TEST_HOME/trash-clean-home"
TRASH_CLEAN_STATE="$TEST_HOME/trash-clean-state"
mkdir -p "$TRASH_CLEAN_HOME" "$TRASH_CLEAN_STATE"
TRASH_CLEAN_ROOT="$TRASH_CLEAN_STATE/guvenli-temizlik/cop-kutusu"
mkdir -p "$TRASH_CLEAN_ROOT"
# Eski oturum (31 gün önce)
OLD_SESSION="$TRASH_CLEAN_ROOT/old-session"
mkdir -p "$OLD_SESSION"
printf 'old' > "$OLD_SESSION/file.bin"
touch -d '31 days ago' "$OLD_SESSION"
# Güncel oturum
NEW_SESSION="$TRASH_CLEAN_ROOT/new-session"
mkdir -p "$NEW_SESSION"
printf 'new' > "$NEW_SESSION/file.bin"

# PTY ile TTY sağlayıp 't' (hepsi) seçimi gönder
python3 - "$SRC" "$TRASH_CLEAN_HOME" "$TRASH_CLEAN_STATE" "$OLD_SESSION" "$NEW_SESSION" <<'PY'
import os, pty, select, subprocess, sys, time
src, home, state, old_session, new_session = sys.argv[1:6]
env = os.environ.copy()
env['HOME'] = home
env['XDG_STATE_HOME'] = state
master, slave = pty.openpty()
p = subprocess.Popen([src, '--cop-kutusu-temizle'], stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True)
os.close(slave)
buf = b''
deadline = time.time() + 15
sent = False
while time.time() < deadline and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            data = os.read(master, 4096)
        except OSError:
            break
        if not data:
            break
        buf += data
        if (not sent) and (b'numara' in buf.lower() or b'hepsi' in buf.lower() or b'enter' in buf.lower()):
            time.sleep(0.3)
            os.write(master, b't\n')
            sent = True
    # also send after short delay even if prompt not detected
    if (not sent) and time.time() > (deadline - 12):
        os.write(master, b't\n')
        sent = True
try:
    while True:
        r, _, _ = select.select([master], [], [], 0.5)
        if not r:
            break
        data = os.read(master, 4096)
        if not data:
            break
        buf += data
except OSError:
    pass
p.wait(timeout=10)
sys.stdout.buffer.write(buf)
sys.exit(p.returncode)
PY
rc=$?
if (( rc != 0 )); then
    echo "FAIL: --cop-kutusu-temizle çıkış kodu $rc" >&2
    exit 1
fi
if [[ -e "$OLD_SESSION" ]]; then
    echo "FAIL: eski oturum silinmedi" >&2; exit 1
fi
if [[ ! -d "$NEW_SESSION" ]]; then
    echo "FAIL: güncel oturum yanlışlıkla silindi" >&2; exit 1
fi
echo "PASS: --cop-kutusu-temizle eski oturumu siliyor, güncel olanı koruyor" >&2

# --- Çöp kutusu: durum + boşaltma modları (CLI) ---------------------------
TRASH_VIS_HOME="$TEST_HOME/trash-vis-home"
TRASH_VIS_ROOT="$TRASH_VIS_HOME/.local/state/guvenli-temizlik/cop-kutusu"
mkdir -p "$TRASH_VIS_ROOT/vis-old" "$TRASH_VIS_ROOT/vis-new"
printf 'aaaa' > "$TRASH_VIS_ROOT/vis-old/f.bin"
printf 'bb' > "$TRASH_VIS_ROOT/vis-new/f.bin"
touch -d '40 days ago' "$TRASH_VIS_ROOT/vis-old"
rc=0
env HOME="$TRASH_VIS_HOME" TRASH_RETENTION_DAYS=30 bash "$SRC" --cop-kutusu-durum "$TRASH_VIS_ROOT" >"$TEST_HOME/trash-status.out" 2>&1 </dev/null || rc=$?
if (( rc != 0 )); then
    echo "FAIL: --cop-kutusu-durum çıkış kodu $rc" >&2; exit 1
fi
require_text "$TEST_HOME/trash-status.out" "Bekleyen oturum sayısı: 2" || exit 1
require_text "$TEST_HOME/trash-status.out" "En eski kayıt: vis-old" || exit 1
require_text "$TEST_HOME/trash-status.out" "Sonraki otomatik budama: vis-old oturumu" || exit 1
require_text "$TEST_HOME/trash-status.out" "Boşaltınca açılacak alan:" || exit 1
require_text "$TEST_HOME/trash-status.out" "Şimdi tamamen boşalt:" || exit 1
require_text "$TEST_HOME/trash-status.out" "bayt)" || exit 1
# Kötü kök (HOME dışı) her iki modda da reddedilir.
rc=0
env HOME="$TRASH_VIS_HOME" bash "$SRC" --cop-kutusu-durum /tmp/disarda-bir-yer >"$TEST_HOME/trash-status-bad.out" 2>&1 </dev/null || rc=$?
if (( rc == 0 )); then
    echo "FAIL: HOME dışı kök durum modunda reddedilmedi" >&2; exit 1
fi
require_text "$TEST_HOME/trash-status-bad.out" "özel bir alt dizin olmalı" || exit 1
# Mod çakışması reddedilir.
rc=0
env HOME="$TRASH_VIS_HOME" bash "$SRC" --cop-kutusu-durum --dry-run >"$TEST_HOME/trash-status-conflict.out" 2>&1 </dev/null || rc=$?
if (( rc == 0 )); then
    echo "FAIL: --cop-kutusu-durum --dry-run çakışması reddedilmedi" >&2; exit 1
fi
# Boşaltma: PTY ile 'e' onayı; tüm oturumlar kalıcı silinir ve makbuz basılır.
python3 - "$SRC" "$TRASH_VIS_HOME" "$TRASH_VIS_ROOT" >"$TEST_HOME/trash-empty.out" 2>&1 <<'PY'
import os, pty, select, subprocess, sys, time
src, home, root = sys.argv[1:4]
env = os.environ.copy()
env['HOME'] = home
env.pop('XDG_STATE_HOME', None)
master, slave = pty.openpty()
p = subprocess.Popen([src, '--cop-kutusu-bosalt', root], stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True)
os.close(slave)
buf = b''
deadline = time.time() + 15
sent = False
while time.time() < deadline and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            data = os.read(master, 4096)
        except OSError:
            break
        if not data:
            break
        buf += data
        if (not sent) and b'silinsin' in buf.lower():
            time.sleep(0.3)
            os.write(master, b'e\n')
            sent = True
    if (not sent) and time.time() > (deadline - 10):
        os.write(master, b'e\n')
        sent = True
try:
    while True:
        r, _, _ = select.select([master], [], [], 0.5)
        if not r:
            break
        data = os.read(master, 4096)
        if not data:
            break
        buf += data
except OSError:
    pass
p.wait(timeout=10)
sys.stdout.buffer.write(buf)
sys.exit(p.returncode)
PY
rc=$?
if (( rc != 0 )); then
    echo "FAIL: --cop-kutusu-bosalt çıkış kodu $rc" >&2; exit 1
fi
require_text "$TEST_HOME/trash-empty.out" "Doğrulama: 2/2 yol artık yok" || exit 1
require_text "$TEST_HOME/trash-empty.out" "Boşaltma makbuzu: 2 oturum" || exit 1
require_text "$TEST_HOME/trash-empty.out" "=== Silme makbuzu ===" || exit 1
require_text "$TEST_HOME/trash-empty.out" "Makbuz özeti: çöp kutusu boşaltma:" || exit 1
require_text "$TEST_HOME/trash-empty.out" "doğrulanan 2/2" || exit 1
require_text "$TRASH_VIS_HOME/.local/state/guvenli-temizlik/temizlik.log" "=== Silme makbuzu ===" || exit 1
require_text "$TRASH_VIS_HOME/.local/state/guvenli-temizlik/temizlik.log" "Makbuz özeti: çöp kutusu boşaltma:" || exit 1
if [[ -e "$TRASH_VIS_ROOT/vis-old" || -e "$TRASH_VIS_ROOT/vis-new" ]]; then
    echo "FAIL: boşaltma oturumları silmedi" >&2; exit 1
fi
rc=0
env HOME="$TRASH_VIS_HOME" bash "$SRC" --cop-kutusu-durum "$TRASH_VIS_ROOT" >"$TEST_HOME/trash-status2.out" 2>&1 </dev/null || rc=$?
require_text "$TEST_HOME/trash-status2.out" "Bekleyen oturum sayısı: 0" || exit 1
require_text "$TEST_HOME/trash-status2.out" "En eski kayıt: yok" || exit 1
echo "PASS: --cop-kutusu-durum özeti ve --cop-kutusu-bosalt kalıcı boşaltma + makbuz" >&2

# --- Güvenlik property testleri (safe-delete.py) ----------------------------
# Geçici HOME/XDG_STATE_HOME altında çalışır; gerçek ev dizinine dokunmaz.
SEC_PROP_OUT="$TEST_HOME/security-properties.out"
if ! python3 - "$SAFE_DELETE" "$TEST_HOME" >"$SEC_PROP_OUT" 2>&1 <<'PY'
import os
import subprocess
import sys
import tempfile

safe = sys.argv[1]
test_home = sys.argv[2]
python = sys.executable

def run(*args):
    return subprocess.run([python, safe, *args], capture_output=True, text=True)

failures = []
scenario_count = 0

def scenario(name, fn):
    global scenario_count
    scenario_count += 1
    try:
        fn()
    except Exception as error:
        failures.append(f"{name}: {error}")

def make_home():
    tmp = tempfile.mkdtemp(dir=test_home)
    home = os.path.join(tmp, "home")
    state = os.path.join(tmp, "state")
    os.makedirs(home)
    os.makedirs(state)
    return tmp, home, state

def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as handle:
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())

# 1. Normal dosya snapshot'u 8 alan döndürür.
def s1():
    _, home, _ = make_home()
    path = os.path.join(home, "a.txt")
    write(path, b"abc")
    result = run("snapshot", home, path)
    assert result.returncode == 0, result.stderr
    fields = result.stdout.strip().split("\t")
    assert len(fields) == 8, fields
    for value in fields:
        int(value)
scenario("snapshot regular file", s1)

# 2. Sembolik bağlantı snapshot'ta reddedilir.
def s2():
    _, home, _ = make_home()
    link = os.path.join(home, "link")
    os.symlink("/etc/hostname", link)
    result = run("snapshot", home, link)
    assert result.returncode != 0, "symlink accepted"
scenario("snapshot symlink rejected", s2)

# 3. Ev dizini dışına çıkan yol reddedilir.
def s3():
    _, home, _ = make_home()
    result = run("snapshot", home, "../outside.txt")
    assert result.returncode != 0, "traversal accepted"
scenario("snapshot traversal rejected", s3)

# 4. Trash + restore turu başarılı olur.
def s4():
    _, home, state = make_home()
    path = os.path.join(home, "roundtrip.txt")
    write(path, b"roundtrip-content")
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s1")
    os.makedirs(session, exist_ok=True)
    trashed = run("trash", home, path, *snap, session)
    assert trashed.returncode == 0, trashed.stderr
    assert not os.path.exists(path)
    restored = run("restore", home, session)
    assert restored.returncode == 0, restored.stderr
    assert os.path.exists(path)
    with open(path, "rb") as handle:
        assert handle.read() == b"roundtrip-content"
scenario("trash and restore roundtrip", s4)

# 5. Hash'i değiştirilmiş çöp kutusu dosyası geri alınmaz.
def s5():
    _, home, state = make_home()
    path = os.path.join(home, "tamper.txt")
    write(path, b"original")
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s2")
    os.makedirs(session, exist_ok=True)
    run("trash", home, path, *snap, session)
    trash_file = os.path.join(session, "tamper.txt")
    stat = os.stat(trash_file)
    write(trash_file, b"tampered")
    os.utime(trash_file, ns=(stat.st_mtime_ns, stat.st_mtime_ns))
    # Boyutu eşit tutmak için aynı uzunlukta veri yaz.
    write(trash_file, b"tampered"[:len(b"original")].ljust(len(b"original"), b"x"))
    os.utime(trash_file, ns=(stat.st_mtime_ns, stat.st_mtime_ns))
    restored = run("restore", home, session)
    assert "hash" in restored.stderr.lower() or "değişmiş" in restored.stderr
    assert not os.path.exists(path)
scenario("tampered trash hash skipped", s5)

# 6. Farklı ev dizininde geri alma atlanır.
def s6():
    _, home1, state1 = make_home()
    _, home2, _ = make_home()
    path = os.path.join(home1, "moved.txt")
    write(path, b"moved")
    snap = run("snapshot", home1, path).stdout.strip().split("\t")
    session = os.path.join(state1, "guvenli-temizlik", "cop-kutusu", "s3")
    os.makedirs(session, exist_ok=True)
    run("trash", home1, path, *snap, session)
    restored = run("restore", home2, session)
    assert "atlandı" in restored.stderr or "Farklı" in restored.stderr
    assert not os.path.exists(os.path.join(home2, "moved.txt"))
scenario("restore different home skipped", s6)

# 7. Hedef zaten varsa geri alma atlanır.
def s7():
    _, home, state = make_home()
    path = os.path.join(home, "exists.txt")
    write(path, b"exists")
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s4")
    os.makedirs(session, exist_ok=True)
    run("trash", home, path, *snap, session)
    write(path, b"new-file")
    restored = run("restore", home, session)
    assert "zaten var" in restored.stderr or "atlandı" in restored.stderr
scenario("restore existing target skipped", s7)

# 8. Snapshot sonrası değişen dosya trash'te reddedilir.
def s8():
    _, home, state = make_home()
    path = os.path.join(home, "mutated.txt")
    write(path, b"before")
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    write(path, b"after-mutation")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s5")
    os.makedirs(session, exist_ok=True)
    result = run("trash", home, path, *snap, session)
    assert result.returncode != 0, "mutated file accepted"
scenario("mutated file rejected", s8)

# 9. Hardlink (nlink > 1) trash'te reddedilir.
def s9():
    _, home, state = make_home()
    path = os.path.join(home, "hardlink.txt")
    alias = os.path.join(home, "hardlink-alias.txt")
    write(path, b"hardlinked")
    os.link(path, alias)
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s6")
    os.makedirs(session, exist_ok=True)
    result = run("trash", home, path, *snap, session)
    assert result.returncode != 0, "hardlinked file accepted"
scenario("hardlink rejected", s9)

# 10. Uyumsuz keeper içeriği trash'te reddedilir.
def s10():
    _, home, state = make_home()
    path = os.path.join(home, "candidate.txt")
    keeper = os.path.join(home, "keeper.txt")
    write(path, b"candidate")
    write(keeper, b"different-keeper")
    snap = run("snapshot", home, path).stdout.strip().split("\t")
    session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "s7")
    os.makedirs(session, exist_ok=True)
    result = run("trash", home, path, *snap, session, keeper)
    assert result.returncode != 0, "mismatched keeper accepted"
scenario("mismatched keeper rejected", s10)

if failures:
    print("FAIL: güvenlik property testleri")
    for failure in failures:
        print(" - " + failure)
    sys.exit(1)
print(f"PASS: güvenlik property testleri ({scenario_count} senaryo)")
PY
then
    echo "FAIL: güvenlik property testleri" >&2
    exit 1
fi
echo "PASS: güvenlik property testleri (10 senaryo)" >&2

# --- Çöp kutusu: çapraz dosya sistemi / güvenli geri alma testleri ------------
CROSSFS_TEST_HOME="$TEST_HOME/crossfs-test"
rm -rf "$CROSSFS_TEST_HOME"
mkdir -p "$CROSSFS_TEST_HOME"
python3 - "$SAFE_DELETE" "$CROSSFS_TEST_HOME" <<'PY'
import contextlib
import importlib.util
import io
import os
import sys

helper_path, test_home = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("safe_delete", helper_path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

home = os.path.join(test_home, "trash-home")
state = os.path.join(test_home, "trash-state")
os.makedirs(home, exist_ok=True)
os.makedirs(state, exist_ok=True)

# 1) Kopya doğrulanamazsa kaynak dosya silinmez ve çöp kutusu temizlenir.
source = os.path.join(home, "data.bin")
with open(source, "wb") as handle:
    handle.write(b"cross-filesystem-trash-data")
snapshot_buffer = io.StringIO()
with contextlib.redirect_stdout(snapshot_buffer):
    assert module.snapshot(home, source) == 0
snapshot = tuple(int(value) for value in snapshot_buffer.getvalue().strip().split("\t"))
session = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "crossfs-1")
os.makedirs(session, exist_ok=True)

original_hash = module._sha256_file
module._sha256_file = lambda path: "0" * 64
try:
    result = module.trash(home, source, snapshot, session)
except Exception:
    result = 1
finally:
    module._sha256_file = original_hash
assert result != 0, "bozuk kopya kabul edildi"
assert os.path.exists(source), "kopya doğrulanamadı ama kaynak silindi"
assert not os.path.exists(os.path.join(session, "data.bin")), "bozuk geçici kopya kaldı"

# 2) Geri alma sırasında atomik taşıma başarısız olursa çöp kutusu korunur.
source2 = os.path.join(home, "restore.bin")
with open(source2, "wb") as handle:
    handle.write(b"restore-me")
snapshot_buffer = io.StringIO()
with contextlib.redirect_stdout(snapshot_buffer):
    assert module.snapshot(home, source2) == 0
snapshot2 = tuple(int(value) for value in snapshot_buffer.getvalue().strip().split("\t"))
session2 = os.path.join(state, "guvenli-temizlik", "cop-kutusu", "crossfs-2")
os.makedirs(session2, exist_ok=True)
try:
    _trash_result = module.trash(home, source2, snapshot2, session2)
except Exception:
    _trash_result = 1
assert _trash_result == 0, "trash başarısız"
quarantine = os.path.join(session2, "restore.bin")
assert not os.path.exists(source2)
assert os.path.exists(quarantine)

original_replace = os.replace
os.replace = lambda *args, **kwargs: (_ for _ in ()).throw(OSError("simulated cross-filesystem failure"))
try:
    result = module.restore(home, session2)
except Exception:
    result = 1
finally:
    os.replace = original_replace
assert result != 0, "başarısız geri alma başarılı sayıldı"
assert not os.path.exists(source2), "başarısız geri almada hedef oluşturuldu"
assert os.path.exists(quarantine), "başarısız geri almada çöp kutusu silindi"
parent = os.path.dirname(source2)
assert not any(
    name.startswith(".guvenli-temizlik-restore.")
    for name in os.listdir(parent)
), "başarısız geri almada geçici dosya kaldı"

# 3) Normal geri alma yine çalışır.
try:
    _restore_result = module.restore(home, session2)
except Exception:
    _restore_result = 1
assert _restore_result == 0, "normal geri alma başarısız"
assert os.path.exists(source2)
with open(source2, "rb") as handle:
    assert handle.read() == b"restore-me"
assert not os.path.exists(quarantine)
print("PASS: çöp kutusu çapraz dosya sistemi / güvenli geri alma testleri")
PY
rc=$?
if (( rc != 0 )); then
    echo "FAIL: çöp kutusu çapraz dosya sistemi / güvenli geri alma testleri" >&2
    exit 1
fi
echo "PASS: çöp kutusu çapraz dosya sistemi / güvenli geri alma testleri" >&2

# --- --envanter: akıllı takip (kalıcı görüntü, fark, salt-okunur tarama) ----
# Üç şey sınanır: 1) taranan hiçbir dosya silinmez/değişmez ve yalnızca durum
# dosyası yazılır, 2) ilk çalıştırmada gizli dizinler dahil ölçüm + JSON,
# ikinci çalıştırmada büyüme/kaybolma farkı, 3) --envanter diğer modlarla
# birleştirilince ve geçersiz ayarla reddedilir. Gerçek betik ($SRC) kullanılır
# (stub'lanan find bu yolda devreye girmez; yardımcı dosyası SRC yanında).
# dd gerçek blok ayırır; truncate sparse yapardı ve disk boyutu 0 olurdu.
ENV_HOME="$TEST_HOME/envanter-home"
ENV_STATE="$TEST_HOME/envanter-state"
ENV_TMP="$TEST_HOME/envanter-tmp"
ENV_JSON1="$TEST_HOME/envanter1.json"
ENV_JSON2="$TEST_HOME/envanter2.json"
ENV_OUT1="$TEST_HOME/envanter1.out"
ENV_OUT2="$TEST_HOME/envanter2.out"
mkdir -p "$ENV_HOME/Videolar" "$ENV_HOME/.cache/uyg" "$ENV_HOME/Belgeler" \
    "$ENV_STATE" "$ENV_TMP"
dd if=/dev/zero of="$ENV_HOME/Videolar/film.mkv" bs=1M count=3 status=none
dd if=/dev/zero of="$ENV_HOME/.cache/uyg/onbellek.bin" bs=1M count=2 status=none
dd if=/dev/zero of="$ENV_HOME/Belgeler/belge.pdf" bs=1M count=2 status=none
printf 'dokunma' > "$ENV_HOME/Belgeler/kucuk.txt"
# lsof stub'ı: gerçek lsof'un çıktısına bağlı kalmadan silinmiş-açık dosya
# ayrıştırmasını doğrular (alan biçimi: -F pcsn satırları).
mkdir -p "$ENV_TMP/bin"
cat > "$ENV_TMP/bin/lsof" <<'LOFSTUB'
#!/bin/sh
printf '%s\n' 'p4242' 'cstubsurec' 's2097152' 'i777' 'n/var/log/stub.log (deleted)'
LOFSTUB
chmod +x "$ENV_TMP/bin/lsof"

if ! env PATH="$ENV_TMP/bin:$PATH" HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
    "$SRC" --envanter --json "$ENV_JSON1" >"$ENV_OUT1" 2>&1; then
    echo "FAIL: --envanter (ilk görüntü) sıfır olmayan kodla çıktı" >&2
    cat "$ENV_OUT1" >&2
    exit 1
fi
require_text "$ENV_OUT1" "ENVANTER (akıllı takip" || exit 1
require_text "$ENV_OUT1" "hiçbir dosya silinmez" || exit 1
require_text "$ENV_OUT1" ".cache" || exit 1
for _env_file in "$ENV_HOME/Videolar/film.mkv" "$ENV_HOME/.cache/uyg/onbellek.bin" \
    "$ENV_HOME/Belgeler/belge.pdf" "$ENV_HOME/Belgeler/kucuk.txt"; do
    [[ -f $_env_file ]] || { echo "FAIL: --envanter dosyayı değiştirdi/sildi: $_env_file" >&2; exit 1; }
 done
[[ -f "$ENV_STATE/guvenli-temizlik/envanter.tsv" ]] || {
    echo "FAIL: --envanter durum dosyası yazılmadı" >&2; exit 1; }
python3 - "$ENV_JSON1" <<'PY' || exit 1
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["previous_snapshot"] is False
assert d["complete"] is True
assert d["tracked_files"] >= 3
assert d["small_files"] >= 1  # kucuk.txt: eşik altı, dizin toplamında
assert d["total_disk_bytes"] > 0
assert {k["path"] for k in d["dirs_level1"]} >= {".cache", "Videolar"}
assert d["filesystem"]["total_bytes"] > 0
assert d["open_deleted"]["count"] == 1 and d["open_deleted"]["total_bytes"] == 2097152, d["open_deleted"]
PY

# İkinci görüntü: film büyür, belge kaybolur -> fark bunları söylemeli.
dd if=/dev/zero of="$ENV_HOME/Videolar/film.mkv" bs=1M count=6 status=none
rm -f -- "$ENV_HOME/Belgeler/belge.pdf"
if ! env PATH="$ENV_TMP/bin:$PATH" HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
    "$SRC" --envanter --json "$ENV_JSON2" >"$ENV_OUT2" 2>&1; then
    echo "FAIL: --envanter (ikinci görüntü) sıfır olmayan kodla çıktı" >&2
    cat "$ENV_OUT2" >&2
    exit 1
fi
require_text "$ENV_OUT2" "büyüyen 1" || exit 1
require_text "$ENV_OUT2" "kaybolan 1" || exit 1
python3 - "$ENV_JSON2" <<'PY' || exit 1
import json, os, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
c = d["changes"]
assert c["has_previous"] is True, c
assert c["grown_count"] == 1, c
assert c["disappeared_count"] == 1, c
assert d["growing"] and os.path.basename(d["growing"][0]["yol"]) == "film.mkv"
# İkinci çalıştırmada ilk görüntü arşivlendi: eğilimde en az 2 nokta olur.
assert len(d["history"]) >= 2, d["history"]
PY
echo "PASS: --envanter kalıcı takip, büyüme/kaybolma farkı ve salt-okunur tarama" >&2

# Yardımcının birim testleri (hardlink/sparse/taşınma/kısmi tarama).
if ! python3 "$SRC_DIR/tests/test_envanter.py" >"$TEST_HOME/envanter-unit.out" 2>&1; then
    echo "FAIL: tests/test_envanter.py" >&2
    cat "$TEST_HOME/envanter-unit.out" >&2
    exit 1
fi
echo "PASS: envanter yardımcısı birim testleri" >&2

# Çakışan modlar reddedilir ve stdout boş kalır; geçersiz ayar da öyle.
ENV_CONFLICT_OUT="$TEST_HOME/envanter-conflict.out"
ENV_CONFLICT_ERR="$TEST_HOME/envanter-conflict.err"
check_envanter_conflict() {
    local label=$1
    shift
    if env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
        "$SRC" --envanter "$@" >"$ENV_CONFLICT_OUT" 2>"$ENV_CONFLICT_ERR"; then
        echo "FAIL: --envanter $label ile birlikte kabul edildi" >&2
        exit 1
    fi
    if [[ -s $ENV_CONFLICT_OUT ]]; then
        echo "FAIL: --envanter $label hatası stdout'a yazıldı" >&2
        exit 1
    fi
}
check_envanter_conflict "--kesif" --kesif
check_envanter_conflict "--dry-run" --dry-run
check_envanter_conflict "--plan" --plan "$TEST_HOME/envanter-bos-plan.tsv"
# --min/--kategori envanterde sessizce yok sayılmamalı: reddedilmeli.
check_envanter_conflict "--min" --min 10M
check_envanter_conflict "--kategori" --kategori video
require_text "$ENV_CONFLICT_ERR" "--envanter diğer modlarla birlikte kullanılamaz" || exit 1
if env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
    ENVANTER_MIN_BYTES=abc "$SRC" --dogrula >"$ENV_CONFLICT_OUT" 2>"$ENV_CONFLICT_ERR"; then
    echo "FAIL: geçersiz ENVANTER_MIN_BYTES kabul edildi" >&2
    exit 1
fi
echo "PASS: --envanter mod çakışmaları ve geçersiz ayar reddediliyor" >&2

# --- --envanter ek senaryolar ------------------------------------------------
# Büyüme uyarısı uçtan uca: film 6->8 MiB büyür, eşik 1 MiB -> DİKKAT + JSON.
dd if=/dev/zero of="$ENV_HOME/Videolar/film.mkv" bs=1M count=8 status=none
ENV_OUT3="$TEST_HOME/envanter3.out"
ENV_JSON3="$TEST_HOME/envanter3.json"
if ! env PATH="$ENV_TMP/bin:$PATH" HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" \
    TMPDIR="$ENV_TMP" ENVANTER_ALERT_BYTES=1048576 \
    "$SRC" --envanter --json "$ENV_JSON3" >"$ENV_OUT3" 2>&1; then
    echo "FAIL: --envanter (uyarı koşusu) sıfır olmayan kodla çıktı" >&2
    cat "$ENV_OUT3" >&2; exit 1
fi
require_text "$ENV_OUT3" "büyüme uyarı eşiği" || exit 1
python3 - "$ENV_JSON3" <<'PY' || exit 1
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["changes"]["alert"] is True, d["changes"]
PY
echo "PASS: --envanter büyüme uyarı eşiği uçtan uca (metin + JSON)" >&2

# Arşiv kapalı (ENVANTER_HISTORY=0): arsiv dizini oluşmaz.
ENV_STATE3="$TEST_HOME/envanter-state3"
mkdir -p "$ENV_STATE3"
if ! env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE3" TMPDIR="$ENV_TMP" \
    ENVANTER_HISTORY=0 "$SRC" --envanter >"$TEST_HOME/envanter-h0.out" 2>&1; then
    echo "FAIL: --envanter (HISTORY=0) sıfır olmayan kodla çıktı" >&2; exit 1
fi
[[ ! -e "$ENV_STATE3/guvenli-temizlik/arsiv" ]] || {
    echo "FAIL: ENVANTER_HISTORY=0 iken arsiv dizini oluştu" >&2; exit 1; }
echo "PASS: ENVANTER_HISTORY=0 arşivi kapatıyor" >&2

# Yardımcı eksikse betik sessizce devam etmez, açık hata verir.
ENV_YARDIMSIZ="$ENV_TMP/yardimsiz"
mkdir -p "$ENV_YARDIMSIZ"
cp "$SRC" "$ENV_YARDIMSIZ/guvenli-temizlik.sh"
if env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
    bash "$ENV_YARDIMSIZ/guvenli-temizlik.sh" --envanter \
    >"$ENV_CONFLICT_OUT" 2>"$ENV_CONFLICT_ERR"; then
    echo "FAIL: yardımcı eksikken --envanter kabul edildi" >&2; exit 1
fi
require_text "$ENV_CONFLICT_ERR" "Envanter yardımcısı bulunamadı" || exit 1
echo "PASS: eksik envanter yardımcısı açık hatayla reddediliyor" >&2

# Aralık dışı ayarlar (--dogrula) reddedilir.
for _env_kv in "ENVANTER_LIMIT=0" "ENVANTER_HISTORY=9999" "ENVANTER_ALERT_BYTES=-5"; do
    if env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
        "$_env_kv" "$SRC" --dogrula >"$ENV_CONFLICT_OUT" 2>"$ENV_CONFLICT_ERR"; then
        echo "FAIL: geçersiz ayar kabul edildi: $_env_kv" >&2; exit 1
    fi
done
echo "PASS: aralık dışı ENVANTER_* ayarları reddediliyor" >&2

# Yapılandırma dosyası beyaz listesi: ENVANTER_MIN_BYTES conf'tan okunur.
ENV_CONF_HOME="$ENV_TMP/conf-home"
mkdir -p "$ENV_CONF_HOME"
printf 'ENVANTER_MIN_BYTES=2097152\n' > "$ENV_CONF_HOME/guvenli-temizlik.conf"
ENV_STATE4="$TEST_HOME/envanter-state4"
ENV_JSON4="$TEST_HOME/envanter4.json"
mkdir -p "$ENV_STATE4"
if ! env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE4" XDG_CONFIG_HOME="$ENV_CONF_HOME" \
    TMPDIR="$ENV_TMP" "$SRC" --envanter --json "$ENV_JSON4" \
    >"$TEST_HOME/envanter-conf.out" 2>&1; then
    echo "FAIL: --envanter (conf koşusu) sıfır olmayan kodla çıktı" >&2; exit 1
fi
python3 - "$ENV_JSON4" <<'PY' || exit 1
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["threshold_bytes"] == 2097152, d["threshold_bytes"]
PY
echo "PASS: ENVANTER_MIN_BYTES yapılandırma dosyasından okunuyor" >&2

# Ortam doktoru: sudoers/zamanlayıcı yokken bile çıkış kodu 0 (uyarılar bilgi amaçlı).
DOGDUR_OUT="$TEST_HOME/dogrula-doktor.out"
"$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$DOGDUR_OUT" 2>&1 || {
    echo "FAIL: --dogrula doktor koşusu başarısız oldu" >&2; exit 1; }
require_text "$DOGDUR_OUT" "Ortam doktoru" || exit 1
require_text "$DOGDUR_OUT" "sudoers" || exit 1
require_text "$DOGDUR_OUT" "Zamanlayıcılar" || exit 1
echo "PASS: --dogrula ortam doktoru (uyarılar çıkış kodunu değiştirmez)" >&2

# --- Doktor: durum dosyaları sağlık denetimi -------------------------------
DOK_HOME="$TEST_HOME/doktor-home"
DOK_STATE="$DOK_HOME/.local/state/guvenli-temizlik"
DOK_UI="$DOK_HOME/.local/state/guvenli-temizlik-ui"
mkdir -p "$DOK_STATE/arsiv" "$DOK_UI" "$DOK_HOME/.config/systemd/user" "$DOK_HOME/.local/state/guvenli-temizlik/cop-kutusu/eski-oturum"
head -c 200 /dev/zero > "$DOK_STATE/temizlik.log"
touch "$DOK_STATE/arsiv/envanter-111.tsv" "$DOK_STATE/arsiv/envanter-222.tsv" "$DOK_STATE/arsiv/envanter-333.tsv"
printf 'x' > "$DOK_STATE/cop-kutusu/eski-oturum/f.bin"
printf 'x' > "$DOK_STATE/kesif-son.tsv"
touch -d '40 days ago' "$DOK_STATE/kesif-son.tsv" "$DOK_STATE/cop-kutusu/eski-oturum"
printf 'yarim\n' > "$DOK_UI/plan-yeni.tsv"
printf '# guvenli-temizlik plan v1\nbig\t-\t/ev/x\t1\n' > "$DOK_UI/plan.tsv"
printf '[Service]\nExecStart=/yok/boyle/betik\n' > "$DOK_HOME/.config/systemd/user/guvenli-temizlik-test.service"
rc=0
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$DOK_HOME" TMPDIR="$DOK_HOME" \
    LOG_MAX_BYTES=10 ENVANTER_HISTORY=1 DURUM_MAX_BYTES=10 bash "$SRC" --dogrula >"$TEST_HOME/doktor-durum.out" 2>&1 </dev/null || rc=$?
if (( rc != 0 )); then
    echo "FAIL: doktor durum denetimi çıkış kodu $rc (uyarılar kodu değiştirmemeli)" >&2; exit 1
fi
require_text "$TEST_HOME/doktor-durum.out" "Durum dosyaları:" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Günlük döndürme eşiğini aşıyor" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Envanter arşivi sınırın üstünde (3 > 1" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Keşif görüntüsü eski (40 gün)" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Yarım plan oluşturma artığı var" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Bekleyen plan var" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "süresi dolmuş oturum var" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Birim yolu kırık" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Kilit bu süreçte" || exit 1
require_text "$TEST_HOME/doktor-durum.out" "Durum bütçesi aşılıyor" || exit 1
echo "PASS: doktor durum dosyaları sağlık denetimi (günlük/arşiv/keşif/plan/çöp/kilit/birim)" >&2

# --- Durum bütçesi: yaş budaması yazma çalıştırmasında çalışır, güncel ve
# bekleyen kayıtlar korunur. Tetikleyici: --envanter (sonrası bütçe geçişi).
BUD_HOME="$TEST_HOME/budama-home"
BUD_STATE="$BUD_HOME/.local/state/guvenli-temizlik"
BUD_UI="$BUD_HOME/.local/state/guvenli-temizlik-ui"
mkdir -p "$BUD_STATE/arsiv" "$BUD_UI" "$BUD_HOME/proje"
printf 'veri' > "$BUD_HOME/proje/dosya.bin"
head -c 100 /dev/zero > "$BUD_STATE/arsiv/envanter-000000000001.tsv"
head -c 100 /dev/zero > "$BUD_STATE/arsiv/envanter-000000000002.tsv"
head -c 100 /dev/zero > "$BUD_STATE/arsiv/envanter-000000000003.tsv"
head -c 100 /dev/zero > "$BUD_STATE/arsiv/envanter-000000000004.tsv"
head -c 100 /dev/zero > "$BUD_STATE/docker-imajlar-1.txt"
head -c 100 /dev/zero > "$BUD_STATE/temizlik.log.1"
printf '2020-01-01 00:00:00\tapt\thayır\n%s\tapt\tevet\n' "$(date '+%Y-%m-%d %H:%M:%S')" > "$BUD_STATE/kararlar.tsv"
printf 'tmp' > "$BUD_UI/plan-yeni.tsv"
printf 'bekleyen plan' > "$BUD_UI/plan.tsv"
touch -d '40 days ago' "$BUD_STATE/arsiv/envanter-000000000001.tsv" "$BUD_STATE/docker-imajlar-1.txt" "$BUD_STATE/temizlik.log.1"
touch -d '3 days ago' "$BUD_STATE/arsiv/envanter-000000000002.tsv"
touch -d '2 days ago' "$BUD_STATE/arsiv/envanter-000000000003.tsv"
touch -d '1 day ago' "$BUD_STATE/arsiv/envanter-000000000004.tsv"
touch -d '2 days ago' "$BUD_UI/plan-yeni.tsv"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$BUD_HOME" TMPDIR="$BUD_HOME" \
    DURUM_MAX_BYTES=10 DURUM_MAX_AGE_DAYS=30 SCAN_TIMEOUT=30 \
    bash "$SRC" --envanter >"$TEST_HOME/durum-budama.out" 2>&1 || {
    echo "FAIL: --envanter bütçe budaması koşusunda başarısız oldu" >&2; exit 1; }
require_text "$TEST_HOME/durum-budama.out" "Durum bütçesi budaması:" || exit 1
for korunacak in "$BUD_STATE/arsiv/envanter-000000000004.tsv" "$BUD_STATE/envanter.tsv" "$BUD_UI/plan.tsv"; do
    [[ -f $korunacak ]] || { echo "FAIL: durum budaması korunacak kaydı sildi: $korunacak" >&2; exit 1; }
done
for silinecek in "$BUD_STATE/arsiv/envanter-000000000001.tsv" "$BUD_STATE/arsiv/envanter-000000000002.tsv" "$BUD_STATE/arsiv/envanter-000000000003.tsv" "$BUD_STATE/docker-imajlar-1.txt" "$BUD_STATE/temizlik.log.1" "$BUD_UI/plan-yeni.tsv"; do
    [[ ! -e $silinecek ]] || { echo "FAIL: durum budaması eski kaydı silmedi: $silinecek" >&2; exit 1; }
done
if grep -Fq '2020-01-01' "$BUD_STATE/kararlar.tsv"; then
    echo "FAIL: durum budaması eski karar satırını silmedi" >&2; exit 1
fi
require_text "$BUD_STATE/kararlar.tsv" "evet" || exit 1
echo "PASS: durum bütçesi yaş+bayt budaması (arşiv/docker/günlük/kararlar/plan artığı; güncel kayıt korunur)" >&2
rm -rf "$BUD_HOME"

# Yazılamayan JSON yolu sıfır olmayan kodla çıkar (durum yine de yazılır ama
# çağıran başarısızlığı görür).
if env HOME="$ENV_HOME" XDG_STATE_HOME="$ENV_STATE" TMPDIR="$ENV_TMP" \
    "$SRC" --envanter --json "$ENV_TMP/olmayan-dizin/r.json" \
    >"$ENV_CONFLICT_OUT" 2>"$ENV_CONFLICT_ERR"; then
    echo "FAIL: yazılamayan --json yolu kabul edildi" >&2; exit 1
fi
echo "PASS: yazılamayan --json yolu hata veriyor" >&2

# Zamanlayıcı birimleri repoda ve doğru içerikte.
ENV_TIMER="$SRC_DIR/systemd/guvenli-temizlik-envanter.timer"
ENV_SERVICE="$SRC_DIR/systemd/guvenli-temizlik-envanter.service"
ENV_BILDIRIM_BIRIMI="$SRC_DIR/systemd/guvenli-temizlik-bildirim.service"
[[ -f $ENV_TIMER && -f $ENV_SERVICE && -f $ENV_BILDIRIM_BIRIMI ]] || {
    echo "FAIL: systemd envanter birimleri eksik" >&2; exit 1; }
grep -Fq "OnCalendar=weekly" "$ENV_TIMER" || { echo "FAIL: timer haftalık değil" >&2; exit 1; }
grep -Fq "Persistent=true" "$ENV_TIMER" || { echo "FAIL: timer Persistent değil" >&2; exit 1; }
grep -Fq -- "--envanter" "$ENV_SERVICE" || { echo "FAIL: servis --envanter çalıştırmıyor" >&2; exit 1; }
grep -Fq "OnFailure=guvenli-temizlik-bildirim.service" "$ENV_SERVICE" || { echo "FAIL: servis OnFailure bildirim birimini çağırmıyor" >&2; exit 1; }
grep -Fq "notify-send" "$ENV_BILDIRIM_BIRIMI" || { echo "FAIL: bildirim birimi notify-send kullanmıyor" >&2; exit 1; }
KESIF_SERVICE="$SRC_DIR/systemd/guvenli-temizlik-kesif.service"
KESIF_TIMER="$SRC_DIR/systemd/guvenli-temizlik-kesif.timer"
[[ -f $KESIF_SERVICE && -f $KESIF_TIMER ]] || {
    echo "FAIL: systemd kesif birimleri eksik" >&2; exit 1; }
grep -Fq "OnCalendar=weekly" "$KESIF_TIMER" || { echo "FAIL: kesif timer haftalık değil" >&2; exit 1; }
grep -Fq -- "--kesif-zamanla" "$KESIF_SERVICE" || { echo "FAIL: kesif servisi --kesif-zamanla çalıştırmıyor" >&2; exit 1; }
grep -Fq "OnFailure=guvenli-temizlik-bildirim.service" "$KESIF_SERVICE" || { echo "FAIL: kesif servisi OnFailure bildirim birimini çağırmıyor" >&2; exit 1; }
TEM_SERVICE="$SRC_DIR/systemd/guvenli-temizlik-haftalik-temizlik.service"
TEM_TIMER="$SRC_DIR/systemd/guvenli-temizlik-haftalik-temizlik.timer"
[[ -f $TEM_SERVICE && -f $TEM_TIMER ]] || {
    echo "FAIL: haftalık temizlik birimleri eksik" >&2; exit 1; }
grep -Fq "OnCalendar=weekly" "$TEM_TIMER" || { echo "FAIL: haftalık temizlik timer haftalık değil" >&2; exit 1; }
grep -Fq -- "--sadece apt,journal,tmpfiles,pip,pycache,cache --evet" "$TEM_SERVICE" || { echo "FAIL: haftalık temizlik adımları yanlış" >&2; exit 1; }
grep -Fq "GUVENLI_TEMIZLIK_UI=1" "$TEM_SERVICE" || { echo "FAIL: haftalık temizlik hizmeti UI ortamını kurmuyor" >&2; exit 1; }
if grep -Eq "^ExecStart=.*[[:space:]](docker|dup|big)([[:space:],]|$)" "$TEM_SERVICE"; then
    echo "FAIL: haftalık temizlik docker/dup/big çalıştırmamalı" >&2; exit 1
fi
echo "PASS: haftalık otomatik temizlik birimleri doğru" >&2
echo "PASS: systemd envanter zamanlayıcı birimleri doğru" >&2
echo "PASS: systemd kesif zamanlayıcı birimleri doğru" >&2

# Zamanlanmış tarama birimleri kaynak sınırlarıyla kurulur (Madde 14):
# Nice + CPUQuota + MemoryMax; sınırsız tarama kullanıcıyı yavaşlatmasın.
for _birim in envanter kesif cop-kutusu; do
    _dosya="$SRC_DIR/systemd/guvenli-temizlik-$_birim.service"
    grep -Eq '^Nice=-?[0-9]+' "$_dosya" || { echo "FAIL: $_birim.service Nice sınırı yok" >&2; exit 1; }
    grep -Eq '^CPUQuota=[0-9]+%' "$_dosya" || { echo "FAIL: $_birim.service CPUQuota sınırı yok" >&2; exit 1; }
    grep -Eq '^MemoryMax=[0-9]+[KMG]$' "$_dosya" || { echo "FAIL: $_birim.service MemoryMax sınırı yok" >&2; exit 1; }
done
grep -Eq '^MemoryMax=64M$' "$SRC_DIR/systemd/guvenli-temizlik-bildirim.service" || { echo "FAIL: bildirim.service MemoryMax sınırı yok" >&2; exit 1; }
echo "PASS: zamanlanmış birimler kaynak sınırlarıyla kurulu" >&2

# --- --kesif-zamanla: anlık görüntü + büyüme uyarısı + bildirim --------------
KESIF_ZMN_BIN="$TEST_HOME/kesif-zmn-bin"
KESIF_NOTIFY_LOG="$TEST_HOME/kesif-notify.log"
mkdir -p "$KESIF_ZMN_BIN" "$TEST_HOME/.cache/thumbnails"
head -c 50 /dev/zero | tr '\0' 'x' > "$TEST_HOME/.cache/thumbnails/fill"
cat > "$KESIF_ZMN_BIN/notify-send" <<'STUBEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$KESIF_NOTIFY_LOG"
STUBEOF
chmod +x "$KESIF_ZMN_BIN/notify-send"
KESIF_STATE="$TEST_HOME/.local/state/guvenli-temizlik"
mkdir -p "$KESIF_STATE"
printf '# guvenli-temizlik kesif-tsv v1\n#at\t1\n%s\t1\tok\n' "$TEST_HOME/.cache/thumbnails" > "$KESIF_STATE/kesif-son.tsv"
KESIF_ZMN_OUT="$TEST_HOME/kesif-zmn.out"
KESIF_NOTIFY_LOG="$KESIF_NOTIFY_LOG" PATH="$KESIF_ZMN_BIN:$PATH" KESIF_ALERT_BYTES=1 KESIF_ALERT_PCT=1 \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$KESIF_ZMN_OUT" 2>&1 || {
    echo "FAIL: --kesif-zamanla başarısız oldu" >&2; exit 1; }
require_text "$KESIF_ZMN_OUT" "BÜYÜME UYARISI" || exit 1
require_text "$KESIF_ZMN_OUT" "$TEST_HOME/.cache/thumbnails" || exit 1
[[ -f $KESIF_NOTIFY_LOG ]] && grep -Fq ".cache" "$KESIF_NOTIFY_LOG" || {
    echo "FAIL: büyüme bildirimi gönderilmedi" >&2; exit 1; }
KESIF_TAB=$'\t'
grep -Eq "^$TEST_HOME/.cache/thumbnails${KESIF_TAB}[0-9]+${KESIF_TAB}ok$" "$KESIF_STATE/kesif-son.tsv" || {
    echo "FAIL: keşif görüntüsü güncellenmedi" >&2; exit 1; }
# İkinci koşu: taban güncel, uyarı yok.
KESIF_NOTIFY_LOG="$KESIF_NOTIFY_LOG" PATH="$KESIF_ZMN_BIN:$PATH" KESIF_ALERT_BYTES=1 KESIF_ALERT_PCT=1 \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$KESIF_ZMN_OUT.2" 2>&1 || {
    echo "FAIL: ikinci --kesif-zamanla başarısız oldu" >&2; exit 1; }
if grep -Fq "BÜYÜME UYARISI" "$KESIF_ZMN_OUT.2"; then
    echo "FAIL: değişmeyen tabanda büyüme uyarısı basıldı" >&2; exit 1
fi
echo "PASS: --kesif-zamanla görüntü + büyüme uyarısı + bildirim" >&2

# Ölçülemeyen konumun son bilinen değeri korunmalı (eski): tek kötü koşu
# kıyas tabanını silerse, sonraki iyi koşu sıfırdan kıyas yapar ve aradaki
# büyük sıçrama uyarısız geçerdi. Üç koşuluk senaryo: ölçüm → ölçülemedi
# (görüntüde eski satırı kalmalı) → sıçramayla geri dönüş (uyarı yine
# atılmalı, kıyas korunan tabana karşı yapılıyor).
KESIF_TASI_STATE="$TEST_HOME/.local/state-kesif-tasi/guvenli-temizlik"
mkdir -p "$KESIF_TASI_STATE"
KESIF_TASI_SNAP="$KESIF_TASI_STATE/kesif-son.tsv"
printf '# guvenli-temizlik kesif-tsv v1\n#at\t1\n%s\t4000000\tok\n' "$TEST_HOME/.cache/thumbnails" > "$KESIF_TASI_SNAP"
# Koşu 2: thumbnails ölçülemez (du stub'ı hatayla düşer) ama .npm ölçülür;
# görüntüde thumbnails satırı son bilinen değerle 'eski' olarak kalmalı.
KESIF_TASI_BIN="$TEST_HOME/kesif-tasi-bin"
mkdir -p "$KESIF_TASI_BIN"
sed 's|case $path in|case $path in\n    "$HOME/.cache/thumbnails") echo "du: cannot read directory: Permission denied" >\&2; exit 1 ;;|' \
    "$KESIF_BIN/du" > "$KESIF_TASI_BIN/du"
chmod +x "$KESIF_TASI_BIN/du"
KESIF_NOTIFY_LOG="$KESIF_NOTIFY_LOG" PATH="$KESIF_TASI_BIN:$KESIF_ZMN_BIN:$PATH" KESIF_ALERT_BYTES=1 KESIF_ALERT_PCT=1 \
    env XDG_STATE_HOME="$TEST_HOME/.local/state-kesif-tasi" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$TEST_HOME/kesif-tasi.out" 2>&1 || {
    echo "FAIL: --kesif-zamanla (ölçülemeyen koşu) başarısız oldu" >&2; exit 1; }
require_text "$TEST_HOME/kesif-tasi.out" "son bilinen değeri korundu (eski)" || exit 1
grep -Eq "^$TEST_HOME/.cache/thumbnails${KESIF_TAB}4000000${KESIF_TAB}eski$" "$KESIF_TASI_SNAP" || {
    echo "FAIL: ölçülemeyen konumun son bilinen değeri korunmadı" >&2; exit 1; }
# Koşu 3: thumbnails 600 MB'a sıçradı (korunan taban 4 MB, eşikler 1 bayt/%1):
# kıyas korunan tabana karşı yapılmalı, uyarı yine basılmalı.
KESIF_NOTIFY_LOG="$KESIF_NOTIFY_LOG" PATH="$KESIF_ZMN_BIN:$KESIF_BIN:$PATH" KESIF_ALERT_BYTES=1 KESIF_ALERT_PCT=1 \
    env XDG_STATE_HOME="$TEST_HOME/.local/state-kesif-tasi" \
    "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$TEST_HOME/kesif-tasi.out.3" 2>&1 || {
    echo "FAIL: --kesif-zamanla (geri dönüş koşusu) başarısız oldu" >&2; exit 1; }
require_text "$TEST_HOME/kesif-tasi.out.3" "BÜYÜME UYARISI" || exit 1
require_text "$TEST_HOME/kesif-tasi.out.3" "$TEST_HOME/.cache/thumbnails" || exit 1
grep -Eq "^$TEST_HOME/.cache/thumbnails${KESIF_TAB}[0-9]+${KESIF_TAB}partial$" "$KESIF_TASI_SNAP" || {
    echo "FAIL: yeniden ölçülen konum normal satıra dönmedi" >&2; exit 1; }
echo "PASS: --kesif-zamanla ölçülemeyen konumun son bilinen değerini korur ve kıyası sürdürür" >&2

# --- Keşif eşikleri yapılandırmada: conf < ortam önceliği + ayarlar menüsü --
KESIF_AYAR_CONF=$(mktemp -d)
printf 'KESIF_ALERT_BYTES=1\nKESIF_ALERT_PCT=0\n' > "$KESIF_AYAR_CONF/guvenli-temizlik.conf"
KESIF_AYAR_SNAP="$KESIF_STATE/kesif-son.tsv"
printf '# guvenli-temizlik kesif-tsv v1\n#at\t1\n%s\t1\tok\n' "$TEST_HOME/.cache/thumbnails" > "$KESIF_AYAR_SNAP"
KESIF_AYAR_OUT="$TEST_HOME/kesif-ayar.out"
if ! env -u KESIF_ALERT_BYTES -u KESIF_ALERT_PCT XDG_CONFIG_HOME="$KESIF_AYAR_CONF" PATH="$KESIF_ZMN_BIN:$PATH" "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$KESIF_AYAR_OUT" 2>&1; then
    echo "FAIL: conf eşikli --kesif-zamanla başarısız oldu" >&2; exit 1
fi
require_text "$KESIF_AYAR_OUT" "BÜYÜME UYARISI" || exit 1
printf '# guvenli-temizlik kesif-tsv v1\n#at\t1\n%s\t1\tok\n' "$TEST_HOME/.cache/thumbnails" > "$KESIF_AYAR_SNAP"
if ! env KESIF_ALERT_BYTES=999999999999 KESIF_ALERT_PCT=100 XDG_CONFIG_HOME="$KESIF_AYAR_CONF" PATH="$KESIF_ZMN_BIN:$PATH" "$TEST_HOME/guvenli-temizlik.sh" --kesif-zamanla >"$KESIF_AYAR_OUT.2" 2>&1; then
    echo "FAIL: env eşikli --kesif-zamanla başarısız oldu" >&2; exit 1
fi
if grep -Fq "BÜYÜME UYARISI" "$KESIF_AYAR_OUT.2"; then
    echo "FAIL: ortam eşiği conf'u ezmedi" >&2; exit 1
fi
KESIF_AYAR_MENU_OUT="$TEST_HOME/kesif-ayar-menu.out"
run_real "$KESIF_AYAR_MENU_OUT" $'8\n2G\n25\n9\n' \
    env HOME="$TEST_HOME" XDG_CONFIG_HOME="$KESIF_AYAR_CONF" XDG_STATE_HOME="$TEST_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar || true
require_text "$KESIF_AYAR_CONF/guvenli-temizlik.conf" "KESIF_ALERT_BYTES=2000000000" || exit 1
require_text "$KESIF_AYAR_CONF/guvenli-temizlik.conf" "KESIF_ALERT_PCT=25" || exit 1
echo "PASS: keşif eşikleri conf + ortam önceliği ve ayarlar menüsü" >&2
rm -rf "$KESIF_AYAR_CONF"

# Kontrol: yinelenen anahtarlarda okumada ilk değer kazanır (betik
# okuyucusu ortam yokken ilk eşleşmeyi uygular); ayarlar menüsünden
# yazma yinelenen satırları tekilleştirir.
KESIF_DUP_CONF="$TEST_HOME/kesif-dup.conf"
KESIF_DUP_OUT="$TEST_HOME/kesif-dup.out"
mkdir -p "$KESIF_DUP_CONF"
printf 'KESIF_ALERT_BYTES=100\nKESIF_ALERT_PCT=10\nKESIF_ALERT_BYTES=300\nKESIF_ALERT_PCT=30\n' > "$KESIF_DUP_CONF/guvenli-temizlik.conf"
env HOME="$TEST_HOME" XDG_CONFIG_HOME="$KESIF_DUP_CONF" XDG_STATE_HOME="$TEST_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$KESIF_DUP_OUT" 2>&1 || true
require_text "$KESIF_DUP_OUT" "KESIF_ALERT_BYTES=100" || exit 1
require_text "$KESIF_DUP_OUT" "KESIF_ALERT_PCT=10" || exit 1
run_real "$KESIF_DUP_OUT" $'8\n2G\n25\n9\n' \
    env HOME="$TEST_HOME" XDG_CONFIG_HOME="$KESIF_DUP_CONF" XDG_STATE_HOME="$TEST_HOME/.local/state" \
    "$TEST_HOME/guvenli-temizlik.sh" --ayarlar || true
require_text "$KESIF_DUP_CONF/guvenli-temizlik.conf" "KESIF_ALERT_BYTES=2000000000" || exit 1
dup_count=$(grep -c '^KESIF_ALERT_BYTES=' "$KESIF_DUP_CONF/guvenli-temizlik.conf")
if [[ $dup_count -ne 1 ]]; then
    echo "FAIL: yinelenen KESIF_ALERT_BYTES tekilleşmedi ($dup_count satır)" >&2
    exit 1
fi
dup_count=$(grep -c '^KESIF_ALERT_PCT=' "$KESIF_DUP_CONF/guvenli-temizlik.conf")
if [[ $dup_count -ne 1 ]]; then
    echo "FAIL: yinelenen KESIF_ALERT_PCT tekilleşmedi ($dup_count satır)" >&2
    exit 1
fi
echo "PASS: yinelenen yapılandırma anahtarları ilk-değer + tekilleştirme" >&2
rm -rf "$KESIF_DUP_CONF"

# --- --paketler: elle/harici yüklenmiş paket ve uygulamalar ------------------
# Gerçek dpkg/apt durumu salt okunur okunur; kaldırma simülasyon ve arayüz
# koruması üzerinden sınanır, hiçbir paket gerçekten kaldırılmaz.
PAKET_JSON="$TEST_HOME/paketler.json"
PAKET_OUT="$TEST_HOME/paketler.out"
"$TEST_HOME/guvenli-temizlik.sh" --paketler --json "$PAKET_JSON" >"$PAKET_OUT" 2>&1 || {
    echo "FAIL: --paketler başarısız oldu" >&2; exit 1; }
require_text "$PAKET_OUT" "Harici uygulamalar (yalnızca listeleme" || exit 1
if ! python3 - "$PAKET_JSON" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
for k in ("local", "thirdParty", "residual", "snap", "flatpak", "appImage"):
    assert k in d and isinstance(d[k], list), k
    for item in d[k]:
        assert {"name", "version", "arch", "sizeBytes", "manual", "origin"} <= set(item), item
        assert isinstance(item["app"], str) and isinstance(item["latest"], bool), item
        assert isinstance(item["sizeBytes"], int) and item["sizeBytes"] >= 0
PYEOF
then
    echo "FAIL: --paketler JSON raporu geçersiz" >&2; exit 1
fi
echo "PASS: --paketler JSON raporu geçerli ve alanlı" >&2

PAKET_GUARD_OUT="$TEST_HOME/paket-guard.out"
if "$TEST_HOME/guvenli-temizlik.sh" --paket-kaldir -- olmayan-paket-xyz >"$PAKET_GUARD_OUT" 2>&1; then
    echo "FAIL: arayüz koruması olmadan paket kaldırma kabul edildi" >&2; exit 1
fi
require_text "$PAKET_GUARD_OUT" "Paket kaldırma yalnızca arayüzden yapılabilir" || exit 1
echo "PASS: paket kaldırma arayüz koruması" >&2

PAKET_SIM_OUT="$TEST_HOME/paket-sim.out"
if GUVENLI_TEMIZLIK_UI=1 "$TEST_HOME/guvenli-temizlik.sh" --paket-kaldir --simulasyon -- olmayan-paket-xyz-123 >"$PAKET_SIM_OUT" 2>&1; then
    echo "FAIL: olmayan pakette simülasyon başarılı sayıldı" >&2; exit 1
fi
require_text "$PAKET_SIM_OUT" "Simülasyon: apt-get -s purge" || exit 1
echo "PASS: paket kaldırma simülasyonu olmayan paketi reddeder" >&2

PAKET_EVET_OUT="$TEST_HOME/paket-evet.out"
if GUVENLI_TEMIZLIK_UI=1 "$TEST_HOME/guvenli-temizlik.sh" --evet --sadece apt --paket-kaldir -- bash >"$PAKET_EVET_OUT" 2>&1; then
    echo "FAIL: --evet ile paket kaldırma kabul edildi" >&2; exit 1
fi
require_text "$PAKET_EVET_OUT" "ile kullanılamaz" || exit 1
echo "PASS: paket kaldırma --evet ile birleştirilemez" >&2

# Kontrol: gerçek purge sonrası makbuz dpkg durumundan yeniden denetlenir;
# paket hâlâ kuruluysa kaldırma başarısız sayılır. apt-get/sudo/dpkg-query
# stub'larla koşulur (gerçek sistem paketine dokunulmaz).
PAKET_RC_BIN="$TEST_HOME/paket-kaldir-bin"
PAKET_RC_OUT="$TEST_HOME/paket-kaldir.out"
mkdir -p "$PAKET_RC_BIN"
printf '#!/bin/sh\nexec "$@"\n' > "$PAKET_RC_BIN/sudo"
printf '#!/bin/sh\nexit 0\n' > "$PAKET_RC_BIN/apt-get"
cat > "$PAKET_RC_BIN/dpkg-query" <<'STUBEOF'
#!/bin/sh
exit 1
STUBEOF
chmod +x "$PAKET_RC_BIN/sudo" "$PAKET_RC_BIN/apt-get" "$PAKET_RC_BIN/dpkg-query"
if ! env PATH="$PAKET_RC_BIN:$PATH" GUVENLI_TEMIZLIK_UI=1 "$TEST_HOME/guvenli-temizlik.sh" --paket-kaldir -- ornekpaket >"$PAKET_RC_OUT" 2>&1; then
    echo "FAIL: stub'lu purge rc!=0" >&2; cat "$PAKET_RC_OUT" >&2; exit 1
fi
require_text "$PAKET_RC_OUT" "Doğrulama: 1/1 paket kaldırıldı" || exit 1
cat > "$PAKET_RC_BIN/dpkg-query" <<'STUBEOF'
#!/bin/sh
printf 'install ok installed\n'
STUBEOF
chmod +x "$PAKET_RC_BIN/dpkg-query"
if env PATH="$PAKET_RC_BIN:$PATH" GUVENLI_TEMIZLIK_UI=1 "$TEST_HOME/guvenli-temizlik.sh" --paket-kaldir -- ornekpaket >"$PAKET_RC_OUT" 2>&1; then
    echo "FAIL: paket hâlâ kuruluyken kaldırma başarılı sayıldı" >&2; exit 1
fi
require_text "$PAKET_RC_OUT" "paket hâlâ kurulu" || exit 1
echo "PASS: paket kaldırma makbuzu (dpkg durumundan doğrulama)" >&2

# --paketler sınıflandırma fikstürü: apt-cache/dpkg stub'larıyla kaynağı bilinen
# paketler (resmi/harici/yerel/karışık) ve bir rc paketi; sınıflandırıcı
# bunları doğru gruplara ayırmalı, resmi ve karışık (aday resmi) görünmemeli.
PAKET_FIX_BIN="$TEST_HOME/paket-fix-bin"
PAKET_FIX_JSON="$TEST_HOME/paketler-fix.json"
PAKET_FIX_OUT="$TEST_HOME/paketler-fix.out"
mkdir -p "$PAKET_FIX_BIN"
cat > "$PAKET_FIX_BIN/apt-cache" <<'STUBEOF'
#!/bin/sh
cat <<'POLICY'
bash:
  Installed: 5.2.37-2+b10
  Candidate: 5.2.37-2+b10
  Version table:
 *** 5.2.37-2+b10 500
        500 http://deb.debian.org/debian trixie/main amd64 Packages
        100 /var/lib/dpkg/status
thirds:
  Installed: 1.0-1
  Candidate: 1.0-1
  Version table:
 *** 1.0-1 500
        500 https://vendor.example.com/debian stable/main amd64 Packages
        100 /var/lib/dpkg/status
localone:
  Installed: 2.0
  Candidate: (none)
  Version table:
 *** 2.0 100
        100 /var/lib/dpkg/status
mixed:
  Installed: 9.9
  Candidate: 9.8
  Version table:
 *** 9.9 500
        500 https://vendor.example.com/debian stable/main amd64 Packages
        100 /var/lib/dpkg/status
     9.8 500
        500 http://deb.debian.org/debian trixie/main amd64 Packages
        100 /var/lib/dpkg/status
POLICY
STUBEOF
cat > "$PAKET_FIX_BIN/dpkg-query" <<'STUBEOF'
#!/bin/sh
case $* in
    *'${db:Status-Status}'*)
        printf 'bash\t5.2\tamd64\t2048\tinstalled\n'
        printf 'thirds\t1.0-1\tamd64\t1024\tinstalled\n'
        printf 'localone\t2.0\tamd64\t512\tinstalled\n'
        printf 'mixed\t9.9\tamd64\t64\tinstalled\n'
        printf 'oldpkg\t1.0\tamd64\t42\tconfig-files\n'
        ;;
    *'${Package}\n'*) printf 'bash\nthirds\nlocalone\nmixed\noldpkg\n' ;;
    *'${Architecture}'*'${Installed-Size}'*) printf 'oldpkg\tamd64\t42\n' ;;
    *'${Architecture}'*) echo amd64 ;;
    *'${Installed-Size}'*) echo 42 ;;
    *) echo "beklenmeyen dpkg-query çağrısı: $*" >&2; exit 1 ;;
esac
STUBEOF
cat > "$PAKET_FIX_BIN/apt-mark" <<'STUBEOF'
#!/bin/sh
printf 'localone\n'
STUBEOF
cat > "$PAKET_FIX_BIN/dpkg" <<'STUBEOF'
#!/bin/sh
printf 'rc  oldpkg  1.0  amd64  eski yapılandırma\n'
STUBEOF
printf '#!/bin/sh\nexit 0\n' > "$PAKET_FIX_BIN/snap"
printf '#!/bin/sh\nexit 0\n' > "$PAKET_FIX_BIN/flatpak"
chmod +x "$PAKET_FIX_BIN/apt-cache" "$PAKET_FIX_BIN/dpkg-query" "$PAKET_FIX_BIN/apt-mark" \
    "$PAKET_FIX_BIN/dpkg" "$PAKET_FIX_BIN/snap" "$PAKET_FIX_BIN/flatpak"
mkdir -p "$TEST_HOME/Apps1" "$TEST_HOME/Apps2" "$TEST_HOME/Apps3"
printf 'x' > "$TEST_HOME/Apps1/ePubViewer-2.0-x86_64.AppImage"
printf 'yy' > "$TEST_HOME/Apps1/ePubViewer-1.0-x86_64.AppImage"
# Sürüm kuralı mtime'dan önce gelir: 1.0 dosya zamanı en yeni olsa bile
# en yeni sürüm 2.0 sayılmalı.
touch -d '2030-01-01' "$TEST_HOME/Apps1/ePubViewer-1.0-x86_64.AppImage"
# Sürümsüz aynı adlı dosyalar: en yeni mtime kazanır.
printf 'x' > "$TEST_HOME/Apps2/Same.AppImage"
printf 'yy' > "$TEST_HOME/Apps3/Same.AppImage"
touch -d '2030-01-01' "$TEST_HOME/Apps3/Same.AppImage"
printf 'z' > "$TEST_HOME/Apps1/Solo-3.1.AppImage"
# Sürüm sonda değil ortada: -v<sayı>-<platform>-<mimari> biçimi de aynı
# tabana gruplanmalı (yoksa eski sürüm "eski" işaretlenmez). v100 dosyasında
# gerçek sistemdeki gibi noktasız ı'lı platform adı kullanılır.
mkdir -p "$TEST_HOME/Apps4"
printf 'x' > "$TEST_HOME/Apps4/KelimeOgren-v100-platform-ındependent-x86_64.AppImage"
printf 'yy' > "$TEST_HOME/Apps4/KelimeOgren-v101-platform-independent-x86_64.AppImage"
# Mimari + platform ekleri zinciri (-x86_64-linux) birlikte atılmalı.
printf 'zzz' > "$TEST_HOME/Apps4/vibe-1.12.0-x86_64-linux.AppImage"
PATH="$PAKET_FIX_BIN:$PATH" "$TEST_HOME/guvenli-temizlik.sh" --paketler --json "$PAKET_FIX_JSON" >"$PAKET_FIX_OUT" 2>&1 || {
    echo "FAIL: --paketler fikstür koşusu başarısız" >&2; exit 1; }
if ! python3 - "$PAKET_FIX_JSON" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert [x["name"] for x in d["local"]] == ["localone"], d["local"]
assert d["local"][0]["manual"] is True
assert [(x["name"], x["origin"]) for x in d["thirdParty"]] == [("thirds", "harici:vendor.example.com")], d["thirdParty"]
assert [x["name"] for x in d["residual"]] == ["oldpkg"], d["residual"]
names = {x["name"] for g in d.values() if isinstance(g, list) for x in g}
assert "mixed" not in names and "bash" not in names, names
imgs = {x["name"].split("/")[-1]: x for x in d["appImage"]}
assert imgs["ePubViewer-2.0-x86_64.AppImage"]["latest"] is True, imgs
assert imgs["ePubViewer-1.0-x86_64.AppImage"]["latest"] is False, imgs
assert imgs["ePubViewer-1.0-x86_64.AppImage"]["app"] == "ePubViewer", imgs
assert imgs["ePubViewer-1.0-x86_64.AppImage"]["version"] == "1.0", imgs
assert imgs["ePubViewer-2.0-x86_64.AppImage"]["version"] == "2.0", imgs
sames = [x for x in d["appImage"] if x["app"] == "Same"]
assert len(sames) == 2 and sum(x["latest"] for x in sames) == 1, sames
assert [x for x in sames if x["latest"]][0]["name"].endswith("Apps3/Same.AppImage"), sames
solo = imgs["Solo-3.1.AppImage"]
assert solo["latest"] is True and solo["version"] == "3.1", solo
kel = [x for x in d["appImage"] if x["app"] == "KelimeOgren"]
assert len(kel) == 2, kel
assert {x["version"] for x in kel} == {"100", "101"}, kel
assert [x for x in kel if x["latest"]][0]["version"] == "101", kel
vibe = imgs["vibe-1.12.0-x86_64-linux.AppImage"]
assert vibe["app"] == "vibe" and vibe["version"] == "1.12.0" and vibe["latest"] is True, vibe
PYEOF
then
    echo "FAIL: --paketler sınıflandırması fikstürle uyuşmuyor" >&2; exit 1
fi
echo "PASS: --paketler kaynak sınıflandırması (resmi/harici/yerel/rc)" >&2

# Büyük liste sınır testi: 5000 yerel paket sıralanıp ilk 100'e iner.
# Sıralama öncesi akış boru arabelleğinden büyük olduğundan üretim hattı
# erken kapanmaya (SIGPIPE) dayanıklı olmalı; sonuç JSON üzerinden doğrulanır.
PAKET_BIG_BIN="$TEST_HOME/paket-big-bin"
PAKET_BIG_JSON="$TEST_HOME/paketler-big.json"
PAKET_BIG_OUT="$TEST_HOME/paketler-big.out"
mkdir -p "$PAKET_BIG_BIN"
cat > "$PAKET_BIG_BIN/apt-cache" <<'STUBEOF'
#!/bin/sh
case ${1:-} in policy) shift ;; esac
for p in "$@"; do
    printf '%s:\n  Installed: 1.0\n  Candidate: (none)\n' "$p"
done
STUBEOF
cat > "$PAKET_BIG_BIN/dpkg-query" <<'STUBEOF'
#!/bin/sh
case $* in
    *'${db:Status-Status}'*)
        i=1
        while [ "$i" -le 5000 ]; do
            printf 'pkg%04d\t1.0\tamd64\t%s\tinstalled\n' "$i" "$i"
            i=$((i + 1))
        done
        ;;
    *'${Package}\n'*)
        i=1
        while [ "$i" -le 5000 ]; do
            printf 'pkg%04d\n' "$i"
            i=$((i + 1))
        done
        ;;
    *'${Architecture}'*) echo amd64 ;;
    *'${Installed-Size}'*) echo 0 ;;
    *) echo "beklenmeyen dpkg-query çağrısı: $*" >&2; exit 1 ;;
esac
STUBEOF
printf '#!/bin/sh\nexit 0\n' > "$PAKET_BIG_BIN/apt-mark"
printf '#!/bin/sh\nexit 0\n' > "$PAKET_BIG_BIN/dpkg"
printf '#!/bin/sh\nexit 0\n' > "$PAKET_BIG_BIN/snap"
printf '#!/bin/sh\nexit 0\n' > "$PAKET_BIG_BIN/flatpak"
chmod +x "$PAKET_BIG_BIN/apt-cache" "$PAKET_BIG_BIN/dpkg-query" \
    "$PAKET_BIG_BIN/apt-mark" "$PAKET_BIG_BIN/dpkg" \
    "$PAKET_BIG_BIN/snap" "$PAKET_BIG_BIN/flatpak"
PATH="$PAKET_BIG_BIN:$PATH" "$TEST_HOME/guvenli-temizlik.sh" --paketler --json "$PAKET_BIG_JSON" >"$PAKET_BIG_OUT" 2>&1 || {
    echo "FAIL: büyük --paketler koşusu başarısız oldu" >&2; exit 1; }
if ! python3 - "$PAKET_BIG_JSON" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert len(d["local"]) == 100, len(d["local"])
assert d["local"][0]["name"] == "pkg5000", d["local"][0]
assert d["local"][0]["sizeBytes"] == 5120000, d["local"][0]
assert d["local"][-1]["name"] == "pkg4901", d["local"][-1]
assert d["local"][-1]["sizeBytes"] == 5018624, d["local"][-1]
PYEOF
then
    echo "FAIL: büyük paket listesi sıralama/sınırı bozuk" >&2; exit 1
fi
echo "PASS: --paketler büyük listede sıralama ve ilk-100 sınırı" >&2

echo "=== Kurulum (install.sh / --kurulum) ===" >&2
KURULUM_HOME="$TEST_HOME/kurulum-home"
KURULUM_STUB="$TEST_HOME/kurulum-stub"
mkdir -p "$KURULUM_HOME" "$KURULUM_STUB"
cat > "$KURULUM_STUB/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "$@" >> "$HOME/systemctl.log"
exit 0
EOF
chmod +x "$KURULUM_STUB/systemctl"
printf '#!/bin/sh\nexit 0\n' > "$TEST_HOME/fake-ui-bin"
chmod +x "$TEST_HOME/fake-ui-bin"
if ! env -i HOME="$KURULUM_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$KURULUM_HOME/prefix" GUVENLI_TEMIZLIK_UI_BIN="$TEST_HOME/fake-ui-bin" bash "$SRC_DIR/install.sh" --zamanlayicilar >"$TEST_HOME/kurulum.out" 2>&1; then
    echo "FAIL: install.sh --zamanlayicilar çıkış kodu 0 değil" >&2; exit 1
fi
for f in guvenli-temizlik guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py guvenli-temizlik-ui; do
    if [[ ! -x "$KURULUM_HOME/prefix/bin/$f" ]]; then
        echo "FAIL: kurulu değil: prefix/bin/$f" >&2; exit 1
    fi
done
for u in guvenli-temizlik-kesif.timer guvenli-temizlik-kesif.service guvenli-temizlik-bildirim.service; do
    if [[ ! -f "$KURULUM_HOME/.config/systemd/user/$u" ]]; then
        echo "FAIL: birim kurulmadı: $u" >&2; exit 1
    fi
done
if [[ ! -f "$KURULUM_HOME/.local/share/applications/guvenli-temizlik.desktop" ]]; then
    echo "FAIL: masaüstü başlatıcısı kurulmadı" >&2; exit 1
fi
grep -q -- "--user daemon-reload" "$KURULUM_HOME/systemctl.log" || { echo "FAIL: daemon-reload çağrılmadı" >&2; exit 1; }
for t in cop-kutusu envanter haftalik-temizlik kesif; do
    grep -q -- "--user enable --now guvenli-temizlik-$t.timer" "$KURULUM_HOME/systemctl.log" || { echo "FAIL: zamanlayıcı etkinleştirilmedi: $t" >&2; exit 1; }
done
if ! env -i HOME="$KURULUM_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$KURULUM_HOME/prefix" GUVENLI_TEMIZLIK_UI_BIN="$TEST_HOME/yok-bin" bash "$SRC_DIR/install.sh" >"$TEST_HOME/kurulum-ui-yok.out" 2>&1; then
    echo "FAIL: arayüz ikilisi yokken install.sh rc != 0" >&2; exit 1
fi
grep -q "arayüz ikilisi bulunamadı" "$TEST_HOME/kurulum-ui-yok.out" || { echo "FAIL: arayüz ikilisi uyarısı yok" >&2; exit 1; }
cp "$SRC_DIR/install.sh" "$TEST_HOME/install.sh"
cp "$SRC_DIR/guvenli-temizlik-envanter.py" "$TEST_HOME/guvenli-temizlik-envanter.py"
cp -r "$SRC_DIR/systemd" "$SRC_DIR/packaging" "$TEST_HOME/"
KURULUM_HOME2="$TEST_HOME/kurulum-home2"
mkdir -p "$KURULUM_HOME2"
if ! env -i HOME="$KURULUM_HOME2" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$KURULUM_HOME2/prefix" "$TEST_HOME/guvenli-temizlik.sh" --kurulum >"$TEST_HOME/kurulum-dispatch.out" 2>&1; then
    echo "FAIL: --kurulum gönderimi rc != 0" >&2; exit 1
fi
if [[ ! -x "$KURULUM_HOME2/prefix/bin/guvenli-temizlik" ]]; then
    echo "FAIL: --kurulum ile guvenli-temizlik kurulmadı" >&2; exit 1
fi
if "$TEST_HOME/guvenli-temizlik.sh" --kesif --kurulum >"$TEST_HOME/kurulum-cakisma.out" 2>&1; then
    echo "FAIL: --kesif --kurulum çakışması reddedilmedi" >&2; exit 1
fi
grep -q "diğer modlarla" "$TEST_HOME/kurulum-cakisma.out" || { echo "FAIL: çakışma mesajı yok" >&2; exit 1; }
if ! env -i HOME="$KURULUM_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$KURULUM_HOME/prefix" bash "$SRC_DIR/install.sh" --kaldır >"$TEST_HOME/kurulum-kaldir.out" 2>&1; then
    echo "FAIL: install.sh --kaldır rc != 0" >&2; exit 1
fi
if [[ -e "$KURULUM_HOME/prefix/bin/guvenli-temizlik" ]]; then
    echo "FAIL: --kaldır sonrası ikili duruyor" >&2; exit 1
fi
grep -q -- "--user disable --now guvenli-temizlik-kesif.timer" "$KURULUM_HOME/systemctl.log" || { echo "FAIL: zamanlayıcı durdurulmadı" >&2; exit 1; }
if env HOME="$KURULUM_HOME" bash "$SRC_DIR/install.sh" --bilinmeyen >"$TEST_HOME/kurulum-bilinmeyen.out" 2>&1; then
    echo "FAIL: bilinmeyen seçenek reddedilmedi" >&2; exit 1
fi
echo "PASS: kurulum (install.sh, --kurulum gönderimi, --zamanlayicilar, --kaldır)" >&2

# Kontrol: göreli XDG değerleri install.sh'da da yok sayılır (betik ve Go
# arayüzüyle aynı kural); HOME ve PREFIX yokken kurulum çökme yerine açık
# hata verir; göreli PREFIX mutlaklaştırılır.
KURULUM_REL_HOME="$TEST_HOME/kurulum-rel-home"
mkdir -p "$KURULUM_REL_HOME"
if ! (cd "$TEST_HOME" && env -i HOME="$KURULUM_REL_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$KURULUM_REL_HOME/prefix" XDG_CONFIG_HOME=relative/conf XDG_DATA_HOME=relative/data bash "$SRC_DIR/install.sh" >"$TEST_HOME/kurulum-rel.out" 2>&1); then
    echo "FAIL: göreli XDG ile install.sh rc != 0" >&2; exit 1
fi
if [[ ! -f "$KURULUM_REL_HOME/.config/systemd/user/guvenli-temizlik-kesif.timer" ]]; then
    echo "FAIL: göreli XDG_CONFIG_HOME varsayılana düşmedi" >&2; exit 1
fi
if [[ ! -f "$KURULUM_REL_HOME/.local/share/applications/guvenli-temizlik.desktop" ]]; then
    echo "FAIL: göreli XDG_DATA_HOME varsayılana düşmedi" >&2; exit 1
fi
if [[ -e "$TEST_HOME/relative" ]]; then
    echo "FAIL: birimler çağrı dizini altına kuruldu (relative/)" >&2; exit 1
fi
if env -i PATH=/usr/bin:/bin bash "$SRC_DIR/install.sh" >"$TEST_HOME/kurulum-home-yok.out" 2>&1; then
    echo "FAIL: HOME ve PREFIX yokken kurulum kabul edildi" >&2; exit 1
fi
grep -q "HOME tanımlı değil" "$TEST_HOME/kurulum-home-yok.out" || { echo "FAIL: HOME yok hatası açık değil" >&2; exit 1; }
if grep -q "unbound variable" "$TEST_HOME/kurulum-home-yok.out"; then
    echo "FAIL: HOME yokken ham unbound variable çökmesi" >&2; exit 1
fi
if ! (cd "$TEST_HOME" && env -i HOME="$KURULUM_REL_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX=relpref bash "$SRC_DIR/install.sh" >"$TEST_HOME/kurulum-relprefix.out" 2>&1); then
    echo "FAIL: göreli PREFIX ile install.sh rc != 0" >&2; exit 1
fi
if [[ ! -x "$TEST_HOME/relpref/bin/guvenli-temizlik" ]]; then
    echo "FAIL: göreli PREFIX çağrı dizinine çözülmedi" >&2; exit 1
fi
if ! env -i HOME="$KURULUM_REL_HOME" PATH="$KURULUM_STUB:/usr/bin:/bin" PREFIX="$TEST_HOME/relpref" bash "$SRC_DIR/install.sh" --kaldır >"$TEST_HOME/kurulum-relprefix-kaldir.out" 2>&1; then
    echo "FAIL: mutlak PREFIX ile --kaldır rc != 0" >&2; exit 1
fi
if [[ -e "$TEST_HOME/relpref/bin/guvenli-temizlik" ]]; then
    echo "FAIL: göreli PREFIX ile kurulan ikili kaldırılamadı" >&2; exit 1
fi
echo "PASS: kurulumda göreli XDG/PREFIX ve HOME yokluğu" >&2
rm -rf "$KURULUM_REL_HOME" "$TEST_HOME/relpref"

# Kontrol: scripts/package.sh geçersiz sürümü reddeder; geçerli sürümde
# HEAD içeriğini (izlenen dosyalar) arşivler; sembolik bağlantı üzerinden
# çağrılsa da depo köküne yazar. Arşiv denetimden sonra kaldırılır.
PKG_OUT="$TEST_HOME/package.out"
if bash "$SRC_DIR/scripts/package.sh" '../disari' >"$PKG_OUT" 2>&1; then
    echo "FAIL: package.sh yol ayırıcı içeren sürümü kabul etti" >&2; exit 1
fi
if bash "$SRC_DIR/scripts/package.sh" '-kotu' >"$PKG_OUT" 2>&1; then
    echo "FAIL: package.sh tireyle başlayan sürümü kabul etti" >&2; exit 1
fi
PKG_VER="testpaket$$"
ln -s "$SRC_DIR/scripts/package.sh" "$TEST_HOME/package-link.sh"
if ! bash "$TEST_HOME/package-link.sh" "$PKG_VER" >"$PKG_OUT" 2>&1; then
    echo "FAIL: package.sh sembolik bağlantıdan çalışmadı" >&2; exit 1
fi
PKG_TAR="$SRC_DIR/guvenli-temizlik-$PKG_VER.tar.gz"
if [[ ! -f $PKG_TAR ]]; then
    echo "FAIL: package.sh arşivi depo köküne yazmadı: $PKG_TAR" >&2; exit 1
fi
# Liste önce dosyaya alınır: grep -q erken çıkışı tar'a SIGPIPE verir ve
# pipefail altında eşleşme bulunmuşken bile boru hatası sayılır.
tar -tzf "$PKG_TAR" > "$TEST_HOME/package.list"
if ! grep -Fq "guvenli-temizlik-$PKG_VER/guvenli-temizlik.sh" "$TEST_HOME/package.list"; then
    echo "FAIL: arşivde ana betik yok" >&2; exit 1
fi
if grep -Fq "node_modules" "$TEST_HOME/package.list"; then
    echo "FAIL: arşive node_modules sızdı" >&2; exit 1
fi
rm -f -- "$PKG_TAR"
echo "PASS: package.sh sürüm doğrulaması ve temiz arşiv" >&2

# --- Kilit çakışması: sahibi PID ile raporlanır ------------------------------
if command -v flock >/dev/null 2>&1; then
    LOCK_TMP=$(mktemp -d)
    LOCK_DOSYA="$LOCK_TMP/guvenli-temizlik-$(id -u).lock"
    (
        exec 9>>"$LOCK_DOSYA"
        flock -n 9 || exit 1
        : >"$LOCK_DOSYA"
        printf '%s\n' "$BASHPID" >>"$LOCK_DOSYA"
        sleep 30
    ) &
    LOCK_HOLDER_PID=""
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        if [[ -s $LOCK_DOSYA ]]; then
            LOCK_HOLDER_PID=$(<"$LOCK_DOSYA")
            break
        fi
        sleep 0.2
    done
    if [[ -z $LOCK_HOLDER_PID ]]; then
        echo "FAIL: kilit sahibi PID yazılamadı" >&2; exit 1
    fi
    LOCK_OUT="$TEST_HOME/kilit.out"
    if TMPDIR="$LOCK_TMP" "$TEST_HOME/guvenli-temizlik.sh" --dogrula >"$LOCK_OUT" 2>&1; then
        echo "FAIL: kilitliyken betik çalıştı" >&2; exit 1
    fi
    require_text "$LOCK_OUT" "PID $LOCK_HOLDER_PID" || exit 1
    kill "$LOCK_HOLDER_PID" 2>/dev/null || true
    wait "$LOCK_HOLDER_PID" 2>/dev/null || true
    rm -rf "$LOCK_TMP"
    echo "PASS: kilit çakışması sahibi PID ile raporlanıyor" >&2
fi
