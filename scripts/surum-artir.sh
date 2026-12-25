#!/usr/bin/env bash
# Tek komutla sürüm artırma (Madde 8): SCRIPT_VERSION, AUR pkgver, Fedora
# spec %changelog başı ve packaging/README örnek sürümleri senkronlanır;
# sonunda packaging-test'in sürüm denetimi koşulur ve tutarsızlık olursa
# dosyalar geri alınır. Commit/tag/push yapmaz; sonraki adımları basar.
#
# Kullanım:
#   scripts/surum-artir.sh <X.Y.Z|patch|minor|major> [--not METIN]... [--dry-run]
#
# Örnek:
#   scripts/surum-artir.sh patch --not "Yeni sinyal: paket izi"
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

usage() {
    echo "Kullanım: $0 <X.Y.Z|patch|minor|major> [--not METIN]... [--dry-run]" >&2
    exit 2
}

hedef="" dry=0
declare -a notlar=()
while [[ $# -gt 0 ]]; do
    case $1 in
        patch|minor|major) [[ -z $hedef ]] || usage; hedef=$1; shift ;;
        --not)
            [[ $# -ge 2 ]] || usage
            case $2 in *$'\n'*) echo "--not tek satır olmalı" >&2; exit 2 ;; esac
            notlar+=("$2"); shift 2 ;;
        --dry-run) dry=1; shift ;;
        [0-9]*.[0-9]*.[0-9]*)
            [[ -z $hedef ]] || usage
            [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "geçersiz sürüm: $1" >&2; exit 2; }
            hedef=$1; shift ;;
        *) usage ;;
    esac
done
[[ -n $hedef ]] || usage

mevcut=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' guvenli-temizlik.sh | head -n 1)
[[ $mevcut =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "SCRIPT_VERSION okunamadı: ${mevcut:-boş}" >&2; exit 1; }

# Sürüm bileşenleri.
IFS=. read -r Mx mn pt <<<"$mevcut"
case $hedef in
    patch) yeni="$Mx.$mn.$((pt + 1))" ;;
    minor) yeni="$Mx.$((mn + 1)).0" ;;
    major) yeni="$((Mx + 1)).0.0" ;;
    *) yeni=$hedef ;;
esac

# Yeni sürüm eskiden büyük olmalı (noktasal sayısal karşılaştırma).
yeni_bigger=0
IFS=. read -r Nx nn nt <<<"$yeni"
if (( Nx > Mx )) || { (( Nx == Mx && nn > mn )); } || { (( Nx == Mx && nn == mn && nt > pt )); }; then
    yeni_bigger=1
fi
if (( yeni_bigger == 0 )); then
    echo "Yeni sürüm ($yeni) mevcuttan ($mevcut) büyük değil; işlem yapılmadı" >&2
    exit 1
fi

# Sapma bekçisi: kaynaklar senkron değilse sessizce "düzeltme" yapma.
spec_head=$(sed -n 's/^\* .* - \([0-9][0-9.]*\)-1$/\1/p' packaging/fedora/guvenli-temizlik.spec | head -n 1)
[[ $spec_head == "$mevcut" ]] || {
    echo "Sapma: spec changelog başı ($spec_head) != SCRIPT_VERSION ($mevcut); önce senkronu düzelt" >&2
    exit 1
}
pkgver_now=$(sed -n 's/^pkgver=\([^ ]*\).*/\1/p' packaging/aur/PKGBUILD | head -n 1)
[[ $pkgver_now == "$mevcut" ]] || {
    echo "Sapma: PKGBUILD pkgver ($pkgver_now) != SCRIPT_VERSION ($mevcut); önce senkronu düzelt" >&2
    exit 1
}

tarih=$(LC_ALL=C date '+%a %b %e %Y')
# %e tek haneli günde başa boşluk bırakır; çift boşlukları teke indir.
tarih=$(printf '%s' "$tarih" | tr -s ' ')
sahip="Güvenli Temizlik Maintainers <maintainers@example.invalid>"

echo "Sürüm: $mevcut -> $yeni (dry-run=$dry)"
printf '  guvenli-temizlik.sh            SCRIPT_VERSION\n'
printf '  packaging/aur/PKGBUILD         pkgver (+pkgrel=1)\n'
printf '  packaging/fedora/*.spec        gt_version örneği + %%changelog başı (%s)\n' "$tarih"
printf '  packaging/README.md            örnek sürümler\n'
if (( dry )); then
    echo "Kuru koşu: hiçbir dosya değiştirilmedi."
    exit 0
