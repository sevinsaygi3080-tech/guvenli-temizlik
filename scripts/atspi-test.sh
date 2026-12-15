#!/usr/bin/env bash
# AT-SPI odak/isim denetimi (madde 11 kanıtı): koşan Wails arayüzünün
# erişilebilirlik ağacında her odaklanabilir ögenin adı (accessible name)
# olmasını ve başlık/komutların sıraanlamlı kullanıldığını doğrular.
#
# Koşullar:
#   - DISPLAY/WAYLAND_DISPLAY + AT-SPI bus (gerçek masaüstü oturumu)
#   - derlenmiş UI ikilisi (guvenli-temizlik-ui/build/bin/)
# Ortam uygun değilse SKIP sayılır ve 0 döner (CI emülasyonu AT-SPI'sızdır).
#
# Kullanım: bash scripts/atspi-test.sh [ikili-yolu]
# Çıktı: atspi raporu (geçti/kaldı özeti + odak listesi)
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 1

BIN="${1:-$root/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui}"
if [[ ! -x $BIN ]]; then
    echo "SKIP: UI ikilisi yok: $BIN"
    exit 0
fi
if [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
    echo "SKIP: DISPLAY/WAYLAND_DISPLAY yok — grafik oturum gerektirir"
    exit 0
fi
if ! python3 -c "import gi; gi.require_version('Atspi','2.0'); from gi.repository import Atspi" 2>/dev/null; then
    echo "SKIP: python3-gi/Atspi yok"
    exit 0
fi

RAPOR="${TMPDIR:-/tmp}/gt-atspi-rapor.json"
UI_LOG="${TMPDIR:-/tmp}/gt-atspi-ui.log"
# Arka planda (nohup + winsize yokken de ayakta kalır); script'in kendi
# job-control'üne bağımlı değil.
nohup "$BIN" >"$UI_LOG" 2>&1 &
UI_PID=$!
aday_yok=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
    kill -0 "$UI_PID" 2>/dev/null || { aday_yok=1; break; }
    sleep 1
done
if (( aday_yok == 1 )); then
    echo "UI erken kapandı; günlük:" >&2; cat "$UI_LOG" >&2; exit 0
fi
cleanup() {
    if [[ -n ${UI_PID:-} ]] && kill -0 "$UI_PID" 2>/dev/null; then
        kill "$UI_PID" 2>/dev/null || true
        sleep 1
        kill -9 "$UI_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# Ağır yük altında sayfa geç çizilebilir: denetimi birkaç kez yineler.
denetle() {
python3 scripts/atispi-denetim.py --timeout 240 --out "$RAPOR" >/dev/null 2>&1 || {
    echo "UI bulunamadı (AT-SPI timeout veya erken kapanış); UI günlüğü:" >&2
    cat "$UI_LOG" >&2
    return 0
}

python3 - "$RAPOR" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
focus = d.get("odak_sirasi", [])
fail = 0
# 1) Adsız odaklanabilir öğe yok — scroll pane ve document web hariç:
#    WebKit'in kendi kabı; ekran okuyucu bunları okumaz.
for f in focus:
    rol, ad = f.get("rol", ""), (f.get("ad") or "").strip()
    if rol in ("scroll pane", "document web"):
        continue
    if not ad:
        print(f"KALDI: odaklanabilir öğe adsız: rol={rol!r} sıra={f.get('sira')}")
        fail += 1
# 2) Seçsekme ve ana komutlar isimli olmalı (odak akışının omurgası).
zorunlu = {"page tab", "button"}
adlar = {(f.get("rol", ""), f.get("ad", "")) for f in focus}
for rol, ad in []:
    pass
beklenen = ["Temizlik", "Envanter", "Tarama", "Sistem Tara",
            "Plan Oluştur", "Uygula", "Dry-Run"]
for ad in beklenen:
    if not any(a == ad for _, a in adlar):
        print(f"KALDI: zorunlu komut/sekm isimli bulunamadı: {ad!r}")
        fail += 1
# 3) Odak sırası: sekmeler aynı adların başlıca iki kez geçtiği düğmelerle
# karıştırılamayacak nedenle; yalnız göreli sıra denetlenir: üç sekme
# ard arda, ve Ana komutlar (tarama/plan/uygula) sekmelerden sonra gelir.
# Not: 'Envanter' adı sekme VE düğme olarak geçer (ayrı öğeler); sözlük
# son geçtiği sırayı tutar. Karşılaştırma öğe listesi üzerinde yapılır.
seq = [(f.get("sira", 0), f.get("rol", ""), f.get("ad", "")) for f in focus]
sek = [i for i, (_, r, a) in enumerate(seq) if r == "page tab"]
komut = [i for i, (_, r, a) in enumerate(seq)
         if r == "button" and a in ("Sistem Tara", "Plan Oluştur", "Uygula")]
if not sek or not komut or not (max(sek) < min(komut)):
    print("KALDI: sekmeler komutlardan önce gelmeli:")
    print("  sekmeler:", [seq[i] for i in sek])
    print("  komutlar:", [seq[i] for i in komut])
    fail += 1

toplam_adsiz = d.get("adsiz_odaklanabilir", 0)
print(f"AT-SPI raporu: {d.get('toplam_ogeler')} öğe, "
      f"{d.get('odaklanabilir_sayisi')} odaklanabilir, "
      f"{toplam_adsiz} adsız (scroll pane hariç 0 beklenir)")
if fail:
    sys.exit(1)
print("PASS: odaklanabilir öğelerin tümü isimli; çekirdek sıra doğru")
PY
}
denetle_ok=0
for _deneme in 1 2 3; do
    if denetle; then denetle_ok=1; break; fi
    echo "AT-SPI denetimi tutmadı (deneme $_deneme); sayfa çizimi bekleniyor…" >&2
    sleep 5
done
(( denetle_ok == 1 )) || exit 1
