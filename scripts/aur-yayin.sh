#!/usr/bin/env bash
# AUR paketi hazırlar ve (açıkça istenirse) AUR deposuna işler (Madde 11).
#
# Kullanım:
#   scripts/aur-yayin.sh hazirla [--cikti DIR]   varsayılan: ./aur-cikti
#   scripts/aur-yayin.sh yayinla --repo DIR [--push]
#
# hazirla: PKGBUILD'i kopyalar, sürüm senkronunu doğrular ve .SRCINFO üretir
# (makepkg varsa onunki, yoksa bilinen alanlardan üretilen eşdeğer).
# yayinla: dosyaları verilen AUR deposuna kopyalar ve commitler; ağa yalnızca
# --push ile çıkar (SSH anahtarı sürdürücüdendir, betik sormaz/göndermez).
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
script_version=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$root/guvenli-temizlik.sh" | head -n 1)
[[ -n $script_version ]] || { echo "sürüm okunamadı: guvenli-temizlik.sh" >&2; exit 1; }
pkgbuild="$root/packaging/aur/PKGBUILD"
pkgver=$(sed -n 's/^pkgver=\([^ ]*\).*/\1/p' "$pkgbuild" | head -n 1)
if [[ $pkgver != "$script_version" ]]; then
    echo "sürüm uyumsuzluğu: PKGBUILD pkgver=$pkgver, betik $script_version" >&2
    exit 1
fi

srcinfo_uret() {
    # $1: PKGBUILD yolu $2: .SRCINFO yolu. makepkg varsa onu kullanır.
    if command -v makepkg >/dev/null 2>&1; then
        (cd "$(dirname -- "$1")" && makepkg --printsrcinfo) >"$2"
        return 0
    fi
    python3 - "$1" "$2" <<'PYEOF'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
metin = open(src, encoding="utf-8").read()
alanlar = {}
for m in re.finditer(r"^(\w+)(?:=\(([^)]*)\)|=(.*))$", metin, re.M):
    ad = m.group(1)
    if m.group(3) is not None:
        deger = m.group(3).strip().strip('"').strip("'")
        alanlar[ad] = [deger]
    else:
        alanlar[ad] = re.findall(r"'([^']*)'|\"([^\"]*)\"|(\S+)", m.group(2))
        alanlar[ad] = [a or b or c for a, b, c in alanlar[ad]]
degiskenler = {"pkgname": alanlar.get("pkgname", [""])[0],
               "pkgver": alanlar.get("pkgver", [""])[0],
               "pkgrel": alanlar.get("pkgrel", [""])[0]}
def genislet(s):
    for k, v in degiskenler.items():
        s = s.replace("${%s}" % k, v).replace("$%s" % k, v)
    return s
satirlar = ["pkgbase = " + degiskenler["pkgname"]]
for ad in ("pkgdesc", "pkgver", "pkgrel", "url"):
    if ad in alanlar:
        satirlar.append("\t%s = %s" % (ad, genislet(alanlar[ad][0])))
for ad in ("arch", "license", "depends", "makedepends", "source", "sha256sums"):
    for deger in alanlar.get(ad, []):
        satirlar.append("\t%s = %s" % (ad, genislet(deger)))
satirlar.append("")
satirlar.append("pkgname = " + degiskenler["pkgname"])
open(dst, "w", encoding="utf-8").write("\n".join(satirlar) + "\n")
PYEOF
}

eylem=${1:-hazirla}
case $eylem in
    hazirla)
        shift || true
        cikti="${TMPDIR:-/tmp}/guvenli-temizlik-aur-cikti"
        while [[ $# -gt 0 ]]; do
            case $1 in
                --cikti) cikti=$2; shift 2 ;;
                *) echo "bilinmeyen seçenek: $1" >&2; exit 2 ;;
            esac
        done
        mkdir -p -- "$cikti"
        cp -- "$pkgbuild" "$cikti/PKGBUILD"
        srcinfo_uret "$cikti/PKGBUILD" "$cikti/.SRCINFO"
        grep -Fq "pkgver = $pkgver" "$cikti/.SRCINFO" || {
            echo ".SRCINFO sürümü PKGBUILD ile uyuşmuyor" >&2; exit 1; }
        echo "AUR paketi hazır (sürüm $pkgver): $cikti"
        echo "Sıradaki adımlar (ağ + SSH anahtarı sizde):"
        echo "  git clone ssh://aur@aur.archlinux.org/guvenli-temizlik.git aur-repo"
        echo "  cp $cikti/PKGBUILD $cikti/.SRCINFO aur-repo/ && cd aur-repo"
        echo "  git add PKGBUILD .SRCINFO && git commit -m 'guvenli-temizlik $pkgver-1'"
        echo "  git push"
        ;;
    yayinla)
        shift || true
        repo="" push_flag=0
        while [[ $# -gt 0 ]]; do
            case $1 in
                --repo) repo=$2; shift 2 ;;
                --push) push_flag=1; shift ;;
                *) echo "bilinmeyen seçenek: $1" >&2; exit 2 ;;
            esac
        done
        [[ -n $repo && -d $repo/.git ]] || {
            echo "--repo ile mevcut bir AUR git deposu gerekli" >&2; exit 1; }
        cp -- "$pkgbuild" "$repo/PKGBUILD"
        srcinfo_uret "$pkgbuild" "$repo/.SRCINFO"
        git -C "$repo" add PKGBUILD .SRCINFO
        if git -C "$repo" diff --cached --quiet; then
            echo "değişiklik yok (sürüm $pkgver zaten işlenmiş)"
        else
            git -C "$repo" commit -q -m "guvenli-temizlik $pkgver-1"
            echo "commitlendi: guvenli-temizlik $pkgver-1"
        fi
        if (( push_flag == 1 )); then
            git -C "$repo" push
            echo "AUR'a gönderildi."
        else
            echo "Gönderilmedi (ağa çıkmak için --push gerekir): git -C $repo push"
        fi
        ;;
    *)
        echo "kullanım: aur-yayin.sh hazirla [--cikti DIR] | yayinla --repo DIR [--push]" >&2
        exit 2
        ;;
esac
