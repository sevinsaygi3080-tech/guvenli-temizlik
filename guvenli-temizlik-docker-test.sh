#!/usr/bin/env bash
set -Eeuo pipefail

# measure_docker() içindeki awk programı için fixture testi.
# Gerçek docker gerekmez: girdi sabit metindir, çıktı deterministiktir.
#
# Sınananlar:
#  - "Build cache usage:" satırından toplam boyut okuma ($4)
#  - önbellek tablosunda boyut ($3), USAGE ($(NF-1)) ve SHARED ($NF) sütunları
#  - LAST USED alanından yaş hesabı ve 7 günden eski filtresi
#  - internal/frontend girdilerinin eskime hesabından çıkarılması
#  - ondalık virgüllü biçim (1,5GB) ve bilinmeyen birim davranışı
#
# Test, şu durumlarda FAIL yapar:
#  - docker çıktısının sütun yerleşimi ya da birim biçimi değişmişse
#  - eskime eşiği (7 gün) ya da çıktı biçimi (%.0f) bozulmuşsa

DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$DIR/guvenli-temizlik.sh"

if [[ ! -f $SCRIPT ]]; then
    echo "FAIL: betik bulunamadı: $SCRIPT" >&2
    exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PROG="$TMP/prog.awk"

# measure_docker() içindeki awk programını olduğu gibi çıkar.
awk '
    /^measure_docker\(\) \{/ { inside = 1 }
    inside && /LC_ALL=C awk / { prog = 1; next }
    prog && /^[[:space:]]*..\) \|\| return 1/ { exit }
    prog { print }
' "$SCRIPT" >"$PROG"

if [[ ! -s $PROG ]]; then
    echo "FAIL: measure_docker içindeki awk programı çıkarılamadı" >&2
    exit 1
fi

if [[ $(grep -c 'function to_bytes' "$PROG") -ne 1 ]]; then
    echo "FAIL: çıkarılan program eksik görünüyor" >&2
    exit 1
fi

pass=0
fail=0

# check <ad> <beklenen çıktı> <beklenen çıkış kodu> <fixture dosyası>
check() {
    local name=$1 expected=$2 expected_rc=$3 file=$4 got rc=0
    got=$(LC_ALL=C awk -f "$PROG" "$file") || rc=$?
    if [[ $got == "$expected" && $rc -eq "$expected_rc" ]]; then
        echo "PASS: $name" >&2
        pass=$((pass + 1))
    else
        echo "FAIL: $name (beklenen [$expected] rc=$expected_rc; alınan [$got] rc=$rc)" >&2
        fail=$((fail + 1))
    fi
}

# 1. Tipik çıktı. total 1.5GB, all 1.8GB, 7 günden eski 1GB -> 1.5e9*1e9/1.8e9
cat >"$TMP/f1.txt" <<'EOF'
Images space usage:

REPOSITORY   TAG   IMAGE ID   CREATED   SIZE   SHARED SIZE   UNIQUE SIZE   CONTAINERS

Containers space usage:

CONTAINER ID   IMAGE   COMMAND   LOCAL VOLUMES   SIZE   CREATED   STATUS   NAMES

Build cache usage: 1.5GB

CACHE ID    CACHE TYPE   SIZE     CREATED        LAST USED      USAGE   SHARED
aaaa        regular      500MB    2 weeks ago    3 days ago     0       true
bbbb        regular      1GB      3 months ago   2 months ago   0       false
cccc        regular      200MB    1 hour ago     1 hour ago     0       true
dddd        internal     100MB    3 weeks ago    3 weeks ago    1       true
EOF
check "tipik çıktı (yaş filtresi + internal dışlama)" "833333333" 0 "$TMP/f1.txt"

# 2. Build cache usage satırı yok: ölçüm yapılamaz, çıkış kodu 1, çıktı boş.
printf 'Images space usage:\n\nREPOSITORY  TAG\n' >"$TMP/f2.txt"
check "build cache satırı yok" "" 1 "$TMP/f2.txt"

# 3. Tüm girdiler 7 günden eski: tahmin toplamın tamamı.
cat >"$TMP/f3.txt" <<'EOF'
Build cache usage: 2GB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     2 weeks ago   2 weeks ago   0       true
x2         regular      1GB     1 month ago   1 month ago   0       true
EOF
check "tüm girdiler eski" "2000000000" 0 "$TMP/f3.txt"

# 4. Ondalık virgüllü biçim: 1,5GB = 1.5e9 (eskiden 1 bayt okunuyordu).
cat >"$TMP/f4.txt" <<'EOF'
Build cache usage: 1,5GB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     2 weeks ago   2 weeks ago   0       true
EOF
check "ondalık virgüllü boyut" "1500000000" 0 "$TMP/f4.txt"

# 5. Bilinmeyen birim: uydurma değer yerine ölçüm başarısız sayılır.
cat >"$TMP/f5.txt" <<'EOF'
Build cache usage: 1.5XB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     2 weeks ago   2 weeks ago   0       true
EOF
check "bilinmeyen birim" "" 1 "$TMP/f5.txt"

# 6. Sadece yeni girdiler: eskime payı sıfır.
cat >"$TMP/f6.txt" <<'EOF'
Build cache usage: 2GB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     1 hour ago    1 hour ago    0       true
x2         regular      1GB     About a minute ago   About a minute ago   0   true
EOF
check "yeni girdiler (pay sıfır)" "0" 0 "$TMP/f6.txt"

echo "PASS: $pass, FAIL: $fail" >&2

if (( fail > 0 )); then
    exit 1
fi

echo "PASS: docker ölçümü fixture'ları doğrulandı" >&2
exit 0
