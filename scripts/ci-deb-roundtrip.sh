#!/usr/bin/env bash
# .deb kur/kaldır turu: hedef mimaride çalışır (amd64 native CI koşucusu ya
# da arm64 emülasyon konteyneri). Kullanım:
#   ci-deb-roundtrip.sh <dosya.deb> [beklenen-mimari]
# Kurulum apt ile yapılır (bağımlılıklar çözülür), kurulu betik
# (--help/--version/--dogrula/--cop-kutusu-durum) ve paket düzeni doğrulanır,
# paket kaldırılır ve artık kalmadığı denetlenir.
set -euo pipefail

DEB=${1:?deb dosyası gerekli}
EXPECT_ARCH=${2:-}
case "$DEB" in
    /*) ;;
    *) DEB="$PWD/$DEB" ;;
esac

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[[ -f $DEB ]] || fail "deb yok: $DEB"
actual_arch=$(dpkg-deb -f "$DEB" Architecture) || fail "Architecture okunamadı: $DEB"
if [[ -n $EXPECT_ARCH && $actual_arch != "$EXPECT_ARCH" ]]; then
    fail "mimari uyumsuz (beklenen: $EXPECT_ARCH, bulunan: $actual_arch)"
fi
host_arch=$(dpkg --print-architecture)
[[ $actual_arch == "$host_arch" ]] || fail "deb mimarisi ($actual_arch) ana makineyle ($host_arch) uyumsuz; yanlış emülasyon?"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends "$DEB" || fail "deb kurulamadı: $DEB"

[[ -x /usr/lib/guvenli-temizlik/guvenli-temizlik-ui ]] || fail "UI ikilisi kurulu değil"
[[ -x /usr/lib/guvenli-temizlik/guvenli-temizlik.sh ]] || fail "betik kurulu değil"
[[ -L /usr/bin/guvenli-temizlik ]] || fail "/usr/bin/guvenli-temizlik sembolik bağlantısı yok"
[[ -L /usr/bin/guvenli-temizlik-ui ]] || fail "/usr/bin/guvenli-temizlik-ui sembolik bağlantısı yok"
[[ -f /usr/share/man/man1/guvenli-temizlik.1.gz ]] || fail "man sayfası kurulu değil"

TMPHOME=$(mktemp -d)
trap 'rm -rf "$TMPHOME"' EXIT
# Betik root olarak çalışmayı reddeder (CI'da bu betik root koşar);
# kurulu betik geçici kullanıcıyla doğrulanır.
id -u ci >/dev/null 2>&1 || useradd -m ci
chown ci "$TMPHOME"
runuser -u ci -- env HOME="$TMPHOME" /usr/bin/guvenli-temizlik --help >"$TMPHOME/help.out" 2>&1 \
    || { cat "$TMPHOME/help.out" >&2; fail "--help başarısız"; }
grep -q "Kullanım:" "$TMPHOME/help.out" || fail "--help kullanım metni basmadı"
runuser -u ci -- env HOME="$TMPHOME" /usr/bin/guvenli-temizlik --version >"$TMPHOME/ver.out" 2>&1 \
    || { cat "$TMPHOME/ver.out" >&2; fail "--version başarısız"; }
grep -qE "guvenli-temizlik [0-9]" "$TMPHOME/ver.out" || fail "--version sürüm basmadı"
runuser -u ci -- env HOME="$TMPHOME" /usr/bin/guvenli-temizlik --dogrula >"$TMPHOME/dogrula.out" 2>&1 \
    || { cat "$TMPHOME/dogrula.out" >&2; fail "--dogrula başarısız"; }
grep -q "Yapılandırma doğrulama: OK" "$TMPHOME/dogrula.out" || fail "--dogrula OK demedi"
runuser -u ci -- env HOME="$TMPHOME" /usr/bin/guvenli-temizlik --cop-kutusu-durum >"$TMPHOME/durum.out" 2>&1 \
    || { cat "$TMPHOME/durum.out" >&2; fail "--cop-kutusu-durum başarısız"; }
grep -q "Bekleyen oturum sayısı: 0" "$TMPHOME/durum.out" || fail "taze HOME'da çöp kutusu boş olmalıydı"

if command -v file >/dev/null 2>&1; then
    desc=$(file /usr/lib/guvenli-temizlik/guvenli-temizlik-ui)
    echo "  $desc"
    case "$actual_arch" in
        amd64) grep -q "x86-64" <<<"$desc" || fail "ikili amd64 değil" ;;
        arm64) grep -qi "aarch64\|ARM" <<<"$desc" || fail "ikili arm64 değil" ;;
    esac
fi

apt-get remove -y -qq guvenli-temizlik || fail "paket kaldırılamadı"
[[ ! -e /usr/lib/guvenli-temizlik ]] || fail "kaldırma sonrası /usr/lib/guvenli-temizlik kaldı"
[[ ! -e /usr/bin/guvenli-temizlik ]] || fail "kaldırma sonrası /usr/bin/guvenli-temizlik kaldı"
[[ ! -e /usr/bin/guvenli-temizlik-ui ]] || fail "kaldırma sonrası /usr/bin/guvenli-temizlik-ui kaldı"

echo "PASS: deb kur/kaldır turu ($actual_arch)"
