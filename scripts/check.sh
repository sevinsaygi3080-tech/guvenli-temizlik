#!/usr/bin/env bash
# Yerel CI: .github/workflows/ci.yml'deki adımların çevrimdışı karşılığı.
# Kullanım: scripts/check.sh [--ui]   (--ui: Wails derlemesini de yapar)
# Ortam: FUZZ_N (varsayılan 2000) safe-delete fuzz tur sayısı.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

# /tmp dolu makinelerde testler sessizce kırılmasın diye kalıcı geçici dizin.
if [[ -z ${TMPDIR:-} ]]; then
    TMPDIR="$HOME/.cache/guvenli-temizlik-tmp"
    mkdir -p "$TMPDIR"
    export TMPDIR
fi

fail=0
step() {
    local name=$1
    echo
    echo "== $name =="
    shift
    if "$@"; then
        echo "-- OK: $name"
    else
        echo "-- BAŞARISIZ: $name" >&2
        fail=1
    fi
}

# Shellcheck kuruluysa çalıştır; yoksa atla (CI'da zorunludur).
if command -v shellcheck >/dev/null 2>&1; then
    step "Shellcheck" shellcheck -s bash -S warning \
        guvenli-temizlik.sh install.sh guvenli-temizlik-test.sh \
        guvenli-temizlik-docker-test.sh scripts/build-deb.sh \
        scripts/package.sh scripts/check.sh scripts/ci-deb-roundtrip.sh \
        scripts/ci-arm64-smoke.sh scripts/doctor-check.sh scripts/budget-check.sh \
        scripts/gercek-duman.sh scripts/kaldir.sh scripts/kaldir-test.sh \
        scripts/build-rpm.sh scripts/build-ppa-source.sh scripts/ci-rpm-roundtrip.sh \
        scripts/packaging-test.sh scripts/restore-drill-test.sh scripts/release-imza-kur.sh \
        scripts/aur-yayin.sh scripts/ppa-yayin.sh scripts/surum-artir.sh \
        scripts/sudoers-kur.sh scripts/check-appimage-tools.sh scripts/atspi-test.sh
    export GUVENLI_TEMIZLIK_SHELLCHECK_ZORUNLU=1
else
    echo "== Shellcheck: atlandı (kurulu değil) =="
fi

step "Betik birim testleri" bash guvenli-temizlik-test.sh
step "Docker fixture testleri" bash guvenli-temizlik-docker-test.sh
step "Doctor sağlık denetimi testleri" bash scripts/doctor-check.sh
step "Bütçe budama testleri" bash scripts/budget-check.sh
step "Kaldırma yolu testleri" bash scripts/kaldir-test.sh
step "Geri alma tatbikatı (byte-byte)" bash scripts/restore-drill-test.sh
step "Paketleme denetimi (RPM/AUR/PPA)" bash scripts/packaging-test.sh
step "SBOM üretimi (SPDX)" bash -c '
    _sbom=$(mktemp)
    python3 scripts/sbom.py -o "$_sbom"
    python3 -m json.tool "$_sbom" >/dev/null
    grep -Fq "\"name\": \"guvenli-temizlik\"" "$_sbom"
    grep -Fq "\"fileName\": \"./guvenli-temizlik.sh\"" "$_sbom"
    grep -Fq "pkg:golang/github.com/wailsapp/wails/v2@" "$_sbom"
    grep -Fq "\"licenseId\": \"OFL-1.1\"" "$_sbom"
    rm -f "$_sbom"
    echo "SBOM OK"
'
step "Erişilebilirlik (AT-SPI) odak denetimi" bash scripts/atspi-test.sh
step "Python birim testleri" bash -c '
    python3 tests/test_category_and_safety.py
    python3 tests/test_envanter.py
    python3 tests/test_sbom.py
    python3 tests/fuzz_safe_delete.py "${FUZZ_N:-2000}"
'
step "Frontend birim testleri" bash -c '
    cd guvenli-temizlik-ui/frontend
    node --test src/*.test.mjs
'
step "Frontend derlemesi (Go embed için)" bash -c '
    cd guvenli-temizlik-ui/frontend
    [[ -d node_modules ]] || npm install
    npm run build
'
step "gofmt (UI)" bash -c 'bad=$(gofmt -l guvenli-temizlik-ui/*.go); if [[ -n "$bad" ]]; then echo "$bad"; exit 1; fi'
step "Go birim testleri" bash -c 'cd guvenli-temizlik-ui && go test .'

if [[ ${1:-} == --ui ]]; then
    if command -v wails >/dev/null 2>&1; then
        step "Wails derlemesi" bash -c 'cd guvenli-temizlik-ui && wails build -tags webkit2_41'
    else
        echo "== Wails: atlandı (CLI kurulu değil; bkz. README) =="
    fi
fi

echo
if [[ $fail -ne 0 ]]; then
    echo "YEREL CI BAŞARISIZ" >&2
    exit 1
fi
echo "YEREL CI OK"
