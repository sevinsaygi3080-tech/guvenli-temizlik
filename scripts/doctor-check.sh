#!/usr/bin/env bash
# doctor/--dogrula sağlık denetimi için hedefli fixture testi (çevrimdışı).
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/gt-doctor.XXXXXX")
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

export HOME="$tmp/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state"
export TMPDIR="$tmp/tmp"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$TMPDIR"

# 1) Yinelenen config anahtarı
cat >"$XDG_CONFIG_HOME/guvenli-temizlik.conf" <<'CFG'
MIN_FILE_BYTES=10485760
DURUM_MAX_BYTES=100
MIN_FILE_BYTES=2048
CFG

# 2) Stale kilit (olmayan PID)
lock="$TMPDIR/guvenli-temizlik-$(id -u).lock"
printf '%s\n' 999999 >"$lock"

# 3) Bozuk systemd user birim yolu (ExecStart olmayan program)
mkdir -p "$XDG_CONFIG_HOME/systemd/user"
cat >"$XDG_CONFIG_HOME/systemd/user/guvenli-temizlik-kesif.service" <<'UNIT'
[Service]
ExecStart=/kesinlikle/yok/guvenli-temizlik --kesif
UNIT

# 4) Büyük durum dosyası (eşik DURUM_MAX_BYTES=100)
mkdir -p "$XDG_STATE_HOME/guvenli-temizlik"
dd if=/dev/zero of="$XDG_STATE_HOME/guvenli-temizlik/buyuk-durum.bin" bs=256 count=1 status=none

# 5) Plan HOME uyuşmazlığı + yetimsiz işlem günlüğü
mkdir -p "$XDG_STATE_HOME/guvenli-temizlik-ui"
cat >"$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv" <<'PLAN'
# home: /baska/home
# durum: beklemede
big	0	0	/home/elma/Downloads/eski.iso
PLAN
cat >"$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv.islem.tsv" <<'J'
# islem-gunlugu 1
# durum suruyor
J

# 6) Okunamayan log dosyası (izin kaldırılabilir ortamda)
mkdir -p "$XDG_STATE_HOME/guvenli-temizlik"
printf 'log\n' >"$XDG_STATE_HOME/guvenli-temizlik/temizlik.log"
chmod 000 "$XDG_STATE_HOME/guvenli-temizlik/temizlik.log" || true

out="$tmp/doctor.out"
# --dogrula çıkış kodu 0 olmalı (uyarılar çıkış kodunu değiştirmez)
bash "$root/guvenli-temizlik.sh" --dogrula >"$out" 2>&1 || {
    echo "doctor çıktısı:" >&2
    cat "$out" >&2
    echo "BEKLENMEDİ: --dogrula sıfır olmayan çıkış döndürdü" >&2
    exit 1
}

# Bazı sandboxes chmod 000 dosyayı yine okuyabilir; okunamazlık beklenen
# uyarıyı üretmediyse testi bu koşul için atla yerine yalnızca diğerlerini doğrula.
expect() {
    local needle=$1
    if ! LC_ALL=C grep -Fq "$needle" "$out"; then
        echo "BEKLENEN BULUNAMADI: $needle" >&2
        echo "--- doctor çıktısı ---" >&2
        cat "$out" >&2
        exit 1
    fi
}
expect_not() {
    local needle=$1
    if LC_ALL=C grep -Fq "$needle" "$out"; then
        echo "BEKLENMEYEN BULUNDU: $needle" >&2
        echo "--- doctor çıktısı ---" >&2
        cat "$out" >&2
        exit 1
    fi
}

expect "[UYARI] Yapılandırmada yinelenen anahtar:"
expect "MIN_FILE_BYTES"
expect "[UYARI] Stale kilit dosyası: sahibi PID 999999 artık yok"
expect "[UYARI] Birim yolu kırık: guvenli-temizlik-kesif.service"
expect "[UYARI] Büyük durum dosyası:"
expect "buyuk-durum.bin"
# Durum tüketimi dökümü (madde 5): bütçe satırının hemen altında, en büyük
# 5 dosya + 'neyi budarsam yer açılır' ipucu.
expect "Durum tüketimi (en büyük 5 dosya; çöp hariç):"
expect "buyuk-durum.bin"
expect "[UYARI] Bekleyen plan başka HOME'a ait görünüyor:"
expect "[UYARI] Plan işlem günlüğü yarım kalmış (kesinti):"
expect "[OK] Bağımlılık: du"
expect "[OK] Bağımlılık: find"
expect "[OK] Bağımlılık: awk"

# Okunamayan log dosyası: izin gerçekten engellendiyse uyarı beklenir.
if [[ ! -r "$XDG_STATE_HOME/guvenli-temizlik/temizlik.log" ]]; then
    expect "[UYARI] Log dosyası okunamıyor:"
fi

# İkinci fixture: yetimsiz plan işlem günlüğü (plan.tsv yok)
rm -f "$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv"
out2="$tmp/doctor2.out"
bash "$root/guvenli-temizlik.sh" --dogrula >"$out2" 2>&1 || true
expect_out2() {
    local needle=$1
    if ! LC_ALL=C grep -Fq "$needle" "$out2"; then
        echo "BEKLENEN BULUNAMADI (out2): $needle" >&2
        cat "$out2" >&2
        exit 1
    fi
}
expect_out2 "[UYARI] Yetimsiz plan işlem günlüğü var (plan.tsv yok):"

# Üçüncü fixture: bozuk/yinelenensiz ama okunamayan config
chmod 000 "$XDG_CONFIG_HOME/guvenli-temizlik.conf" || true
out3="$tmp/doctor3.out"
bash "$root/guvenli-temizlik.sh" --dogrula >"$out3" 2>&1 || true
if [[ ! -r "$XDG_CONFIG_HOME/guvenli-temizlik.conf" ]]; then
    if ! LC_ALL=C grep -Fq "[UYARI] Yapılandırma dosyası okunamıyor:" "$out3"; then
        echo "BEKLENEN BULUNAMADI (out3): okunamayan config uyarısı" >&2
        cat "$out3" >&2
        exit 1
    fi
fi

echo "doctor-check: ok"
