#!/usr/bin/env bash
# .deb paketi derler (bkz. .github/workflows/release.yml).
# Kullanım: build-deb.sh <arayüz-ikilisi-yolu> <mimari: amd64|arm64> \
#                        <sürüm (v önekli olabilir)> <çıktı.deb>
# İçerik: betik + Python yardımcıları /usr/lib/guvenli-temizlik altında,
# /usr/bin altından iki sembolik bağlantı, systemd kullanıcı birimleri,
# masaüstü başlatıcısı, man sayfası ve sudoers örneği (etkin kural değil).
# Sudoers kaydı /etc/sudoers.d altına kurulmaz.
set -Eeuo pipefail

ui_bin=${1:?arayüz ikilisi yolu gerekli}
arch=${2:?mimari gerekli (amd64|arm64)}
raw_version=${3:?sürüm gerekli}
out=${4:?çıktı .deb yolu gerekli}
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
[[ $arch == amd64 || $arch == arm64 ]] || { echo "desteklenmeyen mimari: $arch" >&2; exit 1; }
[[ $version =~ ^[0-9][0-9A-Za-z.+:~-]*$ ]] || { echo "geçersiz sürüm: $raw_version" >&2; exit 1; }

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
chmod 0755 "$stage"
lib="$stage/usr/lib/guvenli-temizlik"
install -dm0755 "$lib" "$stage/DEBIAN" \
    "$stage/usr/bin" "$stage/usr/lib/systemd/user" \
    "$stage/usr/share/applications" "$stage/usr/share/doc/guvenli-temizlik" \
    "$stage/usr/share/doc/guvenli-temizlik/sudoers-profiles" \
    "$stage/usr/share/man/man1" \
    "$stage/usr/share/bash-completion/completions" \
    "$stage/usr/share/zsh/vendor-completions"

install -m0755 "$root/guvenli-temizlik.sh" "$lib/guvenli-temizlik.sh"
install -m0755 "$root/install.sh" "$lib/install.sh"
install -m0644 "$root/guvenli-temizlik-safe-delete.py" "$lib/"
install -m0644 "$root/guvenli-temizlik-envanter.py" "$lib/"
install -m0755 "$ui_bin" "$lib/guvenli-temizlik-ui"
install -m0644 "$root"/systemd/guvenli-temizlik-*.service \
    "$root"/systemd/guvenli-temizlik-*.timer "$stage/usr/lib/systemd/user/"
# Birimler kaynak ağacında %h/.local/bin yolunu kullanır; .deb düzeninde
# betik /usr/bin altında olduğundan ExecStart yollarını paket düzenine çevir.
sed -i 's|%h/.local/bin/guvenli-temizlik|/usr/bin/guvenli-temizlik|g' \
    "$stage/usr/lib/systemd/user"/*.service
install -m0644 "$root/packaging/guvenli-temizlik.desktop" \
    "$stage/usr/share/applications/"
install -m0644 "$root/README.md" "$stage/usr/share/doc/guvenli-temizlik/"
install -m0644 "$root/LICENSE" "$stage/usr/share/doc/guvenli-temizlik/"
install -m0644 "$root/release-signing.pub" "$stage/usr/share/doc/guvenli-temizlik/"
# Man sayfası Debian politikası gereği sıkıştırılmış kurulur; -n damga
# (tarih/dosya adı) eklemez, böylece tekrarlanan derlemeler aynı içeriği verir.
install -m0644 "$root/man/guvenli-temizlik.1" "$stage/usr/share/man/man1/"
install -m0644 "$root/completions/guvenli-temizlik.bash" \
    "$stage/usr/share/bash-completion/completions/guvenli-temizlik"
install -m0644 "$root/completions/_guvenli-temizlik" \
    "$stage/usr/share/zsh/vendor-completions/"
install -m0644 "$root/README.en.md" "$stage/usr/share/doc/guvenli-temizlik/"
gzip -9n "$stage/usr/share/man/man1/guvenli-temizlik.1"
# Örnek yalnızca belge olarak gelir; /etc/sudoers.d altına kurulmaz.
install -m0644 "$root/systemd/guvenli-temizlik.sudoers" \
    "$stage/usr/share/doc/guvenli-temizlik/guvenli-temizlik.sudoers"
# En az-yetki sudoers profilleri + kurulum betiği de belge olarak gelir;
# /etc/sudoers.d altına kurulmaz, etkinleştirme bilinçli yönetici adımıdır.
for _profil in "$root"/systemd/sudoers-profiles/*.sudoers; do
    install -m0644 "$_profil" "$stage/usr/share/doc/guvenli-temizlik/sudoers-profiles/"
done
install -m0755 "$root/scripts/sudoers-kur.sh" \
    "$stage/usr/share/doc/guvenli-temizlik/sudoers-kur.sh"
# Gerçek donanım duman kiti (Pi/gerçek masaüstünde tek komutluk doğrulama).
install -m0755 "$root/scripts/gercek-duman.sh" \
    "$stage/usr/share/doc/guvenli-temizlik/gercek-duman.sh"
# Tam kaldırma yolu (birimler/binaryler/sudoers + isteğe bağlı durum/çöp).
install -m0755 "$root/scripts/kaldir.sh" \
    "$stage/usr/share/doc/guvenli-temizlik/kaldir.sh"

ln -s ../lib/guvenli-temizlik/guvenli-temizlik.sh "$stage/usr/bin/guvenli-temizlik"
ln -s ../lib/guvenli-temizlik/guvenli-temizlik-ui "$stage/usr/bin/guvenli-temizlik-ui"

cat > "$stage/DEBIAN/control" <<EOF
Package: guvenli-temizlik
Version: $version
Section: utils
Priority: optional
Architecture: $arch
Maintainer: Güvenli Temizlik
Depends: bash, python3, libwebkit2gtk-4.1-0, libgtk-3-0
Description: Güvenli ve öngörülebilir Linux disk temizliği
 Ev dizini ve sistem önbelleklerinde güvenli temizlik; silmeden önce
 kuru çalışma/plan adımları, kalıcı envanter takibi ve zamanlanmış
 systemd görevleriyle.
EOF

# dpkg-deb sürüm farklarından bağımsız: arşiv üyesi damgalarını da kilitle.
find "$stage" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

dpkg-deb --root-owner-group --build "$stage" "$out"
echo "Oluşturuldu: $out"