fi

# Geri alma kopyaları: doğrulama başarısız olursa özgün hâle dönülür.
yedek=$(mktemp -d)
trap 'rm -rf "$yedek"' EXIT
for f in guvenli-temizlik.sh packaging/aur/PKGBUILD packaging/fedora/guvenli-temizlik.spec packaging/README.md; do
    cp -- "$f" "$yedek/$(echo "$f" | tr / _)" || { echo "yedek alınamadı: $f" >&2; exit 1; }
done
geri_al() {
    echo "Doğrulama başarısız; dosyalar geri alınıyor..." >&2
    for f in guvenli-temizlik.sh packaging/aur/PKGBUILD packaging/fedora/guvenli-temizlik.spec packaging/README.md; do
        cp -- "$yedek/$(echo "$f" | tr / _)" "$f" || true
    done
}

# 1) Betik sürümü.
sed -i "s/^SCRIPT_VERSION=\"$mevcut\"/SCRIPT_VERSION=\"$yeni\"/" guvenli-temizlik.sh
# 2) AUR: pkgver yeni sürüm, pkgrel 1'e sıfırlanır.
sed -i "s/^pkgver=$mevcut\$/pkgver=$yeni/" packaging/aur/PKGBUILD
sed -i "s/^pkgrel=.*/pkgrel=1/" packaging/aur/PKGBUILD
# 3) Spec: gt_version örnek yorumu + en başa yeni %changelog girdisi.
sed -i "s/--define \"gt_version $mevcut\"/--define \"gt_version $yeni\"/" packaging/fedora/guvenli-temizlik.spec
command -v python3 >/dev/null 2>&1 || { echo "python3 gerekli (spec %changelog girdisi için)" >&2; geri_al; exit 1; }
python3 - packaging/fedora/guvenli-temizlik.spec "$tarih" "$sahip" "$yeni" "${notlar[@]}" <<'PYEOF' \
    || { echo "spec changelog girdisi yazılamadı" >&2; geri_al; exit 1; }
import sys

path, tarih, sahip, yeni = sys.argv[1:5]
notlar = sys.argv[5:] or ["Sürüm %s." % yeni]
lines = open(path, encoding="utf-8").read().splitlines(keepends=True)
out, done = [], False
for ln in lines:
    out.append(ln)
    if not done and ln.rstrip("\n") == "%changelog":
        out.append("* %s %s - %s-1\n" % (tarih, sahip, yeni))
        for n in notlar:
            out.append("- %s\n" % n)
        done = True
if not done:
    sys.exit("%changelog bulunamadı: " + path)
open(path, "w", encoding="utf-8").writelines(out)
PYEOF
# 4) README örnek sürümleri.
sed -i "s/$mevcut/$yeni/g" packaging/README.md

# Kendini doğrula: packaging-test sürüm kapısı (tam koşu).
# GT_SURUM_ARTIR_TEST_CHILD=1: iç koşuda paketleme testindeki sürüm-artırma
# bölümü atlanır (özyinelemeyi önler; bkz. packaging-test.sh).
dog_log=$(mktemp)
if ! GT_SURUM_ARTIR_TEST_CHILD=1 bash scripts/packaging-test.sh >"$dog_log" 2>&1; then
    echo "packaging-test başarısız:" >&2
    tail -n 15 "$dog_log" >&2
    geri_al
    rm -f "$dog_log"
    exit 1
fi
rm -f "$dog_log"

echo "PASS: sürüm $yeni senkronlandı ve packaging-test doğruladı"
if (( ${#notlar[@]} == 0 )); then
    echo "UYARI: --not verilmedi; spec %changelog maddesi yer tutucudur, commit öncesi gerçek maddeyi yaz." >&2
fi
cat <<EOF
Sıradaki adımlar:
  git diff --stat
  git add guvenli-temizlik.sh packaging/aur/PKGBUILD packaging/fedora/guvenli-temizlik.spec packaging/README.md
  git commit -m "Release v$yeni: <özet>"
  git tag v$yeni && git push origin main v$yeni
  # AUR:  scripts/aur-yayin.sh hazirla
  # PPA:  scripts/ppa-yayin.sh hazirla
EOF
