#!/usr/bin/env bash
# RPM kur/kaldır turu: Fedora konteynerinde root olarak koşulur.
# Kullanım: ci-rpm-roundtrip.sh <dosya.rpm> [beklenen-mimari]
# Kurulum dnf ile yapılır, kurulu betik (--help/--version/--dogrula/
# --cop-kutusu-durum) ve paket düzeni doğrulanır, paket kaldırılır ve
# artık kalmadığı denetlenir. Xvfb varsa arayüz açılış dumanı da koşulur.
set -euo pipefail

RPM_FILE=${1:?rpm dosyası gerekli}
EXPECT_ARCH=${2:-}
case "$RPM_FILE" in
    /*) ;;
    *) RPM_FILE="$PWD/$RPM_FILE" ;;
esac

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[[ -f $RPM_FILE ]] || fail "rpm yok: $RPM_FILE"
command -v dnf >/dev/null 2>&1 || fail "dnf yok (Fedora konteynerinde koşun)"
actual_arch=$(rpm -qp --qf '%{ARCH}' "$RPM_FILE") || fail "ARCH okunamadı: $RPM_FILE"
if [[ -n $EXPECT_ARCH && $actual_arch != "$EXPECT_ARCH" ]]; then
    fail "mimari uyumsuz (beklenen: $EXPECT_ARCH, bulunan: $actual_arch)"
fi
host_arch=$(uname -m)
[[ $actual_arch == "$host_arch" ]] || fail "rpm mimarisi ($actual_arch) ana makineyle ($host_arch) uyumsuz; yanlış emülasyon?"

dnf install -y --nogpgcheck "$RPM_FILE" || fail "rpm kurulamadı: $RPM_FILE"

[[ -x /usr/lib/guvenli-temizlik/guvenli-temizlik-ui ]] || fail "UI ikilisi kurulu değil"
[[ -x /usr/lib/guvenli-temizlik/guvenli-temizlik.sh ]] || fail "betik kurulu değil"
[[ -L /usr/bin/guvenli-temizlik ]] || fail "/usr/bin/guvenli-temizlik sembolik bağlantısı yok"
[[ -L /usr/bin/guvenli-temizlik-ui ]] || fail "/usr/bin/guvenli-temizlik-ui sembolik bağlantısı yok"
[[ -f /usr/lib/systemd/user/guvenli-temizlik-kesif.service ]] || fail "kullanıcı birimi kurulu değil"
[[ -f /usr/share/applications/guvenli-temizlik.desktop ]] || fail "başlatıcı kurulu değil"
[[ -f /usr/share/pixmaps/guvenli-temizlik.png ]] || fail "simge kurulu değil"
# Konteyner dnf yapılandırması belgeleri atlayabilir (nodocs); içerik kanıtı
# paket dosya listesinden alınır.
pkg_files=$(rpm -ql guvenli-temizlik)
grep -q '^/usr/share/man/man1/guvenli-temizlik\.1' <<<"$pkg_files" || fail "man sayfası pakette yok"

if command -v file >/dev/null 2>&1; then
    desc=$(file /usr/lib/guvenli-temizlik/guvenli-temizlik-ui)
    echo "  $desc"
    case "$actual_arch" in
        x86_64) grep -q "x86-64" <<<"$desc" || fail "ikili x86_64 değil" ;;
        aarch64) grep -qi "aarch64\|ARM" <<<"$desc" || fail "ikili aarch64 değil" ;;
    esac
fi

TMPHOME=$(mktemp -d)
trap 'rm -rf "$TMPHOME"' EXIT
# Betik root olarak koşmayı reddeder; konteyner root olduğundan geçici kullanıcıyla doğrulanır.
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

# Arayüz açılış dumanı (Xvfb varsa; yoksa CI'ın emülasyon dumanı kapsar).
if command -v xvfb-run >/dev/null 2>&1; then
    set +e
    runuser -u ci -- env HOME="$TMPHOME" WEBKIT_DISABLE_COMPOSITING_MODE=1 \
        LIBGL_ALWAYS_SOFTWARE=1 timeout 30 xvfb-run -a /usr/bin/guvenli-temizlik-ui \
        >"$TMPHOME/ui-smoke.log" 2>&1
    rc=$?
    set -e
    cat "$TMPHOME/ui-smoke.log" || true
    if grep -qi panic "$TMPHOME/ui-smoke.log"; then fail "arayüz panikle düştü"; fi
    [[ $rc -eq 124 ]] || fail "arayüz erken sonlandı (rc=$rc)"
    echo "  UI dumanı geçti (30 sn ayakta)"
fi

dnf remove -y guvenli-temizlik || fail "paket kaldırılamadı"
[[ ! -e /usr/lib/guvenli-temizlik ]] || fail "kaldırma sonrası /usr/lib/guvenli-temizlik kaldı"
[[ ! -e /usr/bin/guvenli-temizlik ]] || fail "kaldırma sonrası /usr/bin/guvenli-temizlik kaldı"
[[ ! -e /usr/bin/guvenli-temizlik-ui ]] || fail "kaldırma sonrası /usr/bin/guvenli-temizlik-ui kaldı"

echo "PASS: rpm kur/kaldır turu ($actual_arch)"
