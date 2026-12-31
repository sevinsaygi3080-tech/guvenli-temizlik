#!/usr/bin/env bash
set -Eeuo pipefail

# measure_docker() içindeki awk programı için fixture testi.
# Gerçek docker gerekmez: girdi sabit metindir, çıktı deterministiktir.
#
# Sınananlar:
#  - "Build cache usage:" satırından toplam boyut okuma ($4)
#  - önbellek tablosunda boyut ($3), USAGE ($(NF-1)) ve SHARED ($NF) sütunları
#  - toplam boyutun tamamının raporlanması (temizlik önbelleği tamamen siler)
#  - ondalık virgüllü biçim (1,5GB) ve bilinmeyen birim davranışı
#  - kullanılmayan imaj payı, --evet/--dry-run silme çağrıları, imaj envanteri
#    kaydı ve DOCKER_KORU_IMAJLAR koruması (sahte docker)
#
# Test, şu durumlarda FAIL yapar:
#  - docker çıktısının sütun yerleşimi ya da birim biçimi değişmişse
#  - toplam boyut okuması ya da çıktı biçimi (%.0f) bozulmuşsa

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

# to_bytes gövdesi artık AWK_DOCKER_TO_BYTES değişkeninde yaşıyor; çıkarılan
# programın başına gömülerek tam program yeniden kurulur.
sed -n "/^AWK_DOCKER_TO_BYTES='/,/^}'/p" "$SCRIPT" \
    | sed -e "s/^AWK_DOCKER_TO_BYTES='//" -e "s/^}'\$/}/" >"$TMP/to_bytes.awk"
if [[ ! -s $TMP/to_bytes.awk ]]; then
    echo "FAIL: AWK_DOCKER_TO_BYTES gövdesi çıkarılamadı" >&2
    exit 1
fi
{ cat "$TMP/to_bytes.awk"; cat "$PROG"; } >"$TMP/prog.full.awk"
mv "$TMP/prog.full.awk" "$PROG"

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

# 1. Tipik çıktı: başlıktaki toplam (1.5GB) aynen raporlanır.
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
check "tipik çıktı (toplam boyut)" "1500000000" 0 "$TMP/f1.txt"

# 2. Build cache usage satırı yok: ölçüm yapılamaz, çıkış kodu 1, çıktı boş.
printf 'Images space usage:\n\nREPOSITORY  TAG\n' >"$TMP/f2.txt"
check "build cache satırı yok" "" 1 "$TMP/f2.txt"

# 3. Tüm girdiler eski: tahmin yine toplamın tamamı.
cat >"$TMP/f3.txt" <<'EOF'
Build cache usage: 2GB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     2 weeks ago   2 weeks ago   0       true
x2         regular      1GB     1 month ago   1 month ago   0       true
EOF
check "tüm girdiler eski (toplam)" "2000000000" 0 "$TMP/f3.txt"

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

# 6. Sadece yeni girdiler: yaşa bakılmaksızın toplam raporlanır.
cat >"$TMP/f6.txt" <<'EOF'
Build cache usage: 2GB

CACHE ID   CACHE TYPE   SIZE    CREATED       LAST USED     USAGE   SHARED
x1         regular      1GB     1 hour ago    1 hour ago    0       true
x2         regular      1GB     About a minute ago   About a minute ago   0   true
EOF
check "yeni girdiler (toplam)" "2000000000" 0 "$TMP/f6.txt"

# --- Uçtan uca: sahte docker ile gerçek silme çağrıları -------------------
# --evet iki prune'ı da çağırmalı, --dry-run hiç çağırmamalı.
mkdir -p "$TMP/bin" "$TMP/home"
cat >"$TMP/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >>"$DOCKER_CALLS"
if [[ $* == *"df --format"* ]]; then
    echo "29.27GB (100%)"
elif [[ $* == *"system df -v"* ]]; then
    cat "$DOCKER_FIXTURE"
elif [[ $* == *"system df"* ]]; then
    printf 'TYPE          TOTAL     ACTIVE      SIZE      RECLAIMABLE\nImages        42        0         29.27GB   29.27GB (100%%)\nBuild Cache   208       0         1.417MB   1.417MB\n'
elif [[ $* == *"images -q"* ]]; then
    printf 'sha256:aaaa\nsha256:bbbb\n'
elif [[ $* == *"images --digests"* ]]; then
    printf 'REPOSITORY TAG DIGEST IMAGE ID SIZE\nornek latest sha256:d1 sha256:aaaa 100MB\nornek2 latest sha256:bbbb 200MB\n'
elif [[ $* == *"images --format"* ]]; then
    printf 'sha256:aaaa ornek latest 100MB\nsha256:bbbb ornek2 latest 200MB\n'
elif [[ $* == *"images"* ]]; then
    printf 'REPOSITORY TAG IMAGE ID SIZE\nornek latest sha256:aaaa 100MB\nornek2 latest sha256:bbbb 200MB\n'
elif [[ $* == *"ps -aq"* ]]; then
    echo "c1"
elif [[ $* == *"inspect"* ]]; then
    if [[ $* == *".Image"* ]]; then echo "sha256:aaaa"; else echo "${!#}"; fi
elif [[ $* == *"rmi"* ]]; then
    echo "Deleted: ${!#}"
