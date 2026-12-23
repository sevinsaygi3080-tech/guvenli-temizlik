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
appdir="$stage/Güvenli_Temizlik.AppDir"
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

tool=${APPIMAGETOOL:-}
if [[ -z $tool ]]; then
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/guvenli-temizlik"
    tool="$cache/appimagetool-$arch.AppImage"
    if [[ ! -x $tool ]]; then
        mkdir -p "$cache"
        curl -fsSL -o "$tool.part" \
            "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$arch.AppImage"
        chmod +x "$tool.part"
        mv -f "$tool.part" "$tool"
    fi
fi

# --appimage-extract-and-run FUSE gerektirmez; geçici dizinde çalıştır ki
# açılan squashfs-root kaynak ağacına düşmesin.
(
    cd "$stage"
    ARCH="$arch" "$tool" --appimage-extract-and-run --no-appstream \
        "$appdir" "$out"
)
echo "Oluşturuldu: $out"
