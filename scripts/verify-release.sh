#!/usr/bin/env bash
# Yayımlanmış bir GitHub Release'i doğrular: SHA256SUMS imzası, tüm varlıkların
# özetleri ve AppImage'ın ISA notu + betik yolu. İndirdiği dosyaları çalışma
# dizininde tutar. GT_VERIFY_PROVENANCE=1 ise ayrıca her varlığın SLSA
# provenance attestation'ını gh ile doğrular (gh gerekli).
# Kullanım: verify-release.sh <vX.Y.Z> [çalışma-dizini]
set -Eeuo pipefail

tag=${1:?sürüm etiketi gerekli (vX.Y.Z)}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "geçersiz etiket: $tag" >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -n ${2:-} ]]; then
    work=$2
    mkdir -p "$work"
    cleanup=0
else
    work=$(mktemp -d)
    cleanup=1
fi
trap '[[ $cleanup == 1 ]] && rm -rf "$work"' EXIT

base="https://github.com/sevinsaygi3080-tech/guvenli-temizlik/releases/download/$tag"
cd "$work"

for f in SHA256SUMS SHA256SUMS.pub SHA256SUMS.sig; do
    curl -fsSL -o "$f" "$base/$f"
done
openssl pkeyutl -verify -pubin -inkey SHA256SUMS.pub -rawin \
    -in SHA256SUMS -sigfile SHA256SUMS.sig >/dev/null
echo "PASS: SHA256SUMS imzası doğrulandı"

while read -r _hash name; do
    [[ -n ${name:-} ]] || continue
    curl -fsSL -o "$name" "$base/$name"
done < SHA256SUMS
sha256sum -c SHA256SUMS --quiet
echo "PASS: tüm varlıkların SHA-256 özetleri tutarlı"

host_arch=$(uname -m)
for img in Guvenli_Temizlik-*.AppImage; do
    [[ -f $img ]] || continue
    chmod +x "$img"
    bash "$root/scripts/check-isa-level.sh" "$img" baseline
    if [[ $img != *-"$host_arch".AppImage ]]; then
        echo "SKIP: $img (yabancı mimari; yalnızca SHA-256 doğrulandı)"
        continue
    fi
    "./$img" --appimage-extract >/dev/null
    test -x squashfs-root/usr/lib/guvenli-temizlik/guvenli-temizlik-ui
    test -f squashfs-root/usr/lib/guvenli-temizlik/guvenli-temizlik.sh
    bash "$root/scripts/check-isa-level.sh" \
        squashfs-root/usr/lib/guvenli-temizlik/guvenli-temizlik-ui baseline
    script_path=$(./squashfs-root/AppRun --betik-yolu)
    echo "AppImage betik yolu: $script_path"
    [[ -f $script_path ]] || {
        echo "FAIL: AppImage içindeki temizlik betiği bulunamadı" >&2
        exit 1
    }
    echo "PASS: AppImage $img"
    rm -rf squashfs-root
done

if [[ ${GT_VERIFY_PROVENANCE:-0} == 1 ]]; then
    command -v gh >/dev/null 2>&1 || { echo "FAIL: GT_VERIFY_PROVENANCE=1 ama gh yok" >&2; exit 1; }
    prov_repo=${GT_PROVENANCE_REPO:-sevinsaygi3080-tech/guvenli-temizlik}
    while read -r _hash _name; do
        [[ -n ${_name:-} ]] || continue
        gh attestation verify "$_name" --repo "$prov_repo" >/dev/null \
            || { echo "FAIL: provenance doğrulanamadı: $_name" >&2; exit 1; }
    done < SHA256SUMS
    for _f in SHA256SUMS SHA256SUMS.pub SHA256SUMS.sig; do
        gh attestation verify "$_f" --repo "$prov_repo" >/dev/null \
            || { echo "FAIL: provenance doğrulanamadı: $_f" >&2; exit 1; }
    done
    echo "PASS: SLSA provenance attestation'ları doğrulandı"
fi

echo "PASS: $tag doğrulaması tamamlandı"
