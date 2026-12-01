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
#  - Senaryo 1 ve 2'de adım 8/9 çıktıları farklıysa (timeout yönetimi bozulmuş)

# Sınanan betiğin yolu: sed ile değiştirilmemiş asıl kopya, sinyal testinde
# (tarama stub'ı kullanılmadan) doğrudan çalıştırılır.
SRC_DIR=$(cd "$(dirname "$0")" && pwd)
SRC="$SRC_DIR/guvenli-temizlik.sh"
SAFE_DELETE="$SRC_DIR/guvenli-temizlik-safe-delete.py"

TEST_HOME="$(mktemp -d)"
TEST_STATE="$TEST_HOME/.local/state"
mkdir -p "$TEST_STATE/guvenli-temizlik"

# Stub home_files: exit 124 verir → home_files "timeout" olarak algılar ve exit 2 döndürür
cat > "$TEST_HOME/stub-home-files" <<'STUBEOF'
#!/usr/bin/env bash
exit 124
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
chmod +x "$TEST_HOME/stub-bin/docker" "$TEST_HOME/stub-bin/df"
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
    printf '%s\n' "$input" | script -q -e -c "$*" /dev/null | tr -d '\r' >"$out"
}

# Kopya ve değiştir: home_files içindeki timeout find çağrısını stub-home-files çağrısına dönüştür
cp "$SRC" "$TEST_HOME/guvenli-temizlik.sh"
sed -i "s|timeout \"\$SCAN_TIMEOUT\" find|\"$TEST_HOME/stub-home-files\"|g" "$TEST_HOME/guvenli-temizlik.sh"

# Test çıktısını üç dosyaya ayır; cleanup ile temizlenecek
OUT1=$(mktemp)
OUT2=$(mktemp)
OUT3=$(mktemp)
trap 'rm -f "$OUT1" "$OUT2" "$OUT3"; rm -rf "$TEST_HOME"' EXIT

export HOME="$TEST_HOME"
export XDG_STATE_HOME="$TEST_STATE"

echo "Testing three-way equivalence..." >&2

# Senaryo 1: --dry-run + stub (exit 124)
echo "Senaryo 1: --dry-run + stub" >&2
"$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$OUT1" 2>&1 || true

# Senaryo 2: Gerçek mod + stub (exit 124), stdin kapatılmış
# Gerçek modda, stdin kapalı olduğunda confirm başarısız olur (okuma hatası),
# adımlar atlanır ("Atladı."). Ancak adımlar 8-9, stub nedeniyle timeout
# mesajlarını üretir ve confirm çağrılmaz (grup yok).
echo "Senaryo 2: Gerçek mod + stub, stdin=null (PTY)" >&2
run_real "$OUT2" "" "$TEST_HOME/guvenli-temizlik.sh" || true

# Senaryo 3: --dry-run + stub (exit 124) — Senaryo 1 ile aynı, idempotentlik kontrolü
echo "Senaryo 3: --dry-run + stub (tekrar)" >&2
"$TEST_HOME/guvenli-temizlik.sh" --dry-run >"$OUT3" 2>&1 || true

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
    return 1
}

for out in "$OUT1" "$OUT2" "$OUT3"; do
    if [[ ! -s $out ]]; then
        echo "FAIL: çıktı boş: $out (senaryo hiç çalışmamış olabilir)" >&2
        exit 1
    fi
done

require_sections "$OUT1" "1. APT ÖNBELLEĞİ" "5. DOCKER BUILD CACHE" \
    "8. BİREBİR AYNI DOSYALAR" "9. BÜYÜK DOSYALAR" "KURU ÇALIŞTIRMA ÖZETİ" \
    || exit 1
require_sections "$OUT3" "1. APT ÖNBELLEĞİ" "8. BİREBİR AYNI DOSYALAR" \
    "KURU ÇALIŞTIRMA ÖZETİ" \
    || exit 1
require_sections "$OUT2" "1. APT ÖNBELLEĞİ" "9. BÜYÜK DOSYALAR" "TEMİZLİK SONRASI" \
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

# Kontrol 2: Senaryo 1 ve 2'de adımlar 8-9 aynı olmalı (timeout yönetimi)
# 8. ve 9. adımları çıkar: "8. BİREBİR AYNI DOSYALAR" başlığından
# bir sonraki section başlığına (KURU ÇALIŞTIRMA ÖZETİ veya TEMİZLİK SONRASI) kadar
extract_8_9() {
    local file=$1
    awk '
        /^8\. BİREBİR AYNI DOSYALAR$/ { in_section=1 }
        in_section && (/^KURU ÇALIŞTIRMA ÖZETİ$/ || /^TEMİZLİK SONRASI$/) { exit }
        in_section { print }
    ' "$file"
}

STEP8_9_1=$(extract_8_9 "$OUT1") || { echo "FAIL: 8/9 çıkarım hatası (senaryo 1)" >&2; exit 1; }
STEP8_9_2=$(extract_8_9 "$OUT2") || { echo "FAIL: 8/9 çıkarım hatası (senaryo 2)" >&2; exit 1; }