elif [[ $* == *"builder prune"* ]]; then
    echo "Total reclaimed space: 1GB"
fi
STUB
chmod +x "$TMP/bin/docker"
export DOCKER_CALLS="$TMP/calls.log" DOCKER_FIXTURE="$TMP/f1.txt"

run_stub() {
    : >"$DOCKER_CALLS"
    # --evet yalnızca arayüz yolunda kabul edilir (GUVENLI_TEMIZLIK_UI=1);
    # etkileşimli terminal onayı da aynı clean_step/do_docker yolunu kullanır.
    GUVENLI_TEMIZLIK_UI=1 DOCKER_KORU_IMAJLAR="${DOCKER_KORU_IMAJLAR:-}" PATH="$TMP/bin:$PATH" HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/conf" \
        XDG_STATE_HOME="$TMP/state" TMPDIR="$TMP" \
        bash "$SCRIPT" --sadece docker "$@" >"$TMP/stub-out.txt" 2>&1
}

stub_rc=0
run_stub --evet || stub_rc=$?
if [[ $stub_rc -eq 0 ]] \
    && grep -Fq "rmi -f sha256:bbbb" "$DOCKER_CALLS" \
    && ! grep -Fq "rmi -f sha256:aaaa" "$DOCKER_CALLS" \
    && grep -Fq "builder prune -a -f" "$DOCKER_CALLS" \
    && ls "$TMP/state/guvenli-temizlik"/docker-imajlar-*.txt >/dev/null 2>&1 \
    && grep -Fq "Silinecek kullanılmayan imajlar (1):" "$TMP/stub-out.txt" \
    && grep -Fq "ornek2:latest (200MB)" "$TMP/stub-out.txt" \
    && grep -Fq "Konteynere bağlı imajlar (1) silinmez." "$TMP/stub-out.txt" \
    && grep -Fq "Build cache'in tamamı da temizlenecek" "$TMP/stub-out.txt" \
    && grep -Fq "Build cache temizleniyor (tümü)" "$TMP/stub-out.txt" \
    && grep -Fq "ornek2" "$TMP/state/guvenli-temizlik"/docker-imajlar-*.txt; then
    echo "PASS: --evet kullanılmayanı siler, konteyner imajını korur, envanter kaydeder" >&2
    pass=$((pass + 1))
else
    echo "FAIL: --evet ile prune çağrıları (rc=$stub_rc)" >&2
    cat "$DOCKER_CALLS" >&2
    fail=$((fail + 1))
fi

stub_rc=0
DOCKER_KORU_IMAJLAR='sha256:bbbb' run_stub --evet || stub_rc=$?
if [[ $stub_rc -eq 0 ]] && ! grep -Fq "rmi -f" "$DOCKER_CALLS" && grep -Fq "builder prune -a -f" "$DOCKER_CALLS"; then
    echo "PASS: DOCKER_KORU_IMAJLAR listedeki imajı korur" >&2
    pass=$((pass + 1))
else
    echo "FAIL: DOCKER_KORU_IMAJLAR koruması (rc=$stub_rc)" >&2
    cat "$DOCKER_CALLS" >&2
    fail=$((fail + 1))
fi

rm -f "$TMP/state/guvenli-temizlik"/docker-imajlar-*.txt
stub_rc=0
run_stub --dry-run || stub_rc=$?
if [[ $stub_rc -eq 0 ]] && ! grep -Eq 'rmi|prune' "$DOCKER_CALLS" && ! ls "$TMP/state/guvenli-temizlik"/docker-imajlar-*.txt >/dev/null 2>&1 \
    && grep -Fq "Silinecek kullanılmayan imajlar (1):" "$TMP/stub-out.txt" \
    && grep -Fq "ornek2:latest (200MB)" "$TMP/stub-out.txt"; then
    echo "PASS: --dry-run hiçbir prune çağırmaz, silinecekleri önizler" >&2
    pass=$((pass + 1))
else
    echo "FAIL: --dry-run prune çağrısı yaptı (rc=$stub_rc)" >&2
    cat "$DOCKER_CALLS" >&2
    fail=$((fail + 1))
fi

rm -f "$TMP/state/guvenli-temizlik"/docker-imajlar-*.txt
stub_rc=0
DOCKER_KORU_IMAJLAR='sha256:bbbb' run_stub --dry-run || stub_rc=$?
if [[ $stub_rc -eq 0 ]] \
    && grep -Fq "ornek2:latest (200MB) [korunuyor]" "$TMP/stub-out.txt" \
    && grep -Fq "Silinecek kullanılmayan imaj yok." "$TMP/stub-out.txt" \
    && ! grep -Eq 'rmi|prune' "$DOCKER_CALLS"; then
    echo "PASS: --dry-run önizlemesi korunan imajı [korunuyor] imiyle listeler" >&2
    pass=$((pass + 1))
else
    echo "FAIL: --dry-run korunan imaj önizlemesi (rc=$stub_rc)" >&2
    cat "$TMP/stub-out.txt" >&2
    fail=$((fail + 1))
fi

echo "PASS: $pass, FAIL: $fail" >&2

if (( fail > 0 )); then
    exit 1
fi

echo "PASS: docker ölçümü fixture'ları doğrulandı" >&2
exit 0
