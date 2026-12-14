#!/usr/bin/env bash
# arm64 emülasyon duman testi: QEMU altında arm64 Debian konteynerinde
# çalışır. Bağımlılıkları kurar, arm64 UI ikilisinin mimarisini doğrular,
# kurulu betiği (--help/--version/--dogrula/--cop-kutusu-durum) koşar ve arayüzü Xvfb
# altında açılış dumanından geçirir (emülasyon yavaş olduğundan süre 90 sn).
# Kullanım (konteyner içinde, depo /work olarak bağlanır):
#   ci-arm64-smoke.sh /work/bin-arm64/guvenli-temizlik-ui
set -euo pipefail

BIN=${1:?UI ikilisi yolu gerekli}
WORK=${WORK:-/work}

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends libwebkit2gtk-4.1-0 libgtk-3-0 xvfb xauth python3 file

[[ -x $BIN ]] || fail "ikili yok/çalıştırılamıyor: $BIN"
desc=$(file "$BIN")
echo "  $desc"
grep -qi "aarch64\|ARM" <<<"$desc" || fail "ikili arm64 değil (emülasyon yanlış hedefi koşuyor olabilir)"

H=$(mktemp -d)
trap 'rm -rf "$H"' EXIT
# Betik root olarak çalışmayı reddeder; konteyner root olduğundan betik
# modları geçici kullanıcıyla koşulur.
id -u ci >/dev/null 2>&1 || useradd -m ci
chown ci "$H"
runuser -u ci -- env HOME="$H" bash "$WORK/guvenli-temizlik.sh" --help >"$H/help.out" 2>&1 \
    || { cat "$H/help.out" >&2; fail "--help başarısız"; }
grep -q "Kullanım:" "$H/help.out" || fail "--help kullanım metni basmadı"
runuser -u ci -- env HOME="$H" bash "$WORK/guvenli-temizlik.sh" --version >"$H/ver.out" 2>&1 \
    || { cat "$H/ver.out" >&2; fail "--version başarısız"; }
grep -qE "guvenli-temizlik [0-9]" "$H/ver.out" || fail "--version sürüm basmadı"
runuser -u ci -- env HOME="$H" bash "$WORK/guvenli-temizlik.sh" --dogrula >"$H/dogrula.out" 2>&1 \
    || { cat "$H/dogrula.out" >&2; fail "--dogrula başarısız"; }
grep -q "Yapılandırma doğrulama: OK" "$H/dogrula.out" || fail "--dogrula OK demedi"
runuser -u ci -- env HOME="$H" bash "$WORK/guvenli-temizlik.sh" --cop-kutusu-durum >"$H/durum.out" 2>&1 \
    || { cat "$H/durum.out" >&2; fail "--cop-kutusu-durum başarısız"; }
grep -q "Bekleyen oturum sayısı: 0" "$H/durum.out" || fail "taze HOME'da çöp kutusu boş olmalıydı"

set +e
WEBKIT_DISABLE_COMPOSITING_MODE=1 LIBGL_ALWAYS_SOFTWARE=1 timeout 90 xvfb-run -a "$BIN" >"$H/ui-smoke.log" 2>&1
# (ikili root altında da açılır; duman yalnızca açılışı doğrular)
rc=$?
set -e
cat "$H/ui-smoke.log" || true
if grep -qi panic "$H/ui-smoke.log"; then
    fail "arayüz panikle düştü"
fi
[[ $rc -eq 124 ]] || fail "arayüz erken sonlandı (rc=$rc; emülasyonda açılış yavaşsa süreyi artırın)"

echo "PASS: arm64 emülasyon dumanı (--help/--version/--dogrula + durum + açılış)"
