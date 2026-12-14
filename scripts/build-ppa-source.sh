#!/usr/bin/env bash
# Launchpad PPA için imzalanmamış kaynak paketi hazırlar.
#
# Kullanım:
#   scripts/build-ppa-source.sh <sürüm X.Y.Z> <seri> <çıktı-dizini>
# Ortam:
#   GT_PPA_MAINTAINER="Ad Soyad <eposta@ornek>"  (zorunlu; Launchpad
#                                             kimliğinizle eşleşmeli)
#   GT_PPA_REV=1                                (~ppaN eki, varsayılan 1)
#   GT_PPA_UI_BIN_AMD64=/yol/guvenli-temizlik-ui
#   GT_PPA_UI_BIN_ARM64=/yol/guvenli-temizlik-ui-arm64
#   GT_PPA_BUILD_BINARY=1 ise kaynak yerine ikili .deb de derler
#                                             (yerel doğrulama için)
#   GT_PPA_KEEP_STAGE=/yol ise hazırlanan kaynak ağacını oraya kopyalar
#
# Arayüz ikilisi verilmezse depodaki yerel derleme
# (guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui) ana makine
# mimarisiyle eşleşiyorsa kullanılır.
#
# Bu betik İMZALAMAZ ve YÜKLEMEZ. İmza + dput adımları packaging/README.md
# içindedir; Launchpad hesabı ve OpenPGP anahtarı sürdürücüdedir.
set -Eeuo pipefail

version=${1:?sürüm gerekli (X.Y.Z)}
series=${2:?Ubuntu serisi gerekli (ör. noble)}
outdir=${3:?çıktı dizini gerekli}
version=${version#v}
ppa_rev=${GT_PPA_REV:-1}
maintainer=${GT_PPA_MAINTAINER:-}

root="$(cd "$(dirname "$0")/.." && pwd)"

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
    echo "geçersiz sürüm: $version (X.Y.Z biçimi gerekli)" >&2
    exit 1
}
[[ $series =~ ^[A-Za-z]+$ ]] || {
    echo "geçersiz seri: $series" >&2
    exit 1
}
[[ $ppa_rev =~ ^[0-9]+$ ]] || { echo "geçersiz GT_PPA_REV: $ppa_rev" >&2; exit 1; }
if [[ -z $maintainer ]]; then
    maintainer="$(git -C "$root" config user.name 2>/dev/null || true)"
    email="$(git -C "$root" config user.email 2>/dev/null || true)"
    if [[ -n $maintainer && -n $email ]]; then
        maintainer="$maintainer <$email>"
    fi
fi
[[ $maintainer == *" <"*@*">" ]] || {
    echo "GT_PPA_MAINTAINER gerekli: \"Ad Soyad <eposta@ornek>\"" >&2
    exit 1
}
command -v dpkg-buildpackage >/dev/null 2>&1 || {
    echo "dpkg-buildpackage bulunamadı: apt install build-essential debhelper" >&2
    exit 1
}
command -v dh >/dev/null 2>&1 || {
    echo "debhelper (dh) bulunamadı: apt install debhelper" >&2
    exit 1
}

