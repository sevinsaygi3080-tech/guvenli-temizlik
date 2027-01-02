#!/usr/bin/env bash
# Fedora/RPM paketi derler (bkz. .github/workflows/release.yml).
# Kullanım: build-rpm.sh <sürüm X.Y.Z> <çıktı.rpm>
# Ortam:
#   GT_RPM_UI_BIN  Önceden derlenmiş arayüz ikilisi yolu; verilirse
#                  kaynak derleme yerine bu ikili paketlenir (hızlı CI).
#   GT_RPM_KEEP_TMP=1  Geçici derleme ağacını silme (hata ayıklama).
#
# Varsayılan yol kaynak tarball'ı oluşturup spec'in %build adımında
# ön yüzü derler (npm + Go). Fedora konteynerinde şu paketler gerekir:
#   dnf install -y rpm-build golang nodejs npm gcc glibc-devel \
#     pkgconf-pkg-config webkit2gtk4.1-devel gtk3-devel libsoup3-devel \
#     systemd-rpm-macros desktop-file-utils
set -Eeuo pipefail

version=${1:?sürüm gerekli (X.Y.Z)}
out=${2:?çıktı .rpm gerekli}
version=${version#v}

root="$(cd "$(dirname "$0")/.." && pwd)"

# Tekrarlanabilir derleme: damgalar kaynak sürümün commit zamanına kilitlenir
# (dışarıdan SOURCE_DATE_EPOCH verilirse o öncelikli; .git yoksa sabit yedek).
if [[ -z ${SOURCE_DATE_EPOCH:-} ]]; then
    SOURCE_DATE_EPOCH=$(git -C "$root" log -1 --format=%ct 2>/dev/null || echo 1704067200)
    export SOURCE_DATE_EPOCH
fi

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
    echo "geçersiz sürüm: $version (X.Y.Z biçimi gerekli)" >&2
    exit 1
}
command -v rpmbuild >/dev/null 2>&1 || {
    echo "rpmbuild bulunamadı. Fedora: dnf install rpm-build; Debian/Ubuntu: apt install rpm" >&2
    exit 1
}
command -v tar >/dev/null 2>&1 || { echo "tar bulunamadı" >&2; exit 1; }

ui_bin=${GT_RPM_UI_BIN:-}
if [[ -n $ui_bin ]]; then
    [[ -f $ui_bin ]] || { echo "GT_RPM_UI_BIN bulunamadı: $ui_bin" >&2; exit 1; }
    ui_bin_abs="$(cd "$(dirname "$ui_bin")" && pwd)/$(basename "$ui_bin")"
else
    ui_bin_abs=""
fi

# Çıktı yolu görece olabilir; çalışma dizini değişmeden önce mutlaklaştır.
case "$out" in
    /*) out_abs=$out ;;
    *) out_abs=$PWD/$out ;;
esac
mkdir -p "$(dirname "$out_abs")"

work="$(mktemp -d)"
cleanup() {
    if [[ ${GT_RPM_KEEP_TMP:-0} != 1 ]]; then
        rm -rf -- "$work"
    else
        echo "Geçici derleme ağacı korundu: $work" >&2
    fi
}
trap cleanup EXIT

src_root="$work/srcroot"
stage="$src_root/guvenli-temizlik-$version"
mkdir -p "$stage" "$work/SOURCES" "$work/SPECS" "$work/RPMS" "$work/SRPMS"

# Kaynak ağacı: yalnız paket içeriği için gerekenler (node_modules/dist/
# derleme çıktıları hariç). UI kaynak ağacı tar ile aktarılır; appicon.png
# (build/appicon.png) korunur, yalnız build/bin dışarıda bırakılır.
for f in guvenli-temizlik.sh install.sh guvenli-temizlik-safe-delete.py \
         guvenli-temizlik-envanter.py README.md README.en.md SECURITY.md THREAT_MODEL.md LICENSE \
         release-signing.pub \
         config-schema.tsv; do
    install -m 0644 "$root/$f" "$stage/$f"
done
mkdir -p "$stage/systemd" "$stage/packaging/fedora" "$stage/packaging/prebuilt" \
    "$stage/man" "$stage/scripts" "$stage/completions"
cp -a "$root/systemd/." "$stage/systemd/"
install -m 0644 "$root/completions/guvenli-temizlik.bash" "$stage/completions/"
install -m 0644 "$root/completions/_guvenli-temizlik" "$stage/completions/"
install -m 0644 "$root/packaging/guvenli-temizlik.desktop" "$stage/packaging/"
install -m 0644 "$root/packaging/fedora/guvenli-temizlik.spec" "$stage/packaging/fedora/"
install -m 0644 "$root/man/guvenli-temizlik.1" "$stage/man/"
for f in sudoers-kur.sh gercek-duman.sh kaldir.sh; do
    install -m 0755 "$root/scripts/$f" "$stage/scripts/$f"
done
tar --exclude='guvenli-temizlik-ui/build/bin' \
    --exclude='guvenli-temizlik-ui/frontend/node_modules' \
    --exclude='guvenli-temizlik-ui/frontend/dist' \
    -cf - -C "$root" guvenli-temizlik-ui | tar -xf - -C "$stage"

build_args=(--define "_topdir $work/rpmbuild" --define "_rpmdir $work/RPMS" \
    --define "_srcrpmdir $work/SRPMS" --define "_sourcedir $work/SOURCES" \
    --define "_specdir $work/SPECS" --define "gt_version $version")
if [[ -n $ui_bin_abs ]]; then
    install -m 0755 "$ui_bin_abs" "$stage/packaging/prebuilt/guvenli-temizlik-ui"
    build_args+=(--with prebuilt_ui)
fi

tar --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner \
    -cf - -C "$src_root" "guvenli-temizlik-$version" | gzip -n > "$work/SOURCES/guvenli-temizlik-$version.tar.gz"
cp "$root/packaging/fedora/guvenli-temizlik.spec" "$work/SPECS/"

rpmbuild -bb "${build_args[@]}" "$work/SPECS/guvenli-temizlik.spec"

rpm_path=""
count=0
while IFS= read -r -d '' candidate; do
    rpm_path=$candidate
    count=$((count + 1))
done < <(find "$work/RPMS" -type f -name "guvenli-temizlik-$version-*.rpm" -print0 2>/dev/null)
[[ $count -eq 1 && -n $rpm_path ]] || {
    echo "beklenen tek RPM üretilemedi ($count aday)" >&2
    find "$work" -name '*.rpm' -print >&2
    exit 1
}
cp -f -- "$rpm_path" "$out_abs"
echo "Oluşturuldu: $out_abs"
if command -v rpm >/dev/null 2>&1; then
    rpm -qpi "$out_abs" | sed -n '1,20p'
fi