if diff -u <(printf '%s' "$STEP8_9_1") <(printf '%s' "$STEP8_9_2") >/dev/null 2>&1; then
    echo "PASS: Senaryo 1 ve 2'de adımlar 8-9 aynı (timeout yönetimi eşleşiyor)" >&2
else
    echo "FAIL: Senaryo 1 ve 2'de adımlar 8-9 farklı" >&2
    echo "--- Senaryo 1, adımlar 8-9 ---" >&2
    printf '%s\n' "$STEP8_9_1" >&2
    echo "--- Senaryo 2, adımlar 8-9 ---" >&2
    printf '%s\n' "$STEP8_9_2" >&2
    exit 1
fi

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
for heading in "2. ESKİ SİSTEM GÜNLÜKLERİ" "5. DOCKER BUILD CACHE" \
    "6. PYTHON PAKET ÖNBELLEKLERİ" "8. BİREBİR AYNI DOSYALAR" "9. BÜYÜK DOSYALAR"; do
    if grep -Fxq "$heading" "$SEL_OUT"; then
        echo "FAIL: --sadece apt iken seçilmeyen adım çalıştı: $heading" >&2
        exit 1
    fi
done

if grep -Fxq "5. DOCKER BUILD CACHE" "$SKIP_OUT" || grep -Fxq "6. PYTHON PAKET ÖNBELLEKLERİ" "$SKIP_OUT"; then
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

# Kontrol: gerçek mod, stdin bir uçbirim değilken erken ve açık hata vermeli.
# Aksi hâlde hiçbir onay okunamaz ve her adım sessizce "Atlandı." olurdu.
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
require_text "$NOTTY_ERR" "etkileşimli bir uçbirim (TTY) gerektirir" || exit 1
echo "PASS: gerçek mod TTY olmadan çalışmayı reddediyor" >&2

# Kontrol: HOME boş ya da kök dizin ("\"/\") ise betik hiçbir ölçüm/silme
# yapmadan durmalı (HOME=/ iken ev dizini adımları /usr altına uzanırdı).
for bad_home in "" "/"; do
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

# Kontrol: sudo yoksa adım anlaşılmaz bir "command not found" yerine açık bir
# mesajla başarısız olmalı ve betik sıfır olmayan kodla çıkmalı.
SUDO_STUB="$TEST_HOME/nosudo-bin"
mkdir -p "$SUDO_STUB"
for cmd in bash cut awk date mkdir cat df; do
    real_bin=$(command -v "$cmd" 2>/dev/null) || continue
    ln -sf "$real_bin" "$SUDO_STUB/$cmd"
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
if run_real "$SUDO_OUT" "e" env PATH="$SUDO_STUB" \
    "$TEST_HOME/guvenli-temizlik.sh" --sadece apt; then
    echo "FAIL: sudo yokken betik sıfır kodla çıktı" >&2
    exit 1
fi
require_text "$SUDO_OUT" "sudo bulunamadı" || exit 1
require_text "$SUDO_OUT" "başarısız" || exit 1
require_text "$SUDO_OUT" "çıkış kodu 1" || exit 1
echo "PASS: sudo yokken adım açık mesajla başarısız ve çıkış kodu 1" >&2

# Kontrol: docker builder prune ikinci bir onay istememeli ("-f"); aksi hâlde
# gerçek modda temizlik kendi onayından sonra Docker'ın sorusunda asılı kalır.
if ! grep -Fq "docker builder prune -f --filter 'until=168h'" \
    "$TEST_HOME/guvenli-temizlik.sh"; then
    echo "FAIL: docker builder prune -f olmadan çağrılıyor" >&2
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
import os, pty, signal, subprocess, sys, time
src, out, name = sys.argv[1:4]
master, slave = pty.openpty()
with open(out, 'wb') as fo:
    p = subprocess.Popen([src, '--sadece', 'big'], stdin=slave, stdout=slave,
                         stderr=slave, start_new_session=True)
    os.close(slave)
    time.sleep(2)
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
    os.close(master)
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

# Kontrol: LOG_MAX_BYTES ortamdan ayarlanabilmeli (2048 bayt eşiği).
: > "$LOG_PATH"
printf 'ESKI-LOG-%s\n' "$(head -c 2100 /dev/zero | tr '\0' 'x')" >> "$LOG_PATH"
if (( $(wc -c <"$LOG_PATH") < 2048 )); then
    echo "FAIL: döndürme testi için günlük yeterince büyütülemedi" >&2
    exit 1
fi
run_real "$TEST_HOME/log-param.out" "" \
    env LOG_MAX_BYTES=2048 "$TEST_HOME/guvenli-temizlik.sh" --sadece pip || true
if [[ ! -f $LOG_ROT ]]; then
    echo "FAIL: LOG_MAX_BYTES=2048 iken günlük döndürülmedi" >&2
    exit 1
fi
require_text "$LOG_ROT" "ESKI-LOG-" || exit 1
if (( $(wc -c <"$LOG_PATH") >= 2048 )); then
    echo "FAIL: yeni günlük hâlâ 2048 bayt eşiğinin üstünde" >&2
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

echo "PASS: Üçlü eşleşme doğrulandı (idempotentlik + timeout yönetimi)" >&2
exit 0
