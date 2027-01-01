#!/usr/bin/env bash
# Tekrarlanabilir derleme karşılaştırması (#12): aynı kaynak iki kez,
# aralarında zaman, yol ve dosya-zamanı farkıyla derlenir; çıktılar
# byte-byte aynı olmalı. Kapsam: .deb (her zaman), kaynak arşivi
# (git archive), .rpm (rpmbuild varsa), AppImage (APPIMAGETOOL ve
# APPIMAGE_RUNTIME_FILE verilmişse). Eksik araçlar SKIP sayılır.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
cleanup() {
    rm -rf -- "$work"
    rm -f -- "$root/guvenli-temizlik-0.0.0-repro.tar.gz"
}
trap cleanup EXIT

mkdir -p "$work/out"
printf '#!/bin/sh\nexit 0\n' >"$work/fake-ui"
chmod +x "$work/fake-ui"

fail=0
compare() {
    local ad=$1 a=$2 b=$3 ha hb
    ha=$(sha256sum "$a" | awk '{print $1}')
    hb=$(sha256sum "$b" | awk '{print $1}')
    if [[ $ha == "$hb" ]]; then
        echo "PASS: $ad tekrarlanabilir ($ha)" >&2
    else
        echo "FAIL: $ad farklı derlendi (A=$ha B=$hb)" >&2
        fail=1
    fi
}

copy_src() {
    local dest=$1
    mkdir -p "$dest"
    tar --exclude='./.git' \
        --exclude='./guvenli-temizlik-ui/frontend/node_modules' \
        --exclude='./guvenli-temizlik-ui/frontend/dist' \
        --exclude='./guvenli-temizlik-ui/build/bin' \
        --exclude='*.AppImage' \
        --exclude='__pycache__' \
        -cf - -C "$root" . | tar -xf - -C "$dest"
}

copy_src "$work/a"
copy_src "$work/bb"

# --- .deb: iki farklı yoldan, arada zaman farkıyla ---
env -u SOURCE_DATE_EPOCH bash "$work/a/scripts/build-deb.sh" "$work/fake-ui" amd64 v0.0.0-repro "$work/out/a.deb" >/dev/null
sleep 2
find "$work/bb" -exec touch -d '2031-01-01' {} + 2>/dev/null || true
env -u SOURCE_DATE_EPOCH bash "$work/bb/scripts/build-deb.sh" "$work/fake-ui" amd64 v0.0.0-repro "$work/out/b.deb" >/dev/null
compare ".deb" "$work/out/a.deb" "$work/out/b.deb"

# --- Kaynak arşivi: git archive zaten commit zamanına kilitlidir ---
(
    cd "$root"
    bash scripts/package.sh 0.0.0-repro >/dev/null
    mv guvenli-temizlik-0.0.0-repro.tar.gz "$work/out/src1.tgz"
)
sleep 2
touch "$root/guvenli-temizlik.sh"
(
    cd "$root"
    bash scripts/package.sh 0.0.0-repro >/dev/null
    mv guvenli-temizlik-0.0.0-repro.tar.gz "$work/out/src2.tgz"
)
before=$fail
compare "kaynak arşivi" "$work/out/src1.tgz" "$work/out/src2.tgz"
if (( fail > before )); then
    echo "::error::kaynak arşivi üye farkı: $(diff <(tar -tzf "$work/out/src1.tgz" 2>/dev/null) <(tar -tzf "$work/out/src2.tgz" 2>/dev/null) | head -12 | tr '\n' '|' || true)" >&2
fi

# --- .rpm: rpmbuild varsa ---
if command -v rpmbuild >/dev/null 2>&1; then
    GT_RPM_UI_BIN="$work/fake-ui" bash "$work/a/scripts/build-rpm.sh" 0.0.0 "$work/out/a.rpm" >/dev/null
    sleep 2
    GT_RPM_UI_BIN="$work/fake-ui" bash "$work/bb/scripts/build-rpm.sh" 0.0.0 "$work/out/b.rpm" >/dev/null
    compare ".rpm" "$work/out/a.rpm" "$work/out/b.rpm"
else
    echo "SKIP: .rpm karşılaştırması (rpmbuild yok)" >&2
fi

# --- AppImage: araçlar env ile verilmişse ---
if [[ -n ${APPIMAGETOOL:-} && -n ${APPIMAGE_RUNTIME_FILE:-} ]]; then
    bash "$work/a/scripts/build-appimage.sh" "$work/fake-ui" x86_64 v0.0.0-repro "$work/out/a.AppImage" >/dev/null
    sleep 2
    bash "$work/bb/scripts/build-appimage.sh" "$work/fake-ui" x86_64 v0.0.0-repro "$work/out/b.AppImage" >/dev/null
    compare "AppImage" "$work/out/a.AppImage" "$work/out/b.AppImage"
else
    echo "SKIP: AppImage karşılaştırması (APPIMAGETOOL/APPIMAGE_RUNTIME_FILE yok)" >&2
fi

if (( fail > 0 )); then
    echo "FAIL: tekrarlanabilir derleme karşılaştırması" >&2
    exit 1
fi
echo "PASS: tekrarlanabilir derleme karşılaştırması" >&2
