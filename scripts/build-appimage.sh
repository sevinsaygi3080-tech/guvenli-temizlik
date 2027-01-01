#!/usr/bin/env bash
# AppImage paketi derler (bkz. .github/workflows/release.yml).
# Kullanım: build-appimage.sh <arayüz-ikilisi-yolu> <mimari: x86_64|aarch64> \
#                              <sürüm (v önekli olabilir)> <çıktı.AppImage>
# İçerik: arayüz ikilisi, temizlik betiği ve Python yardımcıları
# usr/lib/guvenli-temizlik altında; /usr/bin'den sembolik bağlantı, masaüstü
# dosyası ve simge. Arayüz betiği ikilinin yanında arar; bu yüzden ikili ve
# betik aynı dizinde durur.
set -Eeuo pipefail

ui_bin=${1:?arayüz ikilisi yolu gerekli}
arch=${2:?mimari gerekli (x86_64|aarch64)}
raw_version=${3:?sürüm gerekli}
out=${4:?çıktı AppImage yolu gerekli}
version=${raw_version#v}

root="$(cd "$(dirname "$0")/.." && pwd)"

# Tekrarlanabilir derleme: damgalar kaynak sürümün commit zamanına kilitlenir
# (dışarıdan SOURCE_DATE_EPOCH verilirse o öncelikli; .git yoksa sabit yedek).
if [[ -z ${SOURCE_DATE_EPOCH:-} ]]; then
    SOURCE_DATE_EPOCH=$(git -C "$root" log -1 --format=%ct 2>/dev/null || echo 1704067200)
    export SOURCE_DATE_EPOCH
fi
# İndirilen artefaktlar çalıştırma bitini korumaz; install -m0755 zaten
# modu ayarladığından varlık denetimi yeterli.
[[ -f $ui_bin ]] || { echo "Arayüz ikilisi bulunamadı: $ui_bin" >&2; exit 1; }
[[ $arch == x86_64 || $arch == aarch64 ]] || { echo "desteklenmeyen mimari: $arch" >&2; exit 1; }
[[ $version =~ ^[0-9][0-9A-Za-z.+:~-]*$ ]] || { echo "geçersiz sürüm: $raw_version" >&2; exit 1; }

out_dir=$(cd "$(dirname "$out")" && pwd)
out="$out_dir/$(basename "$out")"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
chmod 0755 "$stage"
appdir="$stage/Guvenli_Temizlik.AppDir"
lib="$appdir/usr/lib/guvenli-temizlik"
install -dm0755 "$lib" "$appdir/usr/bin" \
    "$appdir/usr/share/icons/hicolor/256x256/apps"

install -m0755 "$ui_bin" "$lib/guvenli-temizlik-ui"
install -m0755 "$root/guvenli-temizlik.sh" "$lib/guvenli-temizlik.sh"
install -m0644 "$root/guvenli-temizlik-safe-delete.py" "$lib/"
install -m0644 "$root/guvenli-temizlik-envanter.py" "$lib/"
ln -s ../lib/guvenli-temizlik/guvenli-temizlik-ui "$appdir/usr/bin/guvenli-temizlik-ui"

install -m0644 "$root/guvenli-temizlik-ui/build/appicon.png" \
    "$appdir/guvenli-temizlik-ui.png"
install -m0644 "$root/guvenli-temizlik-ui/build/appicon.png" \
    "$appdir/usr/share/icons/hicolor/256x256/apps/guvenli-temizlik-ui.png"
ln -s guvenli-temizlik-ui.png "$appdir/.DirIcon"
ln -s usr/bin/guvenli-temizlik-ui "$appdir/AppRun"

cat > "$appdir/guvenli-temizlik-ui.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Güvenli Temizlik
Comment=Güvenli disk temizliği
Exec=guvenli-temizlik-ui
Icon=guvenli-temizlik-ui
Terminal=false
Categories=Utility;System;
X-AppImage-Version=$version
EOF

# Sabit sürümler: continuous yerine etiketli yayın + SHA-256.
# continuous runtime ISA notu (x86-64-v2/v3) taşıyabildiği için eski
# CPU'larda "CPU ISA level is lower than required" hatası veriyordu.
# Yükseltme: appimagetool 1.9.1 / type2-runtime 20251108 release notlarını
# ve asset digest'lerini kontrol edip bu değerleri güncelleyin.
APPIMAGETOOL_VERSION=${APPIMAGETOOL_VERSION:-1.9.1}
RUNTIME_VERSION=${APPIMAGE_RUNTIME_VERSION:-20251108}

case "$arch" in
    x86_64)
        tool_sha=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
        runtime_sha=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d
        runtime_asset=runtime-x86_64
        ;;
    aarch64)
        tool_sha=f0837e7448a0c1e4e650a93bb3e85802546e60654ef287576f46c71c126a9158
        runtime_sha=00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444
        runtime_asset=runtime-aarch64
        ;;
esac

fetch_verified() {
    local url=$1 dest=$2 expect=$3
    if [[ -f $dest && $(sha256sum "$dest" | awk '{print $1}') == "$expect" ]]; then
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    curl -fsSL --retry 3 --retry-delay 2 -o "$dest.part" "$url"
    local got
    got=$(sha256sum "$dest.part" | awk '{print $1}')
    if [[ $got != "$expect" ]]; then
        echo "SHA-256 uyuşmazlığı: $url" >&2
        echo "  beklenen $expect" >&2
        echo "  alınan  $got" >&2
        rm -f "$dest.part"
        exit 1
    fi
    chmod +x "$dest.part"
    mv -f "$dest.part" "$dest"
}

cache="${XDG_CACHE_HOME:-$HOME/.cache}/guvenli-temizlik"
tool=${APPIMAGETOOL:-}
if [[ -z $tool ]]; then
    tool="$cache/appimagetool-$APPIMAGETOOL_VERSION-$arch.AppImage"
    fetch_verified \
        "https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-$arch.AppImage" \
        "$tool" "$tool_sha"
fi

runtime_file=${APPIMAGE_RUNTIME_FILE:-}
if [[ -z $runtime_file ]]; then
    runtime_file="$cache/type2-runtime-$RUNTIME_VERSION-$runtime_asset"
    fetch_verified \
        "https://github.com/AppImage/type2-runtime/releases/download/${RUNTIME_VERSION}/$runtime_asset" \
        "$runtime_file" "$runtime_sha"
fi

# Tekrarlanabilirlik: AppDir dosya zamanlarını epoch'a kilitle (install
# zaman damgalarını derleme anına ayarlar).
find "$appdir" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

# --appimage-extract-and-run FUSE gerektirmez; geçici dizinde çalıştır ki
# açılan squashfs-root kaynak ağacına düşmesin.
(
    cd "$stage"
    ARCH="$arch" "$tool" --appimage-extract-and-run --no-appstream \
        --runtime-file "$runtime_file" \
        "$appdir" "$out"
)
echo "Oluşturuldu: $out"
