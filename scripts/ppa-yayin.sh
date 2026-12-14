#!/usr/bin/env bash
# Launchpad PPA kaynak paketini hazırlar; imza/yükleme açıkça istenmezse
# yapılmaz (Madde 11 otomasyonu: sürüm denetimi + derleme + komut özeti).
#
# Kullanım:
#   scripts/ppa-yayin.sh hazirla [--seri noble] [--cikti DIR]
#   scripts/ppa-yayin.sh imzala --changes DOSYA --ppa KIMLIK
#
# Ortam: GT_PPA_MAINTAINER (hazirla için zorunlu; bkz. build-ppa-source.sh).
# imzala yalnızca debsign/dput kuruluysa çalışır; anahtarlar sürdürücüdedir.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
script_version=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$root/guvenli-temizlik.sh" | head -n 1)
[[ -n $script_version ]] || { echo "sürüm okunamadı: guvenli-temizlik.sh" >&2; exit 1; }

eylem=${1:-hazirla}
case $eylem in
    hazirla)
        shift || true
        seri=noble cikti="${TMPDIR:-/tmp}/guvenli-temizlik-ppa-cikti"
        while [[ $# -gt 0 ]]; do
            case $1 in
                --seri) seri=$2; shift 2 ;;
                --cikti) cikti=$2; shift 2 ;;
                *) echo "bilinmeyen seçenek: $1" >&2; exit 2 ;;
            esac
        done
        mkdir -p -- "$cikti"
        bash "$root/scripts/build-ppa-source.sh" "$script_version" "$seri" "$cikti"
        degisiklik=$(compgen -G "$cikti/"*"_source.changes" | head -n 1 || true)
        [[ -n $degisiklik ]] || { echo "kaynak paketi (.changes) üretilemedi" >&2; exit 1; }
        echo "PPA kaynak paketi hazır: $degisiklik"
        echo "Sıradaki adımlar (Launchpad kimliği + OpenPGP anahtarı sizde):"
        echo "  scripts/ppa-yayin.sh imzala --changes $degisiklik --ppa <launchpad-kimligi>"
        ;;
    imzala)
        shift || true
        degisiklik="" ppa=""
        while [[ $# -gt 0 ]]; do
            case $1 in
                --changes) degisiklik=$2; shift 2 ;;
                --ppa) ppa=$2; shift 2 ;;
                *) echo "bilinmeyen seçenek: $1" >&2; exit 2 ;;
            esac
        done
        [[ -n $degisiklik && -r $degisiklik ]] || {
            echo "--changes ile var olan bir .changes dosyası gerekli" >&2; exit 1; }
        [[ -n $ppa ]] || { echo "--ppa <launchpad-kimligi> gerekli" >&2; exit 1; }
        for arac in debsign dput; do
            command -v "$arac" >/dev/null 2>&1 || {
                echo "$arac bulunamadı (apt install devscripts dput)" >&2; exit 1; }
        done
        # Sürüm denetimi: imzalayacak paketin sürümü betikle aynı olmalı.
        grep -Fq "${script_version}~ppa" "$degisiklik" || {
            echo "uyumsuzluk: .changes sürümü betik sürümüyle ($script_version) eşleşmiyor" >&2; exit 1; }
        debsign "$degisiklik"
        dput "ppa:$ppa/guvenli-temizlik" "$degisiklik"
        echo "PPA'ya yüklendi: ppa:$ppa/guvenli-temizlik"
        ;;
    *)
        echo "kullanım: ppa-yayin.sh hazirla [--seri S] [--cikti DIR] | imzala --changes DOSYA --ppa KIMLIK" >&2
        exit 2
        ;;
esac