case "$outdir" in
    /*) out_abs=$outdir ;;
    *) out_abs=$PWD/$outdir ;;
esac
mkdir -p "$out_abs"

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
stage="$work/guvenli-temizlik"
mkdir -p "$stage"

# Kaynak ağacı: derleme çıktıları ve ön yüz bağımlılıkları hariç.
tar --exclude='./.git' \
    --exclude='./guvenli-temizlik-ui/build/bin' \
    --exclude='./guvenli-temizlik-ui/frontend/node_modules' \
    --exclude='./guvenli-temizlik-ui/frontend/dist' \
    --exclude='./__pycache__' \
    --exclude='./.pytest_cache' \
    --exclude='./.freebuff' \
    --exclude='./.kilo' \
    --exclude='*.deb' --exclude='*.rpm' --exclude='*.changes' \
    --exclude='*.dsc' --exclude='*.tar.xz' --exclude='*.buildinfo' \
    -cf - -C "$root" . | tar -xf - -C "$stage"

# debian/ katmanı.
rm -rf -- "$stage/debian"
cp -a "$root/packaging/ppa/debian" "$stage/debian"
maintainer_esc=$(printf '%s' "$maintainer" | sed 's/[&|\\]/\\&/g')
sed -i "s/__GT_MAINTAINER__/$maintainer_esc/" "$stage/debian/control"
cat >"$stage/debian/changelog" <<EOF
guvenli-temizlik ($version~ppa$ppa_rev) $series; urgency=medium

  * İlk PPA paketi: betik, Python yardımcıları, systemd kullanıcı
    birimleri, masaüstü başlatıcısı, simge, man sayfası ve belge olarak
    sudoers profilleri (bkz. packaging/README.md).

 -- $maintainer  $(date -Ru)
EOF

# Önceden derlenmiş arayüz ikilileri.
mkdir -p "$stage/packaging/ppa/bin"
copy_ui() {
    local src=$1 arch=$2
    [[ -n $src ]] || return 0
    [[ -f $src ]] || { echo "UI ikilisi bulunamadı: $src" >&2; exit 1; }
    install -m 0755 "$src" "$stage/packaging/ppa/bin/guvenli-temizlik-ui-$arch"
    echo "  UI eklendi ($arch): $src"
}
copy_ui "${GT_PPA_UI_BIN_AMD64:-}" amd64
copy_ui "${GT_PPA_UI_BIN_ARM64:-}" arm64
if [[ ! -e $stage/packaging/ppa/bin/guvenli-temizlik-ui-amd64 \
   && ! -e $stage/packaging/ppa/bin/guvenli-temizlik-ui-arm64 ]]; then
    local_bin="$root/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui"
    if [[ -f $local_bin ]]; then
        host_arch="$(dpkg-architecture -qDEB_HOST_ARCH 2>/dev/null || echo amd64)"
        copy_ui "$local_bin" "$host_arch"
    fi
fi
shopt -s nullglob
ui_bins=("$stage"/packaging/ppa/bin/guvenli-temizlik-ui-*)
(( ${#ui_bins[@]} > 0 )) || {
    echo "Hiç arayüz ikilisi yok. GT_PPA_UI_BIN_AMD64/ARM64 verin ya da önce UI derleyin." >&2
    exit 1
}

if [[ -n ${GT_PPA_KEEP_STAGE:-} ]]; then
    mkdir -p "$GT_PPA_KEEP_STAGE"
    cp -a "$stage/." "$GT_PPA_KEEP_STAGE/"
fi

pkg_version="$version~ppa$ppa_rev"
if [[ ${GT_PPA_BUILD_BINARY:-0} == 1 ]]; then
    mode_args=(-b -us -uc -d)
else
    mode_args=(-S -us -uc -d)
fi
(cd "$stage" && dpkg-buildpackage "${mode_args[@]}")

shopt -s nullglob
copied=0
for pat in "guvenli-temizlik_${pkg_version}_source.changes" \
           "guvenli-temizlik_${pkg_version}.dsc" \
           "guvenli-temizlik_${pkg_version}.tar.xz" \
           "guvenli-temizlik_${pkg_version}.buildinfo" \
           "guvenli-temizlik_${pkg_version}_source.buildinfo" \
           "guvenli-temizlik_${pkg_version}_*.deb" \
           "guvenli-temizlik_${pkg_version}_*.changes"; do
    # shellcheck disable=SC2086
    for f in $work/$pat "$work"/guvenli-temizlik_${pkg_version}*.changes; do
        [[ -e $f ]] || continue
        cp -f -- "$f" "$out_abs/"
        copied=$((copied + 1))
    done
done
(( copied > 0 )) || { echo "çıktı paketi bulunamadı" >&2; ls -la "$work" >&2; exit 1; }
echo "Hazır (imzasız): $out_abs"
ls -la "$out_abs"
